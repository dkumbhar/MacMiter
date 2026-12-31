import Foundation
import ImageIO
import Testing

@Suite struct FeatureArtworkTests {
    @Test func completeFeatureSetContainsValidUniquePNGFiles() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appending(path: "Sources/MacMiterApp/Resources/FeatureIcons")
        let expected: Set<String> = [
            "find-window", "snap-assist", "display-restore", "scoped-switching", "keyboard-zones",
            "clipboard-privacy", "settings-backup", "one-shot-tiling", "window-shelf", "window-previews",
            "menu-bar", "finder", "dock-guard", "launch-at-login", "window-snapping",
        ]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(Set(files.map { $0.deletingPathExtension().lastPathComponent }) == expected)
        #expect(Set(try files.map { try Data(contentsOf: $0) }).count == expected.count)
        for file in files {
            let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 128 && image.height == 128)
        }
        let appIcon = root.appending(path: "Resources/MacMiter.icns")
        let data = try Data(contentsOf: appIcon)
        #expect(data.starts(with: Array("icns".utf8)))
        let license = try String(contentsOf: root.appending(path: "Resources/ARTWORK-LICENSE.md"), encoding: .utf8)
        #expect(license.contains("SPDX identifier: CC0-1.0"))
    }
}
