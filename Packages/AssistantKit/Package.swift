// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AssistantKit",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "AssistantKit",
            targets: ["AssistantKit"]
        ),
        .library(
            name: "AssistantUI",
            targets: ["AssistantUI"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/Lakr233/MarkdownView.git", from: "4.9.1"),
    ],
    targets: [
        .target(
            name: "AssistantKit",
            resources: [
                .process("Resources"),
            ]
        ),
        .target(
            name: "AssistantUI",
            dependencies: [
                "AssistantKit",
                .product(name: "MarkdownView", package: "MarkdownView"),
                .product(name: "MarkdownParser", package: "MarkdownView"),
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "AssistantKitTests",
            dependencies: ["AssistantKit", "AssistantUI"]
        ),
    ]
)
