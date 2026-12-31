import CoreGraphics

/// Platform adapter for display discovery (mockable).
public protocol DisplayProviding: Sendable {
    func currentDisplays() -> [DisplayDescriptor]
    /// Emits whenever the display configuration may have changed.
    func changeNotifications() -> AsyncStream<Void>
}

/// Source of truth for displays. No hardcoded monitor index: everything is keyed by `DisplayID`.
public actor DisplayRegistry: DisplayRegistryProtocol {
    private let provider: any DisplayProviding
    private var displays: [DisplayDescriptor] = []
    private let broadcaster = EventBroadcaster<DisplayEvent>()
    private var listenTask: Task<Void, Never>?

    public init(provider: any DisplayProviding) { self.provider = provider }

    public func start() {
        guard listenTask == nil else { return }
        displays = provider.currentDisplays()
        let changes = provider.changeNotifications()
        listenTask = Task { [weak self] in
            for await _ in changes {
                guard !Task.isCancelled, let self else { return }
                await self.refresh()
            }
        }
    }

    public func stop() {
        listenTask?.cancel()
        listenTask = nil
    }

    public func snapshot() -> [DisplayDescriptor] { displays }

    public nonisolated func events() -> AsyncStream<DisplayEvent> { broadcaster.stream() }

    /// Display under (or nearest to) a window frame, for geometry decisions.
    public func display(for frame: CGRect) -> DisplayDescriptor? {
        DisplayTopology.bestDisplay(for: frame, in: displays)
    }

    public func refresh() {
        let new = provider.currentDisplays()
        let events = DisplayTopology.diff(old: displays, new: new)
        displays = new
        for event in events { broadcaster.send(event) }
    }
}
