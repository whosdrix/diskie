// swift-tools-version:5.9
import PackageDescription
import Foundation

// The Rust engine is built by scripts/build-engine.sh into engine/lib.
let engineLib = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("engine/lib").path

let package = Package(
    name: "Diskie",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Diskie", targets: ["Diskie"])
    ],
    targets: [
        .systemLibrary(
            name: "CDiskieEngine",
            path: "engine/include"
        ),
        .executableTarget(
            name: "Diskie",
            dependencies: ["CDiskieEngine"],
            path: "Sources/Diskie",
            linkerSettings: [.unsafeFlags(["-L", engineLib])]
        )
    ]
)
