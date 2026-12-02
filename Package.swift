// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EdgeDesk",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "EdgeDesk", targets: ["EdgeDesk"])],
    targets: [
        .target(name: "CloudCore"),
        .executableTarget(name: "EdgeDesk", dependencies: ["CloudCore"]),
        .testTarget(name: "CloudCoreTests", dependencies: ["CloudCore"]),
        .testTarget(name: "EdgeDeskTests", dependencies: ["EdgeDesk"])
    ]
)
