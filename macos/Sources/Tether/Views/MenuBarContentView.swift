import AppKit
import SwiftUI

/// The popover content shown when the menu bar icon is clicked: the directory list,
/// an add button, and quit.
struct MenuBarContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var listHeight: CGFloat = 0

    private static let maxListHeight: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Divider()

            if model.directories.isEmpty {
                Text("No directories added yet.")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.sortedDirectories) { directory in
                            DirectoryRowView(directory: directory)
                            Divider()
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(listHeight, Self.maxListHeight))
            }

            Divider()

            HStack {
                Button("Open Tether") {
                    MainWindow.open(using: openWindow)
                }
                .buttonStyle(.plain)

                Spacer()

                Button("Quit Tether") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
        }
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            PopoverWindowResizer.window?.resize(toContentHeight: height)
        }
        .background(PopoverWindowResizer())
    }

    private var header: some View {
        HStack {
            Text("Tether")
                .font(.headline)

            Spacer()

            Button {
                dismiss()
                model.addDirectory()
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.plain)
            .help("Add a directory")
        }
        .padding([.horizontal, .top], 12)
        .padding(.bottom, 8)
    }
}

/// Tracks the popover's window, which `MenuBarExtra`'s `.window` style doesn't reliably
/// resize when its content's height changes while it's open.
private struct PopoverWindowResizer: NSViewRepresentable {
    @MainActor static weak var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        TrackingView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class TrackingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { PopoverWindowResizer.window = window }
        }
    }
}

private extension NSWindow {
    /// Resizes the window to fit `height` of content, keeping its top edge under the menu bar.
    func resize(toContentHeight height: CGFloat) {
        guard isVisible else { return }
        let target = frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: contentLayoutRect.width, height: height)))
        guard abs(target.height - frame.height) > 0.5 else { return }
        var newFrame = frame
        newFrame.origin.y = frame.maxY - target.height
        newFrame.size.height = target.height
        setFrame(newFrame, display: true)
    }
}
