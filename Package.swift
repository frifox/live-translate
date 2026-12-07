// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "live-translate",
    platforms: [.macOS(.v14)],
    targets: [
        // Everything but the UI: the engine and adapter interfaces, the Python
        // worker protocol, audio devices.
        .target(name: "LiveTranslateKit"),
        .executableTarget(name: "LiveTranslate", dependencies: ["LiveTranslateKit"]),
        .testTarget(name: "LiveTranslateKitTests", dependencies: ["LiveTranslateKit"]),
    ]
)
