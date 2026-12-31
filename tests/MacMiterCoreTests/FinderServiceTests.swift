// tests/MacMiterCoreTests/FinderServiceTests.swift
// SPDX-License-Identifier: MIT

import Foundation
@testable import MacMiterCore
import Testing

private final class FakeFileManager: FileManagerProtocol, @unchecked Sendable {
    var existingPaths: Set<String> = []
    var moves: [(src: URL, dst: URL)] = []
    var failMove = false

    func fileExists(atPath path: String) -> Bool {
        existingPaths.contains(path)
    }

    func isDirectory(atPath path: String) -> Bool {
        existingPaths.contains(path)
    }

    func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if failMove {
            throw NSError(domain: "FakeFileManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Disk full"])
        }
        existingPaths.remove(srcURL.path)
        existingPaths.insert(dstURL.path)
        moves.append((srcURL, dstURL))
    }

    func replaceItem(at dstURL: URL, withItemAt srcURL: URL) throws {
        try moveItem(at: srcURL, to: dstURL)
    }

    func uniqueDestinationURL(for sourceURL: URL, in destinationDirectory: URL) -> URL {
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension
        var candidate = destinationDirectory.appendingPathComponent(sourceURL.lastPathComponent)
        var counter = 1

        while fileExists(atPath: candidate.path) {
            let newName = ext.isEmpty ? "\(baseName) (\(counter))" : "\(baseName) (\(counter)).\(ext)"
            candidate = destinationDirectory.appendingPathComponent(newName)
            counter += 1
        }
        return candidate
    }
}

private final class FakeFinderPasteboard: FinderPasteboardProtocol, @unchecked Sendable {
    var storedURLs: [URL] = []
    var isCut: Bool = false

    func readURLs() -> [URL] {
        storedURLs
    }

    func writeCutURLs(_ urls: [URL]) {
        storedURLs = urls
        isCut = true
    }

    func isCutFlagSet() -> Bool {
        isCut
    }

    func clearCutFlag() {
        isCut = false
    }
}

@Suite("Finder Cut and Move Service Tests")
struct FinderServiceTests {

    @Test("Staging cut filters non-existent files and writes cut flag")
    func testStagingCutFiltersExistingFiles() async {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/file1.txt", "/tmp/file2.txt"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)

        let urls = [URL(fileURLWithPath: "/tmp/file1.txt"), URL(fileURLWithPath: "/tmp/nonexistent.txt")]
        let count = await service.stageCut(urls: urls)

        #expect(count == 1)
        let staged = await service.stagedURLs
        #expect(staged.count == 1)
        #expect(staged.first?.path == "/tmp/file1.txt")
        #expect(pb.isCut == true)
        #expect(pb.storedURLs == [URL(fileURLWithPath: "/tmp/file1.txt")])
    }

    @Test("Staging cut from pasteboard reads items and stages them")
    func testStagingCutFromPasteboard() async {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/fileA.pdf", "/tmp/fileB.pdf"]
        let pb = FakeFinderPasteboard()
        pb.storedURLs = [URL(fileURLWithPath: "/tmp/fileA.pdf"), URL(fileURLWithPath: "/tmp/fileB.pdf")]
        let service = FinderService(fileManager: fm, pasteboard: pb)

        let staged = await service.stageCutFromPasteboard()
        #expect(staged.count == 2)
        #expect(await service.hasStagedFiles == true)
        #expect(pb.isCut == true)
    }

    @Test("Perform paste moves staged files and clears buffer & pasteboard flag")
    func testPerformPasteMovesStagedFilesAndClearsBuffer() async {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/file1.txt", "/tmp/dest"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)

        let src = URL(fileURLWithPath: "/tmp/file1.txt")
        let dest = URL(fileURLWithPath: "/tmp/dest")

        await service.stageCut(urls: [src])
        let result = await service.performPaste(destinationDirectory: dest)

        #expect(result == .success(movedCount: 1))
        #expect(fm.moves.count == 1)
        #expect(fm.moves.first?.src == src)
        #expect(fm.moves.first?.dst == URL(fileURLWithPath: "/tmp/dest/file1.txt"))
        #expect(await service.stagedURLs.isEmpty)
        #expect(pb.isCut == false)
    }

    @Test("Collision policy renameWithSuffix renames conflicting destination")
    func testPerformPasteCollisionRename() async {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/file1.txt", "/tmp/dest", "/tmp/dest/file1.txt"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)

        let src = URL(fileURLWithPath: "/tmp/file1.txt")
        let dest = URL(fileURLWithPath: "/tmp/dest")

        await service.stageCut(urls: [src])
        let result = await service.performPaste(destinationDirectory: dest, collisionPolicy: .renameWithSuffix)

        #expect(result == .success(movedCount: 1))
        #expect(fm.moves.first?.dst == URL(fileURLWithPath: "/tmp/dest/file1 (1).txt"))
    }

