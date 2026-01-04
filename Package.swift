// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "azookey-tools",
    dependencies: [
        .package(
            url: "https://github.com/azooKey/AzooKeyKanaKanjiConverter",
            .upToNextMinor(from: "0.8.0"),
            traits: ["Zenzai"]
        ),
        // Workaround: SwiftPM sometimes fails to resolve SwiftyMarisa as a transitive dependency
        // when Zenzai is enabled; declaring it explicitly makes resolution deterministic.
        .package(url: "https://github.com/ensan-hcl/SwiftyMarisa", from: "0.0.1"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "AzooKeyCore",
            dependencies: [
                .product(name: "KanaKanjiConverterModuleWithDefaultDictionary", package: "AzooKeyKanaKanjiConverter"),
            ],
            swiftSettings: [
                .interoperabilityMode(.Cxx)
            ],
            linkerSettings: [
                // On Fedora, /usr/local/lib64 may not be in the default linker search path.
                // Add it so linking works when libllama is installed under /usr/local.
                .unsafeFlags(["-L/usr/local/lib64"], .when(platforms: [.linux])),
                .unsafeFlags(["-L/usr/local/lib"], .when(platforms: [.linux]))
            ]
        ),
        .executableTarget(
            name: "azookey-cli",
            dependencies: [
                "AzooKeyCore",
            ],
            swiftSettings: [
                .interoperabilityMode(.Cxx)
            ]
        ),
        .executableTarget(
            name: "azookeyd",
            dependencies: [
                "AzooKeyCore",
            ],
            swiftSettings: [
                .interoperabilityMode(.Cxx)
            ]
        ),
    ]
)
