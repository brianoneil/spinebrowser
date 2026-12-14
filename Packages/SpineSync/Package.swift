// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpineSync",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "SpineSync", targets: ["SpineSync"]),
    ],
    targets: [
        .target(name: "SpineSync", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SpineSyncTests", dependencies: ["SpineSync"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
