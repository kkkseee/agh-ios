// swift-tools-version:5.9
import PackageDescription

// KSPlayer 2.3.4 — исходники лежат в репозитории (Packages/KSPlayer), потому что
// оригинальный пакет собирает свои таргеты с `-experimental-package-interface-load`,
// а SwiftPM не разрешает зависимости с unsafe build flags. Манифест здесь свой,
// без запрещённых флагов; FFmpegKit (готовые xcframework от того же автора) тянется
// обычной SPM-зависимостью на этапе сборки.
let package = Package(
    name: "KSPlayer",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "KSPlayer",
            targets: ["KSPlayer"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/kingslay/FFmpegKit.git", from: "6.1.3"),
    ],
    targets: [
        .target(
            name: "KSPlayer",
            dependencies: [
                "DisplayCriteria",
                .product(name: "FFmpegKit", package: "FFmpegKit"),
                .product(name: "Libavcodec", package: "FFmpegKit"),
                .product(name: "Libavfilter", package: "FFmpegKit"),
                .product(name: "Libavformat", package: "FFmpegKit"),
                .product(name: "Libavutil", package: "FFmpegKit"),
            ],
            resources: [
                .process("Metal/Shaders.metal"),
            ]
        ),
        .target(
            name: "DisplayCriteria"
        ),
    ]
)
