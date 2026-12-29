// swift-tools-version:5.10
import PackageDescription

// 外部ライブラリは使わない方針（中身をすべて自分で読めるようにするため）。
let package = Package(
    name: "Shot",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Shot", targets: ["Shot"]),
    ],
    targets: [
        // 画面を持たない中核部分（色の計算、ファイル名、注釈の型、つなぎ合わせ、端の検出）。単体テストの対象。
        .target(name: "ShotCore"),
        // メニューバーアプリ本体（AppKit / SwiftUI / ScreenCaptureKit / Vision）。
        .executableTarget(
            name: "Shot",
            dependencies: ["ShotCore"],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
        .testTarget(
            name: "ShotCoreTests",
            dependencies: ["ShotCore"]
        ),
    ]
)
