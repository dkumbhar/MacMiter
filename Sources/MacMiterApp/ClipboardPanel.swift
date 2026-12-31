import AppKit
import MacMiterCore
import Observation
import SwiftUI

@MainActor
@Observable
final class ClipboardViewModel {
    private let service: ClipboardHistoryService
    private(set) var items: [ClipboardItem] = []
    private var searchTask: Task<Void, Never>?
    var searchQuery: String = "" {
        didSet {
            // A newer keystroke supersedes the search still in flight.
            searchTask?.cancel()
            searchTask = Task { await refresh() }
        }
    }
    var selectedIndex: Int = 0
    var privacy: ClipboardPrivacyStatus?
    var confirmingClear = false

    init(service: ClipboardHistoryService) {
        self.service = service
    }

    func refresh() async {
        let query = searchQuery
        let refreshed = await service.search(query: query)
        guard !Task.isCancelled, searchQuery == query else { return }
        items = refreshed
        privacy = await service.privacyStatus()
        if selectedIndex >= items.count {
            selectedIndex = max(0, items.count - 1)
        }
    }

    func observeUpdates() async {
        let updates = await service.updates()
        await refresh()
        for await _ in updates {
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    func togglePaused() {
        Task {
            if (await service.privacyStatus()).pausedUntil != nil { await service.resumeCapture() }
            else { await service.pauseCapture() }
            await refresh()
        }
    }

    func toggleIgnoreNext() {
        Task {
            let wasArmed = (await service.privacyStatus()).ignoringNextCopy
            await service.setIgnoreNextCopy(!wasArmed)
            await refresh()
        }
    }

    func clearAll() {
        Task {
            await service.clearAll()
            await refresh()
        }
    }

    func retryDeletion() {
        Task {
            await service.retryHistoryDeletion()
            await refresh()
        }
    }

    func selectNext() {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + 1) % items.count
    }

    func selectPrevious() {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + items.count - 1) % items.count
    }

    func pasteSelected(andDismiss dismiss: @escaping () -> Void) {
        guard items.indices.contains(selectedIndex) else { return }
        let item = items[selectedIndex]
        Task {
            await service.copyToPasteboard(item)
            dismiss()
        }
    }

    func selectAndPaste(item: ClipboardItem, andDismiss dismiss: @escaping () -> Void) {
        Task {
            await service.copyToPasteboard(item)
            dismiss()
        }
    }

    func togglePin(item: ClipboardItem) {
        Task {
            await service.togglePin(id: item.id)
            await refresh()
        }
    }

    func clear() {
        Task {
            await service.clear()
            await refresh()
        }
    }
}

struct ClipboardHistoryView: View {
    @Bindable var model: ClipboardViewModel
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            headerView
            if let privacy = model.privacy {
                if privacy.diskDeletionPending {
                    HStack {
                        Text("Some saved history could not be deleted.")
                        Button("Retry") { model.retryDeletion() }
                    }
                    .font(.caption).padding(.horizontal, 12).padding(.bottom, 8)
                } else if privacy.diskWriteFailed {
                    Text("Clipboard changes could not be saved.")
                        .font(.caption).padding(.bottom, 8)
                }
                if privacy.pausedUntil != nil || privacy.ignoringNextCopy {
                    Text([privacy.pausedUntil != nil ? "Capture paused" : nil,
                          privacy.ignoringNextCopy ? "Next observed copy will be ignored" : nil]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).padding(.bottom, 8)
                }
            }
            Divider()
            itemsList
            Divider()
            footerView
        }
        .frame(width: 380, height: 460)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        .task { await model.observeUpdates() }
        .confirmationDialog("Clear All Clipboard History?", isPresented: $model.confirmingClear, titleVisibility: .visible) {
            Button("Clear All Including Pins", role: .destructive) { model.clearAll() }
        } message: {
            Text("MacMiter history will be removed. This does not change the system clipboard or remove external backups.")
        }
    }

    private var headerView: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search clipboard history...", text: $model.searchQuery)
                .textFieldStyle(.plain)
                .font(.body)
                .accessibilityLabel("Search clipboard history")
            if !model.searchQuery.isEmpty {
                Button(action: { model.searchQuery = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            Menu("Privacy") {
                Button(model.privacy?.pausedUntil == nil ? "Pause for 15 Minutes" : "Resume Capture") { model.togglePaused() }
                Button(model.privacy?.ignoringNextCopy == true ? "Cancel Ignore Next Copy" : "Ignore Next Observed Copy") {
                    model.toggleIgnoreNext()
                }
                Divider()
                Button("Clear All Including Pins…", role: .destructive) { model.confirmingClear = true }
            }
            .fixedSize()
        }
        .padding(12)
    }

    private var itemsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if model.items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.largeTitle)
                            .foregroundStyle(.tertiary)
                        Text(model.searchQuery.isEmpty ? "Clipboard is empty" : "No matches found")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(40)
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            card(item, index: index)
                                .id(item.id)
                        }
                    }
                    .padding(8)
                }
            }
            .onChange(of: model.selectedIndex) { _, newIndex in
                if model.items.indices.contains(newIndex) {
                    proxy.scrollTo(model.items[newIndex].id, anchor: .center)
                }
            }
        }
    }

    private func card(_ item: ClipboardItem, index: Int) -> some View {
        let isSelected = index == model.selectedIndex
        return Button(action: { model.selectAndPaste(item: item, andDismiss: onDismiss) }) {
            HStack(alignment: .top, spacing: 10) {
                if let hex = item.detectedHexColor, let color = Color(hex: hex) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(color)
                        .frame(width: 20, height: 20)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.2), lineWidth: 1))
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "doc.text")
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.previewSnippet)
                        .font(.callout)
                        .lineLimit(2)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        Text("\(item.characterCount) chars")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        if item.isPinned {
                            Text("Pinned")
                                .font(.caption2)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }

                Spacer()

                Button(action: { model.togglePin(item: item) }) {
                    Image(systemName: item.isPinned ? "pin.fill" : "pin")
                        .foregroundStyle(item.isPinned ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .accessibilityLabel(item.isPinned ? "Unpin item" : "Pin item")
            }
            .padding(8)
            .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isPinned ? "\(item.previewSnippet), pinned" : item.previewSnippet)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var footerView: some View {
        HStack {
            HStack(spacing: 6) {
                KeycapView(chord: "↩")
                Text("Paste")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Clear Unpinned", action: model.clear)
                .buttonStyle(.plain)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Clear unpinned clipboard history")
            Spacer()
            HStack(spacing: 6) {
                KeycapView(chord: "⎋")
                Text("Dismiss")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04))
    }
}

