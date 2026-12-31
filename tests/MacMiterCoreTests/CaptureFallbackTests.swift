import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

/// Makes a real bitmap so byte-cost accounting is exercised, not faked.
func makeTestImage(side: Int = 10) -> CapturedImage {
    let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    return CapturedImage(context.makeImage()!)
}

final class FakeCaptureBackend: CaptureBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var failure: CaptureError?
    private var delay: Duration = .zero
    private var side = 10

    var captureCount: Int { lock.withLock { count } }
    func failWith(_ error: CaptureError?) { lock.withLock { failure = error } }
    func setDelay(_ d: Duration) { lock.withLock { delay = d } }
    func setImageSide(_ s: Int) { lock.withLock { side = s } }

    func captureThumbnail(of window: WindowDescriptor, maxPixelSize: CGSize) async throws(CaptureError) -> CapturedImage {
        let (error, wait, imageSide) = lock.withLock { () -> (CaptureError?, Duration, Int) in
            count += 1
            return (failure, delay, side)
        }
        if wait > .zero { try? await Task.sleep(for: wait) }
        if let error { throw error }
        return makeTestImage(side: imageSide)
    }
}

/// Test clock that only moves when told to.
final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private let base = ContinuousClock.now
    private var offset: Duration = .zero
    func advance(_ d: Duration) { lock.withLock { offset += d } }
    func now() -> ContinuousClock.Instant { lock.withLock { base + offset } }
}

func descriptor(
    pid: pid_t = 100, title: String? = "Doc", frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
    minimized: Bool = false, id: WindowID = WindowID()
) -> WindowDescriptor {
    WindowDescriptor(
        id: id, bundleID: "com.example.a", pid: pid, title: title, frame: frame, displayID: nil,
        isMinimized: minimized, capabilities: [.focus, .move, .resize, .close]
    )
}

extension WindowPreview {
    var isThumbnail: Bool { if case .thumbnail = self { true } else { false } }
    var fallbackReason: PreviewFallbackReason? { if case .fallback(let r) = self { r } else { nil } }
}

@Suite struct CaptureFallbackTests {
    struct Setup {
        let service: CaptureService
        let backend: FakeCaptureBackend
        let checker: FakePermissionChecker
        let clock: ManualClock
    }

    private func setup(
        screenRecording: Bool = true, ttl: Duration = .seconds(3), maxBytes: Int = 1_000_000, maxEntries: Int = 16,
        running: Bool = true
    ) async -> Setup {
        let backend = FakeCaptureBackend()
        let checker = FakePermissionChecker(granted: screenRecording ? [.accessibility, .screenRecording] : [.accessibility])
        let clock = ManualClock()
        let service = CaptureService(
            backend: backend, permissions: PermissionService(checker: checker), ttl: ttl,
            maxBytes: maxBytes, maxEntries: maxEntries, now: { clock.now() }
        )
        if running { try? await service.start() }
        return Setup(service: service, backend: backend, checker: checker, clock: clock)
    }

    /// AC-09 (automated part): denied capture gives the title/icon fallback and never touches the backend.
    @Test func AC09_deniedPermissionFallsBackWithoutCapturing() async {
        let s = await setup(screenRecording: false)
        let preview = await s.service.preview(for: descriptor())
        #expect(preview.fallbackReason == .permissionDenied)
        #expect(s.backend.captureCount == 0)
        #expect(s.checker.promptRequests.isEmpty) // never prompts on its own
    }

    /// AC-09 (automated part): thumbnails appear only after consent, without restarting anything.
    @Test func AC09_thumbnailsAppearOnlyAfterGrant() async {
        let s = await setup(screenRecording: false)
        let window = descriptor()
        #expect(await s.service.preview(for: window).fallbackReason == .permissionDenied)
        s.checker.grant(.screenRecording)
        #expect(await s.service.preview(for: window).isThumbnail)
        #expect(s.backend.captureCount == 1)
    }

