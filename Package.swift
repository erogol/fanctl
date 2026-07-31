// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "FanCtl",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "fanctl", targets: ["FanCtlCLI"]),
        .executable(name: "fanctld", targets: ["FanCtlDaemon"]),
        .executable(name: "fanctl-selftest", targets: ["FanCtlSelfTest"]),
        .executable(name: "fanctl-ui", targets: ["FanCtlUI"]),
        .library(name: "FanCtlCore", targets: ["FanCtlCore"]),
        .library(name: "FanCtlUILib", targets: ["FanCtlUILib"]),
    ],
    targets: [
        .target(name: "FanCtlCore"),
        .executableTarget(name: "FanCtlCLI", dependencies: ["FanCtlCore"]),
        .executableTarget(name: "FanCtlDaemon", dependencies: ["FanCtlCore"]),
        .executableTarget(name: "FanCtlSelfTest", dependencies: ["FanCtlCore"]),
        .target(
            name: "FanCtlUILib",
            dependencies: ["FanCtlCore"]
        ),
        .executableTarget(
            name: "FanCtlUI",
            dependencies: ["FanCtlUILib", "FanCtlCore"]
        ),
        .testTarget(name: "FanCtlTests", dependencies: ["FanCtlCore"]),
        .testTarget(name: "FanCtlUITests", dependencies: ["FanCtlUILib", "FanCtlCore"]),
    ]
)
