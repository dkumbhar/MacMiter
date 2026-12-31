import Foundation

/// Sole owner of OS authorization state and change detection. One monitoring loop, deduplicated events.
public actor PermissionService {
    private let checker: any PermissionChecking
    private let pollInterval: Duration
    private var last: [PermissionKind: PermissionStatus] = [:]
    private let broadcaster = EventBroadcaster<PermissionChange>()
    private var monitorTask: Task<Void, Never>?
    private let osVersion: OperatingSystemVersion
    private let openSettings: @Sendable (PermissionKind) -> Void

    /// Idle poll cadence. Returning to the app and opening Settings refresh immediately, so this only bounds
    /// how long a change made in System Settings can go unnoticed while MacMiter is in the background.
    public static let defaultPollInterval: Duration = .seconds(3)

    /// `openSettings` is called when macOS will not add MacMiter to the list by itself (macOS 27.3 and later
    /// for Accessibility). It defaults to doing nothing so tests and the core never open System Settings;
    /// the app passes a closure that opens the pane.
    public init(
        checker: any PermissionChecking, pollInterval: Duration = PermissionService.defaultPollInterval,
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        openSettings: @escaping @Sendable (PermissionKind) -> Void = { _ in }
    ) {
        self.checker = checker
        self.pollInterval = pollInterval
        self.osVersion = osVersion
        self.openSettings = openSettings
    }

    /// Live status. Also records the result, so a change seen here is published to subscribers.
    public func status(for kind: PermissionKind) -> PermissionStatus {
        _ = refresh()
        return last[kind] ?? .notGranted
    }

    /// Re-checks every permission and publishes only real changes. The first observation of a permission
    /// is a baseline, not a change.
    @discardableResult
    public func refresh() -> [PermissionChange] {
        var changes: [PermissionChange] = []
        for kind in PermissionKind.allCases {
            let now: PermissionStatus = checker.isGranted(kind) ? .granted : .notGranted
            if let previous = last[kind], previous != now {
                changes.append(PermissionChange(kind: kind, status: now))
            }
            last[kind] = now
        }
        for change in changes { broadcaster.send(change) }
        return changes
    }

    public func events() -> AsyncStream<PermissionChange> { broadcaster.stream() }

    /// Asks the OS to show its prompt. Call only from a user action. When macOS no longer adds the app by
    /// itself, the request is still made (it can list MacMiter under "Recently Requested") and the matching
    /// System Settings pane is opened so the user can add it.
    public func requestAccess(_ kind: PermissionKind) {
        checker.requestPrompt(kind)
        if kind.isAddedManually(on: osVersion) { openSettings(kind) }
    }

    /// Starts the single polling loop (needed to notice grants and revocations made in System Settings).
    public func startMonitoring() {
        guard monitorTask == nil else { return }
        let interval = pollInterval
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.refresh()
            }
        }
    }

    public func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
    }
}
