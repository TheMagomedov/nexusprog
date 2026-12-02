// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "NexusNative",
    defaultLocalization: "ru",
    platforms: [
        // ASSUMPTION: development baseline. Rollout remains blocked by U-001.
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "NexusCore", targets: ["NexusCore"]),
        .library(name: "NexusDomain", targets: ["NexusDomain"]),
        .library(name: "NexusLocalization", targets: ["NexusLocalization"]),
        .library(name: "NexusNetworking", targets: ["NexusNetworking"]),
        .library(name: "NexusSecurity", targets: ["NexusSecurity"]),
        .library(name: "NexusPersistence", targets: ["NexusPersistence"]),
        .library(name: "NexusDesignSystem", targets: ["NexusDesignSystem"]),
        .library(name: "NexusMascot", targets: ["NexusMascot"]),
        .library(name: "NexusAuth", targets: ["NexusAuth"]),
        .library(name: "NexusChatList", targets: ["NexusChatList"]),
        .library(name: "NexusMessaging", targets: ["NexusMessaging"]),
        .library(name: "NexusE2EE", targets: ["NexusE2EE"]),
        .library(name: "NexusSettings", targets: ["NexusSettings"]),
        .library(name: "NexusCalls", targets: ["NexusCalls"]),
        .library(name: "NexusCommunities", targets: ["NexusCommunities"]),
        .library(name: "NexusProfile", targets: ["NexusProfile"]),
        .library(name: "NexusStories", targets: ["NexusStories"]),
        .library(name: "NexusFeed", targets: ["NexusFeed"]),
        .library(name: "NexusServerFeed", targets: ["NexusServerFeed"]),
        .library(name: "NexusAppFeature", targets: ["NexusAppFeature"]),
    ],
    targets: [
        .target(name: "NexusCore"),
        .target(
            name: "NexusDomain",
            dependencies: ["NexusCore"]
        ),
        .target(
            name: "NexusLocalization",
            dependencies: ["NexusDomain"],
            resources: [.process("Resources")]
        ),
        .target(
            name: "NexusRollout",
            dependencies: ["NexusCore"]
        ),
        .target(
            name: "NexusNetworking",
            dependencies: ["NexusCore", "NexusDomain", "NexusSecurity"]
        ),
        .target(
            name: "NexusSecurity",
            dependencies: ["NexusCore", "NexusDomain"]
        ),
        .target(
            name: "NexusPersistence",
            dependencies: ["NexusCore", "NexusDomain", "NexusRustC"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(
            name: "NexusDesignSystem",
            dependencies: ["NexusCore", "NexusNetworking"]
        ),
        .target(
            name: "NexusMascot",
            dependencies: ["NexusDesignSystem"],
            resources: [
                .process("Resources"),
            ]
        ),
        .target(
            name: "NexusAuth",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusSecurity", "NexusDesignSystem", "NexusLocalization",
            ]
        ),
        .target(
            name: "NexusChatList",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusPersistence", "NexusDesignSystem",
            ]
        ),
        .target(
            name: "NexusMessaging",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusPersistence", "NexusDesignSystem",
            ]
        ),
        .binaryTarget(
            name: "NexusE2EECoreC",
            path: "Vendor/NexusE2EECore.xcframework"
        ),
        .binaryTarget(
            name: "WebRTC",
            path: "Vendor/WebRTC.xcframework"
        ),
        .target(
            name: "NexusE2EE",
            dependencies: [
                "NexusCore", "NexusNetworking",
                .target(
                    name: "NexusE2EECoreC",
                    condition: .when(platforms: [.iOS])
                ),
            ]
        ),
        .target(
            name: "NexusSettings",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusDesignSystem",
            ]
        ),
        .target(
            name: "NexusCalls",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusSecurity", "NexusDesignSystem",
                .target(
                    name: "WebRTC",
                    condition: .when(platforms: [.iOS])
                ),
            ]
        ),
        .target(
            name: "NexusCommunities",
            dependencies: [
                "NexusCore", "NexusNetworking", "NexusDesignSystem",
            ]
        ),
        .target(
            name: "NexusProfile",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusDesignSystem", "NexusSettings",
            ]
        ),
        .target(
            name: "NexusStories",
            dependencies: [
                "NexusNetworking", "NexusDesignSystem",
            ]
        ),
        .target(
            name: "NexusAppFeature",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusSecurity", "NexusPersistence", "NexusDesignSystem",
                "NexusAuth", "NexusChatList", "NexusMessaging",
                "NexusE2EE", "NexusSettings", "NexusCalls",
                "NexusCommunities", "NexusProfile", "NexusStories",
                "NexusLocalization", "NexusFeed", "NexusServerFeed",
            ]
        ),
        .target(
            name: "NexusServerFeed",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusFeed", "NexusNetworking",
                "NexusPersistence", "NexusChatList", "NexusMessaging",
            ]
        ),
        .target(
            name: "NexusFeed",
            dependencies: ["NexusDesignSystem", "NexusRustC"],
            swiftSettings: [.define("NEXUS_RUST_FEED")]
        ),
        .binaryTarget(name: "NexusRustC", path: "Vendor/NexusRustC.xcframework"),
        .testTarget(name: "NexusFeedTests", dependencies: ["NexusFeed"]),
        .testTarget(name: "NexusCoreTests", dependencies: ["NexusCore"]),
        .testTarget(name: "NexusDomainTests", dependencies: ["NexusDomain"]),
        .testTarget(
            name: "NexusLocalizationTests",
            dependencies: ["NexusLocalization"]
        ),
        .testTarget(
            name: "NexusRolloutTests",
            dependencies: ["NexusRollout", "NexusCore"]
        ),
        .testTarget(
            name: "NexusNetworkingTests",
            dependencies: [
                "NexusNetworking", "NexusSecurity", "NexusCore", "NexusDomain",
            ]
        ),
        .testTarget(
            name: "NexusSecurityTests",
            dependencies: ["NexusSecurity", "NexusDomain"]
        ),
        .testTarget(
            name: "NexusPersistenceTests",
            dependencies: ["NexusPersistence", "NexusDomain", "NexusCore"]
        ),
        .testTarget(
            name: "NexusDesignSystemTests",
            dependencies: ["NexusDesignSystem"]
        ),
        .testTarget(
            name: "NexusMascotTests",
            dependencies: ["NexusMascot"]
        ),
        .testTarget(
            name: "NexusAuthTests",
            dependencies: [
                "NexusAuth", "NexusNetworking", "NexusSecurity",
                "NexusDomain", "NexusCore", "NexusLocalization",
            ]
        ),
        .testTarget(
            name: "NexusChatListTests",
            dependencies: [
                "NexusChatList", "NexusDomain", "NexusNetworking",
                "NexusPersistence", "NexusCore",
            ]
        ),
        .testTarget(
            name: "NexusMessagingTests",
            dependencies: [
                "NexusMessaging", "NexusDomain", "NexusNetworking",
                "NexusPersistence", "NexusCore",
            ]
        ),
        .testTarget(
            name: "NexusSettingsTests",
            dependencies: [
                "NexusSettings", "NexusCore", "NexusDomain",
                "NexusNetworking",
            ]
        ),
        .testTarget(
            name: "NexusCallsTests",
            dependencies: [
                "NexusCalls", "NexusDomain", "NexusNetworking",
                "NexusSecurity",
            ]
        ),
        .testTarget(
            name: "NexusE2EETests",
            dependencies: ["NexusE2EE", "NexusNetworking"]
        ),
        .testTarget(
            name: "NexusCommunitiesTests",
            dependencies: [
                "NexusCommunities", "NexusCore", "NexusNetworking",
            ]
        ),
        .testTarget(
            name: "NexusStoriesTests",
            dependencies: ["NexusStories", "NexusNetworking"]
        ),
        .testTarget(
            name: "NexusProfileTests",
            dependencies: [
                "NexusProfile", "NexusCore", "NexusDomain",
                "NexusNetworking",
            ]
        ),
        .testTarget(
            name: "NexusAppFeatureTests",
            dependencies: [
                "NexusAppFeature", "NexusDomain", "NexusNetworking",
                "NexusSecurity", "NexusAuth", "NexusCalls", "NexusChatList",
                "NexusCommunities", "NexusCore", "NexusLocalization",
                "NexusMessaging", "NexusPersistence", "NexusProfile",
                "NexusStories", "NexusFeed", "NexusServerFeed",
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
