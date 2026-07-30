"""`flutter_native_asset` — captures Native Assets `CodeAsset` metadata.

Composes existing primitives. The rule does not produce or rebuild a
binary; it only reads `CcSharedLibraryInfo` (or nothing, for non-bundled
modes) and stamps a `FlutterNativeAssetInfo` provider that the
application-side aggregator reads to emit the `--native-assets`
manifest the frontend_server consumes.

Four currently-supported `LinkMode` values:

  * `dynamic_loading_bundle` — `library` (a `cc_shared_library`) is
    required; the rule grabs the per-platform shared library File from
    `CcSharedLibraryInfo.linker_input.libraries[0].dynamic_library` and
    plumbs both the manifest entry and the file (so the platform
    application rule can embed it).
  * `dynamic_loading_system` — `system_uri` is required (e.g.
    `libsqlite3.so.0`); manifest-only entry, no bundling.
  * `dynamic_loading_executable` — manifest-only entry; engine looks up
    symbols in the runner executable.
  * `dynamic_loading_process` — manifest-only entry; engine uses
    `dlsym(RTLD_DEFAULT, …)`.

`static` is rejected with a pointer to the upstream Dart tracker —
neither the Dart SDK nor the Flutter engine implement static linking
of Native Assets today.
"""

load("@rules_cc//cc/common:cc_shared_library_info.bzl", "CcSharedLibraryInfo")
load("//flutter:providers.bzl", "FlutterInfo", "FlutterNativeAssetInfo")
load("//flutter/private:flutter_native_assets.bzl", "APPLE_TARGET_OSES", "apple_native_asset_framework_name")

# Matches flutter_tools' `createInfoPlist`
# (isolated/native_assets/macos/native_assets_host.dart). The bundle
# identifier substitution mirrors its `replaceAll('_', '-')`, since an
# identifier may not contain underscores.
_FRAMEWORK_INFO_PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>CFBundleDevelopmentRegion</key>
\t<string>en</string>
\t<key>CFBundleExecutable</key>
\t<string>{name}</string>
\t<key>CFBundleIdentifier</key>
\t<string>{bundle_id}</string>
\t<key>CFBundleInfoDictionaryVersion</key>
\t<string>6.0</string>
\t<key>CFBundleName</key>
\t<string>{name}</string>
\t<key>CFBundlePackageType</key>
\t<string>FMWK</string>
\t<key>CFBundleShortVersionString</key>
\t<string>1.0</string>
\t<key>CFBundleSignature</key>
\t<string>????</string>
\t<key>CFBundleVersion</key>
\t<string>1.0</string>
\t<key>MinimumOSVersion</key>
\t<string>{minimum_os_version}</string>
</dict>
</plist>
"""

def _package_apple_framework(ctx, cc_dylib, bundle_filename):
    """Wrap `cc_dylib` in a `<Name>.framework`, the way flutter_tools does.

    A bundled code asset on Apple is not a loose dylib. flutter_tools'
    `copyNativeCodeAssets{IOS,MacOS}` build a framework per asset, set the
    install name to `@rpath/<Name>.framework/<Name>`, and write an
    `Info.plist`; the manifest then records `<Name>.framework/<Name>`, which
    is what the engine hands to `dlopen`. The framework form matters at
    runtime: dyld resolves a relative *framework* path against the app
    bundle, whereas a bare `foo.dylib` only ever hits the system library
    fallback paths.

    Emitted flat (binary and `Info.plist` directly under `<Name>.framework/`)
    on both platforms. flutter_tools builds the versioned layout on macOS —
    that is the convention for a shipped macOS app, and matching it here
    needs symlink outputs, so it is deliberately left as follow-up work.

    Returns:
        `(depset[File], framework_name)`.
    """
    framework_name = apple_native_asset_framework_name(bundle_filename)
    if not framework_name:
        fail("flutter_native_asset: bundle_filename %r has no usable framework name." % bundle_filename)

    framework_binary = ctx.actions.declare_file(
        "%s.framework/%s" % (framework_name, framework_name),
    )
    install_name = "@rpath/%s.framework/%s" % (framework_name, framework_name)
    ctx.actions.run_shell(
        command = 'cp "$1" "$2" && chmod +w "$2" && xcrun install_name_tool -id "$3" "$2"',
        arguments = [cc_dylib.path, framework_binary.path, install_name],
        inputs = [cc_dylib],
        outputs = [framework_binary],
        mnemonic = "FlutterNativeAssetFramework",
        progress_message = "Packaging %s into %s.framework" % (bundle_filename, framework_name),
    )

    # The Apple transition that compiles the dylib owns its effective
    # deployment target. It can be higher than rules_flutter's default (for
    # example an app at iOS 15.6), and App Store Connect error 90208 rejects a
    # framework whose plist claims an older MinimumOSVersion than the Mach-O's
    # LC_BUILD_VERSION.minos. Read the authoritative value from the packaged
    # binary rather than trying to reconstruct the transition here.
    minimum_os_placeholder = "__RULES_FLUTTER_MINIMUM_OS_VERSION__"
    info_plist_template = ctx.actions.declare_file(
        "%s.framework/_Info.plist.template" % framework_name,
    )
    ctx.actions.write(
        info_plist_template,
        _FRAMEWORK_INFO_PLIST.format(
            name = framework_name,
            bundle_id = ("io.flutter.flutter.native_assets.%s" % framework_name).replace("_", "-"),
            minimum_os_version = minimum_os_placeholder,
        ),
    )

    info_plist = ctx.actions.declare_file("%s.framework/Info.plist" % framework_name)
    ctx.actions.run_shell(
        command = """
