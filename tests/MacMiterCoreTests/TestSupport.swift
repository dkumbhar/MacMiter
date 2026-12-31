import Foundation
@testable import MacMiterCore

/// Test double for the OS permission APIs.
final class FakePermissionChecker: PermissionChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var granted: Set<PermissionKind>
    private var prompts: [PermissionKind] = []

    init(granted: Set<PermissionKind> = []) { self.granted = granted }

    func isGranted(_ kind: PermissionKind) -> Bool { lock.withLock { granted.contains(kind) } }
    func requestPrompt(_ kind: PermissionKind) { lock.withLock { prompts.append(kind) } }

    func grant(_ kind: PermissionKind) { lock.withLock { _ = granted.insert(kind) } }
    func revoke(_ kind: PermissionKind) { lock.withLock { _ = granted.remove(kind) } }
    var promptRequests: [PermissionKind] { lock.withLock { prompts } }
}

/// Polls `condition` until true or the timeout elapses. Used to await actor-driven reconciliation.
func waitUntil(timeout: Duration = .seconds(2), _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// Returns the next element from `stream`, or nil if none arrives within `timeout`.
func nextElement<T: Sendable>(
    from stream: AsyncStream<T>, timeout: Duration = .milliseconds(300)
) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask {
            var iterator = stream.makeAsyncIterator()
            return await iterator.next()
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

/// A permission service where every permission is already granted (for tests not about permissions).
func allGrantedPermissions() -> PermissionService {
    PermissionService(checker: FakePermissionChecker(granted: Set(PermissionKind.allCases)))
}
