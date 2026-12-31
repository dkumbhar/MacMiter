import AppKit

/// Real displays via `NSScreen`. The first screen in `NSScreen.screens` is the primary display.
public struct SystemDisplayProvider: DisplayProviding {
    public init() {}

    public func currentDisplays() -> [DisplayDescriptor] {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return [] }
        let primaryHeight = primary.frame.height
        return screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            return DisplayDescriptor(
                id: number.uint32Value,
                frame: ScreenCoordinates.flip(screen.frame, primaryHeight: primaryHeight),
                visibleFrame: ScreenCoordinates.flip(screen.visibleFrame, primaryHeight: primaryHeight),
                scale: screen.backingScaleFactor,
                isPrimary: screen == primary
            )
        }
    }

    public func changeNotifications() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let token = UncheckedSendable(NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil
            ) { _ in continuation.yield(()) })
            continuation.onTermination = { _ in NotificationCenter.default.removeObserver(token.value) }
        }
    }
}