private extension Color {
    init?(hex: String) {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard let int = UInt64(clean, radix: 16) else { return nil }
        switch clean.count {
        case 3:
            let r = Double((int >> 8) & 0xF) / 15.0
            let g = Double((int >> 4) & 0xF) / 15.0
            let b = Double(int & 0xF) / 15.0
            self.init(red: r, green: g, blue: b)
        case 6:
            let r = Double((int >> 16) & 0xFF) / 255.0
            let g = Double((int >> 8) & 0xFF) / 255.0
            let b = Double(int & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b)
        case 8:
            let r = Double((int >> 24) & 0xFF) / 255.0
            let g = Double((int >> 16) & 0xFF) / 255.0
            let b = Double((int >> 8) & 0xFF) / 255.0
            let a = Double(int & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b, opacity: a)
        default:
            return nil
        }
    }
}

@MainActor
public final class ClipboardPanelPresenter: NSObject, NSWindowDelegate {
    private let service: ClipboardHistoryService
    private var panel: ForegroundPickerPanel?
    private var model: ClipboardViewModel?
    private var keyMonitor: Any?

    public init(service: ClipboardHistoryService) {
        self.service = service
        super.init()
    }

    public func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    public func show() {
        let model = ClipboardViewModel(service: service)
        self.model = model
        let panel = self.panel ?? makePanel()
        panel.contentView = NSHostingView(rootView: ClipboardHistoryView(model: model, onDismiss: { [weak self] in
            self?.hide()
        }))
        self.panel = panel
        installKeyMonitor()
        place(panel)
        panel.presentInFront()
    }

    public func hide() {
        removeKeyMonitor()
        model = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, panel.isKeyWindow, event.window === panel,
                  self.model?.confirmingClear != true else { return event }
            switch UInt32(event.keyCode) {
            case KeyCode.downArrow:
                self.model?.selectNext()
                return nil
            case KeyCode.upArrow:
                self.model?.selectPrevious()
                return nil
            case KeyCode.returnKey:
                self.model?.pasteSelected { [weak self] in
                    self?.hide()
                }
                return nil
            case KeyCode.escape:
                self.hide()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSPanel === panel, let model, !model.confirmingClear,
              panel?.attachedSheet == nil else { return }
        hide()
    }

    private func makePanel() -> ForegroundPickerPanel {
        let panel = ForegroundPickerPanel(pickerRect: NSRect(x: 0, y: 0, width: 380, height: 460), style: [.borderless])
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        return panel
    }

    private func place(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = NSRect(
            x: min(max(mouse.x - 190, area.minX + 20), area.maxX - 400),
            y: min(max(mouse.y - 230, area.minY + 20), area.maxY - 480),
            width: 380,
            height: 460
        )
        panel.setFrame(frame, display: true)
    }
}
