import Foundation
import Testing
@testable import MacMiterCore

@Suite struct EventBroadcasterTests {
    @Test func aSubscriberThatFallsBehindStillSeesTheLatestState() async {
        let broadcaster = EventBroadcaster<Int>()
        let stream = broadcaster.stream()
        // A slow subscriber: many events arrive before it reads any.
        for value in 1...100 { broadcaster.send(value) }
        var received: [Int] = []
        for await value in stream {
            received.append(value)
            if value == 100 { break }
        }
        #expect(received.last == 100, "the newest event must never be the one dropped")
        #expect(received.count <= 16, "the buffer stays bounded")
    }

    @Test func permissionChangesThatOverflowTheBufferEndOnTheCurrentStatus() async {
        let checker = ToggleChecker()
        let service = PermissionService(checker: checker)
        _ = await service.refresh()
        let events = await service.events()
        for flip in 0..<40 {
            checker.granted = flip % 2 == 0
            _ = await service.refresh()
        }
        let final: PermissionStatus = checker.granted ? .granted : .notGranted
        var last: PermissionStatus?
        var iterator = events.makeAsyncIterator()
        while let change = await iterator.next() {
            if change.kind == .accessibility { last = change.status }
            if await service.status(for: .accessibility) == final, last == final { break }
        }
        #expect(last == final)
    }
}

private final class ToggleChecker: PermissionChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var granted: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
    func isGranted(_ kind: PermissionKind) -> Bool { kind == .accessibility ? granted : false }
    func requestPrompt(_ kind: PermissionKind) {}
}
