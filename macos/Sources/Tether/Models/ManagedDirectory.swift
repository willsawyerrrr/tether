import AppKit
import Combine
import Foundation
import TetherIPC

/// A directory the user has added, and the `claude remote-control` server Tether runs for it
/// and keeps alive.
@MainActor
final class ManagedDirectory: ObservableObject, Identifiable {
    let id: UUID
    let path: URL

    /// Overrides the default spawn mode for this directory; `nil` follows the default. Takes
    /// effect the next time the server launches.
    @Published private(set) var spawnMode: SpawnMode? {
        didSet { if spawnMode != oldValue { onChange?() } }
    }

    /// Called when a persisted property changes.
    var onChange: (() -> Void)?

    /// The current lifecycle state of this directory's server.
    @Published private(set) var status: SessionStatus = .stopped

    /// How many times the server has been restarted after exiting unexpectedly.
    @Published private(set) var restartCount = 0

    /// The terminal showing this directory's server output; retained for the app's lifetime.
    let terminal = TerminalSession()

    var policy = RestartPolicy.default

    /// The login shell the server launches through.
    var shell = RemoteControlProcess.loginShell

    private var process: RemoteControlProcess?
    private var launchedAt = Date()
    private var consecutiveRestarts = 0
    private var userRequestedStop = false
    private var restartRequested = false
    private var restartTask: Task<Void, Never>?

    /// The latest output, kept as bytes because a read can end inside a character.
    private var outputTail = Data()

    /// Output retained for parsing is capped to this many bytes.
    private static let maxParsedBytes = 20_000
    private static let log = Log(category: "server")

    /// The retained output as text, without ANSI escape sequences.
    private var strippedOutput: String {
        OutputParser.stripANSI(String(decoding: outputTail, as: UTF8.self))
    }

    var name: String { path.lastPathComponent }

    init(id: UUID = UUID(), path: URL, spawnMode: SpawnMode? = nil) {
        self.id = id
        self.path = path
        self.spawnMode = spawnMode
        terminal.onInput = { [weak self] data in self?.process?.write(data) }
        terminal.onResize = { [weak self] cols, rows in self?.process?.resize(cols: cols, rows: rows) }
    }

    convenience init(record: DirectoryRecord) {
        self.init(
            id: record.id, path: URL(fileURLWithPath: record.path, isDirectory: true),
            spawnMode: record.spawnMode)
    }

    /// The persistable form of this directory.
    var record: DirectoryRecord {
        DirectoryRecord(id: id, path: path.path, spawnMode: spawnMode)
    }

    /// The spawn mode the server launches with.
    private var effectiveSpawnMode: SpawnMode { spawnMode ?? .current }

    /// Starts the server, unless it's already running or waiting to be restarted, in a
    /// `directory.start` span.
    func start(trigger: ActionTrigger = .ui) {
        UserAction.traceDirectory("start", trigger: trigger, attributes: spawnModeAttributes) {
            guard !status.isActive else { return .skipped }
            consecutiveRestarts = 0
            return launch()
        }
    }

    /// Stops the server and any pending restart, in a `directory.stop` span. The process gets
    /// `SIGTERM`, then `SIGKILL` if it lingers.
    func stop(trigger: ActionTrigger = .ui) {
        UserAction.traceDirectory("stop", trigger: trigger) {
            restartTask?.cancel()
            restartTask = nil
            restartRequested = false

            if let process, !process.hasExited {
                userRequestedStop = true
                process.terminate()
                return .succeeded
            }
            guard status != .stopped else { return .skipped }
            status = .stopped
            return .succeeded
        }
    }

    /// Stops the server if running, then starts it afresh, in a `directory.restart` span. A
    /// running server relaunches once it has exited.
    func restart(trigger: ActionTrigger = .ui) {
        UserAction.traceDirectory("restart", trigger: trigger, attributes: spawnModeAttributes) {
            restartTask?.cancel()
            restartTask = nil
            if let process, !process.hasExited {
                restartRequested = true
                userRequestedStop = true
                process.terminate()
                return .succeeded
            }
            consecutiveRestarts = 0
            return launch()
        }
    }

    /// Sets `spawnMode`, in a `directory.set_spawn_mode` span.
    func setSpawnMode(_ mode: SpawnMode?) {
        let attributes: Log.Attributes = [
            "tether.spawn_mode": .string((mode ?? .current).rawValue),
            "tether.spawn_mode.overridden": .bool(mode != nil),
        ]
        UserAction.traceDirectory("set_spawn_mode", trigger: .ui, attributes: attributes) {
            guard mode != spawnMode else { return .skipped }
            spawnMode = mode
            return .succeeded
        }
    }

