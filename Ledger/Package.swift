// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "TokenLedger", platforms: [.macOS(.v14)],
    products: [.executable(name: "TokenLedger", targets: ["TokenLedger"]), .executable(name: "LedgerChecks", targets: ["LedgerChecks"])],
    targets: [.target(name: "ArchiveReader"), .target(name: "LedgerCore", dependencies: ["ArchiveReader"]), .executableTarget(name: "TokenLedger", dependencies: ["LedgerCore"]), .executableTarget(name: "LedgerChecks", dependencies: ["LedgerCore"])])
