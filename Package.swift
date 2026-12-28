// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "mehrliy-web",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "mehrliy-web", swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "mehrliy-webTests", dependencies: ["mehrliy-web"]),
    ],
    swiftLanguageModes: [.v5]
)
