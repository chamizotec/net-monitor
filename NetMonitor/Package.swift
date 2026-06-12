// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NetMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "NetMonitor",
            swiftSettings: [
                // APIs como Process/Pipe ainda não são Sendable; o modo v5
                // evita erros de concorrência estrita sem perder o Swift 6.3.
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
