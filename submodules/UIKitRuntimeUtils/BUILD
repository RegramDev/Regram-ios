
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "UIKitRuntimeUtils",
    enable_modules = True,
    module_name = "UIKitRuntimeUtils",
    srcs = glob([
        "Source/UIKitRuntimeUtils/*.m",
    ]),
    copts = [
        "-Wno-error",
        "-Wno-error",  # MARK: Regram — iOS 13 deployment target trips libc++ #warnings on the iOS 27 SDK
    ],
    hdrs = glob([
        "Source/UIKitRuntimeUtils/*.h",
    ]),
    includes = [
      "Source",
    ],
    deps = [
      "//submodules/AsyncDisplayKit",
      "//submodules/ObjCRuntimeUtils",
    ],
    sdk_frameworks = [
      "Foundation",
      "UIKit",
      "WebKit",
    ],
    visibility = [
        "//visibility:public",
    ],
)
