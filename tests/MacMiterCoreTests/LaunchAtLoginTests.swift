import Foundation
import Testing
@testable import MacMiterCore

@MainActor
private final class FakeLoginItem: LoginItemManaging {
    var status: LaunchAtLoginStatus = .off
    var registrationCount = 0
    var removalCount = 0
    var openedSettings = false
    var openSettingsCount = 0
    var requiresApproval = false
    var fails = false

    func register() throws {
        registrationCount += 1
        if fails { throw CocoaError(.fileWriteNoPermission) }
        status = requiresApproval ? .approvalRequired : .enabled
    }
    func unregister() throws {
        removalCount += 1
        if fails { throw CocoaError(.fileWriteNoPermission) }
        status = .off
    }
    func openSettings() { openedSettings = true; openSettingsCount += 1 }
}

@MainActor
@Suite struct LaunchAtLoginTests {
    @Test func nothingRegistersUntilUserEnablesAndDisableUnregisters() {
        let item = FakeLoginItem()
        let model = LaunchAtLoginModel(manager: item)
        model.refresh()
        #expect(!model.isRequested)
        #expect(item.registrationCount == 0)
        model.setEnabled(true)
        model.setEnabled(true)
        #expect(item.registrationCount == 1)
        #expect(model.status == .enabled)
        model.setEnabled(false)
        #expect(item.removalCount == 1)
        #expect(model.status == .off)
    }

    @Test func showsOSApprovalAndRechecksChangesMadeInSettings() {
        let item = FakeLoginItem()
        item.requiresApproval = true
        let model = LaunchAtLoginModel(manager: item)
        model.setEnabled(true)
        #expect(model.status == .approvalRequired)
        #expect(model.isRequested)
        model.openSettings()
        #expect(item.openedSettings)
        item.status = .enabled
        model.refresh()
        #expect(model.status == .enabled)
    }

    @Test func unbundledOrFailedRegistrationIsNotReportedAsEnabled() {
        let item = FakeLoginItem()
        item.status = .unavailable
        let model = LaunchAtLoginModel(manager: item)
        model.setEnabled(true)
        #expect(item.registrationCount == 0)
        #expect(!model.isRequested)
        item.status = .off
        item.fails = true
        model.setEnabled(true)
        #expect(!model.isRequested)
        #expect(model.errorMessage != nil)
    }

    @Test func turningOnWhenMacOSNeedsApprovalOpensLoginItemsOnce() {
        let item = FakeLoginItem()
        item.requiresApproval = true
        let model = LaunchAtLoginModel(manager: item)
        model.setEnabled(true)
        #expect(model.status == .approvalRequired)
        #expect(item.openedSettings)
        #expect(item.openSettingsCount == 1)

        // Opening Settings again (onAppear, re-checks) must not reopen the pane by itself.
        model.refresh()
        model.setEnabled(true)
        #expect(item.openSettingsCount == 1)
    }

    @Test func turningOnWithoutApprovalDoesNotOpenSettings() {
        let item = FakeLoginItem()
        let model = LaunchAtLoginModel(manager: item)
        model.setEnabled(true)
        #expect(model.status == .enabled)
        #expect(item.openSettingsCount == 0)
    }

    @Test func aFailedRegistrationDoesNotOpenSettingsAutomatically() {
        let item = FakeLoginItem()
        item.fails = true
        let model = LaunchAtLoginModel(manager: item)
        model.setEnabled(true)
        #expect(item.openSettingsCount == 0)
        #expect(model.errorMessage != nil)
    }
}
