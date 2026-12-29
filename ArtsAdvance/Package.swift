// swift-tools-version:5.9
// アーツX アドバンス（iPad 司令塔）の通信・モード部品と画面。artsx 本体から依存する。
import PackageDescription

let package = Package(
    name: "ArtsAdvance",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "ArtsAdvance", targets: ["ArtsAdvance"]),
        // iPad 司令塔の画面（SwiftUI）。Linux では中身が空になる（全部 #if canImport(SwiftUI)）。
        .library(name: "ArtsAdvanceUI", targets: ["ArtsAdvanceUI"]),
    ],
    dependencies: [
        // 平面直角・基準点・補正は SurveyCore の既存の型を使う。SurveyCore は ArtsAdvance に依存しないので循環しない。
        .package(path: "../SurveyCore"),
    ],
    targets: [
        .target(
            name: "ArtsAdvance",
            dependencies: [
                .product(name: "SurveyCore", package: "SurveyCore"),
            ]
        ),
        .target(
            name: "ArtsAdvanceUI",
            dependencies: [
                "ArtsAdvance",
                .product(name: "SurveyCore", package: "SurveyCore"),
            ]
        ),
        .testTarget(
            name: "ArtsAdvanceTests",
            dependencies: [
                "ArtsAdvance",
                .product(name: "SurveyCore", package: "SurveyCore"),
            ],
            exclude: ["Fixtures"]
        ),
    ]
)
