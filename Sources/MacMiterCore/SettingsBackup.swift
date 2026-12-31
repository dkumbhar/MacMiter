import CoreGraphics
import Foundation

package enum BackupSection: String, CaseIterable, Codable, Sendable {
    case shortcuts, geometry, templates
}

package enum SettingsBackupError: LocalizedError, Equatable, Sendable {
    case invalidSize, invalidFormat, unsupportedVersion, invalidGeometry, invalidShortcuts, shortcutConflict
    case stagedAlready, staleSettings, recoveryRequired, nothingToImport

    package var errorDescription: String? {
        switch self {
        case .invalidSize: "The settings file is too large."
        case .invalidFormat: "This isn’t a valid MacMiter settings backup, or local settings couldn’t be read safely."
        case .unsupportedVersion: "This settings file uses an unsupported version."
        case .invalidGeometry: "The file has an invalid snap value, layout, or zone."
        case .invalidShortcuts: "The file contains an unknown, invalid, or reserved shortcut."
        case .shortcutConflict: "Two actions in a profile would use the same shortcut."
        case .stagedAlready: "Cancel the pending import or relaunch MacMiter before staging another one."
        case .staleSettings: "Local settings changed after review. Cancel the pending import and create a fresh preview."
        case .recoveryRequired: "MacMiter could not safely restore the previous files. The local recovery journal was kept."
        case .nothingToImport: "The selected sections would not change your settings."
        }
    }
}

package struct PortableShortcut: Codable, Equatable, Sendable {
    let profile: ProfileID
    let binding: BindingID
    let chord: KeyChord
    package init(profile: ProfileID, binding: BindingID, chord: KeyChord) {
        self.profile = profile; self.binding = binding; self.chord = chord
    }
}

package struct PortableSnapGeometry: Codable, Sendable {
    package var outerMargin: CGFloat
    var innerGap: CGFloat
    var almostMaximizeMargin: CGFloat
    var centerProportion: CGFloat

    init(_ settings: SnapSettings) {
        outerMargin = settings.outerMargin; innerGap = settings.innerGap
        almostMaximizeMargin = settings.almostMaximizeMargin; centerProportion = settings.centerProportion
    }

    func applying(to current: SnapSettings) -> SnapSettings {
        var value = current
        value.outerMargin = outerMargin; value.innerGap = innerGap
        value.almostMaximizeMargin = almostMaximizeMargin; value.centerProportion = centerProportion
        return value
    }
}

package struct PortableSettings: Codable, Sendable {
    static let maxBytes = 1_048_576
    package var schemaVersion = 1
    package var shortcuts: [PortableShortcut]
    package var geometry: PortableSnapGeometry
    package var templates: [CustomSnapLayout]

    package static func decode(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw SettingsBackupError.invalidSize }
        guard let document = try? JSONDecoder().decode(Self.self, from: data) else { throw SettingsBackupError.invalidFormat }
        try document.validate()
        return document
    }

    func validate() throws {
        guard schemaVersion == 1 else { throw SettingsBackupError.unsupportedVersion }
        let knownModifiers: ModifierSet = [.command, .option, .control, .shift]
        var config = ProfileConfig.defaults
        guard shortcuts.count <= 128 else { throw SettingsBackupError.invalidShortcuts }
        for entry in shortcuts {
            let chord = entry.chord
            guard ProfileCatalog.bindings(for: entry.profile).contains(where: { $0.id == entry.binding }),
                  config.overrides[entry.profile]?[entry.binding] == nil,
                  chord.keyCode <= 127, !(54...63).contains(chord.keyCode),
                  chord.modifiers.rawValue & ~knownModifiers.rawValue == 0,
                  !chord.modifiers.isDisjoint(with: [.control, .option]),
                  !ShortcutService.reservedChords.contains(chord) else { throw SettingsBackupError.invalidShortcuts }
            config.setOverride(chord, for: entry.binding, in: entry.profile)
        }
        for profile in ProfileID.allCases {
            let chords = config.effectiveBindings(for: profile).map(\.chord)
            guard Set(chords).count == chords.count else { throw SettingsBackupError.shortcutConflict }
        }
        guard [geometry.outerMargin, geometry.innerGap, geometry.almostMaximizeMargin].allSatisfy({ (0...400).contains($0) }),
              (0.2...1).contains(geometry.centerProportion), templates.count <= 48,
              Set(templates.map(\.id)).count == templates.count else { throw SettingsBackupError.invalidGeometry }
        for layout in templates {
            guard !layout.name.isEmpty, layout.name.utf8.count <= 512, (1...48).contains(layout.zones.count),
                  Set(layout.zones.map(\.id)).count == layout.zones.count else { throw SettingsBackupError.invalidGeometry }
            for zone in layout.zones {
                let rect = zone.normalizedRect
                guard !zone.name.isEmpty, zone.name.utf8.count <= 512,
                      (0...1).contains(rect.origin.x), (0...1).contains(rect.origin.y),
                      (0.05...1).contains(rect.size.width), (0.05...1).contains(rect.size.height),
                      rect.maxX <= 1.000_001, rect.maxY <= 1.000_001 else { throw SettingsBackupError.invalidGeometry }
            }
        }
    }
}

