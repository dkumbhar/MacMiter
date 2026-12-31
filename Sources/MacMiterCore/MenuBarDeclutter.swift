import Foundation

/// Configuration settings for Menu Bar Declutter / Hidden Bar.
public struct MenuBarDeclutterSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// Whether menu bar hidden items are currently collapsed.
    public var isCollapsed: Bool
    /// Auto-collapse duration in seconds after expanding (0 means never auto-collapse).
    public var autoHideSeconds: Double
    /// Whether hovering over the menu bar toggle expands the hidden items.
    public var expandOnHover: Bool
    /// Whether to start in the collapsed state when MacMiter launches.
    public var startCollapsedOnLaunch: Bool

    public init(
        schemaVersion: Int = MenuBarDeclutterSettings.currentSchemaVersion,
        isCollapsed: Bool = true,
        autoHideSeconds: Double = 10.0,
        expandOnHover: Bool = false,
        startCollapsedOnLaunch: Bool = true
    ) {
        self.schemaVersion = schemaVersion
        self.isCollapsed = isCollapsed
        self.autoHideSeconds = Self.sanitized(autoHideSeconds)
        self.expandOnHover = expandOnHover
        self.startCollapsedOnLaunch = startCollapsedOnLaunch
    }

    /// Upper bound on the auto-hide delay: one day. Anything larger, negative, or not finite is clamped.
    public static let maxAutoHideSeconds: Double = 86_400

    static func sanitized(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return seconds > 0 ? maxAutoHideSeconds : 0 }
        return min(max(0, seconds), maxAutoHideSeconds)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, isCollapsed, autoHideSeconds, expandOnHover, startCollapsedOnLaunch
    }

    /// Decoded files go through the same clamp as the initializer, so a corrupt or hand-edited value cannot
    /// reach the timer arithmetic.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try values.decode(Int.self, forKey: .schemaVersion),
            isCollapsed: try values.decode(Bool.self, forKey: .isCollapsed),
            autoHideSeconds: try values.decode(Double.self, forKey: .autoHideSeconds),
            expandOnHover: try values.decode(Bool.self, forKey: .expandOnHover),
            startCollapsedOnLaunch: try values.decode(Bool.self, forKey: .startCollapsedOnLaunch)
        )
    }

    public static let defaults = MenuBarDeclutterSettings()
}

public protocol MenuBarDeclutterSettingsStore: Sendable {
    func load() throws -> MenuBarDeclutterSettings
    func save(_ settings: MenuBarDeclutterSettings) throws
}

public struct FileMenuBarDeclutterSettingsStore: MenuBarDeclutterSettingsStore {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func standard() throws -> FileMenuBarDeclutterSettingsStore {
        return FileMenuBarDeclutterSettingsStore(fileURL: try AppStoragePaths.standardFile("menubar-declutter.json"))
    }

    public func load() throws -> MenuBarDeclutterSettings {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return .defaults }
        let data = try Data(contentsOf: fileURL)
        if let settings = try? JSONDecoder().decode(MenuBarDeclutterSettings.self, from: data),
           settings.schemaVersion <= MenuBarDeclutterSettings.currentSchemaVersion {
            return settings
        }
        try AppStoragePaths.setAside(fileURL, fileManager: fm)
        AppLog.settings.error("Menu bar declutter settings unreadable; reset to defaults")
        return .defaults
    }

    public func save(_ settings: MenuBarDeclutterSettings) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}

public final class InMemoryMenuBarDeclutterSettingsStore: MenuBarDeclutterSettingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var settings: MenuBarDeclutterSettings

    public init(initial: MenuBarDeclutterSettings = .defaults) {
        self.settings = initial
    }

    public func load() throws -> MenuBarDeclutterSettings {
        lock.withLock { settings }
    }

    public func save(_ settings: MenuBarDeclutterSettings) throws {
        lock.withLock { self.settings = settings }
    }
}

/// Delay boundary for the single auto-hide task. Tests can advance it without wall-clock sleeps.
public protocol MenuBarDeclutterSleeping: Sendable {
    func sleep(for duration: Duration) async throws
}

