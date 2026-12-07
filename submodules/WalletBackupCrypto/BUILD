
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "WalletBackupCrypto",
    module_name = "WalletBackupCrypto",
    enable_modules = True,
    srcs = glob(["Sources/**/*.mm"]),
    hdrs = glob(["PublicHeaders/**/*.h"]),
    includes = ["PublicHeaders"],
    copts = ["-Werror"],
    "-Wno-error",  # MARK: Regram — iOS 13 deployment target trips libc++ #warnings on the iOS 27 SDK
    cxxopts = [
        "-Werror",
        "-Wno-error",  # MARK: Regram — iOS 13 deployment target trips libc++ #warnings on the iOS 27 SDK
        "-std=c++17",
    ],
    deps = ["//third-party/td:td"],
    sdk_frameworks = [
        "Foundation",
        "Security",
    ],
    visibility = ["//visibility:public"],
)

