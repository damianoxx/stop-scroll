// swift-tools-version:5.9
// Tylko do testów (swift test w GitHub Actions): logika, WebKit i żywe strony. Aplikację buduje project.yml.
import PackageDescription

let package = Package(
    name: "StopScroll",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "Core", path: "App/Core"),
        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests",
                    exclude: ["page-test.html"]),
    ]
)
