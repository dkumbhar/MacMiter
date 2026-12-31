import Foundation
import Testing
@testable import MacMiterCore

@Suite struct PermissionServiceTests {
    @Test func statusReflectsChecker() async {
        let checker = FakePermissionChecker(granted: [.accessibility])
        let service = PermissionService(checker: checker)
        #expect(await service.status(for: .accessibility) == .granted)
        #expect(await service.status(for: .screenRecording) == .notGranted)
    }

    @Test func firstRefreshEmitsNothing() async {
        let service = PermissionService(checker: FakePermissionChecker(granted: [.accessibility]))
        let events = await service.events()
        _ = await service.refresh()
        #expect(await nextElement(from: events) == nil)
    }

    @Test func grantEmitsExactlyOneChangeEvent() async {
        let checker = FakePermissionChecker()
        let service = PermissionService(checker: checker)
        _ = await service.refresh()
        let events = await service.events()

        checker.grant(.accessibility)
        _ = await service.refresh()
        #expect(await nextElement(from: events) == PermissionChange(kind: .accessibility, status: .granted))

        // Dedupe: refreshing again without a real change emits nothing.
        _ = await service.refresh()
        #expect(await nextElement(from: events) == nil)
    }

    @Test func revokeEmitsChange() async {
        let checker = FakePermissionChecker(granted: [.accessibility])
        let service = PermissionService(checker: checker)
        _ = await service.refresh()
        let events = await service.events()

        checker.revoke(.accessibility)
        _ = await service.refresh()
        #expect(await nextElement(from: events) == PermissionChange(kind: .accessibility, status: .notGranted))
    }

    @Test func everySubscriberReceivesChanges() async {
        let checker = FakePermissionChecker()
        let service = PermissionService(checker: checker)
        _ = await service.refresh()
        let first = await service.events()
        let second = await service.events()

        checker.grant(.screenRecording)
        _ = await service.refresh()
        #expect(await nextElement(from: first)?.kind == .screenRecording)
        #expect(await nextElement(from: second)?.kind == .screenRecording)
    }

