// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LecternKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LecternKit", targets: ["LecternKit"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0")
    ],
    targets: [
        .target(
            name: "LecternKit",
            dependencies: [.product(name: "Markdown", package: "swift-markdown")],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "LecternKitTests",
            dependencies: ["LecternKit"],
            exclude: ["Golden"]
        )
    ]
)
