// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "MacClean", platforms: [.macOS(.v14)], products: [.executable(name: "MacClean", targets: ["MacClean"])], targets: [.target(name: "CleanCore"),.executableTarget(name: "MacClean", dependencies: ["CleanCore"]),.executableTarget(name: "CleanChecks", dependencies: ["CleanCore"])])
