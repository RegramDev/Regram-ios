
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "FFMpegBinding",
    module_name = "FFMpegBinding",
    enable_modules = True,
    srcs = glob([
        "Sources/**/*.m",
        "Sources/**/*.h",
    ], allow_empty=True),
    hdrs = glob([
        "Public/**/*.h",
    ]),
    copts = [
        "-Wno-error",
        "-Wno-error",  # MARK: Regram — iOS 13 deployment target trips libc++ #warnings on the iOS 27 SDK
    ],
    includes = [
        "Public",
    ],
    deps = [
        "//submodules/ffmpeg",
    ],
    sdk_frameworks = [
        "CoreMedia",
    ],
    visibility = [
        "//visibility:public",
    ]
)
