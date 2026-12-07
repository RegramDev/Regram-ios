
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "SSignalKit",
    enable_modules = True,
    module_name = "SSignalKit",
    srcs = glob([
        "Source/SSignalKit/*.m",
    ]),
    copts = [
        "-Wno-error",
        "-Wno-error",  # MARK: Regram — iOS 13 deployment target trips libc++ #warnings on the iOS 27 SDK
    ],
    hdrs = glob([
        "Source/SSignalKit/*.h",
    ]),
    includes = [
      "Source",
    ],
    deps = [
    ],
    sdk_frameworks = [
      "Foundation",
    ],
    visibility = [
        "//visibility:public",
    ],
)
