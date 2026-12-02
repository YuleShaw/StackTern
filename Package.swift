// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StackTern",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "StackTern", targets: ["StackTern"])],
    targets: [
        .target(name: "CloudCore"),
        .executableTarget(name: "StackTern", dependencies: ["CloudCore"]),
        .testTarget(name: "CloudCoreTests", dependencies: ["CloudCore"]),
        .testTarget(name: "StackTernTests", dependencies: ["StackTern"])
    ]
)
