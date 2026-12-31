import AppKit

/// A menu-bar picker can take key focus without making all MacMiter windows active.
/// Each presenter still owns and dismisses its own panel; this class installs no global hooks.
@MainActor
class ForegroundPickerPanel: NSPanel {
    init(pickerRect: NSRect, style: NSWindow.StyleMask = [.titled, .closable, .utilityWindow]) {
        super.init(contentRect: pickerRect, styleMask: style.union(.nonactivatingPanel), backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false // Presenters dismiss when key focus actually leaves the picker.
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func presentInFront(initialResponder: NSResponder? = nil) {
        orderFrontRegardless()
        makeKey()
        if let initialResponder { makeFirstResponder(initialResponder) }
    }
}

/// Only handles events delivered to this key window, not global keyboard events.
@MainActor
final class KeyboardPickerPanel: ForegroundPickerPanel {
    var handleKey: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if isKeyWindow, event.type == .keyDown, handleKey?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
enum ForegroundDialogs {
    /// Settings is a regular application window, not a floating picker. Only raise it (or its sheet).
    static func presentSettings(_ window: NSWindow) {
        NSApp.activate()
        let target = window.attachedSheet ?? window
        target.orderFrontRegardless()
        target.makeKey()
    }

    /// File dialogs launched in Settings stay attached to that window. A standalone fallback
    /// is only used if there is no visible parent, never while another modal is in progress.
    static func chooseFile(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        guard NSApp.modalWindow == nil else { return .cancel }
        if let parent = NSApp.keyWindow, parent.isVisible {
            guard parent.attachedSheet == nil, parent.sheetParent == nil else { return .cancel }
            return await withCheckedContinuation { continuation in
                panel.beginSheetModal(for: parent) { response in continuation.resume(returning: response) }
            }
        }
        presentStandalone(panel)
        return panel.runModal()
    }

    static func showNotice(_ alert: NSAlert) {
        guard NSApp.modalWindow == nil else { return }
        if let parent = NSApp.keyWindow, parent.isVisible {
            guard parent.attachedSheet == nil, parent.sheetParent == nil else { return }
            alert.beginSheetModal(for: parent, completionHandler: nil)
        } else {
            presentStandalone(alert.window)
            alert.runModal()
        }
    }

    private static func presentStandalone(_ window: NSWindow) {
        window.level = .modalPanel
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        NSApp.activate()
        window.orderFrontRegardless()
    }
}
