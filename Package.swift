// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Paypercut",
    // English is the source language; the sheet is localized into 17 more (Resources/*.lproj).
    defaultLocalization: "en",
    // iOS is the shipping platform; macOS is included so the pure-Swift core builds/tests with
    // `swift build` on a Mac (the Apple Pay / SwiftUI / tokenization layers are iOS-only, guarded).
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "Paypercut", targets: ["Paypercut"]),
    ],
    dependencies: [
        // On-device card + Apple Pay tokenization. iOS-only, so it is linked only for iOS
        // (the pure-Swift core still builds/tests on macOS without it).
        .package(url: "https://github.com/Basis-Theory/ios-elements", from: "5.2.3"),
        // Native 3-D Secure (iOS-only), active behind `#if canImport(ThreeDS)` once linked.
        .package(url: "https://github.com/Basis-Theory/ios-threeds", from: "1.2.1"),
    ],
    targets: [
        .target(
            name: "Paypercut",
            dependencies: [
                .product(name: "BasisTheoryElements", package: "ios-elements", condition: .when(platforms: [.iOS])),
                .product(name: "ThreeDS", package: "ios-threeds", condition: .when(platforms: [.iOS])),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "PaypercutTests", dependencies: ["Paypercut"]),
    ]
)
