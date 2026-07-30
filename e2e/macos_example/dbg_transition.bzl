"""Force `-c dbg` on a dependency, so one `bazel test` covers both modes.

`profile = True` and `-c dbg` combined is the case that keeps breaking: profile
is AOT regardless of `-c`, so every predicate deriving the debug/AOT split from
`COMPILATION_MODE` alone disagrees with it, and a plain `build_test` at the
default `fastbuild` never notices — `COMPILATION_MODE != "dbg"` is already true
there, so the two predicates agree by accident.

A `--config` plus a second CI invocation would also pin it, but only for as
long as someone remembers to run it. Transitioning the dep means `bazel test
//...` covers it at whatever mode the outer invocation uses.
"""

def _force_dbg_transition_impl(_settings, _attr):
    return {"//command_line_option:compilation_mode": "dbg"}

_force_dbg_transition = transition(
    implementation = _force_dbg_transition_impl,
    inputs = [],
    outputs = ["//command_line_option:compilation_mode"],
)

def _built_in_dbg_impl(ctx):
    return [DefaultInfo(files = depset(transitive = [
        target[DefaultInfo].files
        for target in ctx.attr.target
    ]))]

built_in_dbg = rule(
    implementation = _built_in_dbg_impl,
    attrs = {
        "target": attr.label_list(
            doc = "Targets to build under `-c dbg`.",
            cfg = _force_dbg_transition,
            mandatory = True,
        ),
    },
    doc = "Forwards its deps' default outputs, built with `--compilation_mode=dbg`.",
)