    @Test func revokingPermissionDropsCachedThumbnails() async {
        let s = await setup()
        let window = descriptor()
        #expect(await s.service.preview(for: window).isThumbnail)
        #expect(await s.service.cachedCount == 1)
        s.checker.revoke(.screenRecording)
        #expect(await s.service.preview(for: window).fallbackReason == .permissionDenied)
        #expect(await s.service.cachedCount == 0)
        #expect(await s.service.cachedBytes == 0)
    }

    @Test func cacheHitAvoidsASecondCapture() async {
        let s = await setup()
        let window = descriptor()
        _ = await s.service.preview(for: window)
        #expect(await s.service.preview(for: window).isThumbnail)
        #expect(s.backend.captureCount == 1)
    }

    @Test func entriesExpireAfterTheTTL() async {
        let s = await setup(ttl: .seconds(3))
        let window = descriptor()
        _ = await s.service.preview(for: window)
        s.clock.advance(.seconds(2))
        _ = await s.service.preview(for: window)
        #expect(s.backend.captureCount == 1)
        s.clock.advance(.seconds(2)) // 4 s since capture
        _ = await s.service.preview(for: window)
        #expect(s.backend.captureCount == 2)
    }

    @Test func memoryCapEvictsLeastRecentlyUsed() async {
        // Each 100x100 RGBA image costs 40,000 bytes; the cap fits two.
        let s = await setup(maxBytes: 100_000)
        s.backend.setImageSide(100)
        let a = descriptor(id: WindowID()), b = descriptor(id: WindowID()), c = descriptor(id: WindowID())
        _ = await s.service.preview(for: a)
        _ = await s.service.preview(for: b)
        _ = await s.service.preview(for: a) // touch a, so b is the least recently used
        _ = await s.service.preview(for: c)
        #expect(await s.service.cachedCount == 2)
        #expect(await s.service.cachedBytes <= 100_000)
        let before = s.backend.captureCount
        _ = await s.service.preview(for: a)
        #expect(s.backend.captureCount == before) // a survived
        _ = await s.service.preview(for: b)
        #expect(s.backend.captureCount == before + 1) // b was evicted
    }

    @Test func entryCountCapIsEnforced() async {
        let s = await setup(maxEntries: 2)
        for _ in 0..<5 { _ = await s.service.preview(for: descriptor(id: WindowID())) }
        #expect(await s.service.cachedCount == 2)
    }

    @Test func anImageLargerThanTheWholeCapIsReturnedButNotCached() async {
        let s = await setup(maxBytes: 1_000)
        s.backend.setImageSide(100)
        #expect(await s.service.preview(for: descriptor()).isThumbnail)
        #expect(await s.service.cachedCount == 0)
    }

    @Test func minimizedWindowsUseTheFallback() async {
        let s = await setup()
        #expect(await s.service.preview(for: descriptor(minimized: true)).fallbackReason == .windowMinimized)
        #expect(s.backend.captureCount == 0)
    }

    @Test func backendFailureFallsBackAndIsNotCached() async {
        let s = await setup()
        s.backend.failWith(.windowNotFound)
        let window = descriptor()
        #expect(await s.service.preview(for: window).fallbackReason == .captureUnavailable)
        #expect(await s.service.cachedCount == 0)
        s.backend.failWith(nil)
        #expect(await s.service.preview(for: window).isThumbnail) // a later request retries
    }

    @Test func stoppedModuleNeverCapturesAndStopClearsTheCache() async {
        let s = await setup(running: false)
        #expect(await s.service.preview(for: descriptor()).fallbackReason == .featureDisabled)
        #expect(s.backend.captureCount == 0)

        try? await s.service.start()
        _ = await s.service.preview(for: descriptor())
        #expect(await s.service.cachedCount == 1)
        await s.service.stop()
        #expect(await s.service.cachedCount == 0)
        #expect(await s.service.preview(for: descriptor()).fallbackReason == .featureDisabled)
    }

    @Test func simultaneousRequestsForOneWindowShareOneCapture() async {
        let s = await setup()
        s.backend.setDelay(.milliseconds(50))
        let window = descriptor()
        async let first = s.service.preview(for: window)
        async let second = s.service.preview(for: window)
        let results = await [first, second]
        #expect(results.allSatisfy { $0.isThumbnail })
        #expect(s.backend.captureCount == 1)
    }

