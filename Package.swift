// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "CoreNostr",
    platforms: [
        .macOS(.v15),
        .iOS(.v17),
        .tvOS(.v17),
        .watchOS(.v10),
        .macCatalyst(.v17)
    ],
    products: [
        .library(
            name: "CoreNostr",
            targets: ["CoreNostr"]),
    ],
    dependencies: [
        // swift-secp256k1 is pre-1.0 and changes its API between minor
        // releases (0.25.0 did), so stay within one minor line — the pin
        // style its own docs recommend. Raise it deliberately, with a build.
        .package(url: "https://github.com/21-DOT-DEV/swift-secp256k1", .upToNextMinor(from: "0.25.1")),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.4.0"),
        .package(url: "https://github.com/apple/swift-docc-plugin", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "CoreNostr",
            dependencies: [
                .product(name: "P256K", package: "swift-secp256k1"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]),
        .testTarget(
            name: "CoreNostrTests",
            dependencies: ["CoreNostr"]
        ),
    ]
)
