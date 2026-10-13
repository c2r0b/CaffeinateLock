// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CaffeinateLock",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "CaffeinateLock",
            path: "Sources/CaffeinateLock"
        )
    ]
)
