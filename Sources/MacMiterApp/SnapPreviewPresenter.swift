import AppKit
import MacMiterCore
import SwiftUI

/// AppKit floating overlay panel for displaying visual snap outline previews.
@MainActor
public final class SnapPreviewPresenter: SnapPreviewPresenting, @unchecked Sendable {
    private var panel: NSPanel?

    public init() {}

    public func showPreview(frame: CGRect, on display: DisplayDescriptor) {
        let p = panel ?? makePanel()
        if panel == nil { panel = p }

        guard let primary = NSScreen.screens.first else { return }
        let primaryHeight = primary.frame.height

        // Convert top-left origin coordinates to AppKit bottom-left origin coordinates
        let appKitRect = NSRect(
            x: frame.minX,
            y: primaryHeight - frame.maxY,
            width: frame.width,
            height: frame.height
        )

        p.setFrame(appKitRect, display: true, animate: false)
        if !p.isVisible {
            p.orderFrontRegardless()
        }
    }

    public func hidePreview() {
        panel?.orderOut(nil)
    }

    private final class PassivePreviewPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private func makePanel() -> NSPanel {
        let panel = PassivePreviewPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = NSHostingView(rootView: SnapPreviewOutlineView())
        return panel
    }
}

/// Visual outline view rendered inside the snap preview overlay panel.
struct SnapPreviewOutlineView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.accentColor.opacity(0.18))

            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor.opacity(0.75), lineWidth: 2.5)
        }
        .padding(4)
    }
}
