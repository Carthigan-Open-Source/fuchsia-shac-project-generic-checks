shac generic checks
=======================================

This repository contains common generic (non-project-specific) checks for
[shac](https://fuchsia.googlesource.com/shac-project/shac).

## Setup

Declare `shac-project/generic-checks` with an alias in `shac.textproto`:

```protobuf
min_shac_version: "0.1.69"
requirements {
  direct {
    url: "fuchsia.googlesource.com/shac-project/generic-checks"
    alias: "generic-checks"
    version: "<40-character commit SHA>"
  }
}
```

To use a local vendored copy instead of fetching from Git, set the top-level
`vendor_path` field in `shac.textproto` (making `version` optional). shac
expects the checkout at
`<vendor_path>/fuchsia.googlesource.com/shac-project/generic-checks` (by `url`,
not `alias`). Repositories that track vendored files directly in Git (rather
than as a submodule) should also add `ignore: "/<vendor_path>"` so `shac check`
and `shac test` do not discover this repository's own `shac.star` and
`*_test.star` files.

## Checks

### copyright

`copyright.star` verifies that affected source files start with a leading
comment header matching at least one regular expression in the required
`allowed_patterns` argument.

By default, it checks common source file extensions (`DEFAULT_GLOB`, excluding
generated protobuf files such as `*.pb.go` and `*_pb2.py`, empty files, binary
files, deleted files, and symlinks). Leading comment delimiters (`//`, `#`,
`/* ... */`, `<!-- ... -->`, `--`, `;`, `::`, `REM`, `%`), leading blank lines,
`#!` shebangs, and XML/DOCTYPE declarations within the first 20 lines are
stripped before matching `allowed_patterns`, so callers can write one
language-agnostic regex without repeating comment syntax and without matching
code strings or docstrings.

`glob` follows standard `shac` `ctx.scm.affected_files(glob = ...)` semantics
(defaulting to `DEFAULT_GLOB`; use `DEFAULT_GLOB + [...]` to extend). Use
`exclude` to omit paths or patterns without overriding `DEFAULT_GLOB`.

Load and register the check in your root `shac.star`:

```python
load("@generic-checks//copyright.star", "DEFAULT_GLOB", "copyright")

_FUCHSIA_BSD_RE = (
    r"(?m)^Copyright \d{4} The Fuchsia Authors\.(?: All rights reserved\.)?\n" +
    r"Use of this source code is governed by a BSD-style license that can be\n" +
    r"found in the LICENSE file\.$"
)

shac.register_check(copyright.with_args(
    allowed_patterns = [_FUCHSIA_BSD_RE],
    exclude = ["/third_party/**", "/vendor/**"],
))

# Extend the default extensions, emit warnings, or customize the message:
shac.register_check(copyright.with_args(
    allowed_patterns = [_FUCHSIA_BSD_RE],
    glob = DEFAULT_GLOB + ["*.proto"],
    exclude = ["/third_party/**"],
    level = "warning",
    message = "Missing or invalid Fuchsia BSD copyright header.",
))
```

See the docstring in `copyright.star` for all supported `with_args(...)` options
(`allowed_patterns`, `level`, `glob`, `exclude`, `max_lines`, `message`).

### ifttt

`ifttt.star` enforces `LINT.IfChange` / `LINT.ThenChange` (IfThisThenThat)
blocks per commit: when lines inside a block change, the files or labeled
blocks listed in its `ThenChange` comment must change in the same commit too,
and newly added or modified `ThenChange` target paths are verified to exist in
the repository. Each directive must be the only content of a comment:

```python
# LINT.IfChange
...
# LINT.ThenChange(path/to/other_file.txt)
```

```c++
// LINT.IfChange(my_label)
...
// LINT.ThenChange(//path/to/other_file.txt:other_label)
```

See the docstring in `ifttt.star` for path resolution and operator details.

Requires shac 0.1.69 or newer.

Load and register the check in your root `shac.star`:

```python
load("@generic-checks//ifttt.star", "ifttt")

shac.register_check(ifttt)

# Or, to emit warnings instead of errors for unchanged targets, or exclude paths:
shac.register_check(ifttt.with_args(level = "warning", glob = ["**", "!/third_party/**"]))
```

Developers can skip the check for a commit (including directive syntax errors,
such as incompatible upstream directives in vendored files) by adding
`NO_IFTTT=<reason>` in the commit message's git trailer/footer block or in its
own paragraph after a blank line.
