import AppKit
import ApplicationServices

/// Accessibility-backed `WindowSource`. Public APIs only. Every call is bounded by a messaging timeout so an
/// unresponsive app cannot block enumeration of the others.
///
/// This type is exercised by compile and smoke tests only. Its behavior against real apps requires
/// Accessibility permission and is covered by the manual test script.
public final class SystemWindowSource: WindowSource, @unchecked Sendable {
    static let messagingTimeout: Float = 0.25

    private let lock = NSLock()
    private var elements: [WindowToken: UncheckedSendable<AXUIElement>] = [:]
    private var nextSerial: UInt64 = 1
    private var hub: ObserverHub?
    let axQueue = DispatchQueue(label: "org.macmiter.ax", qos: .userInitiated, attributes: .concurrent)

    public init() {}

    // MARK: WindowSource

    public func runningApps() -> [AppInfo] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .map { AppInfo(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier) }
    }

    /// Dispatches in-process AX calls (against our own PID) on the main queue because AppKit
    /// handles them synchronously on the calling thread and traps off the main thread.
    func queue(for pid: pid_t) -> DispatchQueue {
        pid == getpid() ? .main : axQueue
    }

    public func windows(of pid: pid_t) async throws(WindowQueryError) -> [RawWindow] {
        let outcome: Result<[RawWindow], WindowQueryError> = await withCheckedContinuation { continuation in
            queue(for: pid).async { continuation.resume(returning: self.enumerateWindows(pid)) }
        }
        return try outcome.get()
    }

    public func focusedWindow() async -> WindowToken? {
        let appResult: (pid: pid_t, element: UncheckedSendable<AXUIElement>)? = await withCheckedContinuation { continuation in
            axQueue.async { continuation.resume(returning: self.currentFocusedApplication()) }
        }
        guard let (pid, appBox) = appResult else { return nil }
        return await withCheckedContinuation { continuation in
            queue(for: pid).async { continuation.resume(returning: self.focusedWindow(of: appBox.value, pid: pid)) }
        }
    }

    public func events() -> AsyncStream<WindowSourceEvent> {
        AsyncStream { continuation in
            let hub = ObserverHub(continuation: continuation, runningApps: { self.runningApps() })
            lock.withLock { self.hub = hub }
            hub.start()
            continuation.onTermination = { [weak self] _ in
                hub.stop()
                self?.lock.withLock { if self?.hub === hub { self?.hub = nil } }
            }
        }
    }

    // MARK: Element lookup for mutations

    func element(for token: WindowToken) -> AXUIElement? {
        lock.withLock { elements[token]?.value }
    }

    // MARK: Enumeration

    private func enumerateWindows(_ pid: pid_t) -> Result<[RawWindow], WindowQueryError> {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.messagingTimeout)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        if let failure = AXErrorMapping.queryError(error) { return .failure(failure) }
        let list = (value as? [AXUIElement]) ?? []

        var raws: [RawWindow] = []
        var seen: Set<WindowToken> = []
        let hub = lock.withLock { self.hub }
        for window in list {
            AXUIElementSetMessagingTimeout(window, Self.messagingTimeout)
            let token = token(for: window, pid: pid)
            seen.insert(token)
            raws.append(rawWindow(window, token: token))
            hub?.watch(window: window, pid: pid)
        }
        lock.withLock { for key in elements.keys where key.pid == pid && !seen.contains(key) { elements[key] = nil } }
        return .success(raws)
    }

    private func token(for window: AXUIElement, pid: pid_t) -> WindowToken {
        lock.withLock {
            if let existing = elements.first(where: { $0.key.pid == pid && CFEqual($0.value.value, window) }) {
                return existing.key
            }
            let token = WindowToken(pid: pid, serial: nextSerial)
            nextSerial += 1
            elements[token] = UncheckedSendable(window)
            return token
        }
    }

    private func rawWindow(_ window: AXUIElement, token: WindowToken) -> RawWindow {
        let role = string(window, kAXRoleAttribute)
        let subrole = string(window, kAXSubroleAttribute)
        let position = point(window, kAXPositionAttribute)
        let size = size(window, kAXSizeAttribute)
        let frame = CGRect(origin: position ?? .zero, size: size ?? .zero)
        let eligible = role == kAXWindowRole && subrole == kAXStandardWindowSubrole
            && frame.width > 0 && frame.height > 0

        var capabilities: WindowCapabilities = [.focus]
        if isSettable(window, kAXPositionAttribute) { capabilities.insert(.move) }
        if isSettable(window, kAXSizeAttribute) { capabilities.insert(.resize) }
        var closeButton: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &closeButton) == .success {
            capabilities.insert(.close)
        }
        return RawWindow(
            token: token, title: string(window, kAXTitleAttribute), frame: frame,
            isMinimized: bool(window, kAXMinimizedAttribute) ?? false, isEligible: eligible,
            capabilities: capabilities
        )
    }

    private func currentFocusedApplication() -> (pid: pid_t, element: UncheckedSendable<AXUIElement>)? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, Self.messagingTimeout)
        var app: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &app) == .success,
              let appRef = app, CFGetTypeID(appRef) == AXUIElementGetTypeID() else { return nil }
        let appElement = unsafeDowncast(appRef, to: AXUIElement.self)
        // The element copied from the system-wide object does not inherit its timeout.
        AXUIElementSetMessagingTimeout(appElement, Self.messagingTimeout)
        var pid: pid_t = 0
        guard AXUIElementGetPid(appElement, &pid) == .success else { return nil }
        return (pid, UncheckedSendable(appElement))
    }

    private func focusedWindow(of appElement: AXUIElement, pid: pid_t) -> WindowToken? {
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let windowRef = window, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else { return nil }
        let windowElement = unsafeDowncast(windowRef, to: AXUIElement.self)
        return lock.withLock {
            elements.first(where: { $0.key.pid == pid && CFEqual($0.value.value, windowElement) })?.key
        }
    }

    // MARK: Attribute helpers (never force-unwrap AX data)

    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    private func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(unsafeDowncast(ref, to: AXValue.self), .cgPoint, &point) ? point : nil
    }

    private func size(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(unsafeDowncast(ref, to: AXValue.self), .cgSize, &size) ? size : nil
    }

    private func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }
}

