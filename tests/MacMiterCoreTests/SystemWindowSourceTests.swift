import ApplicationServices
import Foundation
import Testing
@testable import MacMiterCore

@Suite struct AXErrorMappingTests {
    @Test func queryErrors() {
        #expect(AXErrorMapping.queryError(.success) == nil)
        #expect(AXErrorMapping.queryError(.noValue) == nil)
        #expect(AXErrorMapping.queryError(.attributeUnsupported) == nil)
        #expect(AXErrorMapping.queryError(.apiDisabled) == .permissionDenied)
        #expect(AXErrorMapping.queryError(.invalidUIElement) == .appGone)
        #expect(AXErrorMapping.queryError(.cannotComplete) == .timeout)
        #expect(AXErrorMapping.queryError(.failure) == .failure)
    }

    @Test func actionResults() {
        #expect(AXErrorMapping.actionResult(.success) == .success)
        #expect(AXErrorMapping.actionResult(.apiDisabled) == .permissionDenied)
        #expect(AXErrorMapping.actionResult(.invalidUIElement) == .staleWindow)
        #expect(AXErrorMapping.actionResult(.cannotComplete) == .timeout)
        #expect(AXErrorMapping.actionResult(.attributeUnsupported) == .unsupportedOperation)
        #expect(AXErrorMapping.actionResult(.actionUnsupported) == .unsupportedOperation)
        #expect(AXErrorMapping.actionResult(.failure) == .internalFailure)
    }
}

@Suite struct SystemWindowSourceSmokeTests {
    /// Real AX call from an unauthorized test process: must fail cleanly (or return no windows if the test
    /// runner happens to be trusted). It must never crash or hang.
    @Test func queryOwnProcessFailsCleanlyWithoutPermission() async {
        let source = SystemWindowSource()
        do {
            let windows = try await source.windows(of: getpid())
            #expect(windows.isEmpty) // a test runner has no standard windows
        } catch {
            #expect(error == .permissionDenied || error == .failure)
        }
    }

    @Test func ownProcessAXDispatchesOnMainQueue() {
        let source = SystemWindowSource()
        #expect(source.queue(for: getpid()) === DispatchQueue.main)
        #expect(source.queue(for: getpid() + 1) === source.axQueue)
    }

    @Test func runningAppsAreRegularAndHavePids() {
        let apps = SystemWindowSource().runningApps()
        #expect(apps.allSatisfy { $0.pid > 0 })
    }

    @Test func eventSubscriptionStartsAndEndsWithoutCrashing() async {
        let source = SystemWindowSource()
        let task = Task {
            for await _ in source.events() { break }
        }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        _ = await task.value
    }
}
