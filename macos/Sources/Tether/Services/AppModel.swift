import AppKit
import Combine
import Foundation
import TetherIPC

/// Owns the list of directories the user has added and their `claude remote-control`
/// servers, and keeps the persisted directory list in sync with changes.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var directories: [ManagedDirectory] = []

    /// The directory shown in the main window.
    @Published var selection: UUID?

    init() {
        directories = DirectoryStore.load().map(ManagedDirectory.init(record:))
        for directory in directories {
            directory.onChange = { [weak self] in self?.persist() }
            directory.start(trigger: .automatic)
        }
    }

    /// The directories ordered by name.
    var sortedDirectories: [ManagedDirectory] {
        directories.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Presents a directory picker and adds the chosen directories that aren't already added.
    ///
    /// The picker opens on the next run loop pass, outside the calling button's action, with Tether
    /// active: from the menu bar popover, a modal run inside that action leaves it unresponsive.
    func addDirectory() {
        DispatchQueue.main.async { [weak self] in self?.presentDirectoryPicker() }
    }

    private func presentDirectoryPicker() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose directories to manage with Tether."

        panel.begin { [weak self] response in
            guard response == .OK else {
                UserAction.traceDirectory("add", trigger: .ui) { .cancelled }
                return
            }
            for url in panel.urls {
                self?.add(url)
            }
        }
    }

    /// Adds and starts the directory at `url`, in a `directory.add` span. Returns `false` if it's
    /// already in the list.
    @discardableResult
    private func add(_ url: URL, spawnMode: SpawnMode? = nil, trigger: ActionTrigger = .ui) -> Bool {
        let standardizedURL = url.standardizedFileURL
        var added = false
        let attributes: Log.Attributes = [
            "tether.spawn_mode": .string((spawnMode ?? .current).rawValue),
            "tether.spawn_mode.overridden": .bool(spawnMode != nil),
        ]
        UserAction.traceDirectory("add", trigger: trigger, attributes: attributes) {
            guard directory(at: standardizedURL) == nil else { return .skipped }

            let directory = ManagedDirectory(path: standardizedURL, spawnMode: spawnMode)
            directory.onChange = { [weak self] in self?.persist() }
            directories.append(directory)
            persist()
            directory.start(trigger: trigger)
            selection = directory.id
            added = true
            return .succeeded
        }
        return added
    }

    private func directory(at url: URL) -> ManagedDirectory? {
        directories.first { $0.path.standardizedFileURL == url }
    }

    /// Carries out a `tetherctl` request against the directory list.
    func handle(_ request: ControlRequest) -> ControlResponse {
        let response = respond(to: request)
        Log.info("Control request", attributes: ["command": .string(request.command.rawValue), "ok": .bool(response.ok)])
        return response
    }

    private func respond(to request: ControlRequest) -> ControlResponse {
        let url = URL(fileURLWithPath: request.path, isDirectory: true).standardizedFileURL
        let existing = directory(at: url)

        switch request.command {
        case .add:
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                isDirectory.boolValue
            else {
                UserAction.traceDirectory("add", trigger: .cli) { .failed(DirectoryActionError.notADirectory) }
                return ControlResponse(ok: false, message: "\(url.path) is not a directory.")
            }
            guard add(url, spawnMode: request.spawnMode, trigger: .cli) else {
                return ControlResponse(ok: true, message: "\(url.path) is already added.")
            }
            return ControlResponse(ok: true, message: "Added \(url.path).")
        case .remove:
            guard let existing else { return Self.notAdded(url, .remove) }
            remove(existing, trigger: .cli)
            return ControlResponse(ok: true, message: "Removed \(url.path).")
        case .start:
            guard let existing else { return Self.notAdded(url, .start) }
            existing.start(trigger: .cli)
            return ControlResponse(ok: true, message: "Started \(url.path).")
        case .stop:
            guard let existing else { return Self.notAdded(url, .stop) }
            existing.stop(trigger: .cli)
            return ControlResponse(ok: true, message: "Stopped \(url.path).")
        }
    }

    /// Records the failed `command` in a span and answers that `url` hasn't been added.
    private static func notAdded(_ url: URL, _ command: ControlCommand) -> ControlResponse {
        UserAction.traceDirectory(command.rawValue, trigger: .cli) { .failed(DirectoryActionError.notAdded) }
        return ControlResponse(ok: false, message: "\(url.path) hasn't been added to Tether.")
    }

    /// Stops the directory's server, if running, and removes it from the list, in a
    /// `directory.remove` span.
    func remove(_ directory: ManagedDirectory, trigger: ActionTrigger = .ui) {
        UserAction.traceDirectory("remove", trigger: trigger) {
            directory.stop(trigger: trigger)
            directories.removeAll { $0.id == directory.id }
            if selection == directory.id { selection = nil }
            persist()
            return .succeeded
        }
    }

    /// Terminates every server ahead of the app quitting, in an `app.quit` span.
    func shutdown() async {
        let attributes: Log.Attributes = [
            "tether.directories": .int(directories.count),
            "tether.directories.running": .int(directories.filter(\.status.isActive).count),
        ]
        await Telemetry.withSpan("app.quit", attributes: attributes) { span in
            await terminateAll()
            UserAction.record(.succeeded, on: span)
        }
    }

    private func terminateAll() async {
        await withTaskGroup(of: Void.self) { group in
            for directory in directories {
                group.addTask { await directory.terminateForQuit(timeout: 3) }
            }
        }
    }

    private func persist() {
        DirectoryStore.save(directories.map(\.record))
    }
}
