
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "libphonenumber",
    enable_modules = True,
    module_name = "libphonenumber",
    srcs = glob([
        "Sources/*.m",
        "Sources/*.h",
    ]),
    hdrs = glob([
        "PublicHeaders/**/*.h",
    ]),
    includes = [
        "PublicHeaders",
    ],
    sdk_frameworks = [
      "Foundation",
    ],
    copts = [
        "-Wno-error",
        "-Wno-error",  # MARK: Regram — iOS 13 deployment target trips libc++ #warnings on the iOS 27 SDK
    ],
    visibility = [
        "//visibility:public",
    ],
)
