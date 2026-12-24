// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "MoneyrillKit",
  platforms: [.iOS("26.0"), .macOS("26.0")],
  products: [.library(name: "MoneyrillKit", targets: ["MoneyrillKit"])],
  targets: [
    .target(name: "MoneyrillKit"),
    .testTarget(
      name: "MoneyrillKitTests",
      dependencies: ["MoneyrillKit"],
      resources: [.copy("TestData")]
    ),
  ]
)
