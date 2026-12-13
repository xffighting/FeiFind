// swift-tools-version:5.10
import PackageDescription

let package = Package(name: "FeiFind", platforms: [.macOS(.v14)], targets: [
    .target(name: "FinderCore"),
    .target(name: "LauncherUI", dependencies: ["FinderCore"]),
    .executableTarget(name: "FeiFind", dependencies: ["FinderCore", "LauncherUI"]),
    .executableTarget(name: "Probe", dependencies: ["FinderCore"]),
    .testTarget(name: "FinderCoreTests", dependencies: ["FinderCore"]),
    .testTarget(name: "LauncherUITests", dependencies: ["LauncherUI", "FinderCore"])
], swiftLanguageVersions: [.v5])
