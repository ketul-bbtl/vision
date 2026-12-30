// swift-tools-version: 6.0

import PackageDescription

// Google's MediaPipe, only the parts its Text-to-Speech task needs.
//
// The files, versions and checksums are those of Google's own package, release 1.2.3:
// https://github.com/google-ai-edge/mediapipe/blob/v1.2.3/Package.swift
// Taking them directly avoids a 600 MB repository and the parts for video and text.
//
// Do not raise the version with Xcode 26.2. Releases 1.3.0 and later are built with Swift 6.4,
// and Swift 6.2 cannot read them. All three files must be of the same release.
let release = "https://dl.google.com/cpdc/20261111-125016"

let package = Package(
    name: "MediaPipeVoice",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "MediaPipeVoice", targets: ["MediaPipeVoice"]),
    ],
    targets: [
        .target(
            name: "MediaPipeVoice",
            dependencies: ["MediaPipeTasksCommonBinary", "MediaPipeTaskGraphsBinary", "MediaPipeTasksAudio"],
            resources: [.copy("PrivacyInfo.xcprivacy")],
            linkerSettings: [
                // As in Google's package: the voice models register themselves when the app
                // starts, and the linker would otherwise leave that code out.
                .unsafeFlags(["-Xlinker", "-all_load"]),
                .linkedLibrary("c++"),
                .linkedLibrary("sqlite3"),
                .linkedFramework("Accelerate"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("QuartzCore"),
            ]
        ),
        .binaryTarget(
            name: "MediaPipeTasksCommonBinary",
            url: "\(release)/MediaPipeTasksCommon-1.2.3.xcframework.zip",
            checksum: "39990d7ff26dedeef5e0f43e7a8656ead9219b52133ae390af5e9ffcfa208b1f"
        ),
        .binaryTarget(
            name: "MediaPipeTaskGraphsBinary",
            url: "\(release)/MediaPipeTaskGraphs-1.2.3.xcframework.zip",
            checksum: "706d2c894767e281ac5c02c27f1f4bba3c1f88b25a1a0ef51d134685ae30e05c"
        ),
        .binaryTarget(
            name: "MediaPipeTasksAudio",
            url: "\(release)/MediaPipeTasksAudio-1.2.3.xcframework.zip",
            checksum: "24a7f786093ad3ed0c367ce1767e9357a0fb232168817247d4571c322548e2f9"
        ),
    ]
)
