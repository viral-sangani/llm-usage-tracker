// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TokenMaxxx",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "TokenMaxxx", targets: ["TokenMaxxx"])
    ],
    targets: [
        .executableTarget(
            name: "TokenMaxxx",
            path: "Sources/TokenMaxxx",
            resources: [.copy("Connectors"), .copy("Logos")]
        ),
        .testTarget(
            name: "TokenMaxxxTests",
            dependencies: ["TokenMaxxx"],
            path: "Tests/TokenMaxxxTests"
        )
    ]
)
