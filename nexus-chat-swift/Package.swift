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
        .library(name: "NexusAppFeature", targets: ["NexusAppFeature"]),
    ],
    targets: [
        .target(name: "NexusCore"),
        .target(
            name: "NexusDomain",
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
            dependencies: ["NexusCore", "NexusDomain"],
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
                "NexusSecurity", "NexusDesignSystem", "NexusMascot",
            ]
        ),
        .target(
            name: "NexusChatList",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusPersistence", "NexusDesignSystem", "NexusMascot",
            ]
        ),
        .target(
            name: "NexusMessaging",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusPersistence", "NexusDesignSystem", "NexusMascot",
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
                "NexusSecurity", "NexusDesignSystem", "NexusMascot",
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
                "NexusMascot",
            ]
        ),
        .target(
            name: "NexusProfile",
            dependencies: [
                "NexusCore", "NexusDomain", "NexusNetworking",
                "NexusDesignSystem", "NexusMascot", "NexusSettings",
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .target(
            name: "NexusStories",
            dependencies: [
                "NexusNetworking", "NexusDesignSystem", "NexusMascot",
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
            ]
        ),
        .testTarget(name: "NexusCoreTests", dependencies: ["NexusCore"]),
        .testTarget(name: "NexusDomainTests", dependencies: ["NexusDomain"]),
        .testTarget(
            name: "NexusNetworkingTests",
            dependencies: ["NexusNetworking", "NexusSecurity"]
        ),
        .testTarget(
            name: "NexusSecurityTests",
            dependencies: ["NexusSecurity"]
        ),
        .testTarget(
            name: "NexusPersistenceTests",
            dependencies: ["NexusPersistence", "NexusDomain"]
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
                "NexusDomain",
            ]
        ),
        .testTarget(
            name: "NexusChatListTests",
            dependencies: [
                "NexusChatList", "NexusDomain", "NexusNetworking",
                "NexusPersistence",
            ]
        ),
        .testTarget(
            name: "NexusMessagingTests",
            dependencies: [
                "NexusMessaging", "NexusDomain", "NexusNetworking",
                "NexusPersistence",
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
            ]
        ),
        .testTarget(
            name: "NexusE2EETests",
            dependencies: ["NexusE2EE"]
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
                "NexusSecurity",
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
