import AppKit
import MacMiterCore
import Observation
import SwiftUI

/// What the switcher panel shows. Built from `SwitcherState`; thumbnails arrive later, one window at a time.
@MainActor
@Observable
final class SwitcherViewModel {
    struct Item: Identifiable {
        let id: WindowID
        let title: String
        let appName: String
        let icon: NSImage?
        let isMinimized: Bool
        var thumbnail: CGImage?
    }

    static let columnWidth: CGFloat = 188
    static let rowHeight: CGFloat = 156
    static let maxColumns = 4
    static let maxRows = 3

    private(set) var items: [Item] = []
    private(set) var selectedID: WindowID?
    private(set) var hints: SwitcherFooterHints = .forProfile(.nativeMacPlus)
    /// Thumbnails live only for the open session.
    private var thumbnails: [WindowID: CGImage] = [:]

    var selectedLabel: String? {
        items.first { $0.id == selectedID }.map(Self.accessibilityLabel)
    }

    /// Size that fits the items without growing past the screen; more windows scroll.
    var preferredSize: CGSize {
        let columns = min(max(items.count, 1), Self.maxColumns)
        let rows = min((max(items.count, 1) + Self.maxColumns - 1) / Self.maxColumns, Self.maxRows)
        return CGSize(width: CGFloat(columns) * Self.columnWidth + 32, height: CGFloat(rows) * Self.rowHeight + 32)
    }

    func apply(_ state: SwitcherState) {
        items = state.visibleWindows.map { window in
            let app = NSRunningApplication(processIdentifier: window.pid)
            let appName = app?.localizedName ?? "App"
            let title = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? appName
            return Item(
                id: window.id, title: title, appName: appName, icon: app?.icon,
                isMinimized: window.isMinimized, thumbnail: thumbnails[window.id]
            )
        }
        selectedID = state.selected?.id
    }

    func setPreview(_ preview: WindowPreview, for id: WindowID) {
        // A fallback keeps the title and icon already on the card.
        guard case .thumbnail(let captured) = preview, let index = items.firstIndex(where: { $0.id == id }) else { return }
        thumbnails[id] = captured.image
        items[index].thumbnail = captured.image
    }

    func setHints(_ hints: SwitcherFooterHints) {
        self.hints = hints
    }

    func reset() {
        items = []
        selectedID = nil
        thumbnails = [:]
    }

    static func accessibilityLabel(_ item: Item) -> String {
        "\(item.title), \(item.appName)" + (item.isMinimized ? ", minimized" : "")
    }
}

struct SwitcherView: View {
    let model: SwitcherViewModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(
                        // A fixed 4-column grid, matching `preferredSize`; an adaptive grid could fit 5 on a wide panel.
                        columns: Array(repeating: GridItem(.fixed(SwitcherViewModel.columnWidth - 12), spacing: 12),
                                       count: SwitcherViewModel.maxColumns),
                        spacing: 12
                    ) {
                        ForEach(model.items) { card($0) }
                    }
                    .padding(16)
                }
                .onChange(of: model.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }

            footerView
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Window switcher")
    }

    private var footerView: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                KeycapView(chord: model.hints.nextChord)
                Text("Next")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text("•")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            HStack(spacing: 4) {
                KeycapView(chord: model.hints.previousChord)
                Text("Previous")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if model.hints.allowsArrows {
                Text("•")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                HStack(spacing: 4) {
                    KeycapView(chord: "←")
                    KeycapView(chord: "→")
                    Text("Navigate")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text("•")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            HStack(spacing: 4) {
                KeycapView(chord: model.hints.closeChord)
                Text("Close")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text("•")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            HStack(spacing: 4) {
                KeycapView(chord: model.hints.cancelChord)
                Text("Cancel")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.04), in: Capsule())
        .padding(.bottom, 10)
    }

    private func card(_ item: SwitcherViewModel.Item) -> some View {
        let isSelected = item.id == model.selectedID
        return VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                if let thumbnail = item.thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6))
                } else if let icon = item.icon {
                    Image(nsImage: icon).resizable().scaledToFit().padding(18)
                }
            }
            .frame(height: 92)
            HStack(spacing: 6) {
                if let icon = item.icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                Text(item.title).font(.callout).lineLimit(1)
            }
            if item.isMinimized {
                Text("Minimized").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(isSelected ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            if isSelected { RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 2) }
        }
        .id(item.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SwitcherViewModel.accessibilityLabel(item))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Floating, non-activating panel: showing it never steals focus from the app the user is working in, so
/// cancelling leaves the original focus untouched. It takes no mouse input; navigation is by keyboard.
@MainActor
final class SwitcherPanelPresenter: SwitcherPresenting {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let model = SwitcherViewModel()
    private var panel: NSPanel?
    var isVisible: Bool { panel?.isVisible == true }
    var onWillShow: (() -> Void)?

    func show(_ state: SwitcherState) {
        onWillShow?()
        model.reset()
        model.apply(state)
        let panel = panel ?? makePanel()
        self.panel = panel
        place(panel)
        panel.orderFrontRegardless()
        announceSelection()
    }

    func update(_ state: SwitcherState) {
        model.apply(state)
        if let panel { place(panel) }
        announceSelection()
    }

    func setPreview(_ preview: WindowPreview, for id: WindowID) {
        model.setPreview(preview, for: id)
    }

    func setHints(_ hints: SwitcherFooterHints) {
        model.setHints(hints)
    }

    func hide() {
        panel?.orderOut(nil)
        model.reset()
    }

    private func makePanel() -> NSPanel {
        let panel = Panel(
            contentRect: NSRect(origin: .zero, size: model.preferredSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = NSHostingView(rootView: SwitcherView(model: model))
        return panel
    }

    /// Centers on the display that holds the mouse, which is where the user is looking.
    private func place(_ panel: NSPanel) {
        let size = model.preferredSize
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
    }

    /// VoiceOver does not focus a non-activating panel, so say what is selected.
    private func announceSelection() {
        guard let panel, let label = model.selectedLabel else { return }
        NSAccessibility.post(
            element: panel, notification: .announcementRequested,
            userInfo: [.announcement: label, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }
}
