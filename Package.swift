// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "updownup", platforms: [.macOS(.v14)],
  products: [.executable(name: "updownup", targets: ["DeskTrace"])],
  targets: [
    .target(name: "DeskCore"),
    .executableTarget(
      name: "desk-sensor",
      linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
    .executableTarget(name: "deskdiag", dependencies: ["DeskCore"]),
    .executableTarget(name: "DeskTrace", dependencies: ["DeskCore"]),
    .testTarget(name: "DeskTraceTests", dependencies: ["DeskTrace", "DeskCore"]),
    .testTarget(name: "DeskCoreTests", dependencies: ["DeskCore"]),
  ])
