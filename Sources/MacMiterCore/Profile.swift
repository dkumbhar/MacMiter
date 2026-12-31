import Foundation

/// The two shortcut sets. They only choose which chords trigger MacMiter's own actions. Neither one
/// touches a macOS shortcut, so switching profiles is fully reversible.
public enum ProfileID: String, Codable, CaseIterable, Sendable, Hashable {
    case nativeMacPlus
    case windowsFamiliar

    public var displayName: String {
        switch self {
        case .nativeMacPlus: "Native Mac+"
        case .windowsFamiliar: "Windows Familiar"
        }
    }

    public var summary: String {
        switch self {
        case .nativeMacPlus:
            "Mac-style chords built on ⌃⌥. Nothing Windows-like is bound. This is the default."
        case .windowsFamiliar:
            "Alt+Tab-style switching on ⌥⇥ and snapping on ⌃⌘ arrows. Opt in; switch back at any time."
        }
    }
}

/// One shortcut a profile asks for, owned by one module.
public struct ProfileBinding: Equatable, Sendable {
    public let feature: FeatureID
    public let id: BindingID
    public let chord: KeyChord
    /// Shown next to the chord in Settings.
    public let label: String

    public init(feature: FeatureID, id: BindingID, chord: KeyChord, label: String) {
        self.feature = feature
        self.id = id
        self.chord = chord
        self.label = label
    }
}

/// The documented shortcut tables (docs/profiles.md). Every chord here must pass `ShortcutService` validation;
/// `ProfileCatalogTests` registers each table to prove it.
public enum ProfileCatalog {
    public static func bindings(for profile: ProfileID) -> [ProfileBinding] {
        switch profile {
        // Native Mac+ switches with ⌃` / ⌃⇧`, Windows Familiar with Alt+Tab (⌥⇥ / ⌥⇧⇥).
        case .nativeMacPlus: table(switcher: [.control], switcherKey: KeyCode.grave, snap: [.control, .option])
        case .windowsFamiliar: table(switcher: [.option], switcherKey: KeyCode.tab, snap: [.control, .command])
        }
    }

    private static func table(switcher: ModifierSet, switcherKey: UInt32, snap: ModifierSet) -> [ProfileBinding] {
        func switcherBinding(_ id: BindingID, _ shift: Bool, _ label: String) -> ProfileBinding {
            ProfileBinding(
                feature: .windowSwitcher, id: id,
                chord: KeyChord(keyCode: switcherKey, modifiers: shift ? switcher.union(.shift) : switcher), label: label
            )
        }
        func snapBinding(
            _ id: BindingID, _ key: UInt32, _ label: String, adding extra: ModifierSet = []
        ) -> ProfileBinding {
            ProfileBinding(
                feature: .snapping, id: id, chord: KeyChord(keyCode: key, modifiers: snap.union(extra)), label: label
            )
        }
        let familiar = snap == [.control, .command]
        // Native Mac+ keeps ↑/↓ for top/bottom half; Windows Familiar already uses them for maximize/restore,
        // so it uses T/B. Display moves add ⌘ (Native) or ⇧ (Familiar) to the arrow so the profiles stay disjoint.
        return [
            switcherBinding(.switcherNext, false, "Next window"),
            switcherBinding(.switcherPrevious, true, "Previous window"),
            snapBinding(.snapLeftHalf, KeyCode.leftArrow, "Snap left half"),
            snapBinding(.snapRightHalf, KeyCode.rightArrow, "Snap right half"),
            snapBinding(.snapTopHalf, familiar ? KeyCode.t : KeyCode.upArrow, "Snap top half"),
            snapBinding(.snapBottomHalf, familiar ? KeyCode.b : KeyCode.downArrow, "Snap bottom half"),
            snapBinding(.snapLeftThird, KeyCode.one, "Snap left third"),
            snapBinding(.snapCenterThird, KeyCode.two, "Snap center third"),
            snapBinding(.snapRightThird, KeyCode.three, "Snap right third"),
            snapBinding(.snapLeftTwoThirds, KeyCode.e, "Snap left two thirds"),
            snapBinding(.snapRightTwoThirds, KeyCode.r, "Snap right two thirds"),
            snapBinding(.snapCenter, KeyCode.c, "Center"),
            snapBinding(.snapAlmostMaximize, KeyCode.a, "Almost maximize"),
            snapBinding(
                .snapNextDisplay, KeyCode.rightArrow, "Move to next display", adding: familiar ? .shift : .command
            ),
            snapBinding(
                .snapPreviousDisplay, KeyCode.leftArrow, "Move to previous display", adding: familiar ? .shift : .command
            ),
            snapBinding(.snapTopLeft, KeyCode.u, "Snap top left"),
            snapBinding(.snapTopRight, KeyCode.i, "Snap top right"),
            snapBinding(.snapBottomLeft, KeyCode.j, "Snap bottom left"),
            snapBinding(.snapBottomRight, KeyCode.k, "Snap bottom right"),
            snapBinding(.snapMaximize, familiar ? KeyCode.upArrow : KeyCode.returnKey, "Maximize"),
            snapBinding(.snapRestore, familiar ? KeyCode.downArrow : KeyCode.delete, "Restore previous size"),
            ProfileBinding(
                feature: .clipboardHistory,
                id: .clipboardToggle,
                chord: KeyChord(keyCode: KeyCode.v, modifiers: snap),
                label: "Toggle clipboard history"
            ),
            ProfileBinding(
                feature: .menuBarDeclutter,
                id: .menuBarToggle,
                chord: KeyChord(keyCode: familiar ? KeyCode.backslash : KeyCode.b, modifiers: snap),
                label: "Toggle hidden menu bar items"
            ),
        ]
    }
}

