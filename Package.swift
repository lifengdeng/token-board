// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TokenBoard",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "TokenBoardCore", targets: ["TokenBoardCore"]),
        .executable(name: "TokenBoard", targets: ["TokenBoard"]),
        .executable(name: "TokenBoardTests", targets: ["TokenBoardTests"])
    ],
    targets: [
        .target(
            name: "TokenBoardCore",
            path: "Sources/TokenBoardCore",
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "TokenBoard",
            dependencies: ["TokenBoardCore"],
            path: "Sources/TokenBoardApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Security"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "TokenBoardTests",
            dependencies: ["TokenBoardCore"],
            path: "Tests/TokenBoardTests"
        )
    ]
)
