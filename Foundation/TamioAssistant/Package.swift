// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "TamioAssistant",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "TamioAssistant",
            targets: ["TamioAssistant"]
        ),
        .library(
            name: "TamioAssistantUI",
            targets: ["TamioAssistantUI"]
        ),
    ],
    dependencies: [
        .package(name: "AssistantKit", path: "../../Packages/AssistantKit"),
        .package(name: "TamioModule", path: "../TamioModule"),
        .package(name: "TamioDesign", path: "../TamioDesign"),
        .package(name: "MachineStatus", path: "../MachineStatus"),
        .package(name: "MachineStatusView", path: "../MachineStatusView"),
    ],
    targets: [
        .target(
            name: "TamioAssistant",
            dependencies: [
                .product(name: "AssistantKit", package: "AssistantKit"),
                "TamioModule",
                "MachineStatus",
                "MachineStatusView",
            ]
        ),
        .target(
            name: "TamioAssistantUI",
            dependencies: [
                "TamioAssistant",
                .product(name: "AssistantUI", package: "AssistantKit"),
                "TamioModule",
                "TamioDesign",
            ]
        ),
        .testTarget(
            name: "TamioAssistantTests",
            dependencies: ["TamioAssistant", "TamioAssistantUI"]
        ),
    ]
)
