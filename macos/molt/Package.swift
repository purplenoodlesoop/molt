// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "molt",
  platforms: [.macOS("12.0")],
  products: [.library(name: "molt", targets: ["molt"])],
  dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
  targets: [
    .target(
      name: "molt",
      dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")]
    )
  ]
)