    @Test func aStopDuringCaptureDoesNotLeaveAnImageCached() async {
        let s = await setup()
        s.backend.setDelay(.milliseconds(80))
        let window = descriptor()
        async let pending = s.service.preview(for: window)
        try? await Task.sleep(for: .milliseconds(20))
        await s.service.stop()
        _ = await pending
        #expect(await s.service.cachedCount == 0)
    }

    @Test func serviceIsThePreviewsModule() {
        let backend = FakeCaptureBackend()
        let service = CaptureService(backend: backend, permissions: allGrantedPermissions())
        #expect(service.id == .previews)
    }
}

@Suite struct WindowMatcherTests {
    private func candidate(
        _ id: UInt32, pid: pid_t = 100, title: String? = "Doc",
        frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600)
    ) -> CaptureCandidate {
        CaptureCandidate(windowID: id, pid: pid, title: title, frame: frame)
    }

    @Test func matchesSamePidAndFrame() {
        #expect(WindowMatcher.bestMatch(for: descriptor(), in: [candidate(7)]) == 7)
    }

    @Test func otherAppsWindowsNeverMatchEvenWithTheSameFrame() {
        #expect(WindowMatcher.bestMatch(for: descriptor(), in: [candidate(7, pid: 999)]) == nil)
    }

    @Test func frameOutsideToleranceDoesNotMatch() {
        let far = candidate(7, frame: CGRect(x: 100, y: 100, width: 900, height: 600))
        #expect(WindowMatcher.bestMatch(for: descriptor(), in: [far]) == nil)
    }

    @Test func smallFrameDifferenceWithinToleranceMatches() {
        let near = candidate(7, frame: CGRect(x: 102, y: 99, width: 800, height: 601))
        #expect(WindowMatcher.bestMatch(for: descriptor(), in: [near]) == 7)
    }

    @Test func equalTitleBreaksATieBetweenIdenticalFrames() {
        let candidates = [candidate(1, title: "Other"), candidate(2, title: "Doc")]
        #expect(WindowMatcher.bestMatch(for: descriptor(title: "Doc"), in: candidates) == 2)
    }

    @Test func closestFrameWinsWhenTitlesDoNotHelp() {
        let candidates = [
            candidate(1, title: nil, frame: CGRect(x: 104, y: 100, width: 800, height: 600)),
            candidate(2, title: nil, frame: CGRect(x: 101, y: 100, width: 800, height: 600)),
        ]
        #expect(WindowMatcher.bestMatch(for: descriptor(title: nil), in: candidates) == 2)
    }

    @Test func noCandidatesMeansNoMatch() {
        #expect(WindowMatcher.bestMatch(for: descriptor(), in: []) == nil)
    }

    @Test func preferredMatchPrefersOnScreenThenFallsBackToOffScreen() {
        let on = [candidate(1, title: "Other", frame: CGRect(x: 102, y: 100, width: 800, height: 600))]
        let off = [candidate(2, title: "Doc", frame: CGRect(x: 100, y: 100, width: 800, height: 600))]
        #expect(WindowMatcher.preferredMatch(for: descriptor(), onScreen: on, offScreen: off) == 1)
        #expect(WindowMatcher.preferredMatch(for: descriptor(), onScreen: [], offScreen: off) == 2)
    }
}

@Suite struct ThumbnailSizingTests {
    @Test func scalesDownKeepingAspectAndNeverUp() {
        #expect(ScreenCaptureKitBackend.fit(CGSize(width: 1920, height: 1080), within: CGSize(width: 480, height: 300))
            == CGSize(width: 480, height: 270))
        #expect(ScreenCaptureKitBackend.fit(CGSize(width: 200, height: 100), within: CGSize(width: 480, height: 300))
            == CGSize(width: 200, height: 100))
    }

    @Test func degenerateSizesStillYieldAValidImageSize() {
        #expect(ScreenCaptureKitBackend.fit(.zero, within: CGSize(width: 480, height: 300)) == CGSize(width: 1, height: 1))
    }
}
