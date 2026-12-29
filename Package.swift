// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChessBaseReaderRIA",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "CLZMA", cSettings: [.unsafeFlags(["-O3"])]),
        .target(name: "CBCore", dependencies: ["CLZMA"]),
        .executableTarget(name: "RIA", dependencies: ["CBCore"]),
        .executableTarget(name: "cbcheck", dependencies: ["CBCore"]),
    ],
    swiftLanguageModes: [.v5]
)
