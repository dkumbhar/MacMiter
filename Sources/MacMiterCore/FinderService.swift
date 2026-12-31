// Sources/MacMiterCore/FinderService.swift
// SPDX-License-Identifier: MIT

import AppKit
import Foundation

public protocol FileManagerProtocol: Sendable {
    func fileExists(atPath path: String) -> Bool
    func isDirectory(atPath path: String) -> Bool
    func moveItem(at srcURL: URL, to dstURL: URL) throws
    /// Moves `srcURL` over an existing `dstURL` in one step, so the existing file is never deleted first.
    func replaceItem(at dstURL: URL, withItemAt srcURL: URL) throws
    func uniqueDestinationURL(for sourceURL: URL, in destinationDirectory: URL) -> URL
}

public final class SystemFileManager: FileManagerProtocol, @unchecked Sendable {
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    public func fileExists(atPath path: String) -> Bool {
        fileManager.fileExists(atPath: path)
    }

    public func isDirectory(atPath path: String) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    public func moveItem(at srcURL: URL, to dstURL: URL) throws {
        try fileManager.moveItem(at: srcURL, to: dstURL)
    }

    public func replaceItem(at dstURL: URL, withItemAt srcURL: URL) throws {
        _ = try fileManager.replaceItemAt(dstURL, withItemAt: srcURL)
    }

    public func uniqueDestinationURL(for sourceURL: URL, in destinationDirectory: URL) -> URL {
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension
        var candidate = destinationDirectory.appendingPathComponent(sourceURL.lastPathComponent)
        var counter = 1

        while fileManager.fileExists(atPath: candidate.path) {
            let newName = ext.isEmpty ? "\(baseName) (\(counter))" : "\(baseName) (\(counter)).\(ext)"
            candidate = destinationDirectory.appendingPathComponent(newName)
            counter += 1
        }
        return candidate
    }
}

public protocol FinderPasteboardProtocol: Sendable {
    func readURLs() -> [URL]
    func writeCutURLs(_ urls: [URL])
    func isCutFlagSet() -> Bool
    func clearCutFlag()
}

public final class SystemFinderPasteboard: FinderPasteboardProtocol, @unchecked Sendable {
    public static let cutPasteboardType = NSPasteboard.PasteboardType("org.macmiter.finder.cut")
    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public func readURLs() -> [URL] {
        guard let items = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else {
            return []
        }
        return items
    }

    public func writeCutURLs(_ urls: [URL]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        pasteboard.setString("1", forType: Self.cutPasteboardType)
    }

    public func isCutFlagSet() -> Bool {
        pasteboard.string(forType: Self.cutPasteboardType) == "1"
    }

    public func clearCutFlag() {
        pasteboard.setString("0", forType: Self.cutPasteboardType)
    }
}

public enum FinderCollisionPolicy: String, Codable, CaseIterable, Sendable {
    case renameWithSuffix
    case overwrite
    case skip
    case failIfExists
}

public enum FinderOperationResult: Equatable, Sendable {
    case success(movedCount: Int)
    case noStagedFiles
    case destinationUnavailable
    case fileNotFound(URL)
    case destinationAlreadyExists(URL)
    case failure(String)

    public var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}

public actor FinderService: AppModule {
    public nonisolated let id: FeatureID = .finderEnhancements

    private var stagedCutURLs: [URL] = []
    private let fileManager: any FileManagerProtocol
    private let pasteboard: any FinderPasteboardProtocol
    private let broadcaster = EventBroadcaster<[URL]>()

    public init(
        fileManager: any FileManagerProtocol = SystemFileManager(),
        pasteboard: any FinderPasteboardProtocol = SystemFinderPasteboard()
    ) {
        self.fileManager = fileManager
        self.pasteboard = pasteboard
    }

    public func start() async throws {
        AppLog.modules.info("Finder enhancements service started")
    }

    public func stop() async {
        stagedCutURLs.removeAll()
        pasteboard.clearCutFlag()
        broadcaster.send([])
        AppLog.modules.info("Finder enhancements service stopped")
    }

    public var stagedURLs: [URL] {
        stagedCutURLs
    }

    public var hasStagedFiles: Bool {
        !stagedCutURLs.isEmpty
    }

    @discardableResult
    public func stageCut(urls: [URL]) -> Int {
        stagedCutURLs = urls.filter { fileManager.fileExists(atPath: $0.path) }
        if !stagedCutURLs.isEmpty {
            pasteboard.writeCutURLs(stagedCutURLs)
        } else {
            pasteboard.clearCutFlag()
        }
        broadcaster.send(stagedCutURLs)
        return stagedCutURLs.count
    }

    @discardableResult
    public func stageCutFromPasteboard() -> [URL] {
        let urls = pasteboard.readURLs()
        _ = stageCut(urls: urls)
        return stagedCutURLs
    }

    public func cancelCut() {
        stagedCutURLs.removeAll()
        pasteboard.clearCutFlag()
        broadcaster.send([])
    }

    public func performPaste(
        destinationDirectory: URL,
        collisionPolicy: FinderCollisionPolicy = .renameWithSuffix
    ) -> FinderOperationResult {
        guard !stagedCutURLs.isEmpty else { return .noStagedFiles }
        guard fileManager.fileExists(atPath: destinationDirectory.path) else { return .destinationUnavailable }

        var movedCount = 0
        var moved: Set<URL> = []

        for sourceURL in stagedCutURLs {
            guard fileManager.fileExists(atPath: sourceURL.path) else {
                return .fileNotFound(sourceURL)
            }

            var targetURL = destinationDirectory.appendingPathComponent(sourceURL.lastPathComponent)

            if fileManager.fileExists(atPath: targetURL.path) {
                switch collisionPolicy {
                case .renameWithSuffix:
                    targetURL = fileManager.uniqueDestinationURL(for: sourceURL, in: destinationDirectory)
                case .overwrite:
                    // moveItem fails when the destination exists, so replace it explicitly.
                    if sourceURL.standardizedFileURL == targetURL.standardizedFileURL { continue }
                    do {
                        try fileManager.replaceItem(at: targetURL, withItemAt: sourceURL)
                        movedCount += 1
                        moved.insert(sourceURL)
                    } catch {
                        stagedCutURLs.removeAll { moved.contains($0) }
                        broadcaster.send(stagedCutURLs)
                        return .failure(error.localizedDescription)
                    }
                    continue
                case .skip:
                    continue
                case .failIfExists:
                    return .destinationAlreadyExists(targetURL)
                }
            }

            // If source and target are the same path, nothing to move
            if sourceURL.standardizedFileURL == targetURL.standardizedFileURL {
                continue
            }

            do {
                try fileManager.moveItem(at: sourceURL, to: targetURL)
                movedCount += 1
                moved.insert(sourceURL)
            } catch {
                // Files already moved are no longer at their source, so a retry must not try them again.
                stagedCutURLs.removeAll { moved.contains($0) }
                broadcaster.send(stagedCutURLs)
                return .failure(error.localizedDescription)
            }
        }

        if movedCount > 0 {
            stagedCutURLs.removeAll()
            pasteboard.clearCutFlag()
            broadcaster.send([])
            return .success(movedCount: movedCount)
        }

        return .noStagedFiles
    }

    public func updates() -> AsyncStream<[URL]> {
        broadcaster.stream()
    }
}
