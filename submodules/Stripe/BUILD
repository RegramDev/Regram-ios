
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "Stripe",
    enable_modules = True,
    module_name = "Stripe",
    srcs = glob([
        "Sources/**/*.m",
        "Sources/**/*.h",
    ]),
    hdrs = glob([
        "PublicHeaders/**/*.h",
    ]),
    includes = [
        "PublicHeaders",
    ],
    copts = [
        "-I{}/PublicHeaders/Stripe".format(package_name()),
        "-Wno-error",
        "-Wno-error",  # MARK: Regram — iOS 13 deployment target trips libc++ #warnings on the iOS 27 SDK
    ],
    sdk_frameworks = [
        "Foundation",
        "UIKit",
        "AddressBook",
    ],
    weak_sdk_frameworks = [
        "PassKit",
    ],
    visibility = [
        "//visibility:public",
    ],
)
