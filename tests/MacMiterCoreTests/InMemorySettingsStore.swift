import Foundation
@testable import MacMiterCore

/// Test double. `failSaves` simulates a full disk or read-only volume.
final class InMemorySettingsStore: SettingsStore, @unchecked Sendable {
    struct SaveFailure: Error {}
    private let lock = NSLock()
    private var settings: AppSettings
    private var shouldFail = false

    init(_ settings: AppSettings) { self.settings = settings }

    var current: AppSettings { lock.withLock { settings } }
    var failSaves: Bool {
        get { lock.withLock { shouldFail } }
        set { lock.withLock { shouldFail = newValue } }
    }

    func load() throws -> AppSettings { current }

    func save(_ newValue: AppSettings) throws {
        try lock.withLock {
            if shouldFail { throw SaveFailure() }
            settings = newValue
        }
    }
}