    @Test("Collision policy failIfExists fails when destination exists")
    func testPerformPasteCollisionFailIfExists() async {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/file1.txt", "/tmp/dest", "/tmp/dest/file1.txt"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)

        let src = URL(fileURLWithPath: "/tmp/file1.txt")
        let dest = URL(fileURLWithPath: "/tmp/dest")

        await service.stageCut(urls: [src])
        let result = await service.performPaste(destinationDirectory: dest, collisionPolicy: .failIfExists)

        #expect(result == .destinationAlreadyExists(URL(fileURLWithPath: "/tmp/dest/file1.txt")))
        #expect(fm.moves.isEmpty)
        #expect(await service.hasStagedFiles == true)
    }

    @Test("Perform paste without staged files reports noFiles")
    func testPerformPasteWithoutStagedFilesReportsNoFiles() async {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/dest"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)

        let result = await service.performPaste(destinationDirectory: URL(fileURLWithPath: "/tmp/dest"))
        #expect(result == .noStagedFiles)
    }

    @Test("Perform paste to unavailable destination reports error")
    func testPerformPasteToUnavailableDestination() async {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/file1.txt"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)

        await service.stageCut(urls: [URL(fileURLWithPath: "/tmp/file1.txt")])
        let result = await service.performPaste(destinationDirectory: URL(fileURLWithPath: "/nonexistent"))
        #expect(result == .destinationUnavailable)
    }

    @Test("Cancel cut clears staged buffer and pasteboard cut flag")
    func testCancelCutClearsStagedBuffer() async {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/file1.txt"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)

        await service.stageCut(urls: [URL(fileURLWithPath: "/tmp/file1.txt")])
        #expect(await service.hasStagedFiles == true)
        #expect(pb.isCut == true)

        await service.cancelCut()
        #expect(await service.stagedURLs.isEmpty)
        #expect(pb.isCut == false)
    }

    @Test("Stopping module clears staged files and cut flag")
    func testStopClearsStagedFiles() async throws {
        let fm = FakeFileManager()
        fm.existingPaths = ["/tmp/file1.txt"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)

        try await service.start()
        await service.stageCut(urls: [URL(fileURLWithPath: "/tmp/file1.txt")])
        #expect(await service.hasStagedFiles == true)

        await service.stop()
        #expect(await service.stagedURLs.isEmpty)
        #expect(pb.isCut == false)
    }

    @Test("Collision policy overwrite replaces an existing destination file on disk")
    func testOverwriteReplacesExistingFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("macmiter-finder-\(UUID().uuidString)")
        let src = root.appendingPathComponent("src"), dst = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = src.appendingPathComponent("note.txt")
        let existing = dst.appendingPathComponent("note.txt")
        try Data("new".utf8).write(to: source)
        try Data("old".utf8).write(to: existing)

        let service = FinderService(fileManager: SystemFileManager(), pasteboard: FakeFinderPasteboard())
        _ = await service.stageCut(urls: [source])
        let result = await service.performPaste(destinationDirectory: dst, collisionPolicy: .overwrite)

        #expect(result == .success(movedCount: 1))
        #expect(try String(contentsOf: existing, encoding: .utf8) == "new")
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test("A mid-batch failure drops already-moved files so a retry does not report them missing")
    func testPartialFailureDoesNotRestageMovedFiles() async {
        let fm = FailingSecondMoveFileManager()
        fm.existingPaths = ["/tmp/a.txt", "/tmp/b.txt", "/tmp/c.txt", "/tmp/dest"]
        let pb = FakeFinderPasteboard()
        let service = FinderService(fileManager: fm, pasteboard: pb)
        let urls = ["a", "b", "c"].map { URL(fileURLWithPath: "/tmp/\($0).txt") }

        _ = await service.stageCut(urls: urls)
        let first = await service.performPaste(destinationDirectory: URL(fileURLWithPath: "/tmp/dest"))
        guard case .failure = first else { Issue.record("expected a failure, got \(first)"); return }
        #expect(fm.moves.map(\.src.lastPathComponent) == ["a.txt"])
        #expect(await service.stagedURLs.map(\.lastPathComponent) == ["b.txt", "c.txt"])

        fm.failOnMoveNumber = nil
        let retry = await service.performPaste(destinationDirectory: URL(fileURLWithPath: "/tmp/dest"))
        #expect(retry == .success(movedCount: 2))
        #expect(await service.stagedURLs.isEmpty)
    }
}

private final class FailingSecondMoveFileManager: FileManagerProtocol, @unchecked Sendable {
    var existingPaths: Set<String> = []
    var moves: [(src: URL, dst: URL)] = []
    var failOnMoveNumber: Int? = 2
    private var attempts = 0

    func fileExists(atPath path: String) -> Bool { existingPaths.contains(path) }
    func isDirectory(atPath path: String) -> Bool { existingPaths.contains(path) }
    func moveItem(at srcURL: URL, to dstURL: URL) throws {
        attempts += 1
        if attempts == failOnMoveNumber { throw NSError(domain: "Fake", code: 1) }
        existingPaths.remove(srcURL.path)
        existingPaths.insert(dstURL.path)
        moves.append((srcURL, dstURL))
    }
    func replaceItem(at dstURL: URL, withItemAt srcURL: URL) throws { try moveItem(at: srcURL, to: dstURL) }
    func uniqueDestinationURL(for sourceURL: URL, in destinationDirectory: URL) -> URL {
        destinationDirectory.appendingPathComponent(sourceURL.lastPathComponent)
    }
}
