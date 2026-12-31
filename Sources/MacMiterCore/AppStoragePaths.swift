import Foundation

package enum ApplicationIdentity {
    package static let bundleIdentifier = "org.macmiter.app"
    package static let keyboardLayoutKey = "MacMiter.keyboardZoneLayoutID"
}

/// A single source for MacMiter's application-support and temporary settings paths.
package enum AppStoragePaths {
    package static let directoryName = "MacMiter"

    package static func standardFile(_ name: String) throws -> URL {
        try applicationSupport().appendingPathComponent(directoryName, isDirectory: true).appendingPathComponent(name)
    }

    package static func temporaryFile(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(directoryName, isDirectory: true).appendingPathComponent(name)
    }

    private static func applicationSupport() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }
}

extension AppStoragePaths {
    /// Moves an unreadable or too-new settings file aside as `<name>.unreadable`. An earlier backup is never
    /// deleted or overwritten: when `<name>.unreadable` already exists the file goes to `<name>.unreadable.2`,
    /// `.3`, and so on.
    @discardableResult
    package static func setAside(_ url: URL, fileManager fm: FileManager = .default) throws -> URL {
        var destination = url.appendingPathExtension("unreadable")
        var attempt = 2
        while fm.fileExists(atPath: destination.path) {
            destination = url.appendingPathExtension("unreadable.\(attempt)")
            attempt += 1
        }
        try fm.moveItem(at: url, to: destination)
        return destination
    }
}
