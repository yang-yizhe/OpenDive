// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OpenDive",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "OpenDiveKit", targets: ["OpenDiveKit"]),
        .executable(name: "OpenDive", targets: ["OpenDiveLauncher"]),
        .executable(name: "OpenDiveSelfTest", targets: ["OpenDiveSelfTest"]),
        .executable(name: "OpenDiveDebug", targets: ["OpenDiveDebug"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            exact: "0.18.7",
            traits: ["TTS"]
        ),
        .package(
            url: "https://github.com/openclaw/AXorcist.git",
            exact: "0.2.5"
        ),
    ],
    targets: [
        .target(
            name: "OpenDiveKit",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "AXorcist", package: "AXorcist"),
            ],
            path: ".",
            exclude: [
                "Resources/Info.plist",
                "Resources/OpenDive.entitlements",
                "Resources/AppIcon.icns",
                "Sources",
                "Tests",
                "Tools",
                "scripts",
                "XcodeSupport",
                "OpenDive.xcodeproj",
                "project.yml",
                "README.md",
                "README.zh-CN.md",
                "CHANGELOG.md",
                "CONTRIBUTING.md",
                "PRIVACY.md",
                "PRIVACY.zh-CN.md",
                "SECURITY.md",
                "LICENSE",
                "THIRD_PARTY_LICENSES.md",
                "docs",
                "build",
                "dist",
            ],
            sources: ["App", "Core", "Modules"],
            resources: [
                .copy("Resources/Prompts"),
            ]
        ),
        .executableTarget(
            name: "OpenDiveLauncher",
            dependencies: ["OpenDiveKit"],
            path: "Sources/OpenDiveLauncher"
        ),
        .executableTarget(
            name: "OpenDiveSelfTest",
            dependencies: ["OpenDiveKit"],
            path: "Tests/OpenDiveTests"
        ),
        .executableTarget(
            name: "OpenDiveDebug",
            dependencies: ["OpenDiveKit"],
            path: "Tools/ExecutorDebug"
        ),
    ],
    swiftLanguageModes: [.v6]
)
