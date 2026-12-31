import CoreGraphics
import Foundation

/// Source of truth for eligible windows. It never mutates windows (that is `WindowActionService`).
///
/// Listeners are held only while at least one client has called `retain()`. Change notifications are
/// debounced per app, so a burst of move/resize notifications causes one re-enumeration, not a polling loop.
public actor WindowRegistry: WindowRegistryProtocol {
    private let source: any WindowSource
    private let permissions: PermissionService
    private let displays: DisplayRegistry
    private let debounce: Duration

    private var leases = 0
    private var sourceTask: Task<Void, Never>?
    private var permissionTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var pending: Set<pid_t> = []

    private var descriptors: [WindowToken: WindowDescriptor] = [:]
    private var idByToken: [WindowToken: WindowID] = [:]
    private var tokenByID: [WindowID: WindowToken] = [:]
    private var bundleIDs: [pid_t: String] = [:]
    private var mru: [WindowID] = []
    /// Refreshed before every merge so display association is never stale.
    private var displaySnapshot: [DisplayDescriptor] = []
    private let broadcaster = EventBroadcaster<WindowEvent>()

    public init(
        source: any WindowSource, permissions: PermissionService, displays: DisplayRegistry,
        debounce: Duration = .milliseconds(50)
    ) {
        self.source = source
        self.permissions = permissions
        self.displays = displays
        self.debounce = debounce
    }

    // MARK: - Public API

    public func snapshot() -> [WindowDescriptor] {
        mru.compactMap { id in tokenByID[id].flatMap { descriptors[$0] } }
    }

    public nonisolated func events() -> AsyncStream<WindowEvent> { broadcaster.stream() }

    /// The current descriptor and underlying token for an ID, or nil if the window is gone.
    public func resolve(_ id: WindowID) -> (descriptor: WindowDescriptor, token: WindowToken)? {
        guard let token = tokenByID[id], let descriptor = descriptors[token] else { return nil }
        return (descriptor, token)
    }

    /// Starts tracking when the first client retains. Balanced by `release()`.
    public func retain() async {
        leases += 1
        if leases == 1 { await start() }
    }

    public func release() async {
        guard leases > 0 else { return }
        leases -= 1
        if leases == 0 { stop() }
    }

    /// Re-enumerates one app now (used right after an action changes a window).
    public func refresh(pid: pid_t) async {
        guard await permissions.status(for: .accessibility) == .granted else {
            clearAll()
            return
        }
        await enumerate(pid)
    }

    // MARK: - Lifecycle

    private func start() async {
        // Subscribe before the first enumeration so nothing is missed in between.
        let sourceEvents = source.events()
        let permissionEvents = await permissions.events()
        sourceTask = Task { [weak self] in
            for await event in sourceEvents {
                guard !Task.isCancelled, let self else { return }
                await self.handle(event)
            }
        }
        permissionTask = Task { [weak self] in
            for await change in permissionEvents where change.kind == .accessibility {
                guard !Task.isCancelled, let self else { return }
                await self.permissionChanged(change.status)
            }
        }
        await refreshAll()
    }

    private func stop() {
        sourceTask?.cancel()
        permissionTask?.cancel()
        flushTask?.cancel()
        sourceTask = nil
        permissionTask = nil
        flushTask = nil
        pending = []
        clearAll()
    }

    // MARK: - Event handling

    private func handle(_ event: WindowSourceEvent) async {
        guard leases > 0 else { return }
        switch event {
        case .appLaunched(let info):
            if let bundleID = info.bundleID { bundleIDs[info.pid] = bundleID }
            schedule(info.pid)
        case .appTerminated(let pid):
            removeAll(pid: pid)
        case .windowsChanged(let pid):
            schedule(pid)
        case .focusChanged(let pid):
            await focusChanged(pid: pid)
        }
    }

    private func permissionChanged(_ status: PermissionStatus) async {
        guard leases > 0 else { return }
        if status == .granted { await refreshAll() } else { clearAll() }
    }

    private func schedule(_ pid: pid_t) {
        pending.insert(pid)
        guard flushTask == nil else { return }
        let delay = debounce
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.flush()
        }
    }

    private func flush() async {
        let pids = pending
        pending = []
        flushTask = nil
        guard leases > 0 else { return }
        for pid in pids { await refresh(pid: pid) }
    }

    private func focusChanged(pid: pid_t) async {
        var focused = await source.focusedWindow()
        // The source can only identify windows it has already enumerated, so a brand-new window reports nil
        // (or a token the registry has not merged yet). Refresh that app, then ask again.
        let isKnown = focused.map { idByToken[$0] != nil } ?? false
        if !isKnown {
            await refresh(pid: focused?.pid ?? pid)
            focused = await source.focusedWindow()
        }
        if let focused { markFocused(focused) }
    }

    // MARK: - Enumeration and merge

    private func refreshAll() async {
        guard await permissions.status(for: .accessibility) == .granted else {
            clearAll()
            return
        }
        let apps = source.runningApps()
        for app in apps { if let id = app.bundleID { bundleIDs[app.pid] = id } }
        let source = self.source
        displaySnapshot = await displays.snapshot()
        struct AppWindowsResult: Sendable {
            let pid: pid_t
            let result: Result<[RawWindow], WindowQueryError>
        }
        let results = await withTaskGroup(of: AppWindowsResult.self) { group in
            for app in apps {
                let pid = app.pid
                group.addTask {
                    do {
                        let windows = try await source.windows(of: pid)
                        return AppWindowsResult(pid: pid, result: .success(windows))
                    } catch let error as WindowQueryError {
                        return AppWindowsResult(pid: pid, result: .failure(error))
                    } catch {
                        return AppWindowsResult(pid: pid, result: .failure(.failure))
                    }
                }
            }
            var collected: [AppWindowsResult] = []
            for await entry in group { collected.append(entry) }
            return collected
        }
        for entry in results { apply(entry.result, pid: entry.pid) }
        if let focused = await source.focusedWindow() { markFocused(focused) }
    }

    private func enumerate(_ pid: pid_t) async {
        displaySnapshot = await displays.snapshot()
        let result: Result<[RawWindow], WindowQueryError>
        do {
            result = .success(try await source.windows(of: pid))
        } catch {
            result = .failure(error)
        }
        apply(result, pid: pid)
    }

    private func apply(_ result: Result<[RawWindow], WindowQueryError>, pid: pid_t) {
        switch result {
        case .success(let raws):
            merge(raws.filter(\.isEligible), pid: pid)
        case .failure(.appGone):
            removeAll(pid: pid)
        case .failure(.permissionDenied):
            clearAll()
        case .failure(.timeout), .failure(.failure):
            // Keep what we know; an unresponsive app must not make its windows vanish or block others.
            AppLog.windows.info("Window enumeration failed for one app; keeping cached windows")
        }
    }

    private func merge(_ raws: [RawWindow], pid: pid_t) {
        let seen = Set(raws.map(\.token))
        for token in idByToken.keys where token.pid == pid && !seen.contains(token) { remove(token) }

        for raw in raws {
            let isNew = idByToken[raw.token] == nil
            let id = idByToken[raw.token] ?? WindowID()
            if isNew {
                idByToken[raw.token] = id
                tokenByID[id] = raw.token
                mru.append(id)
            }
            let descriptor = WindowDescriptor(
                id: id, bundleID: bundleIDs[pid], pid: pid, title: raw.title, frame: raw.frame,
                displayID: displayID(for: raw.frame), isMinimized: raw.isMinimized,
                capabilities: raw.capabilities
            )
            let previous = descriptors[raw.token]
            descriptors[raw.token] = descriptor
            if isNew {
                broadcaster.send(.added(descriptor))
            } else if previous != descriptor {
                broadcaster.send(.updated(descriptor))
            }
        }
    }

    private func displayID(for frame: CGRect) -> DisplayID? {
        DisplayTopology.bestDisplay(for: frame, in: displaySnapshot)?.id
    }

    private func remove(_ token: WindowToken) {
        guard let id = idByToken.removeValue(forKey: token) else { return }
        tokenByID[id] = nil
        descriptors[token] = nil
        mru.removeAll { $0 == id }
        broadcaster.send(.removed(id))
    }

    private func removeAll(pid: pid_t) {
        for token in idByToken.keys where token.pid == pid { remove(token) }
        bundleIDs[pid] = nil
    }

    private func clearAll() {
        for token in Array(idByToken.keys) { remove(token) }
        bundleIDs = [:]
    }

    private func markFocused(_ token: WindowToken) {
        guard let id = idByToken[token], mru.first != id else { return }
        mru.removeAll { $0 == id }
        mru.insert(id, at: 0)
        broadcaster.send(.focused(id))
    }
}