set -e
minimum_os="$(xcrun vtool -show-build "$1" | awk '$1 == "minos" { print $2; exit }')"
if [ -z "$minimum_os" ]; then
  echo "flutter_native_asset: could not read LC_BUILD_VERSION.minos from $1" >&2
  exit 1
fi
sed "s/$3/$minimum_os/g" "$2" > "$4"
""",
        arguments = [
            framework_binary.path,
            info_plist_template.path,
            minimum_os_placeholder,
            info_plist.path,
        ],
        inputs = [framework_binary, info_plist_template],
        outputs = [info_plist],
        mnemonic = "FlutterNativeAssetInfoPlist",
        progress_message = "Writing %s.framework Info.plist deployment target" % framework_name,
    )

    return depset([framework_binary, info_plist]), framework_name

_VALID_LINK_MODES = (
    "dynamic_loading_bundle",
    "dynamic_loading_system",
    "dynamic_loading_executable",
    "dynamic_loading_process",
)

_VALID_TARGET_OSES = ("macos", "ios", "linux", "windows", "android")

def _extract_dynamic_library(library_target):
    """Pull the dynamic-library File out of a `cc_shared_library` target.

    `cc_shared_library` advertises its produced shared library through
    `CcSharedLibraryInfo.linker_input.libraries[*].dynamic_library`.
    There's exactly one such library per `cc_shared_library`; we return
    it directly.
    """
    if CcSharedLibraryInfo not in library_target:
        fail(
            "flutter_native_asset(library = %s) must point at a target " % library_target.label +
            "that provides CcSharedLibraryInfo (i.e. a `cc_shared_library`).",
        )
    info = library_target[CcSharedLibraryInfo]
    libraries = info.linker_input.libraries
    if not libraries:
        fail("flutter_native_asset: `library` %s has no libraries in its CcSharedLibraryInfo" % library_target.label)
    for lib in libraries:
        if lib.dynamic_library != None:
            return lib.dynamic_library
    fail("flutter_native_asset: `library` %s has no dynamic_library File on its CcSharedLibraryInfo" % library_target.label)

def _flutter_native_asset_impl(ctx):
    link_mode = ctx.attr.link_mode

    if link_mode == "static":
        fail(
            "flutter_native_asset: link_mode = \"static\" is reserved by the " +
            "Dart SDK but not yet implemented by either the Dart or Flutter " +
            "runtimes. Track upstream support at " +
            "https://github.com/dart-lang/sdk/issues/49418. Use " +
            "`dynamic_loading_bundle` for embedded shared libraries until " +
            "that lands.",
        )

    if link_mode not in _VALID_LINK_MODES:
        fail(
            "flutter_native_asset: invalid link_mode %r. Expected one of: %s." % (
                link_mode,
                ", ".join(_VALID_LINK_MODES),
            ),
        )

    if ctx.attr.target_os not in _VALID_TARGET_OSES:
        fail(
            "flutter_native_asset: target_os %r is not one of %s." % (
                ctx.attr.target_os,
                ", ".join(_VALID_TARGET_OSES),
            ),
        )

    files_depset = depset()
    bundle_filename = ""
    system_uri = ""

    if link_mode == "dynamic_loading_bundle":
        if ctx.attr.library == None:
            fail("flutter_native_asset: link_mode = \"dynamic_loading_bundle\" requires `library = <cc_shared_library>`.")
        if not ctx.attr.bundle_filename:
            fail("flutter_native_asset: link_mode = \"dynamic_loading_bundle\" requires `bundle_filename = \"<basename>\"`.")
        if ctx.attr.system_uri:
            fail("flutter_native_asset: `system_uri` is only valid with link_mode = \"dynamic_loading_system\".")
        cc_dylib = _extract_dynamic_library(ctx.attr.library)
        bundle_filename = ctx.attr.bundle_filename

        if ctx.attr.target_os in APPLE_TARGET_OSES:
            files_depset, _ = _package_apple_framework(ctx, cc_dylib, bundle_filename)
        else:
            # Re-declare the dylib in this rule's output namespace at
            # `<bundle_filename>`. The platform bundling machinery uses the
            # file's package-relative path inside the destination directory,
            # and a raw cc_shared_library output's short_path lives under
            # `_solib_<arch>/...` which trips
            # `bundle_paths.owner_relative_path`.
            #
            # If the underlying cc_shared_library uses the same filename for
            # its `shared_lib_name`, this declare_file collides; the overlay
            # is responsible for naming `cc_shared_library(shared_lib_name)`
            # to something other than the bundle filename. The error from
            # Bazel ("file is generated by these conflicting actions") is the
            # signal to rename.
            dylib = ctx.actions.declare_file(bundle_filename)
            ctx.actions.symlink(output = dylib, target_file = cc_dylib)
            files_depset = depset([dylib])
    elif link_mode == "dynamic_loading_system":
        if not ctx.attr.system_uri:
            fail("flutter_native_asset: link_mode = \"dynamic_loading_system\" requires `system_uri = \"<uri>\"`.")
        if ctx.attr.library != None:
            fail("flutter_native_asset: `library` is only valid with link_mode = \"dynamic_loading_bundle\".")
        if ctx.attr.bundle_filename:
            fail("flutter_native_asset: `bundle_filename` is only valid with link_mode = \"dynamic_loading_bundle\".")
        system_uri = ctx.attr.system_uri
    else:  # dynamic_loading_executable / dynamic_loading_process
        if ctx.attr.library != None:
            fail("flutter_native_asset: `library` is only valid with link_mode = \"dynamic_loading_bundle\".")
        if ctx.attr.bundle_filename:
            fail("flutter_native_asset: `bundle_filename` is only valid with link_mode = \"dynamic_loading_bundle\".")
        if ctx.attr.system_uri:
            fail("flutter_native_asset: `system_uri` is only valid with link_mode = \"dynamic_loading_system\".")

    asset_info = FlutterNativeAssetInfo(
        asset_id = ctx.attr.asset_id,
        link_mode = link_mode,
        files = files_depset,
        target_os = ctx.attr.target_os,
        bundle_filename = bundle_filename,
        system_uri = system_uri,
    )

    # Mirror the FlutterInfo shape so flutter_native_asset targets can be
    # listed directly in `flutter_application(deps = ...)` if a workspace
    # prefers that over routing through `flutter_plugin(native_assets = ...)`.
    flutter_info = FlutterInfo(
        asset_dirs = depset(),
        shader_srcs = depset(),
        plugins = [],
        transitive_native_libs = depset(),
        apple_plugin_libraries = depset(),
        linux_plugin_libraries = depset(),
        windows_plugin_libraries = depset(),
        android_plugin_libraries = depset(),
        apple_privacy_manifests = depset(),
        native_assets = depset([asset_info]),
        data_assets = depset(),
        pub_fonts = depset(),
        pub_assets = depset(),
        pub_shaders = depset(),
    )

    return [
        DefaultInfo(files = files_depset),
        asset_info,
        flutter_info,
    ]

flutter_native_asset = rule(
    implementation = _flutter_native_asset_impl,
    attrs = {
        "asset_id": attr.string(
            doc = "The Dart asset id (e.g. `package:objective_c/objective_c.dylib`). " +
                  "This is the string user code passes to `DynamicLibrary.open(...)` " +
                  "via the kernel manifest the frontend_server reads.",
            mandatory = True,
        ),
        "link_mode": attr.string(
            doc = "Link mode. One of `dynamic_loading_bundle`, " +
                  "`dynamic_loading_system`, `dynamic_loading_executable`, " +
                  "`dynamic_loading_process`. The reserved `static` mode " +
                  "fails fast — neither Dart nor Flutter implements it today.",
            mandatory = True,
            values = list(_VALID_LINK_MODES) + ["static"],
        ),
        "library": attr.label(
            doc = "A `cc_shared_library` target whose dynamic library will be " +
                  "embedded into the app bundle. Required for " +
                  "`dynamic_loading_bundle`; forbidden for the other modes.",
            providers = [CcSharedLibraryInfo],
        ),
        "bundle_filename": attr.string(
            doc = "Filename inside the platform bundle slot (e.g. " +
                  "`objective_c.dylib`). Required for `dynamic_loading_bundle`.",
        ),
        "system_uri": attr.string(
            doc = "System library URI, e.g. `libsqlite3.so.0`. Required for " +
                  "`dynamic_loading_system`.",
        ),
        "target_os": attr.string(
            doc = "Target OS this asset applies to.",
            mandatory = True,
            values = list(_VALID_TARGET_OSES),
        ),
    },
    doc = "Captures a Native Assets `CodeAsset` declaration. Composes existing rules — does not produce or rebuild any binary itself.",
    provides = [FlutterNativeAssetInfo, FlutterInfo],
)
