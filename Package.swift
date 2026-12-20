// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "SonyANC",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .library(
            name: "SonyMDRProtocol",
            targets: ["SonyMDRProtocol"]
        ),
        .library(
            name: "SonyANCCore",
            targets: ["SonyANCCore"]
        ),
        .executable(
            name: "SonyANC",
            targets: ["SonyANC"]
        )
    ],
    targets: [
        .target(
            name: "SonyMDRProtocol",
            path: "Sources/SonyMDRProtocol"
        ),
        .target(
            name: "SonyANCCore",
            dependencies: ["SonyMDRProtocol"],
            path: "Sources/SonyANCCore",
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "SonyANC",
            dependencies: ["SonyANCCore", "SonyMDRProtocol"],
            path: "Sources/SonyANC",
            linkerSettings: [
                .linkedFramework("Cocoa"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "SonyANCTestRunner",
            dependencies: ["SonyMDRProtocol", "SonyANCCore"],
            path: "Tests/SonyANCTestRunner"
        )
    ]
)
