// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ConsoleDemo",
    platforms: [
        .macOS(.v10_15),
    ],
    dependencies: [
        .package(path: "../../"),
    ],
    targets: [
        .executableTarget(
            name: "ConsoleDemo",
            dependencies: [
                .product(name: "MediaHTTPCache", package: "MediaHTTPCache"),
            ]
        ),
    ]
)
