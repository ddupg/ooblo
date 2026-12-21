// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OobloKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OobloCore", targets: ["OobloCore"]),
        .library(name: "OobloGitHub", targets: ["OobloGitHub"]),
    ],
    targets: [
        .target(name: "OobloCore"),
        .target(name: "OobloGitHub", dependencies: ["OobloCore"]),
        .testTarget(name: "OobloCoreTests", dependencies: ["OobloCore"]),
        .testTarget(name: "OobloGitHubTests", dependencies: ["OobloGitHub"]),
    ]
)
