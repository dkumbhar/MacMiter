import CoreGraphics
import Foundation
import ScreenCaptureKit

/// A window as ScreenCaptureKit reports it, reduced to what matching needs.
public struct CaptureCandidate: Equatable, Sendable {
    public let windowID: UInt32
    public let pid: pid_t
    public let title: String?
    public let frame: CGRect

    public init(windowID: UInt32, pid: pid_t, title: String?, frame: CGRect) {
        self.windowID = windowID
        self.pid = pid
        self.title = title
        self.frame = frame
    }
}

/// Maps a registry window to a ScreenCaptureKit window.
///
/// No public API links an `AXUIElement` to a `CGWindowID` (T00 finding), and private APIs are not allowed.
/// So this is a best-effort match on owner pid and frame, with the title as a tie-breaker. It can pick the
/// wrong window of the same app when two windows share a frame; it can never pick another app's window.
/// When nothing matches, the caller falls back to the title and icon.
public enum WindowMatcher {
    /// Largest per-edge difference (points) still treated as the same frame.
    public static let frameTolerance: CGFloat = 12

    public static func bestMatch(for window: WindowDescriptor, in candidates: [CaptureCandidate]) -> UInt32? {
        let scored = candidates.compactMap { candidate -> (id: UInt32, titleMatches: Bool, delta: CGFloat)? in
            guard candidate.pid == window.pid else { return nil }
            let delta = max(
                abs(candidate.frame.minX - window.frame.minX), abs(candidate.frame.minY - window.frame.minY),
                abs(candidate.frame.width - window.frame.width), abs(candidate.frame.height - window.frame.height)
            )
            guard delta <= frameTolerance else { return nil }
            let titleMatches = window.title.map { !$0.isEmpty && $0 == candidate.title } ?? false
            return (candidate.windowID, titleMatches, delta)
        }
        let best = scored.min { lhs, rhs in
            if lhs.titleMatches != rhs.titleMatches { return lhs.titleMatches }
            return lhs.delta < rhs.delta
        }
        return best?.id
    }

    static func preferredMatch(
        for window: WindowDescriptor,
        onScreen: [CaptureCandidate],
        offScreen: [CaptureCandidate]
    ) -> UInt32? {
        bestMatch(for: window, in: onScreen) ?? bestMatch(for: window, in: offScreen)
    }
}

/// ScreenCaptureKit adapter. Only call while Screen Recording is granted (`CaptureService` guarantees this),
/// because enumerating shareable content can trigger the system prompt.
/// Compiled and linked but never exercised against a real screen in CI: BLOCKED_MANUAL.
public struct ScreenCaptureKitBackend: CaptureBackend {
    public init() {}

    public func captureThumbnail(of window: WindowDescriptor, maxPixelSize: CGSize) async throws(CaptureError) -> CapturedImage {
        do {
            // Include off-screen windows (e.g. other Spaces or hidden apps), but restrict to normal
            // window layer 0 and prefer on-screen candidates so helper overlays never shadow real windows.
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            let standardWindows = content.windows.filter { $0.windowLayer == 0 }
            let onScreen = standardWindows.compactMap { scWindow -> CaptureCandidate? in
                guard scWindow.isOnScreen, let pid = scWindow.owningApplication?.processID else { return nil }
                return CaptureCandidate(
                    windowID: scWindow.windowID, pid: pid, title: scWindow.title, frame: scWindow.frame
                )
            }
            let offScreen = standardWindows.compactMap { scWindow -> CaptureCandidate? in
                guard !scWindow.isOnScreen, let pid = scWindow.owningApplication?.processID else { return nil }
                return CaptureCandidate(
                    windowID: scWindow.windowID, pid: pid, title: scWindow.title, frame: scWindow.frame
                )
            }
            guard let matchedID = WindowMatcher.preferredMatch(for: window, onScreen: onScreen, offScreen: offScreen),
                  let target = standardWindows.first(where: { $0.windowID == matchedID })
            else {
                AppLog.capture.info(
                    "No matching SCWindow (pid=\(window.pid, privacy: .public), onScreen=\(onScreen.count, privacy: .public), offScreen=\(offScreen.count, privacy: .public))"
                )
                throw CaptureError.windowNotFound
            }

            let configuration = SCStreamConfiguration()
            let size = Self.fit(target.frame.size, within: maxPixelSize)
            configuration.width = Int(size.width)
            configuration.height = Int(size.height)
            configuration.showsCursor = false
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return CapturedImage(image)
        } catch let error as CaptureError {
            throw error
        } catch {
            let nsError = error as NSError
            AppLog.capture.error(
                "ScreenCaptureKit failed (domain=\(nsError.domain, privacy: .public), code=\(nsError.code, privacy: .public))"
            )
            throw CaptureError.failed
        }
    }

    /// Scales `size` down to fit `bound`, keeping the aspect ratio. Never scales up and never returns zero.
    static func fit(_ size: CGSize, within bound: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: 1, height: 1) }
        let factor = min(1, bound.width / size.width, bound.height / size.height)
        return CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
    }
}
