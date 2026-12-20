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
    targets: [
        .target(name: "ArtsAdvance"),
        .target(name: "ArtsAdvanceUI", dependencies: ["ArtsAdvance"]),
        .testTarget(name: "ArtsAdvanceTests", dependencies: ["ArtsAdvance"], exclude: ["Fixtures"]),
    ]
)