    /// Copies the join URL to the pasteboard, in a `directory.copy_join_url` span.
    func copyJoinURL() {
        UserAction.traceDirectory("copy_join_url", trigger: .ui) {
            guard let joinURL = status.joinURL else { return .skipped }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(joinURL, forType: .string)
            return .succeeded
        }
    }

    private var spawnModeAttributes: Log.Attributes {
        ["tether.spawn_mode": .string(effectiveSpawnMode.rawValue)]
    }

    /// Asks the server to terminate ahead of the app quitting. Returns once it has exited or
    /// `timeout` has passed, then kills it.
    func terminateForQuit(timeout: TimeInterval) async {
        restartTask?.cancel()
        restartTask = nil
        restartRequested = false
        guard let process, !process.hasExited else { return }
        userRequestedStop = true
        process.terminate(grace: timeout)
        let deadline = Date().addingTimeInterval(timeout + 0.5)
        while !process.hasExited, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Launches the server, returning `.failed` if it couldn't be spawned.
    @discardableResult
    private func launch() -> ActionOutcome {
        restartTask = nil
        userRequestedStop = false
        restartRequested = false
        outputTail = Data()
        launchedAt = Date()
        status = .connecting

        do {
            let process = try RemoteControlProcess(
                shell: shell, directoryURL: path, name: name, spawnMode: effectiveSpawnMode,
                cols: terminal.cols, rows: terminal.rows)
            process.onOutput = { [weak self] data in self?.receive(data) }
            process.onExit = { [weak self, weak process] status in
                guard let self, let process, self.process === process else { return }
                self.handleExit(status: status)
            }
            self.process = process
            return .succeeded
        } catch {
            Self.log.error("Failed to launch claude", error: error)
            status = .error(message: "Failed to launch claude: \(error.localizedDescription)")
            note("Failed to launch claude: \(error.localizedDescription)")
            return .failed(error)
        }
    }

    private func receive(_ data: Data) {
        terminal.feed(data)
        outputTail.append(data)
        outputTail = Data(outputTail.suffix(Self.maxParsedBytes))

        guard case .connecting = status else { return }
        if let joinURL = OutputParser.joinURL(in: strippedOutput) {
            Self.log.info("Server ready", attributes: ["startup_ms": .int(Int(Date().timeIntervalSince(launchedAt) * 1000))])
            status = .ready(joinURL: joinURL)
        }
    }

    private func handleExit(status exitStatus: Int32) {
        process = nil
        let stripped = strippedOutput
        let untrusted =
            stripped.contains(OutputParser.workspaceNotTrustedMarker)
            ? OutputParser.workspaceNotTrustedLine(in: stripped) : nil
        let description = Self.describe(exitStatus: exitStatus)

        if restartRequested {
            consecutiveRestarts = 0
            launch()
            return
        }

        let decision = policy.decide(
            userRequestedStop: userRequestedStop,
            workspaceNotTrusted: untrusted,
            runDuration: Date().timeIntervalSince(launchedAt),
            consecutiveRestarts: consecutiveRestarts)

        switch decision {
        case .stopped:
            Self.log.info("Server stopped", attributes: ["exit": .string(description)])
            status = .stopped
            note("Stopped.")
        case .error(let message):
            Self.log.error("Server exited", attributes: ["exit": .string(description), "workspace_trusted": .bool(untrusted == nil)])
            status = .error(message: message)
            note(message)
        case .restart(let attempt, let delay):
            Self.log.warning(
                "Server exited unexpectedly; restarting",
                attributes: ["exit": .string(description), "attempt": .int(attempt), "delay_s": .double(delay)])
            consecutiveRestarts = attempt
            restartCount += 1
            let retryAt = Date().addingTimeInterval(delay)
            status = .restarting(attempt: attempt, retryAt: retryAt, reason: description)
            note("claude \(description). Restarting in \(Int(delay.rounded(.up)))s (attempt \(attempt)).")
            restartTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                var attributes = self.spawnModeAttributes
                attributes["tether.restart.attempt"] = .int(attempt)
                UserAction.traceDirectory("restart", trigger: .automatic, attributes: attributes) { self.launch() }
            }
        }
    }

    /// Writes a Tether-originated line into the terminal.
    private func note(_ message: String) {
        terminal.feed(text: "\r\n\u{1B}[2m[Tether] \(message)\u{1B}[0m\r\n")
    }

    private static func describe(exitStatus: Int32) -> String {
        let signal = exitStatus & 0x7f
        if signal == 0 { return "exited with code \((exitStatus >> 8) & 0xff)" }
        return "was killed by signal \(signal)"
    }
}
