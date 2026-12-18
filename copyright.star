# Copyright 2026 The Fuchsia Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

"""Copyright and license header check.

Verifies that affected source files start with a leading comment header matching
at least one caller-supplied regular expression in `allowed_patterns`.

By default, inspects common source code file extensions (`DEFAULT_GLOB`,
excluding generated protobuf files, empty/whitespace-only files, deleted files,
symlinks, and binary files). Leading comment delimiters (`//`, `#`, `/* ... */`,
`<!-- ... -->`, `--`, `;`, `::`, `REM`, `%`), leading blank lines, `#!`
shebangs, and XML/DOCTYPE declarations are stripped before matching
`allowed_patterns`, so callers can write language-agnostic patterns without
repeating comment syntax and without accidentally matching string literals or
docstrings.

Configure with `copyright.with_args(allowed_patterns = [...], ...)`. Supported
options are `allowed_patterns` (required), `level`, `glob`, `exclude`,
`max_lines`, and `message`.
"""

DEFAULT_GLOB = [
    "*.bash",
    "*.bzl",
    "*.c",
    "*.cc",
    "*.cjs",
    "*.cpp",
    "*.cxx",
    "*.dart",
    "*.gn",
    "*.gni",
    "*.go",
    "*.h",
    "*.hh",
    "*.hpp",
    "*.hxx",
    "*.java",
    "*.js",
    "*.jsx",
    "*.kt",
    "*.mjs",
    "*.py",
    "*.rs",
    "*.sh",
    "*.star",
    "*.ts",
    "*.tsx",
    "!*.pb.go",
    "!*_pb2.py",
    "!*_pb2_grpc.py",
]

_DEFAULT_MAX_LINES = 20
_MIN_READ_BYTES = 8192

_CPP_DIRECTIVE_RE = (
    r"^#(?:include|define|ifdef|ifndef|if\b|elif\b|else\b|endif\b|" +
    r"pragma\b|error\b|undef\b|line\b)"
)

_DEFAULT_MISSING_MSG = "Missing or invalid copyright header."

def _resolve_glob(glob, exclude):
    """Validates and combines `glob` and `exclude` into a list of patterns."""
    if glob == None:
        patterns = list(DEFAULT_GLOB)
    elif type(glob) == "string":
        if not glob:
            fail("glob pattern cannot be empty")
        patterns = [glob]
    elif type(glob) in ("list", "tuple"):
        patterns = []
        for p in glob:
            if type(p) != "string" or not p:
                fail("glob patterns must be non-empty strings, got %r" % (p,))
            patterns.append(p)
    else:
        fail("invalid glob %r; expected a string or sequence of strings" % (glob,))

    if exclude == None:
        raw_exclude = []
    elif type(exclude) == "string":
        if not exclude or exclude == "!":
            fail("exclude pattern cannot be empty")
        raw_exclude = [exclude]
    elif type(exclude) in ("list", "tuple"):
        raw_exclude = []
        for p in exclude:
            if type(p) != "string" or not p or p == "!":
                fail("exclude patterns must be non-empty strings, got %r" % (p,))
            raw_exclude.append(p)
    else:
        fail("invalid exclude %r; expected a string or sequence of strings" % (exclude,))

    if not patterns:
        return []

    exclusions = [p if p.startswith("!") else "!" + p for p in raw_exclude]
    return patterns + exclusions

def _resolve_allowed_patterns(ctx, allowed_patterns):
    """Normalizes and validates required `allowed_patterns` into a list of regexes."""
    if allowed_patterns == None:
        fail("allowed_patterns is required; configure it with copyright.with_args(allowed_patterns = [...])")
    if type(allowed_patterns) == "string":
        if not allowed_patterns:
            fail("allowed_patterns cannot be empty")
        patterns = [allowed_patterns]
    elif type(allowed_patterns) in ("list", "tuple"):
        if not allowed_patterns:
            fail("allowed_patterns cannot be empty")
        patterns = []
        for p in allowed_patterns:
            if type(p) != "string" or not p:
                fail("allowed_patterns entries must be non-empty strings, got %r" % (p,))
            patterns.append(p)
    else:
        fail(
            "invalid allowed_patterns %r; expected a regex string or sequence of regex strings" %
            (allowed_patterns,),
        )

    # Validate each regex upfront so malformed patterns fail even when no files
    # are affected.
    for p in patterns:
        ctx.re.match(p, "")
    return patterns

