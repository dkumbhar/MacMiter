// swift-tools-version:6.2
import PackageDescription

// Test sources live in `tests/` (lowercase) because that directory already holds
// ACCEPTANCE_CASES.md and macOS volumes are case-insensitive by default.
let package = Package(
    name: "MacMiter",
    platforms: [.macOS("14.0")],
    products: [
        .library(name: "MacMiterCore", targets: ["MacMiterCore"]),
        .executable(name: "MacMiterApp", targets: ["MacMiterApp"]),
    ],
    targets: [
        .target(name: "MacMiterCore", path: "Sources/MacMiterCore"),
        .executableTarget(
            name: "MacMiterApp",
            dependencies: ["MacMiterCore"],
            path: "Sources/MacMiterApp",
            resources: [.copy("Resources/FeatureIcons")]
        ),
        .testTarget(
            name: "MacMiterCoreTests",
            dependencies: ["MacMiterCore"],
            path: "tests/MacMiterCoreTests"
        ),
        // The app target is an executable; SwiftPM lets tests import it with `@testable`, so view models and
        // views are tested without moving them into a separate library.
        .testTarget(
            name: "MacMiterAppTests",
            dependencies: ["MacMiterApp", "MacMiterCore"],
            path: "tests/MacMiterAppTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
