"""Compile a Flutter plugin's Apple sources into a swift_library.

This is the rules_flutter analog of the Podfile-driven CocoaPods build a
Flutter plugin author would otherwise rely on. It wraps `swift_library`
with the platform's Flutter framework as a dep, and routes any `.m`/
`.mm` ObjC sources through `objc_library`.

Public Tier-2 API: re-exported from `flutter/macos.bzl` and
`flutter/ios.bzl` so users can wire a monorepo plugin's BUILD.bazel
without going through the `ext/` overlay system.

Usage:

    flutter_apple_plugin_library(
        name = "my_plugin_apple_macos",
        srcs = glob(["macos/Classes/**/*.swift"]),
        module_name = "my_plugin",
        platform = "macos",
    )
"""

load("@bazel_skylib//rules:write_file.bzl", "write_file")
load("@rules_apple//apple:apple.bzl", "apple_dynamic_framework_import", "apple_dynamic_xcframework_import")
load("@rules_cc//cc:objc_library.bzl", "objc_library")
load("@rules_swift//swift:swift.bzl", "swift_library")

def _framework_modulemaps_impl(ctx):
    return [DefaultInfo(files = depset([
        f
        for f in ctx.files.framework
        if f.extension == "modulemap"
    ]))]

# Picks the `module.modulemap` file(s) out of an engine framework filegroup.
#
# rules_apple's framework/xcframework import rules classify `.modulemap` files
# into `module_map_imports`, which only ever reaches `SwiftInteropInfo` — never
# the CcInfo compilation context. (See `_classify_file_imports` in
# rules_apple's `framework_import_support.bzl`: the `header_imports` branch for
# modulemaps is gated behind the `apple.incompatible.objc_framework_propagate_
# modulemap` --define, off by default.) The consequence is that an ObjC compile
# gets `-F <dir containing Flutter{MacOS}.framework>` but the framework's
# `Modules/` directory is *absent from the sandbox*, so `@import FlutterMacOS;`
# fails with "module 'FlutterMacOS' not found" while
# `#import <FlutterMacOS/FlutterMacOS.h>` from the same file resolves fine.
#
# `@import` is the idiom pigeon emits and that most first-party plugins use, so
# we re-declare the modulemap as a compile input ourselves (via the inner
# objc_library's `textual_hdrs`) rather than asking every consumer to set a
# --define. Clang then finds it at the location `-F` already points at.
#
# For xcframeworks this relies on rules_apple's default path-based slice
# selection, where `-F` points into the *source* slice directory. Under
# `--@rules_apple//apple/build_settings:parse_xcframework_info_plist`, rules_apple
# copies the slice to a generated directory and synthesizes its own modulemap
# there; that build setting is not supported by this macro.
_framework_modulemaps = rule(
    implementation = _framework_modulemaps_impl,
    doc = "Filters an engine framework filegroup down to its Clang module maps.",
    attrs = {
        "framework": attr.label_list(
            allow_files = True,
            mandatory = True,
            doc = "Engine framework / xcframework filegroup to filter.",
        ),
    },
)

def _plugin_objc_library(
        name,
        srcs,
        headers,
        module_name,
        engine_files,
        framework_target,
        includes,
        sdk_frameworks,
        sdk_dylibs,
        copts,
        extra_deps,
        tags,
        target_compatible_with):
    """Declare the inner objc_library plus its Flutter module-map input.

    Shared by both dependency directions — only `extra_deps` and
    `includes` differ between them. Returns the target name.
    """
    objc_target = "_%s__objc" % name

    # `@import Flutter;` / `@import FlutterMacOS;` needs the engine framework's
    # own module map inside the compile sandbox; rules_apple's framework import
    # does not put it there. Declaring it as a textual header is the cheapest
    # way to make it an action input without claiming it is a header anyone
    # includes. See _framework_modulemaps.
    modulemap_target = "_%s__flutter_modulemap" % name
    _framework_modulemaps(
        name = modulemap_target,
        framework = engine_files,
        tags = tags,
        target_compatible_with = target_compatible_with,
        visibility = ["//visibility:private"],
    )

    # Set module_name so a Swift target can `@_exported import` the ObjC
    # module — this makes ObjC classes (e.g. FPPPackageInfoPlusPlugin) visible
    # to Swift consumers that `import <module_name>`.
    objc_library(
        name = objc_target,
        srcs = srcs,
        hdrs = headers,
        textual_hdrs = [":" + modulemap_target],
        includes = includes,
        sdk_frameworks = sdk_frameworks,
        sdk_dylibs = sdk_dylibs,
        module_name = "%s_objc" % module_name,
        enable_modules = True,
        copts = copts,
        deps = [":" + framework_target] + extra_deps,
        tags = tags,
        target_compatible_with = target_compatible_with,
        visibility = ["//visibility:private"],
    )
    return objc_target