def _extract_header_comment_text(ctx, lines):
    """Extracts comment text from the leading comment/preamble block of a file."""
    block_end = ""
    collected = []

    for line in lines:
        s = line.strip()
        if block_end:
            end_idx = s.find(block_end)
            if end_idx != -1:
                before = s[:end_idx]
                after = s[end_idx + len(block_end):].strip()
                if block_end == "*/":
                    before = before.lstrip("*!").rstrip("*").strip()
                else:
                    before = before.strip()
                if before:
                    collected.append(before)
                block_end = ""
                if after:
                    break
            else:
                if block_end == "*/":
                    s = s.lstrip("*").strip()
                if s or collected:
                    collected.append(s)
            continue

        if not s:
            if collected:
                collected.append("")
            continue

        # Skip shebangs (but not Rust inner attributes like `#![no_std]`) and
        # XML/HTML declarations before the header comment.
        if s.startswith("#!") and not s.startswith("#!["):
            continue
        if s.startswith("<?xml") or s.lower().startswith("<!doctype"):
            continue

        if s.startswith("/*"):
            rest = s[2:]
            end_idx = rest.find("*/")
            if end_idx != -1:
                inner = rest[:end_idx].lstrip("*!").rstrip("*").strip()
                after = rest[end_idx + 2:].strip()
                if inner:
                    collected.append(inner)
                if after:
                    break
            else:
                inner = rest.lstrip("*!").strip()
                if inner:
                    collected.append(inner)
                block_end = "*/"
            continue

        if s.startswith("<!--"):
            rest = s[4:]
            end_idx = rest.find("-->")
            if end_idx != -1:
                inner = rest[:end_idx].strip()
                after = rest[end_idx + 3:].strip()
                if inner:
                    collected.append(inner)
                if after:
                    break
            else:
                inner = rest.strip()
                if inner:
                    collected.append(inner)
                block_end = "-->"
            continue

        if s.startswith("//"):
            body = s.lstrip("/")
            if body.startswith("!"):
                body = body[1:]
            body = body.strip()
            if body or collected:
                collected.append(body)
            continue

        if s.startswith("#"):
            if (
                s.startswith("#[") or
                s.startswith("#![") or
                ctx.re.match(_CPP_DIRECTIVE_RE, s)
            ):
                break
            body = s.lstrip("#").strip()
            if body or collected:
                collected.append(body)
            continue

        if s.startswith("--"):
            body = s.lstrip("-").strip()
            if body or collected:
                collected.append(body)
            continue

        if s.startswith(";"):
            body = s.lstrip(";").strip()
            if body or collected:
                collected.append(body)
            continue

        if s.startswith("::"):
            body = s.lstrip(":").strip()
            if body or collected:
                collected.append(body)
            continue

        upper = s.upper()
        if upper == "REM" or upper.startswith("REM ") or upper.startswith("REM\t"):
            body = s[3:].strip()
            if body or collected:
                collected.append(body)
            continue

        if s.startswith("%"):
            body = s.lstrip("%").strip()
            if body or collected:
                collected.append(body)
            continue

        break

    return "\n".join(collected).rstrip("\n")

def _matches_any(ctx, comment_text, patterns):
    """Returns True if any pattern in `patterns` matches `comment_text`."""
    for pat in patterns:
        if ctx.re.match(pat, comment_text):
            return True
    return False

def _copyright(
        ctx,
        allowed_patterns = None,
        level = "error",
        glob = None,
        exclude = [],
        max_lines = _DEFAULT_MAX_LINES,
        message = None):
    """Checks that affected source files start with an allowed copyright header.

    Args:
      ctx: A ctx instance.
      allowed_patterns: Required RE2 regex string or non-empty sequence of RE2
        regex strings matched against the extracted leading comment text within
        the first `max_lines` lines of each checked file (passing if any pattern
        matches). Comment delimiters (`//`, `#`, `/* ... */`, etc.) are stripped
        before matching so patterns are language-agnostic and code strings or
        docstrings cannot match.
      level: The level of findings to emit ("notice", "warning", or "error").
      glob: Optional gitignore-style glob string or sequence of glob strings
        passed to `ctx.scm.affected_files(glob = ...)` with standard shac
        semantics. Defaults to `DEFAULT_GLOB` (common source code extensions,
        excluding generated protobuf files). Extend via `DEFAULT_GLOB + [...]`.
      exclude: Optional gitignore-style pattern string or sequence of patterns
        to exclude from the files matched by `glob` (or `DEFAULT_GLOB`). Entries
        without a leading `!` are automatically prefixed with `!`.
      max_lines: Maximum number of lines from the top of each file to inspect.
        Defaults to 20.
      message: Optional custom finding message to emit when a file does not
        match any pattern in `allowed_patterns`.
    """
    if level not in ("notice", "warning", "error"):
        fail("invalid level %r; expected 'notice', 'warning', or 'error'" % level)
    if type(max_lines) != "int" or max_lines <= 0:
        fail("invalid max_lines %r; expected a positive int" % (max_lines,))
    if message != None and (type(message) != "string" or not message):
        fail("invalid message %r; expected a non-empty string" % (message,))

    patterns = _resolve_allowed_patterns(ctx, allowed_patterns)
    glob_patterns = _resolve_glob(glob, exclude)
    if not glob_patterns:
        return

    read_bytes = max(_MIN_READ_BYTES, max_lines * 512)
    affected = ctx.scm.affected_files(glob = glob_patterns)

    for path in sorted(affected):
        raw_bytes = ctx.io.read_file(path, size = read_bytes)
        if 0 in raw_bytes:
            continue
        raw = str(raw_bytes)
        if raw.startswith("\ufeff"):
            raw = raw[len("\ufeff"):]
        if not raw.strip():
            continue

        header_lines = [line.rstrip("\r") for line in raw.splitlines()[:max_lines]]
        comment_text = _extract_header_comment_text(ctx, header_lines)
        if not _matches_any(ctx, comment_text, patterns):
            ctx.emit.finding(
                level = level,
                message = message if message != None else _DEFAULT_MISSING_MSG,
                filepath = path,
                line = 1,
            )

copyright = shac.check(_copyright)
