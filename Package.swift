// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Terminal",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "Terminal",
            targets: ["Terminal"]
        ),
        .library(
            name: "TerminalStructuredContent",
            targets: ["TerminalStructuredContent"]
        ),
        .library(
            name: "TerminalReporting",
            targets: ["TerminalReporting"]
        ),
        .library(
            name: "TerminalGraph",
            targets: ["TerminalGraph"]
        ),
        .library(
            name: "TerminalGhostty",
            targets: ["TerminalGhostty"]
        ),
        .library(
            name: "SurfaceTerminal",
            targets: ["SurfaceTerminal"]
        ),
        .executable(
            name: "diffpreview",
            targets: ["TerminalDifferencePreview"]
        ),
        .executable(
            name: "graphpreview",
            targets: ["TerminalGraphPreview"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/swift-lco/ANSI", branch: "master"),
        .package(url: "https://github.com/swift-lco/Difference", branch: "master"),
        .package(url: "https://github.com/swift-langs/Tokens", branch: "master"),
        .package(url: "https://github.com/swift-lco/Strings", branch: "master"),
        .package(url: "https://github.com/swift-dsl/DSL", branch: "master"),
        .package(url: "https://github.com/swift-lco/Primitives.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Reporting.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Search.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Math.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Clipboard", branch: "master"),
        .package(url: "https://github.com/swift-lco/Surface.git", branch: "master"),
    ],
    targets: [
        .binaryTarget(
            name: "GhosttyVt",
            url: "https://release.files.ghostty.org/libghostty-vt/1.0.1/ghostty-vt-1.0.1.xcframework.zip",
            checksum: "c0f9631277f726154c8f521954d17cdc41aac4626fc0df8cf925a19ee58e829b"
        ),
        .target(
            name: "TerminalGhostty",
            dependencies: ["GhosttyVt"]
        ),
        .target(
            name: "Terminal",
            dependencies: [
                .product(name: "ANSI", package: "ANSI"),
                .product(name: "Difference", package: "Difference"),
                .product(name: "Tokens", package: "Tokens"),
                .product(name: "Primitives", package: "Primitives"),
                .product(name: "Strings", package: "Strings"),
                .product(name: "Clipboard", package: "Clipboard"),
                .product(name: "Surface", package: "Surface"),
            ],
        ),
        .target(
            name: "SurfaceTerminal",
            dependencies: [
                "Terminal",
                .product(name: "Surface", package: "Surface"),
            ]
        ),
        .target(
            name: "TerminalStructuredContent",
            dependencies: [
                "Terminal",
                .product(
                    name: "DSL",
                    package: "DSL"
                ),
            ]
        ),
        .target(
            name: "TerminalGraph",
            dependencies: [
                "Terminal",
                .product(name: "Primitives", package: "Primitives"),
            ]
        ),
        .target(
            name: "TerminalReporting",
            dependencies: [
                "Terminal",
                "TerminalStructuredContent",
                "TerminalGraph",
                .product(name: "Primitives", package: "Primitives"),
                .product(name: "Reporting", package: "Reporting"),
                .product(name: "Search", package: "Search"),
                .product(name: "Math", package: "Math"),
            ]
        ),
        .executableTarget(
            name: "TerminalGraphPreview",
            dependencies: [
                "Terminal",
                "TerminalGraph",
                .product(name: "Primitives", package: "Primitives"),
            ]
        ),
        .executableTarget(
            name: "TerminalDifferencePreview",
            dependencies: [
                "Terminal",
                .product(name: "Difference", package: "Difference")
            ]
        ),
    ]
)
