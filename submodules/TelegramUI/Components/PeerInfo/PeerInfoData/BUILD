load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "PeerInfoData",
    module_name = "PeerInfoData",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/PeerPresenceStatusManager",
        "//submodules/TelegramStringFormatting",
        "//submodules/TelegramPresentationData",
        "//submodules/PeerAvatarGalleryUI",
        "//submodules/TelegramUIPreferences",
        "//submodules/TelegramNotices",
        "//submodules/AccountUtils",
        "//submodules/DeviceAccess",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode",
        "//submodules/PhotoResources",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode",
        "//submodules/WebUI",
        "//submodules/WalletContext",
        "//submodules/TemporaryCachedPeerDataManager",
        "//Reza/RGLocalGifts:RGLocalGifts",
        "//Reza/RGRegDateScheme:RGRegDateScheme",
        "//Reza/RGRegDate:RGRegDate",
        "//Reza/RGSimpleSettings:RGSimpleSettings",
        "//Reza/RGFeatureSignals:RGFeatureSignals",
    ],
    visibility = [
        "//visibility:public",
    ],
)
