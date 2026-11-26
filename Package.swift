// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    .target(name: "DCCEXCore", path: "Sources/DCCEXCore"),
    .testTarget(name: "DCCEXCoreTests", dependencies: ["DCCEXCore"], path: "Tests/DCCEXCoreTests"),
]

#if os(macOS)
targets.append(
    .executableTarget(name: "DCCEXThrottle", dependencies: ["DCCEXCore"], path: "Sources/DCCEXThrottle")
)
#endif

let package = Package(
    name: "DCCEXThrottle",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "DCCEXCore", targets: ["DCCEXCore"]),
    ],
    targets: targets
)
