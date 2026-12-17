// swift-tools-version:5.9
import PackageDescription

// Shared Loop Lens logic for Apple platforms. Foundation only, so the tests also run on Linux.
let package = Package(
    name: "LensKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "LensKit", targets: ["LensKit"])],
    targets: [
        .target(name: "LensKit"),
        .testTarget(name: "LensKitTests", dependencies: ["LensKit"]),
    ]
)
