// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChessBaseReaderRIA",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "CLZMA", cSettings: [.unsafeFlags(["-O3"])]),
        .target(name: "CFathom", exclude: ["tbchess.c", "LICENSE"], cSettings: [.unsafeFlags(["-O3", "-w"])]),
        .target(name: "CBCore", dependencies: ["CLZMA", "CFathom"]),
        .executableTarget(name: "RIA", dependencies: ["CBCore"]),
        .executableTarget(name: "cbcheck", dependencies: ["CBCore"]),
        .executableTarget(name: "cbwasm", dependencies: ["CBCore", "CLZMA"], path: "windows/core"),
    ],
    swiftLanguageModes: [.v5]
)