package protocol BackupDisk: Sendable {
    func read(_ url: URL, maxBytes: Int) throws -> Data?
    func write(_ data: Data?, to url: URL) throws
}

package struct SystemBackupDisk: BackupDisk {
    package init() {}

    package func read(_ url: URL, maxBytes: Int) throws -> Data? {
        // Reject special files before opening, so a chosen pipe or device cannot block an import.
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: url.path) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch CocoaError.fileNoSuchFile { return nil }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.int64Value <= Int64(maxBytes)
        else { throw SettingsBackupError.invalidSize }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let bytes = try handle.read(upToCount: min(65_536, maxBytes + 1 - data.count)), !bytes.isEmpty {
            data.append(bytes)
            guard data.count <= maxBytes else { throw SettingsBackupError.invalidSize }
        }
        return data
    }

    package func write(_ data: Data?, to url: URL) throws {
        let fs = FileManager.default
        if let data {
            try fs.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } else {
            do { try fs.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { return }
        }
    }
}

package enum BackupPhase: String, Codable, Sendable { case queued, applying, applied, reverted }

private struct BackupChange: Codable, Sendable {
    let section: BackupSection
    let before: Data?
    let after: Data?
}

package struct SettingsImportPlan: Sendable {
    fileprivate let changes: [BackupChange]
    fileprivate let checkBindings: [BindingID]
    package var sections: [BackupSection] { changes.map(\.section) }
}

package struct SettingsImportTicket: Sendable {
    fileprivate let id: UUID
    package let checkBindings: Set<BindingID>
}

