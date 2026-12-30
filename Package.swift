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
    ],
    swiftLanguageModes: [.v5]
)

// The core of the Windows version, built by windows/build.sh with the WebAssembly SDK.
if Context.environment["RIA_WASM"] != nil {
    package.targets.append(.executableTarget(name: "cbwasm", dependencies: ["CBCore", "CLZMA"], path: "windows/core", swiftSettings: [.unsafeFlags(["-parse-as-library"])], linkerSettings: [.unsafeFlags(["-Xclang-linker", "-mexec-model=reactor", "-Xlinker", "--strip-all"])]))
}
