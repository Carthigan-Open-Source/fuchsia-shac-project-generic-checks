shac generic checks
=======================================

This repository contains common generic (non-project-specific) checks for
[shac](https://fuchsia.googlesource.com/shac-project/shac).

## Checks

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
`ifttt_test.star`.

Then load and register the check in your root `shac.star`:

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
