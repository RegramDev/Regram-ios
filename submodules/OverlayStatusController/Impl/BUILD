
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "OverlayStatusControllerImpl",
    module_name = "OverlayStatusControllerImpl",
    srcs = glob([
        "Sources/**/*.m",
    ]),
    hdrs = glob([
        "Sources/**/*.h",
    ]),
    includes = [
        "Sources",
    ],
    copts = [
        "-Wno-error",
        "-Wno-error",  # MARK: Regram — iOS 13 deployment target trips libc++ #warnings on the iOS 27 SDK
    ],
    visibility = [
        "//visibility:public",
    ],
)
