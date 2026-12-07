// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "DroidMirror",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DroidMirror",
            path: "Sources/DroidMirror",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("VideoToolbox"),
            ]
        )
    ]
)
