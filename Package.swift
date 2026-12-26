// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EZuninstall",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "EZuninstall", targets: ["EZuninstall"])
    ],
    targets: [
        .executableTarget(
            name: "EZuninstall",
            path: "Sources/EZuninstall"
        ),
        .testTarget(
            name: "EZuninstallTests",
            dependencies: ["EZuninstall"],
            path: "Tests/EZuninstallTests"
        )
    ],
    swiftLanguageVersions: [.v5]
)
