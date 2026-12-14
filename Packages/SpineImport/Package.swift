// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpineImport",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "SpineImport", targets: ["SpineImport"]),
    ],
    targets: [
        .target(
            name: "SpineImport",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "SpineImportTests",
            dependencies: ["SpineImport"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
