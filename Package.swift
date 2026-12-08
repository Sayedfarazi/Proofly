// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Proofly",
    platforms: [.macOS("15.1")],
    products: [.executable(name: "Proofly", targets: ["Proofly"])],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b12995/llama-b12995-xcframework.zip",
            checksum: "13c5b863752f04ee62bea57bcfb555f79dbd4c1797c6d7952559683bf4646f9f"
        ),
        .executableTarget(
            name: "Proofly",
            dependencies: ["llama"],
            path: "Sources/Proofly",
            exclude: ["Info.plist", "Proofly.entitlements"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