// MARK: - Observers

/// Owns every AX observer and workspace listener for one `events()` subscription, and removes them all in
/// `stop()` so nothing is left behind when the subscription ends.
private final class ObserverHub: @unchecked Sendable {
    private let lock = NSLock()
    private let continuation: AsyncStream<WindowSourceEvent>.Continuation
    private let runningApps: @Sendable () -> [AppInfo]
    private var observers: [pid_t: UncheckedSendable<AXObserver>] = [:]
    private var workspaceTokens: [UncheckedSendable<NSObjectProtocol>] = []
    private var stopped = false

    private static let appNotifications = [
        kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
    ]
    private static let windowNotifications = [
        kAXUIElementDestroyedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification,
        kAXTitleChangedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
    ]

    init(continuation: AsyncStream<WindowSourceEvent>.Continuation, runningApps: @escaping @Sendable () -> [AppInfo]) {
        self.continuation = continuation
        self.runningApps = runningApps
    }

    func start() {
        for app in runningApps() { attach(pid: app.pid) }
        let center = NSWorkspace.shared.notificationCenter
        let launch = center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular else { return }
            self?.attach(pid: app.processIdentifier)
            self?.continuation.yield(.appLaunched(AppInfo(pid: app.processIdentifier, bundleID: app.bundleIdentifier)))
        }
        let terminate = center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.detach(pid: app.processIdentifier)
            self?.continuation.yield(.appTerminated(app.processIdentifier))
        }
        let activate = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.continuation.yield(.focusChanged(app.processIdentifier))
        }
        lock.withLock { workspaceTokens = [UncheckedSendable(launch), UncheckedSendable(terminate), UncheckedSendable(activate)] }
    }

    func stop() {
        let (tokens, observers) = lock.withLock { () -> ([UncheckedSendable<NSObjectProtocol>], [UncheckedSendable<AXObserver>]) in
            stopped = true
            defer { workspaceTokens = []; self.observers = [:] }
            return (workspaceTokens, Array(self.observers.values))
        }
        for token in tokens { NSWorkspace.shared.notificationCenter.removeObserver(token.value) }
        for observer in observers {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer.value), .defaultMode)
        }
    }

    func attach(pid: pid_t) {
        let alreadyAttached = lock.withLock { stopped || observers[pid] != nil }
        guard !alreadyAttached else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, axCallback, &created) == .success, let observer = created else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, SystemWindowSource.messagingTimeout)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.appNotifications { _ = AXObserverAddNotification(observer, app, name as CFString, refcon) }
        // Re-check under the lock: a concurrent attach (launch notification during start) may have won, in
        // which case this observer is dropped and never added to the run loop.
        let won = lock.withLock { () -> Bool in
            guard !stopped, observers[pid] == nil else { return false }
            observers[pid] = UncheckedSendable(observer)
            return true
        }
        guard won else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    func detach(pid: pid_t) {
        let observer = lock.withLock { observers.removeValue(forKey: pid) }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer.value), .defaultMode)
        }
    }

    /// Registers per-window notifications (moved, resized, destroyed...). Idempotent.
    func watch(window: AXUIElement, pid: pid_t) {
        guard let observer = lock.withLock({ observers[pid]?.value }) else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.windowNotifications { _ = AXObserverAddNotification(observer, window, name as CFString, refcon) }
    }

    func handle(notification: String, pid: pid_t) {
        switch notification {
        case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification:
            continuation.yield(.focusChanged(pid))
        default:
            continuation.yield(.windowsChanged(pid))
        }
    }
}

/// C callback. Runs on the main run loop; only forwards a pid-level signal.
private let axCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let hub = Unmanaged<ObserverHub>.fromOpaque(refcon).takeUnretainedValue()
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success else { return }
    hub.handle(notification: notification as String, pid: pid)
}