// MARK: - Persistence

/// Versioned, local-only profile choice. Stored as JSON by `FileProfileStore`.
public struct ProfileConfig: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var activeProfile: ProfileID
    /// Per-profile custom chord overrides: [ProfileID: [BindingID: KeyChord]]
    public var overrides: [ProfileID: [BindingID: KeyChord]]

    public init(
        schemaVersion: Int = ProfileConfig.currentSchemaVersion,
        activeProfile: ProfileID,
        overrides: [ProfileID: [BindingID: KeyChord]] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.activeProfile = activeProfile
        self.overrides = overrides
    }

    public static let defaults = ProfileConfig(activeProfile: .nativeMacPlus, overrides: [:])

    public mutating func setOverride(_ chord: KeyChord, for bindingID: BindingID, in profile: ProfileID) {
        var profileOverrides = overrides[profile] ?? [:]
        profileOverrides[bindingID] = chord
        overrides[profile] = profileOverrides
    }

    public mutating func clearOverride(for bindingID: BindingID, in profile: ProfileID) {
        guard var profileOverrides = overrides[profile] else { return }
        profileOverrides.removeValue(forKey: bindingID)
        if profileOverrides.isEmpty {
            overrides.removeValue(forKey: profile)
        } else {
            overrides[profile] = profileOverrides
        }
    }

    public mutating func resetOverrides(in profile: ProfileID) {
        overrides.removeValue(forKey: profile)
    }

    public func effectiveBindings(for profile: ProfileID) -> [ProfileBinding] {
        let defaults = ProfileCatalog.bindings(for: profile)
        guard let profileOverrides = overrides[profile], !profileOverrides.isEmpty else {
            return defaults
        }
        return defaults.map { binding in
            if let customChord = profileOverrides[binding.id] {
                return ProfileBinding(
                    feature: binding.feature,
                    id: binding.id,
                    chord: customChord,
                    label: binding.label
                )
            }
            return binding
        }
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, activeProfile, overrides }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        // A profile name this build does not know falls back to the default instead of failing the load.
        let raw = try container.decode(String.self, forKey: .activeProfile)
        activeProfile = ProfileID(rawValue: raw) ?? .nativeMacPlus

        var parsedOverrides: [ProfileID: [BindingID: KeyChord]] = [:]
        if let rawOverrides = try container.decodeIfPresent([String: [String: KeyChord]].self, forKey: .overrides) {
            for (profileRaw, bindingDict) in rawOverrides {
                guard let profileID = ProfileID(rawValue: profileRaw) else { continue }
                var validBindings: [BindingID: KeyChord] = [:]
                for (bindingRaw, chord) in bindingDict {
                    validBindings[BindingID(bindingRaw)] = chord
                }
                if !validBindings.isEmpty {
                    parsedOverrides[profileID] = validBindings
                }
            }
        }
        overrides = parsedOverrides
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(activeProfile.rawValue, forKey: .activeProfile)

        var rawOverrides: [String: [String: KeyChord]] = [:]
        for (profileID, bindingDict) in overrides {
            var rawDict: [String: KeyChord] = [:]
            for (bindingID, chord) in bindingDict {
                rawDict[bindingID.rawValue] = chord
            }
            if !rawDict.isEmpty {
                rawOverrides[profileID.rawValue] = rawDict
            }
        }
        try container.encode(rawOverrides, forKey: .overrides)
    }
}

public protocol ProfileStore: Sendable {
    func load() throws -> ProfileConfig
    func save(_ config: ProfileConfig) throws
}

/// Atomic JSON persistence with the same rules as `FileSettingsStore`: a missing file yields defaults, and a
/// file that cannot be decoded or was written by a newer schema is renamed to `<name>.unreadable`, never
/// deleted or overwritten.
public struct FileProfileStore: ProfileStore {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    /// `~/Library/Application Support/MacMiter/profile.json`
    public static func standard() throws -> FileProfileStore {
        return FileProfileStore(fileURL: try AppStoragePaths.standardFile("profile.json"))
    }

    public func load() throws -> ProfileConfig {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return .defaults }
        let data = try Data(contentsOf: fileURL)
        if let config = try? JSONDecoder().decode(ProfileConfig.self, from: data),
           config.schemaVersion <= ProfileConfig.currentSchemaVersion {
            return config
        }
        try AppStoragePaths.setAside(fileURL, fileManager: fm)
        AppLog.settings.error("Profile file unreadable or from a newer version; set aside and using the default profile")
        return .defaults
    }

    public func save(_ config: ProfileConfig) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: fileURL, options: .atomic)
    }
}
