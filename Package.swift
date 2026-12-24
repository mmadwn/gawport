// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "Gawport",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "gawport", targets: ["gawport"]),
        .executable(name: "GawportApp", targets: ["GawportMain"]),
    ],
    dependencies: [
        .package(url: "https://github.com/grpc/grpc-swift.git", exact: "1.24.2"),
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.28.2"),
    ],
    targets: [
        .target(name: "GawportCore", swiftSettings: strict),
        .target(name: "GawportInput", dependencies: ["GawportCore"], swiftSettings: strict),
        .target(
            name: "GawportGRPC",
            dependencies: [
                "GawportCore",
                .product(name: "GRPC", package: "grpc-swift"),
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
            ],
            swiftSettings: strict
        ),
        .executableTarget(name: "gawport", dependencies: ["GawportCore", "GawportGRPC", "GawportInput"], swiftSettings: strict),
        // The app is a library, so that the tests can open its real windows.
        .target(name: "GawportApp", dependencies: ["GawportCore", "GawportGRPC", "GawportInput"], swiftSettings: strict),
        .executableTarget(name: "GawportMain", dependencies: ["GawportApp"], swiftSettings: strict),
        // Pictures of every screen, for reviews. Not part of the app.
        .executableTarget(name: "GawportGallery", dependencies: ["GawportApp", "GawportCore", "GawportInput"], swiftSettings: strict),
        .executableTarget(name: "GawportTests", dependencies: ["GawportApp", "GawportCore", "GawportGRPC", "GawportInput", "gawport"], swiftSettings: strict),
    ]
)
