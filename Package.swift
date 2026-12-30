// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ipad-air2-display",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "ipad-air2-display", targets: ["IPadDisplayServer"])
    ],
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC.git", exact: "159.0.0")
    ],
    targets: [
        .target(
            name: "CGVirtualDisplayBridge",
            path: "Sources/CGVirtualDisplayBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "IPadDisplayServer",
            dependencies: [
                "CGVirtualDisplayBridge",
                .product(name: "WebRTC", package: "WebRTC")
            ],
            path: "Sources/IPadDisplayServer",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Foundation"),
                .linkedFramework("Network"),
                .linkedFramework("ScreenCaptureKit")
            ]
        ),
        .testTarget(
            name: "IPadDisplayServerTests",
            dependencies: ["IPadDisplayServer"],
            path: "Tests/IPadDisplayServerTests"
        )
    ]
)
