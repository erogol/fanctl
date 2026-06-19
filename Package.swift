// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "FanCtl",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "fanctl", targets: ["FanCtlCLI"]),
        .executable(name: "fanctld", targets: ["FanCtlDaemon"]),
        .executable(name: "fanctl-selftest", targets: ["FanCtlSelfTest"]),
        .library(name: "FanCtlCore", targets: ["FanCtlCore"])
    ],
    targets: [
        .target(name: "FanCtlCore"),
        .executableTarget(name: "FanCtlCLI", dependencies: ["FanCtlCore"]),
        .executableTarget(name: "FanCtlDaemon", dependencies: ["FanCtlCore"]),
        .executableTarget(name: "FanCtlSelfTest", dependencies: ["FanCtlCore"]),
        .testTarget(name: "FanCtlTests", dependencies: ["FanCtlCore"])
    ]
)
