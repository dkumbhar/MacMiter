import Foundation

/// Versioned, local-only configuration. Stored as JSON by `FileSettingsStore`.
public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var enabledModules: Set<FeatureID>

    public init(schemaVersion: Int = AppSettings.currentSchemaVersion, enabledModules: Set<FeatureID>) {
        self.schemaVersion = schemaVersion
        self.enabledModules = enabledModules
    }

    /// Only working, authorized modules are on by default. Experimental (`dockLock`) and deferred
    /// (`finderEnhancements`) modules are off.
    public static let defaults = AppSettings(
        enabledModules: Set(FeatureID.allCases.filter(\.isEnabledByDefault))
    )

    private enum CodingKeys: String, CodingKey { case schemaVersion, enabledModules }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        // Unknown identifiers (e.g. written by a different build) are dropped, not fatal.
        let raw = try container.decode([String].self, forKey: .enabledModules)
        enabledModules = Set(raw.compactMap(FeatureID.init(rawValue:)))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(enabledModules.map(\.rawValue).sorted(), forKey: .enabledModules)
    }
}
