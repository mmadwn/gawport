// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "Nemu",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "nemuctl", targets: ["nemuctl"]),
        .executable(name: "NemuApp", targets: ["NemuMain"]),
    ],
    dependencies: [
        .package(url: "https://github.com/grpc/grpc-swift.git", exact: "1.24.2"),
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.28.2"),
    ],
    targets: [
        .target(name: "NemuCore", swiftSettings: strict),
        .target(name: "NemuInput", dependencies: ["NemuCore"], swiftSettings: strict),
        .target(
            name: "NemuGRPC",
            dependencies: [
                "NemuCore",
                .product(name: "GRPC", package: "grpc-swift"),
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
            ],
            swiftSettings: strict
        ),
        .executableTarget(name: "nemuctl", dependencies: ["NemuCore", "NemuGRPC", "NemuInput"], swiftSettings: strict),
        // The app is a library, so that the tests can open its real windows.
        .target(name: "NemuApp", dependencies: ["NemuCore", "NemuGRPC", "NemuInput"], swiftSettings: strict),
        .executableTarget(name: "NemuMain", dependencies: ["NemuApp"], swiftSettings: strict),
        .executableTarget(name: "NemuTests", dependencies: ["NemuApp", "NemuCore", "NemuInput", "nemuctl"], swiftSettings: strict),
    ]
)
