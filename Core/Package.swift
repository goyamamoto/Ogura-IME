// swift-tools-version: 6.1
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

#if os(macOS)
let kanaKanjiConverterTraits: Set<Package.Dependency.Trait> = ["Zenzai"]
#else
// On Linux, Zenzai needs the converter's llama.cpp (libllama) where the linker finds it: OGURA_ZENZAI=1 when it is there
let kanaKanjiConverterTraits: Set<Package.Dependency.Trait> = Context.environment["OGURA_ZENZAI"] == "1" ? ["Zenzai"] : []
#endif

var products: [Product] = [
    // Products define the executables and libraries a package produces, making them visible to other packages.
    .library(
        name: "Core",
        targets: ["Core"]
    )
]

// ContinuationMLX is for macOS only (MLX and Core ML): elsewhere its tests and its dependencies are left out
#if os(macOS)
let coreTestsDependencies: [Target.Dependency] = ["Core", "ContinuationMLX"]
#else
let coreTestsDependencies: [Target.Dependency] = ["Core"]
#endif

var targets: [Target] = [
    .executableTarget(
        name: "git-info-generator"
    ),
    .plugin(
        name: "GitInfoPlugin",
        capability: .buildTool(),
        dependencies: [.target(name: "git-info-generator")]
    ),
    .target(
        name: "Core",
        dependencies: [
            .product(name: "SwiftUtils", package: "AzooKeyKanaKanjiConverter"),
            .product(name: "KanaKanjiConverterModuleWithDefaultDictionary", package: "AzooKeyKanaKanjiConverter")
        ],
        swiftSettings: [.interoperabilityMode(.Cxx)],
        plugins: [
            .plugin(name: "GitInfoPlugin")
        ]
    ),
    .testTarget(
        name: "CoreTests",
        // ContinuationMLX for the reading judge the Latin evaluation can add to the naturalness checks
        dependencies: coreTestsDependencies,
        swiftSettings: [.interoperabilityMode(.Cxx)]
    )
]

#if os(macOS)
products.append(
    .library(
        name: "ContinuationMLX",
        targets: ["ContinuationMLX"]
    )
)
targets.append(
    // MLX backend for 「続きを書く」 ("continue writing"), and the reading judge of the naturalness checks of Latin words
    // (CoreMLReadingJudge, Core ML). Apple Silicon only. Core's tests use it only in the Latin evaluation.
    .target(
        name: "ContinuationMLX",
        dependencies: [
            "Core",
            .product(name: "MLXLLM", package: "mlx-swift-lm"),
            .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
            .product(name: "Transformers", package: "swift-tokenizers")
        ],
        swiftSettings: [.interoperabilityMode(.Cxx)]
    )
)
#endif

var dependencies: [Package.Dependency] = [
    // A fork of azooKey/AzooKeyKanaKanjiConverter (ad714fe), branch ogura, with these additions: Zenzai's
    // log-probability of a reading (zenzaiInputLogProbability), for keeping natural Japanese
    // (SegmentsManager.keepingNaturalJapanese); a per-word flag that keeps a word out of the learning
    // (DicdataElementMetadata.isNotLearningTarget), for the forms made with F6-F10 (SegmentsManager.applyFunction);
    // flash attention off for models that need single precision, by GGUF metadata; scoring with a model other than
    // the conversion's (getScoringModel); choosing among whole candidates by probability and a thorough conversion
    // for committing (ZenzaiMode.thorough); a supplementary dictionary (supplementaryDictionaryURL); rendaku
    // lookups; calling a conversion off while it runs (ZenzaiMode.Cancellation), for the thorough conversion made in
    // the background; learning not saved yet found while typing a character at a time (a word chosen counts in
    // the next sentence, not only once the learning is saved); an evaluation that computes only what it does not
    // share with the last one; outside of Apple's systems, a single-precision K/V cache with the Zenzai trait; and
    // the dictionaries of a lookup visited in a set order, and the retry after the model's correction with the
    // best-valued draft (the same keys convert the same way in every run)
    .package(url: "https://github.com/goyamamoto/AzooKeyKanaKanjiConverter", revision: "a3961c8956a41d9cfb1f3cabdd869747393bba9e", traits: kanaKanjiConverterTraits)
]
#if os(macOS)
dependencies += [
    // Turn off the FoundationModelsIntegration trait because it requires the macOS 27 SDK
    .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.32.3", traits: []),
    // Use the same tokenizer implementation as the conversion engine (a minimal version of huggingface/swift-transformers). This avoids a clash between modules with the same name.
    .package(url: "https://github.com/ensan-hcl/swift-tokenizers", exact: "0.0.1")
]
#endif

let package = Package(
    name: "Core",
    platforms: [.macOS(.v14)],
    products: products,
    dependencies: dependencies,
    targets: targets
)
