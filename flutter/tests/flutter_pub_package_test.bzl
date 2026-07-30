"""Unit tests for Apple source-layout detection and native-asset naming."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(
    "//flutter/private:flutter_native_assets.bzl",
    "apple_native_asset_framework_name",
)
load(
    "//flutter/private:flutter_pub_package.bzl",
    "swiftpm_target_is_for_platform",
)

def _camera_avfoundation_objc_sibling_test_impl(ctx):
    """camera_avfoundation splits its pigeon ObjC into a sibling target.

    `Sources/{camera_avfoundation, camera_avfoundation_objc}`, folded back into
    one pod by the podspec. Both belong in the iOS spoke; globbing only
    `Sources/<pkg>` left every `FCP*` type out of the build.
    """
    env = unittest.begin(ctx)
    asserts.true(env, swiftpm_target_is_for_platform(
        "camera_avfoundation",
        "camera_avfoundation",
        "ios",
    ))
    asserts.true(env, swiftpm_target_is_for_platform(
        "camera_avfoundation_objc",
        "camera_avfoundation",
        "ios",
    ))
    return unittest.end(env)

def _shared_darwin_per_platform_siblings_test_impl(ctx):
    """video_player_avfoundation gates siblings by platform.

    `Sources/{video_player_avfoundation, _ios, _macos}`, matching the podspec's
    `s.ios.source_files` / `s.osx.source_files`. A naive glob-all-siblings
    would compile the macOS sources into an iOS build.
    """
    env = unittest.begin(ctx)
    pkg = "video_player_avfoundation"
    for platform, expected in [("ios", True), ("macos", True)]:
        asserts.equals(env, expected, swiftpm_target_is_for_platform(pkg, pkg, platform))
    asserts.true(env, swiftpm_target_is_for_platform(pkg + "_ios", pkg, "ios"))
    asserts.false(env, swiftpm_target_is_for_platform(pkg + "_macos", pkg, "ios"))
    asserts.false(env, swiftpm_target_is_for_platform(pkg + "_ios", pkg, "macos"))
    asserts.true(env, swiftpm_target_is_for_platform(pkg + "_macos", pkg, "macos"))

    # Some podspecs spell the macOS slice `osx` (s.osx.source_files).
    asserts.false(env, swiftpm_target_is_for_platform(pkg + "_osx", pkg, "ios"))
    asserts.true(env, swiftpm_target_is_for_platform(pkg + "_osx", pkg, "macos"))
    return unittest.end(env)

def _package_named_for_platform_test_impl(ctx):
    """A package *named* for a platform is not a foreign sibling.

    `image_picker_ios`'s own target is `Sources/image_picker_ios`; the
    `_ios` suffix must not exclude it from the macOS spoke's own package dir
    check, and must not exclude it from iOS either.
    """
    env = unittest.begin(ctx)
    asserts.true(env, swiftpm_target_is_for_platform(
        "image_picker_ios",
        "image_picker_ios",
        "ios",
    ))

    # Same directory, macOS build: still the package's own target, so the
    # equality check wins over the foreign-suffix rule.
    asserts.true(env, swiftpm_target_is_for_platform(
        "image_picker_ios",
        "image_picker_ios",
        "macos",
    ))

    # But a genuinely foreign sibling of that package is still excluded.
    asserts.false(env, swiftpm_target_is_for_platform(
        "image_picker_ios_macos",
        "image_picker_ios",
        "ios",
    ))
    return unittest.end(env)

def _unsuffixed_siblings_test_impl(ctx):
    """Siblings with non-platform suffixes belong to every platform."""
    env = unittest.begin(ctx)
    for platform in ["ios", "macos"]:
        asserts.true(env, swiftpm_target_is_for_platform("foo_objc", "foo", platform))
        asserts.true(env, swiftpm_target_is_for_platform("foo_common", "foo", platform))
        asserts.true(env, swiftpm_target_is_for_platform("FooPrivate", "foo", platform))
    return unittest.end(env)

def _apple_native_asset_framework_name_test_impl(ctx):
    """Mirrors flutter_tools' frameworkUri() name derivation.

    The engine `dlopen`s `<Name>.framework/<Name>` verbatim, so this has to
    agree with what flutter_tools would have produced for the same dylib.
    """
    env = unittest.begin(ctx)

    # Plain dylib: extension dropped.
    asserts.equals(env, "objective_c", apple_native_asset_framework_name("objective_c.dylib"))

    # A leading `lib` is dropped, but only for dylibs.
    asserts.equals(env, "foo", apple_native_asset_framework_name("libfoo.dylib"))
    asserts.equals(env, "libfoo", apple_native_asset_framework_name("libfoo"))

    # The name becomes part of a bundle identifier, so anything outside
    # [A-Za-z0-9_-] is stripped.
    asserts.equals(env, "afoo1-b_c", apple_native_asset_framework_name("a.foo1-b_c.dylib"))
    return unittest.end(env)

_t0_test = unittest.make(_camera_avfoundation_objc_sibling_test_impl)
_t1_test = unittest.make(_shared_darwin_per_platform_siblings_test_impl)
_t2_test = unittest.make(_package_named_for_platform_test_impl)
_t3_test = unittest.make(_unsuffixed_siblings_test_impl)
_t4_test = unittest.make(_apple_native_asset_framework_name_test_impl)

def flutter_pub_package_test_suite(name):
    unittest.suite(
        name,
        _t0_test,
        _t1_test,
        _t2_test,
        _t3_test,
        _t4_test,
    )
