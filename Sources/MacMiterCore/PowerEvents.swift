import AppKit
import Foundation

public enum PowerEvent: Equatable, Sendable {
    case willSleep
    case didWake
}

/// Platform adapter for system sleep/wake notifications (mockable).
public protocol PowerProviding: Sendable {
    func events() -> AsyncStream<PowerEvent>
}

/// Real notifications from `NSWorkspace` (public API, no permission needed).
public struct SystemPowerProvider: PowerProviding {
    public init() {}

    public func events() -> AsyncStream<PowerEvent> {
        AsyncStream { continuation in
            let center = NSWorkspace.shared.notificationCenter
            let tokens = [
                center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { _ in
                    continuation.yield(.willSleep)
                },
                center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in
                    continuation.yield(.didWake)
                },
            ].map(UncheckedSendable.init)
            continuation.onTermination = { _ in for token in tokens { center.removeObserver(token.value) } }
        }
    }
}

/// Makes sleep/wake safe for every module at once (AC-16). On sleep it stops all modules, so every hotkey,
/// listener and lease is released. On wake it re-reads the display topology, then starts the enabled
/// modules again through `ModuleManager`, which starts each exactly once. It owns one subscription and
/// handles events in order.
public actor SleepWakeCoordinator {
    private let power: any PowerProviding
    private let modules: ModuleManager
    private let displays: DisplayRegistry
    private var task: Task<Void, Never>?

    public init(power: any PowerProviding, modules: ModuleManager, displays: DisplayRegistry) {
        self.power = power
        self.modules = modules
        self.displays = displays
    }

    public func start() {
        guard task == nil else { return }
        let events = power.events()
        task = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                await self.handle(event)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    private func handle(_ event: PowerEvent) async {
        switch event {
        case .willSleep:
            AppLog.modules.info("System will sleep; stopping modules")
            await modules.suspend()
        case .didWake:
            AppLog.modules.info("System woke; restoring modules")
            // Displays may have changed while asleep; windows are re-enumerated when modules restart.
            await displays.refresh()
            await modules.resume()
        }
    }
}
