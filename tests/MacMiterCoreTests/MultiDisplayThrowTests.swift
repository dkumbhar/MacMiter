import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

@Suite struct MultiDisplayThrowTests {
    @Test func proportionalFramePreservesHalfWidthAcrossDifferentDisplaySizes() {
        let display1Vis = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let display2Vis = CGRect(x: 1440, y: 0, width: 2560, height: 1440)

        // Left half on display 1: x=0, y=25, w=720, h=875 (50% width, 100% height)
        let leftHalf1 = CGRect(x: 0, y: 25, width: 720, height: 875)

        let thrownTo2 = SnapGeometry.proportionalFrame(for: leftHalf1, from: display1Vis, to: display2Vis, scale: 2)

        #expect(thrownTo2.minX == 1440.0)
        #expect(thrownTo2.minY == 0.0)
        #expect(thrownTo2.width == 1280.0) // 50% of 2560
        #expect(thrownTo2.height == 1440.0) // 100% of 1440
        #expect(display2Vis.contains(thrownTo2))
    }

    @Test func proportionalFramePreservesCenteredWindowProportions() {
        let display1Vis = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let display2Vis = CGRect(x: 1920, y: 0, width: 3840, height: 2160)

        // Window centered taking 80% width and 80% height on Display 1
        let center1 = CGRect(x: 192, y: 108, width: 1536, height: 864)

        let thrownTo2 = SnapGeometry.proportionalFrame(for: center1, from: display1Vis, to: display2Vis, scale: 2)

        #expect(thrownTo2.minX == 2304.0)
        #expect(thrownTo2.minY == 216.0)
        #expect(thrownTo2.width == 3072.0) // 80% of 3840
        #expect(thrownTo2.height == 1728.0) // 80% of 2160
        #expect(display2Vis.contains(thrownTo2))
    }

    @Test func multiDisplayThrowCyclesForwardAndBackward() async {
        let f = await WindowFixture()
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.app")])
        // Window on Display 1 (visible: 0, 25, 1440, 875)
        let initialFrame = CGRect(x: 0, y: 25, width: 720, height: 875)
        f.source.setWindows(100, [RawWindow(
            token: WindowToken(pid: 100, serial: 1),
            title: "Test",
            frame: initialFrame,
            isMinimized: false,
            isEligible: true,
            capabilities: [.move, .resize, .focus, .close]
        )])
        await f.registry.retain()
        let id = await f.registry.snapshot().first!.id
        let mutator = FakeWindowMutator()
        let service = WindowActionService(
            registry: f.registry,
            displays: f.displays,
            permissions: f.permissions,
            mutator: mutator
        )

        // Throw to Next Display (Display 2: visible 1440, 25, 2560, 1415)
        #expect(await service.perform(.moveToNextDisplay, on: id) == .success)
        guard case .setFrame(let onDisplay2, _)? = mutator.calls.last else {
            Issue.record("No setFrame for next display")
            return
        }
        #expect(onDisplay2.minX >= 1440.0)
        #expect(onDisplay2.width == 1280.0) // 50% width on Display 2

        // Update fixture frame
        f.source.setWindows(100, [RawWindow(
            token: WindowToken(pid: 100, serial: 1),
            title: "Test",
            frame: onDisplay2,
            isMinimized: false,
            isEligible: true,
            capabilities: [.move, .resize, .focus, .close]
        )])
        f.source.emit(.windowsChanged(100))
        _ = await waitUntil { (await f.registry.resolve(id))?.descriptor.frame == onDisplay2 }

        // Throw to Previous Display (wraps back to Display 1)
        #expect(await service.perform(.moveToPreviousDisplay, on: id) == .success)
        guard case .setFrame(let backOnDisplay1, _)? = mutator.calls.last else {
            Issue.record("No setFrame for previous display")
            return
        }
        #expect(backOnDisplay1.minX == 0.0)
        #expect(backOnDisplay1.width == 720.0)
    }
}