/// Uses fixed app-owned paths. A preview is read-only; a journal serializes writes before services start.
/// Individual files are atomic, not the group. An interrupted group is rolled back on startup.
package struct SettingsBackupCoordinator: Sendable {
    private struct Journal: Codable {
        let version: Int
        let id: UUID
        var phase: BackupPhase
        let changes: [BackupChange]
        let checkBindings: [BindingID]
    }

    private let paths: [BackupSection: URL]
    private let journal: URL
    private let disk: any BackupDisk

    package init(profile: URL, snap: URL, templates: URL, journal: URL, disk: any BackupDisk = SystemBackupDisk()) {
        paths = [.shortcuts: profile, .geometry: snap, .templates: templates]
        self.journal = journal
        self.disk = disk
    }

    package func makeExport() throws -> Data {
        let profile = try currentProfile(read(.shortcuts))
        let geometry = try currentSnap(read(.geometry))
        let templates = try currentTemplates(read(.templates))
        let bindings = ProfileID.allCases.flatMap { id in
            ProfileCatalog.bindings(for: id).compactMap { binding -> PortableShortcut? in
                profile.overrides[id]?[binding.id].map { PortableShortcut(profile: id, binding: binding.id, chord: $0) }
            }
        }
        // Deliberately excludes workspace layouts, current profile, clip data, drag activation, and any permissions.
        let document = PortableSettings(shortcuts: bindings, geometry: .init(geometry), templates: templates.layouts)
        try document.validate()
        return try encode(document)
    }

    package func preview(_ document: PortableSettings, sections: Set<BackupSection>) throws -> SettingsImportPlan {
        try document.validate()
        var changes: [BackupChange] = []
        var check: [BindingID] = []
        if sections.contains(.shortcuts) {
            let bytes = try read(.shortcuts)
            let old = try currentProfile(bytes)
            var next = ProfileConfig(activeProfile: old.activeProfile)
            for row in document.shortcuts { next.setOverride(row.chord, for: row.binding, in: row.profile) }
            if next.overrides != old.overrides {
                changes.append(BackupChange(section: .shortcuts, before: bytes, after: try encode(next)))
                let oldChords = Dictionary(uniqueKeysWithValues: old.effectiveBindings(for: old.activeProfile).map { ($0.id, $0.chord) })
                check = next.effectiveBindings(for: next.activeProfile).filter { oldChords[$0.id] != $0.chord }.map(\.id)
            }
        }
        if sections.contains(.geometry) {
            let bytes = try read(.geometry)
            let old = try currentSnap(bytes)
            let next = document.geometry.applying(to: old)
            if next != old { changes.append(BackupChange(section: .geometry, before: bytes, after: try encode(next))) }
        }
        if sections.contains(.templates) {
            let bytes = try read(.templates)
            let old = try currentTemplates(bytes)
            let snap = try currentSnap(read(.geometry))
            let protected = Set([old.activeLayoutID, snap.activeCustomLayoutID].compactMap { $0 })
            let reserved = old.layouts.filter { protected.contains($0.id) }
            // Do not replace an active layout or revive an ID whose local layout is missing.
            let layouts = document.templates.filter { !protected.contains($0.id) } + reserved
            if old.layouts != layouts {
                let next = CustomSnapLayoutSnapshot(layouts: layouts, activeLayoutID: old.activeLayoutID)
                changes.append(BackupChange(section: .templates, before: bytes, after: try encode(next)))
            }
        }
        return SettingsImportPlan(changes: changes, checkBindings: check)
    }

    package func phase() throws -> BackupPhase? { try loadJournal()?.phase }

    package func stage(_ plan: SettingsImportPlan) throws {
        let phase = try self.phase()
        guard phase != .queued, phase != .applying else { throw SettingsBackupError.stagedAlready }
        guard !plan.changes.isEmpty else { throw SettingsBackupError.nothingToImport }
        try checkBaseline(plan.changes)
        try write(Journal(version: 1, id: UUID(), phase: .queued, changes: plan.changes, checkBindings: plan.checkBindings))
    }

    package func cancelQueued() throws {
        guard var record = try loadJournal(), record.phase == .queued else { return }
        record.phase = .reverted
        try write(record)
    }

    package func beginStartup() throws -> SettingsImportTicket? {
        guard var record = try loadJournal() else { return nil }
        if record.phase == .applying {
            try restore(record)
            return nil
        }
        guard record.phase == .queued else { return nil }
        try checkBaseline(record.changes)
        record.phase = .applying
        try write(record)
        do {
            for change in record.changes {
                guard try read(change.section) == change.before else { throw SettingsBackupError.staleSettings }
                try assign(change.after, section: change.section)
            }
            return SettingsImportTicket(id: record.id, checkBindings: Set(record.checkBindings))
        } catch {
            try restore(record)
            throw error
        }
    }

    package func complete(_ ticket: SettingsImportTicket) throws {
        var record = try applying(ticket)
        for change in record.changes where try read(change.section) != change.after { throw SettingsBackupError.staleSettings }
        record.phase = .applied
        try write(record)
    }

    package func rollBack(_ ticket: SettingsImportTicket) throws { try restore(applying(ticket)) }

    package func queuePreviousSettings() throws {
        guard let record = try loadJournal(), record.phase == .applied else { throw SettingsBackupError.nothingToImport }
        let reverse = record.changes.map { BackupChange(section: $0.section, before: $0.after, after: $0.before) }
        try stage(SettingsImportPlan(changes: reverse, checkBindings: []))
    }

    private func applying(_ ticket: SettingsImportTicket) throws -> Journal {
        guard let record = try loadJournal(), record.phase == .applying, record.id == ticket.id
        else { throw SettingsBackupError.recoveryRequired }
        return record
    }

    private func restore(_ record: Journal) throws {
        var failed = false
        // Do not overwrite edits that don't match either the recorded original or staged replacement.
        for change in record.changes.reversed() {
            do {
                let current = try read(change.section)
                if current == change.before { continue }
                guard current == change.after else { failed = true; continue }
                try assign(change.before, section: change.section)
            } catch { failed = true }
        }
        guard !failed else { throw SettingsBackupError.recoveryRequired }
        var completed = record
        completed.phase = .reverted
        try write(completed)
    }

    private func checkBaseline(_ changes: [BackupChange]) throws {
        for change in changes where try read(change.section) != change.before { throw SettingsBackupError.staleSettings }
    }

    private func loadJournal() throws -> Journal? {
        guard let data = try disk.read(journal, maxBytes: 10_485_760) else { return nil }
        guard let record = try? JSONDecoder().decode(Journal.self, from: data), record.version == 1,
              !record.changes.isEmpty, Set(record.changes.map(\.section)).count == record.changes.count,
              record.changes.allSatisfy({ ($0.before?.count ?? 0) <= PortableSettings.maxBytes && ($0.after?.count ?? 0) <= PortableSettings.maxBytes })
        else { throw SettingsBackupError.recoveryRequired }
        return record
    }

    private func write(_ record: Journal) throws { try disk.write(encode(record), to: journal) }
    private func read(_ section: BackupSection) throws -> Data? {
        guard let url = paths[section] else { throw SettingsBackupError.invalidFormat }
        return try disk.read(url, maxBytes: PortableSettings.maxBytes)
    }
    private func assign(_ bytes: Data?, section: BackupSection) throws {
        guard let url = paths[section] else { throw SettingsBackupError.invalidFormat }
        try disk.write(bytes, to: url)
    }
    private func currentProfile(_ bytes: Data?) throws -> ProfileConfig {
        guard let bytes else { return .defaults }
        let value = try JSONDecoder().decode(ProfileConfig.self, from: bytes)
        guard (1...ProfileConfig.currentSchemaVersion).contains(value.schemaVersion) else { throw SettingsBackupError.unsupportedVersion }
        return value
    }
    private func currentSnap(_ bytes: Data?) throws -> SnapSettings {
        guard let bytes else { return .defaults }
        let value = try JSONDecoder().decode(SnapSettings.self, from: bytes)
        guard value.schemaVersion == SnapSettings.currentSchemaVersion else { throw SettingsBackupError.unsupportedVersion }
        return value
    }
    private func currentTemplates(_ bytes: Data?) throws -> CustomSnapLayoutSnapshot {
        guard let bytes else { return .defaults }
        let value = try JSONDecoder().decode(CustomSnapLayoutSnapshot.self, from: bytes)
        guard value.schemaVersion == CustomSnapLayoutSnapshot.currentSchemaVersion else { throw SettingsBackupError.unsupportedVersion }
        return value
    }
    private func encode<Value: Encodable>(_ value: Value) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }
}
