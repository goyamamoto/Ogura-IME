// swift-tools-version: 6.1
// Renders the app's candidate windows offscreen into PNG files, for reviewing their look without installing the input
// method: the sources in Sources/CandidateWindowRender other than main.swift are links to the app's own files, so the
// pictures show the code the app runs. Build and run:
//   swift run --package-path Tools/candidate-window-render CandidateWindowRender <output folder>

import PackageDescription

let package = Package(
    name: "CandidateWindowRender",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../../Core")
    ],
    targets: [
        .executableTarget(
            name: "CandidateWindowRender",
            dependencies: [
                .product(name: "Core", package: "Core")
            ],
            // As the app target: Swift 5 with C++ interoperability (Core is built with it)
            swiftSettings: [.interoperabilityMode(.Cxx), .swiftLanguageMode(.v5)]
        )
    ]
)
