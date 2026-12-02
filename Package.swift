// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StackTern",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "StackTern", targets: ["StackTern"])],
    targets: [
        .target(name: "CloudCore", resources: [.process("en.lproj"), .process("zh-Hans.lproj")]),
        .executableTarget(name: "StackTern", dependencies: ["CloudCore"]),
        .testTarget(name: "CloudCoreTests", dependencies: ["CloudCore"]),
        .testTarget(name: "StackTernTests", dependencies: ["StackTern"])
    ]
)
