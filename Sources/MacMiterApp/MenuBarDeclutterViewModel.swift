// Sources/MacMiterApp/MenuBarDeclutterViewModel.swift
// SPDX-License-Identifier: MIT

import AppKit
import Combine
import Foundation
import MacMiterCore

@MainActor
public final class MenuBarDeclutterViewModel: ObservableObject {
    @Published public private(set) var settings: MenuBarDeclutterSettings
    @Published public private(set) var isCollapsed: Bool = true
    @Published public private(set) var isRunning: Bool = false
    /// Set on macOS 27 and later, where MacMiter shows no separator and the built-in controls are used.
    @Published public private(set) var nativeControlsReason: String?

    private let service: MenuBarDeclutterService

    public init(service: MenuBarDeclutterService) {
        self.service = service
        self.settings = .defaults
    }

    public func load() async {
        self.settings = await service.getSettings()
        self.isCollapsed = await service.isCurrentlyCollapsed()
        self.isRunning = await service.isServiceRunning()
        self.nativeControlsReason = await service.nativeControlsReason()
    }

    /// Opens System Settings at Menu Bar, where macOS 27 lets users turn each app's icon on or off.
    public func openMenuBarSettings() {
        let candidates = ["x-apple.systempreferences:com.apple.ControlCenter-Settings.extension",
                          "x-apple.systempreferences:com.apple.preference.general"]
        for value in candidates {
            if let url = URL(string: value), NSWorkspace.shared.open(url) { return }
        }
    }

    public func toggle() {
        Task {
            await service.toggle()
            self.isCollapsed = await service.isCurrentlyCollapsed()
        }
    }

    public func setAutoHideSeconds(_ seconds: Double) {
        var updated = settings
        updated.autoHideSeconds = max(0, seconds)
        save(updated)
    }

    public func setExpandOnHover(_ expand: Bool) {
        var updated = settings
        updated.expandOnHover = expand
        save(updated)
    }

    public func setStartCollapsedOnLaunch(_ collapsed: Bool) {
        var updated = settings
        updated.startCollapsedOnLaunch = collapsed
        save(updated)
    }

    private func save(_ newSettings: MenuBarDeclutterSettings) {
        self.settings = newSettings
        Task {
            await service.updateSettings(newSettings)
        }
    }
}
