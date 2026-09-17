// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "MountManager", platforms: [.macOS(.v13)], products: [
    .executable(name: "MountManager", targets: ["MountManager"]),
    .executable(name: "CoreChecks", targets: ["CoreChecks"])
], targets: [
    .target(name: "MountCore"),
    .executableTarget(name: "MountManager", dependencies: ["MountCore"]),
    .executableTarget(name: "CoreChecks", dependencies: ["MountCore"], path: "Tests/CoreChecks")
], swiftLanguageVersions: [.v5])
