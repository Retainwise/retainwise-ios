// swift-tools-version:5.9
import PackageDescription

// retainwise iOS SDK. RetainwiseCore is Foundation only (queue, ids, API, offline retry, survey model, logic) and also
// builds on macOS so its tests run without Xcode. Retainwise adds the SwiftUI survey, hosted in UIKit on iOS.
let package = Package(
    name: "Retainwise",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "Retainwise", targets: ["Retainwise"]),
        .library(name: "RetainwiseCore", targets: ["RetainwiseCore"]),
    ],
    targets: [
        .target(name: "RetainwiseCore"),
        .target(name: "Retainwise", dependencies: ["RetainwiseCore"]),
        .testTarget(
            name: "RetainwiseCoreTests",
            dependencies: ["RetainwiseCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
