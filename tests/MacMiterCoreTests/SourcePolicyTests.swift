import Foundation
import Testing

/// Static policy checks over the shipped sources and manifest (AGENTS.md "Coding rules"). They run on every
/// `swift test`, so a forbidden API cannot be added without a failing test.
///
/// AC-18 (automated part): with no networking API in the code, no core feature can depend on the network.
/// This does not replace the manual offline run in docs/manual-tests/T11-offline-and-sleep.md.
@Suite struct SourcePolicyTests {
    private static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every Swift file under Sources/, with comments removed so documentation cannot trigger a rule.
    private static func sources() throws -> [(path: String, code: String)] {
        let dir = root.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
        var result: [(String, String)] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            result.append((url.lastPathComponent, stripComments(text)))
        }
        return result
    }

    private static func stripComments(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> Substring in
            if let range = line.range(of: "//") { return line[line.startIndex..<range.lowerBound] }
            return line
        }.joined(separator: "\n")
    }

    private func violations(of patterns: [String]) throws -> [String] {
        var found: [String] = []
        for (path, code) in try Self.sources() {
            for pattern in patterns where code.range(of: pattern, options: .regularExpression) != nil {
                found.append("\(path): \(pattern)")
            }
        }
        return found
    }

    private func expectNone(_ patterns: [String]) throws {
        let found = try violations(of: patterns)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func sourcesAreFound() throws {
        #expect(try Self.sources().count > 30)
    }

    @Test func AC18_noNetworkingAPIsAreUsed() throws {
        let patterns = [
            #"URLSession"#, #"URLRequest"#, #"NSURLConnection"#, #"NWConnection"#, #"NWPathMonitor"#,
            #"NWListener"#, #"import\s+Network\b"#, #"CFNetwork"#, #"CFSocket"#, #"CFStream"#, #"WebKit"#,
            #"WKWebView"#, #"getaddrinfo"#, #"\bsocket\("#, #"https?://"#, #"Data\(contentsOf:\s*URL\(string"#,
        ]
        try expectNone(patterns)
    }

    @Test func AC18_packageHasNoThirdPartyDependencies() throws {
        let manifest = try String(contentsOf: Self.root.appendingPathComponent("Package.swift"), encoding: .utf8)
        #expect(!manifest.contains(".package("))
    }

    @Test func shippedSourcesImportOnlyProjectAndAppleSDKModules() throws {
        let allowed: Set<String> = [
            "AppKit", "ApplicationServices", "Carbon", "ColorSync", "Combine", "CoreGraphics",
            "Foundation", "MacMiterCore", "Observation", "ScreenCaptureKit", "ServiceManagement",
            "SwiftUI", "UniformTypeIdentifiers", "os",
        ]
        let directive = try NSRegularExpression(pattern: #"(?m)^\s*(?:@\w+\s+)*(?:(?:public|package|internal|private|fileprivate)\s+)?import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_]\w*)"#)
        var unexpected: [String] = []
        for (file, code) in try Self.sources() {
            let range = NSRange(code.startIndex..<code.endIndex, in: code)
            for match in directive.matches(in: code, range: range) {
                guard let nameRange = Range(match.range(at: 1), in: code) else { continue }
                let name = String(code[nameRange])
                if !allowed.contains(name) { unexpected.append("\(file): \(name)") }
            }
        }
        #expect(unexpected.isEmpty, "\(unexpected)")
    }

    @Test func noPrivateAPIsOrRuntimeSymbolLookup() throws {
        let patterns = [
            #"_AXUIElement"#, #"\bCGS[A-Z]"#, #"\bSLS[A-Z]"#, #"\bSLPS"#, #"\bSkyLight"#,
            #"@_silgen_name"#, #"\bdlopen\("#, #"\bdlsym\("#, #"\bobjc_msgSend"#,
        ]
        try expectNone(patterns)
    }

    @Test func noShellOrScriptExecution() throws {
        let patterns = [
            #"\bProcess\("#, #"\bNSTask\b"#, #"\bposix_spawn"#, #"\bsystem\("#, #"\bpopen\("#, #"\bexecv"#,
            #"NSAppleScript"#, #"NSUserScriptTask"#, #"/bin/(ba|z)?sh"#,
        ]
        try expectNone(patterns)
    }

    /// There is no event tap (so no Input Monitoring permission) and nothing that moves or hides the pointer.
    @Test func noEventTapAndNoPointerManipulation() throws {
        let patterns = [
            #"CGEvent\.tapCreate"#, #"CGEventTapCreate"#, #"CGWarpMouseCursorPosition"#,
            #"CGAssociateMouseAndMouseCursorPosition"#, #"CGDisplayHideCursor"#, #"CGEventPost"#, #"\.post\(tap"#,
            #"NSCursor\.(hide|set)"#,
        ]
        try expectNone(patterns)
    }

    @Test func noCrashingShortcutsOrConsoleLogging() throws {
        let patterns = [#"\btry!"#, #"\bas!"#, #"\bfatalError\("#, #"\bprint\("#, #"\bNSLog\("#, #"\bdump\("#]
        try expectNone(patterns)
    }

    /// Window titles and screenshots are user content and must never reach the log.
    @Test func logCallsDoNotInterpolateWindowContent() throws {
        var offenders: [String] = []
        for (path, code) in try Self.sources() {
            for line in code.split(separator: "\n") where line.contains("AppLog.") && line.contains("\\(") {
                if line.contains("title") || line.contains("image") || line.contains("frame") { offenders.append("\(path): \(line)") }
            }
        }
        #expect(offenders.isEmpty, "\(offenders)")
    }
}
