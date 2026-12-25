// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "CodexUsageHUD",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CodexUsageHUD", targets: ["CodexUsageHUD"])
    ],
    targets: [
        .executableTarget(name: "CodexUsageHUD"),
        .testTarget(name: "CodexUsageHUDTests", dependencies: ["CodexUsageHUD"])
    ]
)
