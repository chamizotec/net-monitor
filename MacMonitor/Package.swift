// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MacMonitor",
            swiftSettings: [
                // APIs como Process/Pipe ainda não são Sendable; o modo v5
                // evita erros de concorrência estrita sem perder o Swift 6.3.
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
