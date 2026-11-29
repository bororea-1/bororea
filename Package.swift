// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BororeaHalo",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "BororeaHalo",
            path: "Sources/BororeaHalo",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
