// swift-tools-version:5.9
// Tylko do testu logiki (swift test w GitHub Actions). Aplikację buduje project.yml.
import PackageDescription

let package = Package(
    name: "StopScroll",
    targets: [
        .target(name: "Core", path: "App/Core"),
        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests"),
    ]
)
