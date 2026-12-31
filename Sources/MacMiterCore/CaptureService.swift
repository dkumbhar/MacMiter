import CoreGraphics
import Foundation

/// A captured window image. `CGImage` is immutable, so sharing it across isolation domains is safe.
public struct CapturedImage: @unchecked Sendable {
    public let image: CGImage
    public init(_ image: CGImage) { self.image = image }

    /// Approximate memory held by the bitmap, used for the cache cap.
    public var byteCost: Int { image.bytesPerRow * image.height }
}

public enum PreviewFallbackReason: Equatable, Sendable {
    /// The Window previews module is off.
    case featureDisabled
    /// Screen Recording is not allowed. Nothing was captured and no prompt was shown.
    case permissionDenied
    /// Minimized windows are not on screen, so they cannot be captured.
    case windowMinimized
    /// The window could not be matched or captured (closed, moved to another Space, or a capture error).
    case captureUnavailable
}

/// Either a thumbnail, or a reason the UI should show the window title and app icon instead.
public enum WindowPreview: Sendable {
    case thumbnail(CapturedImage)
    case fallback(PreviewFallbackReason)
}

public enum CaptureError: Error, Equatable, Sendable {
    case windowNotFound
    case failed
}

/// Platform adapter that produces one thumbnail (ScreenCaptureKit in production).
public protocol CaptureBackend: Sendable {
    func captureThumbnail(of window: WindowDescriptor, maxPixelSize: CGSize) async throws(CaptureError) -> CapturedImage
}

/// Permission-gated, on-demand thumbnails with a TTL and a memory cap. It never captures on its own:
/// only a call to `preview(for:)` captures, so there is no continuous capture of all windows. Images live
/// in memory only and are never written to disk or to the log.
public actor CaptureService: AppModule {
    private struct Entry {
        var image: CapturedImage
        var capturedAt: ContinuousClock.Instant
        var lastUsed: UInt64
    }

    public nonisolated let id = FeatureID.previews

    private let backend: any CaptureBackend
    private let permissions: PermissionService
    private let ttl: Duration
    private let maxBytes: Int
    private let maxEntries: Int
    private let thumbnailSize: CGSize
    private let now: @Sendable () -> ContinuousClock.Instant

    private var running = false
    private var cache: [WindowID: Entry] = [:]
    private var inflight: [WindowID: Task<WindowPreview, Never>] = [:]
    private var useCounter: UInt64 = 0
    /// Bumped whenever the cache is cleared, so a capture that finishes afterwards is not stored.
    private var generation: UInt64 = 0

    public init(
        backend: any CaptureBackend, permissions: PermissionService, ttl: Duration = .seconds(3),
        maxBytes: Int = 24 * 1024 * 1024, maxEntries: Int = 12,
        thumbnailSize: CGSize = CGSize(width: 480, height: 300),
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.backend = backend
        self.permissions = permissions
        self.ttl = ttl
        self.maxBytes = maxBytes
        self.maxEntries = maxEntries
        self.thumbnailSize = thumbnailSize
        self.now = now
    }

    // MARK: - AppModule

    public func start() async throws { running = true }

    public func stop() async {
        running = false
        clear()
    }

    // MARK: - Previews

    public func preview(for window: WindowDescriptor) async -> WindowPreview {
        guard running else {
            AppLog.capture.info("Preview skipped: feature disabled")
            return .fallback(.featureDisabled)
        }
        guard await permissions.status(for: .screenRecording) == .granted else {
            clear() // consent was withdrawn: drop whatever was captured while it was allowed
            AppLog.capture.info("Preview skipped: Screen Recording permission not granted")
            return .fallback(.permissionDenied)
        }
        guard !window.isMinimized else { return .fallback(.windowMinimized) }

        evictExpired()
        if var entry = cache[window.id] {
            useCounter += 1
            entry.lastUsed = useCounter
            cache[window.id] = entry
            return .thumbnail(entry.image)
        }
        if let existing = inflight[window.id] { return await existing.value }

        let backend = backend
        let size = thumbnailSize
        let startedIn = generation
        let task = Task<WindowPreview, Never> {
            do {
                return .thumbnail(try await backend.captureThumbnail(of: window, maxPixelSize: size))
            } catch {
                // No window title in the log: titles are user content.
                AppLog.capture.info("Thumbnail capture failed; using title and icon fallback")
                return .fallback(.captureUnavailable)
            }
        }
        inflight[window.id] = task
        let result = await task.value
        inflight[window.id] = nil
        if case .thumbnail(let image) = result, running, generation == startedIn {
            store(image, for: window.id)
        }
        return result
    }

    public func clear() {
        generation += 1
        cache = [:]
    }

    public var cachedCount: Int { cache.count }
    public var cachedBytes: Int { cache.values.reduce(0) { $0 + $1.image.byteCost } }

    // MARK: - Cache

    private func evictExpired() {
        let current = now()
        cache = cache.filter { current - $0.value.capturedAt < ttl }
    }

    private func store(_ image: CapturedImage, for id: WindowID) {
        guard image.byteCost <= maxBytes else { return }
        useCounter += 1
        cache[id] = Entry(image: image, capturedAt: now(), lastUsed: useCounter)
        while cache.count > maxEntries || cachedBytes > maxBytes {
            guard let oldest = cache.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key else { break }
            cache[oldest] = nil
        }
    }
}
