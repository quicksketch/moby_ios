// swift-tools-version: 6.0

import PackageDescription

// `MOBY_CORE_ONLY=1 swift test` runs MobyCore's tests on Linux, leaving out the
// iOS app, which only builds with xtool.
let coreOnly = Context.environment["MOBY_CORE_ONLY"] != nil

var targets: [Target] = [
    // The API client, models and text rules. Foundation only, so its tests
    // run on Linux.
    .target(name: "MobyCore"),
    // Fixtures/ holds the shared cases from moby_docs, read from disk.
    .testTarget(name: "MobyCoreTests", dependencies: ["MobyCore"], exclude: ["Fixtures"]),
]
var products: [Product] = []
if !coreOnly {
    // The app's screens. iOS only.
    targets.append(.target(name: "Moby", dependencies: ["MobyCore"], swiftSettings: [.swiftLanguageMode(.v5)]))
    // An xtool project contains exactly one library product: the app.
    products.append(.library(name: "Moby", targets: ["Moby"]))
}

let package = Package(
    name: "Moby",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: products,
    targets: targets
)
