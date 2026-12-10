// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "TranslatorType",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "TranslatorTypeContracts",
            targets: ["TranslatorTypeContracts"]
        ),
        .library(
            name: "TranslatorTypeCore",
            targets: ["TranslatorTypeCore"]
        ),
        .library(
            name: "TranslatorTypeUI",
            targets: ["TranslatorTypeUI"]
        ),
        .executable(
            name: "TranslatorTypeApp",
            targets: ["TranslatorTypeApp"]
        ),
    ],
    targets: [
        .target(
            name: "TranslatorTypeContracts"
        ),
        .target(
            name: "TranslatorTypeCore",
            dependencies: ["TranslatorTypeContracts"]
        ),
        .target(
            name: "TranslatorTypeUI",
            dependencies: ["TranslatorTypeContracts"]
        ),
        .executableTarget(
            name: "TranslatorTypeApp",
            dependencies: [
                "TranslatorTypeContracts",
                "TranslatorTypeCore",
                "TranslatorTypeUI",
            ]
        ),
    ]
)