    @Test func monitoringDetectsChangeAndStopsWhenAsked() async {
        let checker = FakePermissionChecker()
        let service = PermissionService(checker: checker, pollInterval: .milliseconds(10))
        _ = await service.refresh() // baseline: the first observation is never reported as a change
        let events = await service.events()
        await service.startMonitoring()
        await service.startMonitoring() // idempotent: still one loop

        checker.grant(.accessibility)
        #expect(await nextElement(from: events, timeout: .seconds(2))?.status == .granted)

        await service.stopMonitoring()
        checker.revoke(.accessibility)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await nextElement(from: events, timeout: .milliseconds(100)) == nil)
    }

    @Test func requestPromptIsForwardedToChecker() async {
        let checker = FakePermissionChecker()
        let service = PermissionService(checker: checker)
        await service.requestAccess(.screenRecording)
        #expect(checker.promptRequests == [.screenRecording])
    }

    @Test func defaultPollIntervalIsRelaxedAndIdleMonitoringDoesNotPollHard() async {
        #expect(PermissionService.defaultPollInterval >= .seconds(2))
        #expect(PermissionService.defaultPollInterval <= .seconds(5))

        // With the default cadence, a change made while idle is not picked up within a short window...
        let checker = FakePermissionChecker()
        let service = PermissionService(checker: checker)
        _ = await service.refresh()
        await service.startMonitoring()
        checker.grant(.accessibility)
        try? await Task.sleep(for: .milliseconds(300))

        // ...so an explicit refresh (applicationDidBecomeActive / Settings open) is what reports it immediately.
        let changes = await service.refresh()
        #expect(changes == [PermissionChange(kind: .accessibility, status: .granted)])
        await service.stopMonitoring()
    }

    @Test func settingsLinksTargetPrivacyPanes() {
        #expect(PermissionKind.accessibility.settingsURL.absoluteString.hasSuffix("Privacy_Accessibility"))
        #expect(PermissionKind.screenRecording.settingsURL.absoluteString.hasSuffix("Privacy_ScreenCapture"))
    }

    @Test func accessibilityIsAddedByHandFromMacOS27Point3() {
        let old = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)
        let new = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        let later = OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0)
        #expect(!PermissionKind.accessibility.isAddedManually(on: old))
        #expect(PermissionKind.accessibility.isAddedManually(on: new))
        #expect(PermissionKind.accessibility.isAddedManually(on: later))
        // Screen Recording still lists the app after a request and keeps its switch.
        #expect(!PermissionKind.screenRecording.isAddedManually(on: new))
    }

    @Test func settingsPaneNameFollowsTheMacOSVersion() {
        let old = OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0)
        let mid = OperatingSystemVersion(majorVersion: 27, minorVersion: 1, patchVersion: 0)
        let new = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 1)
        #expect(PermissionKind.accessibility.settingsPaneName(on: old) == "Accessibility")
        #expect(PermissionKind.accessibility.settingsPaneName(on: mid) == "Device Control and Data Access")
        #expect(PermissionKind.accessibility.settingsPaneName(on: new) == "System & App Protection Override")
        #expect(PermissionKind.screenRecording.settingsPaneName(on: new) == "Screen & System Audio Recording")
    }

    @Test func setupStepsFollowTheMacOS27Point3DialogsInOrder() {
        let new = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        let steps = PermissionKind.accessibility.setupSteps(on: new)
        #expect(steps.count == 5)
        // Each step names the exact control the user sees, in the order macOS shows them.
        let order = ["System & App Protection Override", "Recently Requested", "Override System Protections",
                     "Allow System & App Protection Override", "Access Granted"]
        for (step, label) in zip(steps, order) { #expect(step.contains(label), "\(label) missing from: \(step)") }
        #expect(steps[1].contains("MacMiter"))
        #expect(steps[1].contains("Choose App"), "fallback when MacMiter is not listed yet")
        #expect(steps[3].contains("OK"), "each of the five warnings is confirmed with OK")
    }

    @Test func setupStepsAreEmptyWhereRequestAccessIsEnough() {
        let old = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        let new = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        #expect(PermissionKind.accessibility.setupSteps(on: old).isEmpty)
        #expect(PermissionKind.screenRecording.setupSteps(on: new).isEmpty)
    }

    @Test func usageStatesWhatMacMiterDoesAndDoesNotUse() {
        let usage = PermissionKind.accessibility.usage
        #expect(usage.uses.contains { $0.contains("position") })
        #expect(usage.uses.contains { $0.contains("focus") || $0.contains("Focus") })
        let notUsed = usage.doesNotUse.joined(separator: " ")
        for item in ["type", "messages", "photos", "browsing", "network"] {
            #expect(notUsed.localizedCaseInsensitiveContains(item), "\(item) should be listed as not used")
        }
    }

    @Test func chooseAppsIsOfferedWithItsTradeoff() {
        let new = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        let note = PermissionKind.accessibility.limitedAccessNote(on: new)
        #expect(note?.contains("Choose Apps") == true)
        #expect(note?.localizedCaseInsensitiveContains("only") == true)
        #expect(PermissionKind.accessibility.limitedAccessNote(on: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) == nil)
    }

    @Test func requestOpensSettingsWhenMacOSWillNotPrompt() async {
        let checker = FakePermissionChecker()
        let opened = OpenedPanes()
        let new = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        let service = PermissionService(checker: checker, osVersion: new, openSettings: { opened.record($0) })
        await service.requestAccess(.accessibility)
        #expect(checker.promptRequests == [.accessibility], "still asks macOS, which may list the app as recently requested")
        #expect(opened.kinds == [.accessibility])

        await service.requestAccess(.screenRecording)
        #expect(opened.kinds == [.accessibility], "Screen Recording keeps its own prompt")
    }

    @Test func requestDoesNotOpenSettingsBeforeMacOS27Point3() async {
        let checker = FakePermissionChecker()
        let opened = OpenedPanes()
        let old = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)
        let service = PermissionService(checker: checker, osVersion: old, openSettings: { opened.record($0) })
        await service.requestAccess(.accessibility)
        #expect(checker.promptRequests == [.accessibility])
        #expect(opened.kinds.isEmpty)
    }
}

private final class OpenedPanes: @unchecked Sendable {
    private let lock = NSLock()
    private var opened: [PermissionKind] = []
    var kinds: [PermissionKind] { lock.withLock { opened } }
    func record(_ kind: PermissionKind) { lock.withLock { opened.append(kind) } }
}