public struct SystemMenuBarDeclutterSleeper: MenuBarDeclutterSleeping {
    public init() {}
    public func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

/// Abstract presenter interface for controlling the menu bar status items and separator.
public protocol MenuBarDeclutterPresenting: Sendable {
    func setCollapsed(_ collapsed: Bool) async
    func showStatusItems() async
    func hideStatusItems() async
    func setToggleHandler(_ handler: @escaping @Sendable () -> Void) async
}

public extension MenuBarDeclutterPresenting {
    func setToggleHandler(_ handler: @escaping @Sendable () -> Void) async {}
}

/// Feature module actor managing Menu Bar Declutter state, timers, and coordination.
public actor MenuBarDeclutterService: AppModule {
    public nonisolated let id: FeatureID = .menuBarDeclutter

    private let presenter: any MenuBarDeclutterPresenting
    private let store: any MenuBarDeclutterSettingsStore
    private let profile: ProfileService?
    private let sleeper: any MenuBarDeclutterSleeping
    private var autoHideGeneration: UInt64 = 0
    private var settings: MenuBarDeclutterSettings = .defaults
    private var running = false
    private var autoHideTask: Task<Void, Never>?
    private let osVersion: OperatingSystemVersion

    /// macOS 27 rebuilt the menu bar. A status item wider than about half the display is dropped from the bar
    /// rather than laid out, so the separator cannot hide anything there. macOS 27 has its own « overflow
    /// button and Allow in the Menu Bar setting instead, so MacMiter shows neither its separator nor its chevron.
    public static let builtInGuidance = """
        On macOS 27, the built-in controls hide menu bar items. Allow in the Menu Bar: System Settings → Menu Bar → \
        turn off an app's icon. Remove or rearrange system icons: hold ⌘ and drag them. Icons that do not fit move \
        behind the « button (Show Hidden Menu Bar Items). macOS decides which icons fit, so you cannot choose which \
        icons go there.
        """

    public init(
        presenter: any MenuBarDeclutterPresenting,
        store: any MenuBarDeclutterSettingsStore,
        profile: ProfileService? = nil,
        sleeper: any MenuBarDeclutterSleeping = SystemMenuBarDeclutterSleeper(),
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) {
        self.presenter = presenter
        self.store = store
        self.profile = profile
        self.sleeper = sleeper
        self.osVersion = osVersion
    }

    /// Why MacMiter shows no separator or chevron, or nil when it does. Non-nil on macOS 27 and later.
    public func nativeControlsReason() -> String? {
        osVersion.majorVersion >= 27
            ? "macOS 27 has built-in menu bar controls, so MacMiter's separator is not used."
            : nil
    }

    public func start() async throws {
        guard !running else { return }
        running = true
        settings = (try? store.load()) ?? .defaults
        if settings.startCollapsedOnLaunch {
            settings.isCollapsed = true
        }
        // On macOS 27 the separator is not shown, so there is nothing for the chevron or auto-hide to control.
        guard nativeControlsReason() == nil else {
            await profile?.activate(.menuBarDeclutter)
            return
        }
        await presenter.setToggleHandler { [weak self] in
            Task { [weak self] in
                await self?.toggle()
            }
        }
        await presenter.showStatusItems()
        await presenter.setCollapsed(settings.isCollapsed)
        if !settings.isCollapsed && settings.autoHideSeconds > 0 {
            startAutoHideTimer()
        }
        await profile?.activate(.menuBarDeclutter)
    }

    public func stop() async {
        guard running else { return }
        running = false
        cancelAutoHideTimer()
        await profile?.deactivate(.menuBarDeclutter)
        await presenter.hideStatusItems()
    }

    public func toggle() async {
        guard running, nativeControlsReason() == nil else { return }
        await setCollapsed(!settings.isCollapsed)
    }

    public func setCollapsed(_ collapsed: Bool) async {
        guard running, nativeControlsReason() == nil else { return }
        settings.isCollapsed = collapsed
        try? store.save(settings)
        await presenter.setCollapsed(collapsed)

        cancelAutoHideTimer()

        if !collapsed && settings.autoHideSeconds > 0 {
            startAutoHideTimer()
        }
    }

    public func getSettings() -> MenuBarDeclutterSettings {
        settings
    }

    public func isCurrentlyCollapsed() -> Bool {
        settings.isCollapsed
    }

    public func isServiceRunning() -> Bool {
        running
    }

    public func updateSettings(_ requested: MenuBarDeclutterSettings) async {
        var newSettings = requested
        newSettings.autoHideSeconds = MenuBarDeclutterSettings.sanitized(requested.autoHideSeconds)
        self.settings = newSettings
        try? store.save(newSettings)
        cancelAutoHideTimer()
        if running {
            await presenter.setCollapsed(newSettings.isCollapsed)
            if running && !settings.isCollapsed && settings.autoHideSeconds > 0 {
                startAutoHideTimer()
            }
        }
    }

    private func startAutoHideTimer() {
        cancelAutoHideTimer()
        let generation = autoHideGeneration
        let milliseconds = max(1, Int((settings.autoHideSeconds * 1_000).rounded()))
        let sleeper = self.sleeper
        autoHideTask = Task { [weak self] in
            do { try await sleeper.sleep(for: .milliseconds(milliseconds)) }
            catch { return }
            guard !Task.isCancelled, let self else { return }
            await self.autoHideElapsed(generation)
        }
    }

    private func cancelAutoHideTimer() {
        autoHideGeneration &+= 1
        autoHideTask?.cancel()
        autoHideTask = nil
    }

    private func autoHideElapsed(_ generation: UInt64) async {
        guard running, generation == autoHideGeneration, !settings.isCollapsed, settings.autoHideSeconds > 0 else { return }
        await setCollapsed(true)
    }
}