def _reexport_placeholder(name, module_name, reexports, tags, target_compatible_with):
    """Write a one-line Swift file that `@_exported import`s other modules.

    swift_library requires non-empty srcs, and the module a consumer names
    in `import <module>` has to be a Swift module. This synthesizes that
    module for the two cases where the plugin's real code lives elsewhere:
    an ObjC-only plugin, and the ObjC → Swift direction where the user's
    Swift had to be moved to a differently-named module. Returns the label
    of the generated file.
    """
    placeholder_target = "_%s__swift_placeholder" % name
    content = ["// GENERATED — re-exports the real modules so Swift `import %s` works." % module_name]
    for module in reexports:
        content.append("@_exported import %s" % module)
    write_file(
        name = placeholder_target,
        out = "_%s__placeholder.swift" % name,
        content = content,
        tags = tags,
        target_compatible_with = target_compatible_with,
    )
    return ":" + placeholder_target

def _split_srcs(srcs):
    """Split srcs into (swift_files, objc_files, headers).

    Returns lists by extension so we can route ObjC through objc_library
    while keeping Swift on swift_library.
    """
    swift_files = []
    objc_files = []
    headers = []
    for f in srcs:
        if f.endswith(".swift"):
            swift_files.append(f)
        elif f.endswith(".m") or f.endswith(".mm"):
            objc_files.append(f)
        elif f.endswith(".h"):
            headers.append(f)
    return swift_files, objc_files, headers

