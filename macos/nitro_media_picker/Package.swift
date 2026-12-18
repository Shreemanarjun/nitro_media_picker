// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "nitro_media_picker",
    platforms: [.macOS(.v10_15)],
    products: [
        .library(name: "nitro-media-picker", targets: ["nitro_media_picker"]),
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
    ],
    targets: [
        // C/C++ bridge — SPM requires Swift and C++ in separate targets.
        // nitro headers (nitro.h, dart_api_dl.h …) are copied into include/
        // by `nitrogen link`, so no extra header search path is needed.
        .target(
            name: "NitroMediaPickerCpp",
            path: "Sources/NitroMediaPickerCpp",
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("include"),
                .unsafeFlags(["-std=c++17"])
            ]
        ),
        // Swift implementation + generated bridge.
        .target(
            name: "nitro_media_picker",
            dependencies: [
                "NitroMediaPickerCpp",
                .product(name: "FlutterFramework", package: "FlutterFramework"),
            ],
            path: "Sources/NitroMediaPicker"
        ),
    ]
)
