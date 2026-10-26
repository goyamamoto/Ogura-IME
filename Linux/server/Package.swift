// swift-tools-version: 6.1
// The conversion server of Ogura for Linux, and a command that types keys into the same engine. Core is Ogura's input
// logic, the same as on the Mac (../../Core).
//
// Zenzai is in when OGURA_ZENZAI=1 (as Core's manifest): the linker must then find libllama (tools/build_llama.sh).
import PackageDescription

let zenzai = Context.environment["OGURA_ZENZAI"] == "1"
let converterTraits: Set<Package.Dependency.Trait> = zenzai ? ["Zenzai"] : []
// The revision and the traits Core's manifest has; or a checkout of the converter, to try a change of it,
// which then takes the place of Core's too
let converter: Package.Dependency = Context.environment["OGURA_CONVERTER"].map { .package(path: $0, traits: converterTraits) }
    ?? .package(url: "https://github.com/goyamamoto/AzooKeyKanaKanjiConverter", revision: "a3961c8956a41d9cfb1f3cabdd869747393bba9e", traits: converterTraits)

let package = Package(
    name: "ogura-server",
    products: [
        .executable(name: "ogura-server", targets: ["ogura-server"]),
        .executable(name: "ogura-cli", targets: ["ogura-cli"]),
        .library(name: "OguraEngine", targets: ["OguraEngine"])
    ],
    dependencies: [
        .package(path: "../../Core"),
        converter,
        .package(url: "https://github.com/ensan-hcl/swift-tokenizers", exact: "0.0.1")
    ],
    targets: [
        .systemLibrary(name: "COnnxRuntime", pkgConfig: "libonnxruntime", providers: [.apt(["libonnxruntime-dev"])]),
        .systemLibrary(name: "CSeccomp", pkgConfig: "libseccomp", providers: [.apt(["libseccomp-dev"])]),
        // What the server does in C: the reading judge's runtime, the processor and GPU libraries of llama.cpp, and the
        // process's own limits
        .target(name: "LinuxSupport", dependencies: ["COnnxRuntime", "CSeccomp"]),
        .target(
            name: "OguraEngine",
            dependencies: [
                "LinuxSupport",
                .product(name: "Core", package: "Core"),
                .product(name: "KanaKanjiConverterModuleWithDefaultDictionary", package: "AzooKeyKanaKanjiConverter"),
                .product(name: "Transformers", package: "swift-tokenizers")
            ],
            swiftSettings: [.interoperabilityMode(.Cxx)]
        ),
        .executableTarget(name: "ogura-server", dependencies: ["OguraEngine"], swiftSettings: [.interoperabilityMode(.Cxx)]),
        .executableTarget(name: "ogura-cli", dependencies: ["OguraEngine"], swiftSettings: [.interoperabilityMode(.Cxx)]),
        .testTarget(name: "OguraEngineTests", dependencies: ["OguraEngine", "LinuxSupport", .product(name: "Core", package: "Core")], swiftSettings: [.interoperabilityMode(.Cxx)])
    ]
)