def flutter_apple_plugin_library(
        name,
        srcs = [],
        module_name = None,
        platform = "macos",
        deps = [],
        copts = [],
        includes = [],
        sdk_frameworks = [],
        sdk_dylibs = [],
        objc_imports_swift_header = False,
        visibility = None,
        tags = None,
        **kwargs):
    """Build a Flutter plugin's Apple sources into a swift_library.

    Auto-routes `.m`/`.mm` files through an internal `objc_library`. A
    CocoaPods plugin target is a single mixed-language module; Bazel needs
    two, so the macro has to pick which half sees which. Both directions
    are supported, but not in the same target:

    * **Swift uses ObjC** (the default, and what pigeon-generated plugins
      like `camera_avfoundation` need): the `objc_library` is a dep of the
      `swift_library`, and a synthesized `@_exported import <module>_objc`
      makes the ObjC types visible to the plugin's Swift sources with no
      import statement, the way the pod's umbrella header would. A
      `<module_name>-Bridging-Header.h` in `srcs`, if present, is also
      honored via `swiftc_inputs` + `-import-objc-header`.
    * **ObjC uses Swift** (`objc_imports_swift_header = True`): the edge is
      reversed so the `.m` can `#import "<module>-Swift.h"`.

    Both `@import Flutter;` / `@import FlutterMacOS;` and `#import
    <Flutter/Flutter.h>` work in the ObjC sources — see
    `_framework_modulemaps` for why the former needs extra wiring.

    Args:
        name: Target name. Pass to runner deps (or via the aspect-based
            aggregator that discovers them automatically).
        srcs: Swift, ObjC, and header source files.
        module_name: Swift module name. Defaults to `name`.
        platform: `"macos"` or `"ios"`. Picks the Flutter framework dep.
        deps: Additional swift_library / cc_library deps (other plugins).
        copts: Additional Swift compile options.
        includes: Header search paths forwarded to the inner
            `objc_library`. Mirrors `objc_library.includes` semantics —
            each entry becomes `-I <package>/<entry>` for both the
            ObjC compile and downstream consumers, matching SwiftPM's
            `publicHeadersPath` behavior. Required for plugins that
            follow SwiftPM's canonical layout (header at
            `Sources/<pkg>/include/<pkg>/Foo.h`, `.m` does bare-basename
            `#import "Foo.h"`); without the include path the .m's import
            fails with `'Foo.h' file not found`.
        sdk_frameworks: Apple SDK frameworks to link (e.g. `["AVFoundation"]`).
            Forwarded to the inner `objc_library`. Required when the plugin's
            ObjC sources `#import <Foo/Bar.h>` against an Apple SDK
            framework — Clang's `enable_modules` auto-link metadata
            (`LC_LINKER_OPTION`) is stripped by Apple's `libtool` static-archive
            step, so explicit declaration is the only reliable path. When the
            plugin declares its frameworks in `Package.swift`'s
            `linkerSettings.linkedFramework` they are auto-detected by
            `flutter_pub_package`; otherwise users supply them here (typically
            via an `ext/<pkg>/<major>/BUILD.bazel.tpl` overlay).
        sdk_dylibs: Apple SDK dynamic libraries to link (e.g. `["c++"]`,
            `["sqlite3"]`). Forwarded to the inner `objc_library`. Same
            rationale as `sdk_frameworks`; auto-detected from
            `linkerSettings.linkedLibrary` when present.
        objc_imports_swift_header: Set when the plugin's `.m` sources
            `#import "<module_name>-Swift.h"` — the shim shape where an ObjC
            `+registerWithRegistrar:` forwards to a Swift implementation (so
            the plugin still registers from an ObjC-only host app).
            `flutter_pub_package` detects this by reading the sources and
            passes it automatically; hand-written BUILD files and `ext/`
            overlays set it themselves. A Starlark macro only sees labels, not
            file contents, so it cannot be inferred here. Mutually exclusive
            with a `<module_name>-Bridging-Header.h` in `srcs` — that is a true
            dependency cycle, and the macro fails with a message saying so.
        visibility: Target visibility.
        tags: Bazel tags. Defaults to `["manual"]` so the spoke target
            is only built when something depends on it.
        **kwargs: Forwarded to the underlying swift_library.
    """
    if platform not in ("macos", "ios"):
        fail("flutter_apple_plugin_library: platform must be 'macos' or 'ios', got '%s'" % platform)

    if tags == None:
        tags = ["manual"]

    if module_name == None:
        module_name = name

    # Both per-platform plugin spokes share the same module_name (so the
    # registrant's `import <module>` resolves identically on each platform).
    # Without target_compatible_with, both swift_library targets analyze in
    # the same configuration and produce conflicting `<module>.swiftmodule`
    # outputs. Constrain each to its OS so only one is reachable per build.
    target_compatible_with = ["@platforms//os:%s" % platform]

    swift_files, objc_files, headers = _split_srcs(srcs)

    # The Flutter framework is loaded at runtime (extracted via
    # flutter_macos_engine / flutter_ios_engine elsewhere). For
    # compile-time symbol resolution we depend on a framework import that
    # brings in the framework headers. macOS ships a dynamic framework;
    # iOS ships an xcframework wrapper.
    #
    # Select debug vs release on the same condition flutter_macos_engine /
    # flutter_ios_engine use. A `-c dbg` build bundles and links the JIT
    # engine, so compiling plugins against the AOT engine's framework would
    # put two different Flutter binaries on the link line.
    framework_target = "_%s__flutter_framework" % name
    if platform == "macos":
        engine_files = select({
            "@rules_flutter//flutter/private:dbg": ["@flutter_macos_engine//:engine_debug_library"],
            "//conditions:default": ["@flutter_macos_engine//:engine_library"],
        })
        apple_dynamic_framework_import(
            name = framework_target,
            framework_imports = engine_files,
            tags = tags,
            target_compatible_with = target_compatible_with,
            visibility = ["//visibility:private"],
        )
    else:
        engine_files = select({
            "@rules_flutter//flutter/private:dbg": ["@flutter_ios_engine_debug//:Flutter_xcframework"],
            "//conditions:default": ["@flutter_ios_engine//:Flutter_xcframework"],
        })
        apple_dynamic_xcframework_import(
            name = framework_target,
            xcframework_imports = engine_files,
            tags = tags,
            target_compatible_with = target_compatible_with,
            visibility = ["//visibility:private"],
        )

    bridging_header = None
    extra_copts = list(copts)
    for h in headers:
        if h.endswith("%s-Bridging-Header.h" % module_name):
            bridging_header = h
            extra_copts.extend([
                "-import-objc-header",
                "$(execpath %s)" % h,
            ])
            break

    if objc_imports_swift_header:
        if not objc_files:
            fail("flutter_apple_plugin_library(%s): objc_imports_swift_header = True but srcs has no .m/.mm files." % name)
        if not swift_files:
            fail("flutter_apple_plugin_library(%s): objc_imports_swift_header = True but srcs has no .swift files, so there is no Swift module to generate %s-Swift.h from." % (name, module_name))
        if bridging_header:
            fail(
                "flutter_apple_plugin_library(%s): srcs contains both %s-Bridging-Header.h " % (name, module_name) +
                "(Swift importing ObjC) and objc_imports_swift_header = True (ObjC importing Swift). " +
                "Those are opposite dependency edges and cannot both be expressed — one target has to " +
                "come first. Split the plugin into two flutter_apple_plugin_library targets, or drop " +
                "one direction.",
            )

        # ObjC → Swift. The `.m` does `#import "<module>-Swift.h"`, so the
        # objc_library has to come *after* the Swift compile that emits that
        # header. Three targets instead of two:
        #
        #   _<name>__swift  swift_library, module `<module>_swift`, emits
        #                   `<module>-Swift.h` for the ObjC side.
        #   _<name>__objc   objc_library, module `<module>_objc`, deps on it.
        #   <name>          swift_library, module `<module>`, whose only source
        #                   re-exports both.
        #
        # The user's Swift *cannot* stay in the module named `<module>`: the
        # generated registrant emits `import <package>` followed by
        # `<pluginClass>.register(with:)`, and for this plugin shape
        # `pluginClass` is the **ObjC** class (that is the entire point of the
        # shim — it lets the plugin register from an ObjC-only host app). So
        # module `<module>` must `@_exported import <module>_objc`, which puts
        # it downstream of the objc_library, which is itself downstream of the
        # Swift half. Renaming the Swift half is what breaks the cycle.
        #
        # Consequence worth knowing: `@objc` classes in the Swift half get
        # runtime names mangled with `<module>_swift` rather than `<module>`.
        # Nothing in the compile or link cares (the ObjC side reaches them
        # through the generated header's `SWIFT_CLASS` symbols), but a plugin
        # that looks its own Swift classes up by string — `NSClassFromString`,
        # a XIB's custom class, `NSKeyedUnarchiver` — would notice.
        swift_impl_target = "_%s__swift" % name
        swift_library(
            name = swift_impl_target,
            srcs = swift_files,
            module_name = "%s_swift" % module_name,
            generates_header = True,
            # Named for `<module>`, not for this target's own module, because
            # `<module>-Swift.h` is the filename the plugin's `.m` imports —
            # it is what CocoaPods would have produced.
            generated_header_name = "%s-Swift.h" % module_name,
            copts = extra_copts,
            deps = [":" + framework_target] + list(deps),
            tags = tags,
            target_compatible_with = target_compatible_with,
            visibility = ["//visibility:private"],
        )

        objc_target = _plugin_objc_library(
            name = name,
            srcs = objc_files,
            headers = headers,
            module_name = module_name,
            engine_files = engine_files,
            framework_target = framework_target,
            # `<module>-Swift.h` lands in this package's bin directory, and the
            # `.m` importing it lives in a subdirectory (`ios/Classes/…`), so
            # the quoted-include search from the importer's own directory
            # misses it. `"."` maps to `-I <pkg>` + `-I <bin>/<pkg>`, which is
            # the CocoaPods-equivalent flat search path.
            includes = list(includes) + ["."],
            sdk_frameworks = sdk_frameworks,
            sdk_dylibs = sdk_dylibs,
            copts = copts,
            extra_deps = [":" + swift_impl_target],
            tags = tags,
            target_compatible_with = target_compatible_with,
        )

        # The public module carries no code of its own — depending on the
        # objc_library pulls both archives into the link, and the re-exports
        # make `import <module>` surface the ObjC and Swift halves together,
        # the way a single CocoaPods mixed-language target would.
        swift_library(
            name = name,
            srcs = [_reexport_placeholder(
                name = name,
                module_name = module_name,
                reexports = ["%s_objc" % module_name, "%s_swift" % module_name],
                tags = tags,
                target_compatible_with = target_compatible_with,
            )],
            module_name = module_name,
            copts = copts,
            deps = [":" + objc_target],
            tags = tags,
            target_compatible_with = target_compatible_with,
            visibility = visibility,
            **kwargs
        )
        return

    swift_deps = [":" + framework_target] + list(deps)

    objc_module_name = ""
    if objc_files:
        # Swift → ObjC (or independent halves). The objc_library feeds *into*
        # the swift_library so `.m`/`.mm` sources are linked into the plugin
        # module via the produced CcInfo, and its clang module is what a
        # `<module>-Bridging-Header.h` resolves against.
        objc_module_name = "%s_objc" % module_name
        objc_target = _plugin_objc_library(
            name = name,
            srcs = objc_files,
            headers = headers,
            module_name = module_name,
            engine_files = engine_files,
            framework_target = framework_target,
            includes = includes,
            sdk_frameworks = sdk_frameworks,
            sdk_dylibs = sdk_dylibs,
            copts = copts,
            extra_deps = [],
            tags = tags,
            target_compatible_with = target_compatible_with,
        )
        swift_deps.append(":" + objc_target)

    # Make the ObjC half visible to the Swift half, and to consumers.
    #
    # Under CocoaPods a mixed plugin is one module: the ObjC types are in the
    # target's umbrella header, so plugin Swift sources use them with no import
    # statement at all (`camera_avfoundation`'s Camera.swift names pigeon's
    # `FCPCameraEventApi` cold), and a host app that does `import <module>` sees
    # the ObjC classes too. Bazel splits the two halves into separate modules,
    # so neither holds without help.
    #
    # An `@_exported import <module>_objc` in one file of the module supplies
    # both halves of that: exported imports participate in unqualified lookup
    # from every file in the importing module, and are re-exported to anything
    # that imports it. Emitting it unconditionally (not just for ObjC-only
    # plugins, which is all this used to cover) is what makes the plugin's own
    # Swift compile see pigeon's generated ObjC types.
    #
    # This is also what lets the generated registrant's `import <package>` +
    # `<pluginClass>.register(with:)` resolve when `pluginClass` names the ObjC
    # class rather than a Swift one.
    #
    # swift_library also requires non-empty srcs, so for an ObjC-only plugin
    # (e.g. package_info_plus's `.m`-only macOS impl) this same file is the
    # module's only source.
    if objc_module_name:
        swift_files = swift_files + [_reexport_placeholder(
            name = name,
            module_name = module_name,
            reexports = [objc_module_name],
            tags = tags,
            target_compatible_with = target_compatible_with,
        )]
    elif not swift_files:
        swift_files = [_reexport_placeholder(
            name = name,
            module_name = module_name,
            reexports = [],
            tags = tags,
            target_compatible_with = target_compatible_with,
        )]

    swift_library(
        name = name,
        srcs = swift_files,
        module_name = module_name,
        copts = extra_copts,
        deps = swift_deps,
        swiftc_inputs = [bridging_header] if bridging_header else [],
        tags = tags,
        target_compatible_with = target_compatible_with,
        visibility = visibility,
        **kwargs
    )
