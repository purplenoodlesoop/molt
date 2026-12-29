// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "Installer",
  platforms: [.macOS("12.0")],
  targets: [
    .executableTarget(name: "Installer"),
    .testTarget(name: "InstallerTests", dependencies: ["Installer"]),
  ]
)
