import Foundation
import Testing
@testable import MacMiterCore

@Suite struct ProductBrandingTests {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func read(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    @Test func packagedAppAndLoginServiceUseTheNewIdentity() throws {
        let script = try read("scripts/package_app.sh")
        let data = try Data(contentsOf: root.appending(path: "Resources/Info.plist"))
        let metadata = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(script.contains("Resources/Info.plist"))
        #expect((metadata["CFBundleDisplayName"] as? String) == "MacMiter")
        #expect((metadata["CFBundleName"] as? String) == "MacMiter")
        #expect((metadata["CFBundleIdentifier"] as? String) == "org.macmiter.app")
        #expect((metadata["CFBundleExecutable"] as? String) == "MacMiterApp")
        #expect((metadata["CFBundleIconFile"] as? String) == "MacMiter.icns")
        let manifest = try read("Package.swift")
        #expect(manifest.contains(".executable(name: \"MacMiterApp\", targets: [\"MacMiterApp\"])"))
        #expect(ApplicationIdentity.bundleIdentifier == "org.macmiter.app")
        #expect(try read("Sources/MacMiterCore/LaunchAtLogin.swift").contains("bundleIdentifier == ApplicationIdentity.bundleIdentifier"))
    }

    @Test func coreAndTestTargetsUseTheMacMiterName() throws {
        let manifest = try read("Package.swift")
        #expect(manifest.contains(".library(name: \"MacMiterCore\", targets: [\"MacMiterCore\"])"))
        #expect(manifest.contains("name: \"MacMiterCoreTests\""))
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "Sources/MacMiterCore").path))
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "tests/MacMiterCoreTests").path))
    }

    @Test func menuBarAndSettingsUseTheNewBrand() throws {
        #expect(try read("Sources/MacMiterApp/MacMiterApp.swift").contains("MenuBarExtra(\"MacMiter\""))
        #expect(try read("Sources/MacMiterCore/SettingsStore.swift").contains("AppStoragePaths.standardFile(\"settings.json\")"))
        #expect(try read("Sources/MacMiterApp/KeyboardZonesPanel.swift").contains("ApplicationIdentity.keyboardLayoutKey"))
        #expect(try read("Package.swift").contains("name: \"MacMiter\""))
        #expect(AppStoragePaths.directoryName == "MacMiter")
        #expect(AppStoragePaths.temporaryFile("settings.json").path.hasSuffix("/MacMiter/settings.json"))
        #expect(ApplicationIdentity.keyboardLayoutKey == "MacMiter.keyboardZoneLayoutID")
    }
}
