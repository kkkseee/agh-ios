// swift-tools-version:5.9
//
// RoyalVNCKit — современный Swift-клиент VNC/RFB (MIT, https://github.com/royalapplications/royalvnc).
//
// Копия исходников внутри репозитория agh-ios: оригинальный Package.swift объявляет
// `.unsafeFlags(["-enable-library-evolution"])` и динамическую библиотеку, а SwiftPM
// отказывается подключать удалённый пакет с unsafe build flags. Для встраивания в
// приложение достаточно статической библиотеки, поэтому здесь флаги убраны, а демо-таргеты
// (macOS/Windows) не копировались.

import PackageDescription

let package = Package(
    name: "RoyalVNCKit",

    platforms: [
        .macOS(.v11),
        .iOS(.v15),
        .macCatalyst(.v15),
        .tvOS(.v15),
        .visionOS(.v1)
    ],

    products: [
        .library(name: "RoyalVNCKit", targets: ["RoyalVNCKit"])
    ],

    dependencies: [
        .package(url: "https://github.com/krzyzanowskim/CryptoSwift.git", from: "1.9.0")
    ],

    targets: [
        .target(name: "RoyalVNCKitC"),

        .target(name: "d3des"),

        .target(name: "Z", linkerSettings: [
            .linkedLibrary("z")
        ]),

        .target(
            name: "RoyalVNCKit",
            dependencies: [
                "RoyalVNCKitC",
                "d3des",
                "Z",
                "CryptoSwift"
            ]
        )
    ]
)
