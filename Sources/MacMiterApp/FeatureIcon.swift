import AppKit
import MacMiterCore
import SwiftUI

/// Decorative original artwork; keep the adjacent text as the accessibility label.
enum FeatureArtwork: String {
    case findWindow = "find-window"
    case snapAssist = "snap-assist"
    case displayRestore = "display-restore"
    case scopedSwitching = "scoped-switching"
    case keyboardZones = "keyboard-zones"
    case clipboardPrivacy = "clipboard-privacy"
    case settingsBackup = "settings-backup"
    case oneShotTiling = "one-shot-tiling"
    case windowShelf = "window-shelf"
    case windowPreviews = "window-previews"
    case menuBar = "menu-bar"
    case finder
    case dockGuard = "dock-guard"
    case launchAtLogin = "launch-at-login"
    case windowSnapping = "window-snapping"
}

extension FeatureID {
    var artwork: FeatureArtwork {
        switch self {
        case .windowSwitcher: .findWindow
        case .snapping: .windowSnapping
        case .previews: .windowPreviews
        case .clipboardHistory: .clipboardPrivacy
        case .menuBarDeclutter: .menuBar
        case .finderEnhancements: .finder
        case .workspaceLayouts: .displayRestore
        case .dockLock: .dockGuard
        }
    }
}

@MainActor
struct FeatureIcon: View {
    let artwork: FeatureArtwork
    var size: CGFloat = 21

    init(_ artwork: FeatureArtwork, size: CGFloat = 21) { self.artwork = artwork; self.size = size }

    var body: some View {
        Group {
            if let image = Self.images[artwork.rawValue] {
                Image(nsImage: image).resizable().renderingMode(.original).scaledToFit()
            } else {
                Image(systemName: "macwindow").font(.caption)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Packaged builds keep artwork in Contents/Resources; SwiftPM runs use their generated resource bundle.
    /// Cache the small fixed set rather than reopening files in View.body.
    private static let images: [String: NSImage] = {
        let packaged = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        let bundle = packaged ? Bundle.main : Bundle.module
        let urls = bundle.urls(forResourcesWithExtension: "png", subdirectory: "FeatureIcons") ?? []
        return Dictionary(uniqueKeysWithValues: urls.compactMap { url in
            NSImage(contentsOf: url).map { (url.deletingPathExtension().lastPathComponent, $0) }
        })
    }()
}

struct FeatureLabel: View {
    let title: String
    let artwork: FeatureArtwork
    var size: CGFloat = 21

    init(_ title: String, _ artwork: FeatureArtwork, size: CGFloat = 21) {
        self.title = title; self.artwork = artwork; self.size = size
    }

    var body: some View {
        Label { Text(title) } icon: { FeatureIcon(artwork, size: size) }
    }
}
