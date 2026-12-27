// swift-tools-version: 6.2
import PackageDescription

let mlx: [Target.Dependency] = [
    .product(name: "MLX", package: "mlx-swift"),
    .product(name: "MLXLLM", package: "mlx-swift-lm"),
    .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
    .product(name: "MLXEmbedders", package: "mlx-swift-lm"),
    .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
    .product(name: "HuggingFace", package: "swift-huggingface"),
    .product(name: "Tokenizers", package: "swift-transformers")
]

/// These hold the data every other module shares between threads, so the compiler checks them with the full Swift 6 rules.
let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]

let package = Package(
    name: "Nuzeva",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "NuzevaApp", targets: ["NuzevaApp"]),
        .executable(name: "NuzevaMLXWorker", targets: ["NuzevaMLXWorker"])
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.0")),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.33.0")),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0")
    ],
    targets: [
        .target(name: "NuzevaCore", dependencies: [], swiftSettings: strict),
        .target(name: "NuzevaStore", dependencies: ["NuzevaCore"], swiftSettings: strict),
        .target(name: "NuzevaBrain", dependencies: ["NuzevaCore", "NuzevaStore"], swiftSettings: strict),
        .target(name: "NuzevaAdopt", dependencies: ["NuzevaCore", "NuzevaStore", "NuzevaBrain"]),
        .target(name: "NuzevaLink", dependencies: ["NuzevaCore", "NuzevaStore"], swiftSettings: strict),
        .target(name: "NuzevaFeeds", dependencies: ["NuzevaCore"]),
        .target(name: "NuzevaHazards", dependencies: ["NuzevaCore"]),
        .target(name: "NuzevaMarkets", dependencies: ["NuzevaCore"]),
        .target(name: "NuzevaWorld", dependencies: ["NuzevaCore"]),
        .target(name: "NuzevaGraph", dependencies: ["NuzevaCore"]),
        .target(name: "NuzevaLibrary", dependencies: ["NuzevaCore", "NuzevaStore", "NuzevaBrain"]),
        // The YTT page: YouTube transcript grabs, followed channels and schedules, inbox, search and Takeout.
        .target(name: "NuzevaYTT", dependencies: ["NuzevaCore", "NuzevaStore", "NuzevaBrain", "NuzevaLibrary"]),
        // Morning brief: notes made from it, recorded feedback, model guidance and export.
        .target(name: "NuzevaBrief", dependencies: ["NuzevaCore", "NuzevaBrain"]),
        // Export and import: the .nuzevabundle file, the privacy scrubber, the preview, merge, replace and undo.
        .target(name: "NuzevaPortability", dependencies: ["NuzevaCore", "NuzevaStore", "NuzevaBrain"]),
        // Connections in the Brain: rules, candidate pairs, groups, checked findings.
        .target(name: "NuzevaConnect", dependencies: ["NuzevaCore", "NuzevaBrain"]),
        // Client side of the model worker. Links no MLX code, so a bad model cannot crash the app.
        .target(name: "NuzevaMLX", dependencies: ["NuzevaCore"]),
        .executableTarget(name: "NuzevaMLXWorker", dependencies: ["NuzevaCore", "NuzevaMLX"] + mlx),
        .target(name: "NuzevaUI", dependencies: ["NuzevaCore", "NuzevaStore", "NuzevaBrain", "NuzevaAdopt", "NuzevaLink", "NuzevaFeeds", "NuzevaHazards", "NuzevaMarkets", "NuzevaWorld", "NuzevaGraph", "NuzevaLibrary", "NuzevaYTT", "NuzevaBrief", "NuzevaConnect", "NuzevaPortability", "NuzevaMLX"]),
        .executableTarget(name: "NuzevaApp", dependencies: ["NuzevaCore", "NuzevaStore", "NuzevaLink", "NuzevaUI"]),
        .testTarget(name: "NuzevaTests", dependencies: ["NuzevaCore", "NuzevaStore", "NuzevaBrain", "NuzevaAdopt", "NuzevaLink", "NuzevaFeeds", "NuzevaHazards", "NuzevaMarkets", "NuzevaWorld", "NuzevaGraph", "NuzevaLibrary", "NuzevaYTT", "NuzevaBrief", "NuzevaConnect", "NuzevaPortability", "NuzevaMLX", "NuzevaUI"])
    ],
    swiftLanguageModes: [.v5]
)
