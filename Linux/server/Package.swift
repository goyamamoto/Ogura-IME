// swift-tools-version: 6.1
// The conversion server of Ogura for Linux and Windows, and a command that types keys into the same engine. Core is
// Ogura's input logic, the same as on the Mac (../../Core).
//
// Zenzai is in when OGURA_ZENZAI=1 (as Core's manifest): the linker must then find libllama (tools/build_llama.sh).
//
// On Windows the libraries come from the folders these name:
//   OGURA_ORT_DIR    Microsoft's ONNX Runtime (onnxruntime-win-arm64-1.23.2.zip unpacked: include\, lib\onnxruntime.lib)
//   OGURA_LLAMA_DIR  with Zenzai, azooKey's llama.cpp b4846 (llama-b4846-bin-win-llvm-arm64.zip unpacked: llama.lib)
// Their DLLs go next to the programs (onnxruntime.dll first of all: Windows has an older one of its own in System32).
import PackageDescription

let zenzai = Context.environment["OGURA_ZENZAI"] == "1"
let converterTraits: Set<Package.Dependency.Trait> = zenzai ? ["Zenzai"] : []
// The revision and the traits Core's manifest has; or a checkout of the converter, to try a change of it,
// which then takes the place of Core's too
let converter: Package.Dependency = Context.environment["OGURA_CONVERTER"].map { .package(path: $0, traits: converterTraits) }
    ?? .package(url: "https://github.com/goyamamoto/AzooKeyKanaKanjiConverter", revision: "0463d7a4e093d3104a27f6f8a08acc664dac22d9", traits: converterTraits)

#if os(Windows)
let onnxRuntimeFolder = Context.environment["OGURA_ORT_DIR"]
let llamaFolder = zenzai ? Context.environment["OGURA_LLAMA_DIR"] : nil
let onnxRuntime: Target = .systemLibrary(name: "COnnxRuntime")
let supportC: [CSetting] = onnxRuntimeFolder.map { [.unsafeFlags(["-I\($0)/include"])] } ?? []
// onnxruntime: the module map's link is not taken for a C target's dependency here (pkg-config gives it on Linux);
// advapi32: the users of the pipe's two ends (process.c)
let supportLinker: [LinkerSetting] = [.linkedLibrary("onnxruntime"), .linkedLibrary("advapi32")]
    + [onnxRuntimeFolder.map { "\($0)/lib" }, llamaFolder].compactMap { $0 }.map { .unsafeFlags(["-L\($0)"]) }
let systemTargets: [Target] = [onnxRuntime]
let supportDependencies: [Target.Dependency] = ["COnnxRuntime"]
#else
let supportC: [CSetting] = []
let supportLinker: [LinkerSetting] = []
let systemTargets: [Target] = [
    .systemLibrary(name: "COnnxRuntime", pkgConfig: "libonnxruntime", providers: [.apt(["libonnxruntime-dev"])]),
    .systemLibrary(name: "CSeccomp", pkgConfig: "libseccomp", providers: [.apt(["libseccomp-dev"])])
]
let supportDependencies: [Target.Dependency] = ["COnnxRuntime", "CSeccomp"]
#endif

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
    targets: systemTargets + [
        // What the server does in C: the reading judge's runtime, the processor and GPU libraries of llama.cpp, and the
        // process's own limits (Linux and Windows each have their own of the last)
        .target(name: "LinuxSupport", dependencies: supportDependencies, cSettings: supportC, linkerSettings: supportLinker),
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
