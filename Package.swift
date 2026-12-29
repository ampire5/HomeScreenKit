// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HomeScreenKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "HomeEverything", targets: ["HomeEverything"]),
        .library(name: "GridMetal", targets: ["GridMetal"]),
        .library(name: "SlotModel", targets: ["SlotModel"]),
        .library(name: "Slots", targets: ["Slots"]),
        .library(name: "SlotChrome", targets: ["SlotChrome"]),
        .library(name: "HomeScreenModel", targets: ["HomeScreenModel"]),
        .library(name: "HomeScreenKit", targets: ["HomeScreenKit"]),
        .library(name: "HomeChrome", targets: ["HomeChrome"]),
        .library(name: "FilmstripModel", targets: ["FilmstripModel"]),
        .library(name: "Filmstrip", targets: ["Filmstrip"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ampire5/EverythingMac.git", from: "0.1.3")
    ],
    targets: [
        .target(name: "HomeEverything", dependencies: [
            "HomeScreenModel",
            .product(name: "EverythingCore", package: "EverythingMac"),
            .product(name: "EverythingSearchUI", package: "EverythingMac")
        ]),
        .testTarget(name: "HomeEverythingTests", dependencies: [
            "HomeEverything", .product(name: "EverythingCore", package: "EverythingMac")
        ]),
        .target(name: "GridMetal"),
        .testTarget(name: "GridMetalTests", dependencies: ["GridMetal", "HomeScreenModel"]),
        .target(name: "SlotModel"),
        .target(name: "SlotChrome", dependencies: ["SlotModel", "HomeChrome"]),
        .target(name: "Slots", dependencies: ["SlotModel", "SlotChrome", "HomeChrome"]),
        .testTarget(name: "SlotChromeTests", dependencies: ["SlotChrome"]),
        .testTarget(name: "SlotsTests", dependencies: ["Slots", "SlotModel"]),
        .testTarget(name: "SlotModelTests", dependencies: ["SlotModel"]),
        .target(name: "HomeScreenModel"),
        .target(name: "HomeChrome", exclude: ["LICENSE-lucide"]),
        .target(name: "FilmstripModel"),
        .target(name: "HomeScreenKit", dependencies: ["HomeScreenModel", "HomeChrome", "GridMetal"]),
        .target(name: "Filmstrip", dependencies: ["FilmstripModel", "HomeChrome"]),
        .executableTarget(name: "homescreen-demo", dependencies: ["HomeScreenKit", "Filmstrip", "FilmstripModel"]),
        .testTarget(name: "HomeScreenModelTests", dependencies: ["HomeScreenModel"]),
        .testTarget(name: "HomeScreenKitTests", dependencies: ["HomeScreenKit"]),
        .testTarget(name: "HomeChromeTests", dependencies: ["HomeChrome"]),
        .testTarget(name: "FilmstripModelTests", dependencies: ["FilmstripModel"]),
        .testTarget(name: "FilmstripTests", dependencies: ["Filmstrip", "FilmstripModel"]),
    ],
    swiftLanguageModes: [.v6]
)
