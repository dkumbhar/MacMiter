import AppKit
import MacMiterCore
import SwiftUI

/// Main-actor presenter that manages the menu bar status items for expand/collapse and separator bar.
@MainActor
public final class MenuBarDeclutterPresenter: NSObject, MenuBarDeclutterPresenting, @unchecked Sendable {
    private var toggleItem: NSStatusItem?
    private var separatorItem: NSStatusItem?
    private var isCollapsed = true
    private var onToggle: (@Sendable () -> Void)?

    public override init() {
        super.init()
    }

    public func setToggleHandler(_ handler: @escaping @Sendable () -> Void) {
        self.onToggle = handler
    }

    public func showStatusItems() {
        guard toggleItem == nil else { return }

        // Create the collapse/expand toggle button
        let toggle = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = toggle.button {
            button.target = self
            button.action = #selector(toggleClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            updateToggleButton(button, isCollapsed: isCollapsed)
        }
        self.toggleItem = toggle

        // Create the separator bar item
        let separator = NSStatusBar.system.statusItem(withLength: isCollapsed ? 10000 : 12)
        if let sepButton = separator.button {
            sepButton.title = "|"
            sepButton.setAccessibilityLabel("Menu bar separator")
            sepButton.setAccessibilityHelp("Hold Command and drag menu bar icons to the left of this separator to hide them when collapsed.")
            sepButton.toolTip = "MacMiter Separator: Hold ⌘ (Command) and drag icons to the left to hide them when collapsed."
            sepButton.target = self
            sepButton.action = #selector(separatorClicked)
        }
        self.separatorItem = separator
    }

    public func hideStatusItems() {
        if let toggle = toggleItem {
            NSStatusBar.system.removeStatusItem(toggle)
            toggleItem = nil
        }
        if let separator = separatorItem {
            NSStatusBar.system.removeStatusItem(separator)
            separatorItem = nil
        }
    }

    public func setCollapsed(_ collapsed: Bool) {
        self.isCollapsed = collapsed
        if let toggleButton = toggleItem?.button {
            updateToggleButton(toggleButton, isCollapsed: collapsed)
        }

        // When collapsed, expand separator length to push items to the left off-screen.
        // When expanded, restore separator length to 12 pt.
        separatorItem?.length = collapsed ? 10000 : 12
    }

    private func updateToggleButton(_ button: NSStatusBarButton, isCollapsed: Bool) {
        let symbolName = isCollapsed ? "chevron.left" : "chevron.right"
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: isCollapsed ? "Expand Hidden Menu Bar" : "Collapse Hidden Menu Bar") {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.title = isCollapsed ? "<" : ">"
        }
        button.toolTip = isCollapsed ? "Expand Hidden Menu Bar Items" : "Collapse Hidden Menu Bar Items"
    }

    @objc private func toggleClicked() {
        onToggle?()
    }

    @objc private func separatorClicked() {
        onToggle?()
    }
}
