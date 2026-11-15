// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeAccountBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "ClaudeAccountBar",
            targets: ["ClaudeAccountBar"]
        )
    ],
    targets: [
        .executableTarget(
            name: "ClaudeAccountBar",
            path: "Sources/ClaudeAccountBar",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "ClaudeAccountBarTests",
            dependencies: ["ClaudeAccountBar"],
            path: "Tests/ClaudeAccountBarTests"
        )
    ]
)
