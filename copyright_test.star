# Copyright 2026 The Fuchsia Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

load("copyright.star", "DEFAULT_GLOB", "copyright")

_FUCHSIA_BSD_RE = (
    r"(?m)^Copyright \d{4} The Fuchsia Authors\.(?: All rights reserved\.)?\n" +
    r"Use of this source code is governed by a BSD-style license that can be\n" +
    r"found in the LICENSE file\.$"
)

_CHROMIUM_BSD_RE = (
    r"(?m)^Copyright (?:\(c\) )?\d{4} The Chromium Authors\.(?: All rights reserved\.)?\n" +
    r"Use of this source code is governed by a BSD-style license that can be\n" +
    r"found in the LICENSE file\.$"
)

_LUCI_APACHE_RE = (
    r"(?m)^Copyright \d{4} The LUCI Authors\n" +
    r"Use of this source code is governed under the Apache License, Version 2\.0\n" +
    r"that can be found in the LICENSE file\.$"
)

_FUCHSIA_CHECK = copyright.with_args(allowed_patterns = [_FUCHSIA_BSD_RE])

_FUCHSIA_HASH_HEADER = (
    "# Copyright 2026 The Fuchsia Authors. All rights reserved.\n" +
    "# Use of this source code is governed by a BSD-style license that can be\n" +
    "# found in the LICENSE file.\n"
)

_FUCHSIA_SLASH_HEADER = (
    "// Copyright 2026 The Fuchsia Authors. All rights reserved.\n" +
    "// Use of this source code is governed by a BSD-style license that can be\n" +
    "// found in the LICENSE file.\n"
)

def test_language_agnostic_comment_extraction_and_preambles():
    files = {
        "hash.py": _FUCHSIA_HASH_HEADER + "\nx = 1\n",
        "slash.go": _FUCHSIA_SLASH_HEADER + "\npackage main\n",
        "no_arr.go": (
            "// Copyright 2022 The Fuchsia Authors.\n" +
            "// Use of this source code is governed by a BSD-style license that can be\n" +
            "// found in the LICENSE file.\n\npackage main\n"
        ),
        "shebang_and_encoding.py": (
            "#!/usr/bin/env python3\n" +
            "# -*- coding: utf-8 -*-\n\n" +
            _FUCHSIA_HASH_HEADER +
            "\nprint('ok')\n"
        ),
        "leading_blank_line.py": "\n\n" + _FUCHSIA_HASH_HEADER + "\nx = 1\n",
        "go_build_tag.go": (
            "//go:build linux\n\n" +
            _FUCHSIA_SLASH_HEADER +
            "\npackage main\n"
        ),
        "go_package_doc.go": (
            "// Package demo provides helpers.\n" +
            "//\n" +
            _FUCHSIA_SLASH_HEADER +
            "package demo\n"
        ),
        "rust_doc_comment.rs": (
            "//! Copyright 2026 The Fuchsia Authors. All rights reserved.\n" +
            "//! Use of this source code is governed by a BSD-style license that can be\n" +
            "//! found in the LICENSE file.\n\nfn main() {}\n"
        ),
        "c_block_stars.c": (
            "/*\n" +
            " * Copyright 2026 The Fuchsia Authors. All rights reserved.\n" +
            " * Use of this source code is governed by a BSD-style license that can be\n" +
            " * found in the LICENSE file.\n" +
            " */\nint main(void) { return 0; }\n"
        ),
        "c_block_no_stars.c": (
            "/*\n" +
            "Copyright 2026 The Fuchsia Authors. All rights reserved.\n" +
            "Use of this source code is governed by a BSD-style license that can be\n" +
            "found in the LICENSE file.\n" +
            "*/\nint main(void) { return 0; }\n"
        ),
        "c_banner_block.h": (
            "/*************************************\n" +
            " * Copyright 2026 The Fuchsia Authors.\n" +
            " * Use of this source code is governed by a BSD-style license that can be\n" +
            " * found in the LICENSE file.\n" +
            " *************************************/\n" +
            "#pragma once\n"
        ),
        "c_modeline_then_header.cc": (
            "/* -*- mode: c++; indent-tabs-mode: nil -*- */\n\n" +
            _FUCHSIA_SLASH_HEADER +
            "\nint f() { return 0; }\n"
        ),
        "hash_banner.sh": (
            "#!/bin/bash\n" +
            "########\n" +
            _FUCHSIA_HASH_HEADER +
            "########\nset -e\n"
        ),
        "bom_and_crlf.go": (
            "\ufeff// Copyright 2026 The Fuchsia Authors. All rights reserved.\r\n" +
            "// Use of this source code is governed by a BSD-style license that can be\r\n" +
            "// found in the LICENSE file.\r\n\r\npackage main\r\n"
        ),
        "crlf.py": (
            "#!/usr/bin/env python3\r\n" +
            "# Copyright 2026 The Fuchsia Authors. All rights reserved.\r\n" +
            "# Use of this source code is governed by a BSD-style license that can be\r\n" +
            "# found in the LICENSE file.\r\n\r\nprint('ok')\r\n"
        ),
    }
    res = testing.run(_FUCHSIA_CHECK, files = files)
    asserts.eq(res.findings, ())

    # Single-line block comments (including minifier-preserved `/*! ... */`) and
    # other comment syntaxes work with the same language-agnostic pattern when
    # matched by glob.
    extra_check = copyright.with_args(
        allowed_patterns = [
            _FUCHSIA_BSD_RE,
            r"(?m)^Copyright \d{4} Example Corp\. SPDX-License-Identifier: MIT$",
        ],
        glob = ["**"],
    )
    res_extra = testing.run(
        extra_check,
        files = {
            "min.js": "/*! Copyright 2026 Example Corp. SPDX-License-Identifier: MIT */!function(){}();\n",
            "index.html": (
                "<!DOCTYPE html>\n" +
                "<!--\n" +
                "Copyright 2026 The Fuchsia Authors.\n" +
                "Use of this source code is governed by a BSD-style license that can be\n" +
                "found in the LICENSE file.\n" +
                "-->\n<html></html>\n"
            ),
            "doc.xml": (
                '<?xml version="1.0"?>\n' +
                "<!-- Copyright 2026 Example Corp. SPDX-License-Identifier: MIT -->\n<root/>\n"
            ),
            "query.sql": (
                "-- Copyright 2026 The Fuchsia Authors.\n" +
                "-- Use of this source code is governed by a BSD-style license that can be\n" +
                "-- found in the LICENSE file.\nSELECT 1;\n"
            ),
            "script.bat": (
                ":: Copyright 2026 The Fuchsia Authors.\r\n" +
                ":: Use of this source code is governed by a BSD-style license that can be\r\n" +
                ":: found in the LICENSE file.\r\necho hi\r\n"
            ),
            "legacy.cmd": (
                "REM Copyright 2026 The Fuchsia Authors.\n" +
                "REM Use of this source code is governed by a BSD-style license that can be\n" +
                "REM found in the LICENSE file.\necho hi\n"
            ),
            "init.el": (
                ";; Copyright 2026 The Fuchsia Authors.\n" +
                ";; Use of this source code is governed by a BSD-style license that can be\n" +
                ";; found in the LICENSE file.\n(message \"hi\")\n"
            ),
            "paper.tex": (
                "% Copyright 2026 The Fuchsia Authors.\n" +
                "% Use of this source code is governed by a BSD-style license that can be\n" +
                "% found in the LICENSE file.\n\\documentclass{article}\n"
            ),
        },
    )
    asserts.eq(res_extra.findings, ())

def test_multiple_and_single_allowed_patterns():
    multi = copyright.with_args(
        allowed_patterns = [
            _FUCHSIA_BSD_RE,
            _CHROMIUM_BSD_RE,
            _LUCI_APACHE_RE,
        ],
    )
    res = testing.run(
        multi,
        files = {
            "fuchsia.go": _FUCHSIA_SLASH_HEADER + "\npackage main\n",
            "chromium.py": (
                "# Copyright (c) 2016 The Chromium Authors. All rights reserved.\n" +
                "# Use of this source code is governed by a BSD-style license that can be\n" +
                "# found in the LICENSE file.\n\nimport os\n"
            ),
            "luci.py": (
                "#!/bin/sh\n" +
                "# Copyright 2019 The LUCI Authors\n" +
                "# Use of this source code is governed under the Apache License, Version 2.0\n" +
                "# that can be found in the LICENSE file.\n\nprint('hi')\n"
            ),
            "wrong_org.py": (
                "# Copyright 2026 Other Org.\n" +
                "# Use of this source code is governed by a BSD-style license that can be\n" +
                "# found in the LICENSE file.\n"
            ),
        },
    )
    asserts.eq(
        res.findings,
        (
            testing.finding(
                level = "error",
                filepath = "wrong_org.py",
                line = 1,
                message = "Missing or invalid copyright header.",
            ),
        ),
    )

    # Single regex string is also accepted.
    single = copyright.with_args(allowed_patterns = r"^Copyright \d{4} My Org$")
    res_single = testing.run(
        single,
        files = {
            "good.py": "#!/usr/bin/env python3\n\n# Copyright 2026 My Org\nx = 1\n",
            "bad.py": _FUCHSIA_HASH_HEADER + "\nx = 1\n",
        },
    )
    asserts.eq([f.filepath for f in res_single.findings], ["bad.py"])

def test_missing_wrong_and_non_comment_headers_rejected():
    res = testing.run(
        _FUCHSIA_CHECK,
        files = {
            "missing.go": "package main\n\nfunc main() {}\n",
            "missing_script.sh": "#!/bin/bash\n\nset -e\n",
            "missing_license.py": "# Copyright 2026 The Fuchsia Authors. All rights reserved.\n\nx = 1\n",
            "missing_year.go": (
                "// Copyright The Fuchsia Authors.\n" +
                "// Use of this source code is governed by a BSD-style license that can be\n" +
                "// found in the LICENSE file.\npackage main\n"
            ),
            "wrong_license.py": (
                "# Copyright 2026 The Fuchsia Authors. All rights reserved.\n" +
                "# Licensed under the GNU General Public License.\nx = 1\n"
            ),
            # A triple-quoted Python docstring on line 1 is code, not a comment,
            # so it must not satisfy allowed_patterns.
            "leading_docstring.py": (
                '"""\n' +
                "Copyright 2026 The Fuchsia Authors. All rights reserved.\n" +
                "Use of this source code is governed by a BSD-style license that can be\n" +
                "found in the LICENSE file.\n" +
                '"""\nx = 1\n'
            ),
            "in_code_body.py": (
                "import os\n\n" +
                "HEADER = '''\n" +
                _FUCHSIA_HASH_HEADER +
                "'''\n"
            ),
            "after_cpp_include.cc": (
                "#include <stdint.h>\n" +
                _FUCHSIA_SLASH_HEADER +
                "int x = 0;\n"
            ),
            "rust_inner_attr.rs": (
                "#![no_main]\n" +
                _FUCHSIA_SLASH_HEADER +
                "fn main() {}\n"
            ),
        },
    )
    asserts.eq(
        [f.filepath for f in res.findings],
        [
            "after_cpp_include.cc",
            "in_code_body.py",
            "leading_docstring.py",
            "missing.go",
            "missing_license.py",
            "missing_script.sh",
            "missing_year.go",
            "rust_inner_attr.rs",
            "wrong_license.py",
        ],
    )
    for f in res.findings:
        asserts.eq(f.level, "error")
        asserts.eq(f.line, 1)
        asserts.eq(f.message, "Missing or invalid copyright header.")

def test_ignored_empty_binary_deleted_and_unaffected():
    res = testing.run(
        _FUCHSIA_CHECK,
        files = {
            # Non-code extensions are not matched by DEFAULT_GLOB.
            "README.md": "# Hello\n",
            "LICENSE": "BSD\n",
            "OWNERS": "alice@example.com\n",
            "config.json": "{}\n",
            "go.sum": "example.com v1.0.0\n",
            "notes.txt": "plain text\n",
            # Generated protobuf files are excluded by DEFAULT_GLOB.
            "proto/api.pb.go": "// Code generated by protoc-gen-go. DO NOT EDIT.\npackage proto\n",
            "proto/api_pb2.py": "# Generated by the protocol buffer compiler.\n",
            "proto/api_pb2_grpc.py": "# Generated by the gRPC Python protocol compiler plugin.\n",
            # Empty and whitespace-only files are skipped.
            "pkg/__init__.py": "",
            "pkg/blank.py": "   \n\t\n",
            # Binary files are skipped.
            "blob.go": "not a header\x00binary",
            # Deleted and unaffected files are skipped.
            "deleted.go": testing.file(action = "D"),
            "untouched.py": testing.file("print('old')\n", affected = False),
        },
    )
    asserts.eq(res.findings, ())

def test_glob_passthrough_and_exclude():
    files = {
        "README.md": "# No header\n",
        "notes.txt": "plain text\n",
        "src/app.go": "package app\n",
        "vendor/lib.go": "package lib\n",
        "third_party/ext.py": "x = 1\n",
        "proto/msg.proto": 'syntax = "proto3";\n',
        "proto/msg.pb.go": "package proto\n",
    }

    # `exclude` filters out paths alongside DEFAULT_GLOB (with or without `!`),
    # without pulling in non-code files like README.md or notes.txt.
    res_excl = testing.run(
        _FUCHSIA_CHECK.with_args(exclude = ["/vendor/**", "!/third_party/**"]),
        files = files,
    )
    asserts.eq([f.filepath for f in res_excl.findings], ["src/app.go"])

    # Single string `exclude` works the same way.
    res_excl_str = testing.run(
        _FUCHSIA_CHECK.with_args(exclude = "/vendor/**"),
        files = {
            "README.md": "# No header\n",
            "src/app.go": "package app\n",
            "vendor/lib.go": "package lib\n",
        },
    )
    asserts.eq([f.filepath for f in res_excl_str.findings], ["src/app.go"])

    # Standard shac glob semantics: an all-negative `glob` passes straight
    # through to `ctx.scm.affected_files` (which prepends "**"), matching all
    # non-excluded files including non-code files like notes.txt.
    res_neg_glob = testing.run(
        _FUCHSIA_CHECK.with_args(
            glob = ["!*.md", "!/vendor/**", "!/third_party/**", "!*.proto", "!*.pb.go"],
        ),
        files = files,
    )
    asserts.eq([f.filepath for f in res_neg_glob.findings], ["notes.txt", "src/app.go"])

    # Positive glob overrides DEFAULT_GLOB completely.
    res_pos = testing.run(
        _FUCHSIA_CHECK.with_args(glob = "*.proto"),
        files = files,
    )
    asserts.eq([f.filepath for f in res_pos.findings], ["proto/msg.proto"])

    # Callers can extend DEFAULT_GLOB and combine with `exclude`.
    res_ext = testing.run(
        _FUCHSIA_CHECK.with_args(
            glob = DEFAULT_GLOB + ["*.proto"],
            exclude = ["/vendor/**", "/third_party/**"],
        ),
        files = files,
    )
    asserts.eq([f.filepath for f in res_ext.findings], ["proto/msg.proto", "src/app.go"])

    # Empty glob checks no files, even when `exclude` is non-empty.
    res_empty = testing.run(
        _FUCHSIA_CHECK.with_args(glob = [], exclude = ["/vendor/**"]),
        files = files,
    )
    asserts.eq(res_empty.findings, ())

def test_anchored_pattern_without_multiline_flag():
    # Without `(?m)`, RE2 `$` matches only end-of-text. Trailing blank lines
    # and empty comment lines after the header must be stripped so anchored
    # patterns still match cleanly.
    anchored_re = (
        r"^Copyright \d{4} The Fuchsia Authors\. All rights reserved\.\n" +
        r"Use of this source code is governed by a BSD-style license that can be\n" +
        r"found in the LICENSE file\.$"
    )
    check = copyright.with_args(allowed_patterns = [anchored_re])

    res_ok = testing.run(
        check,
        files = {
            "blank_line.go": _FUCHSIA_SLASH_HEADER + "\npackage main\n",
            "multi_blank.py": _FUCHSIA_HASH_HEADER + "\n\nx = 1\n",
            "empty_comment.go": _FUCHSIA_SLASH_HEADER + "//\npackage main\n",
            "empty_hash_and_blank.py": _FUCHSIA_HASH_HEADER + "#\n\nx = 1\n",
        },
    )
    asserts.eq(res_ok.findings, ())

    # Trailing non-empty comment text still causes the anchored pattern to fail.
    res_extra = testing.run(
        check,
        files = {
            "extra_comment.go": _FUCHSIA_SLASH_HEADER + "\n// Package main docs.\npackage main\n",
        },
    )
    asserts.eq([f.filepath for f in res_extra.findings], ["extra_comment.go"])

def test_custom_level_max_lines_and_message():
    # Custom level and message.
    res_warn = testing.run(
        _FUCHSIA_CHECK.with_args(
            level = "warning",
            message = "Use the standard Fuchsia BSD header.",
        ),
        files = {"a.go": "package a\n"},
    )
    asserts.eq(
        res_warn.findings,
        (
            testing.finding(
                level = "warning",
                filepath = "a.go",
                line = 1,
                message = "Use the standard Fuchsia BSD header.",
            ),
        ),
    )

    # max_lines controls how far down the file the header may appear.
    deep_header = ("# preamble\n" * 20) + _FUCHSIA_HASH_HEADER + "\nx = 1\n"
    res_too_deep = testing.run(_FUCHSIA_CHECK, files = {"deep.py": deep_header})
    asserts.eq(len(res_too_deep.findings), 1)
    res_deeper = testing.run(
        _FUCHSIA_CHECK.with_args(max_lines = 25),
        files = {"deep.py": deep_header},
    )
    asserts.eq(res_deeper.findings, ())

def test_invalid_arguments():
    # allowed_patterns is required.
    asserts.fails(
        lambda: testing.run(copyright),
        "allowed_patterns is required",
    )
    asserts.fails(
        lambda: testing.run(copyright.with_args(allowed_patterns = "")),
        "allowed_patterns cannot be empty",
    )
    asserts.fails(
        lambda: testing.run(copyright.with_args(allowed_patterns = [])),
        "allowed_patterns cannot be empty",
    )
    asserts.fails(
        lambda: testing.run(copyright.with_args(allowed_patterns = 123)),
        "invalid allowed_patterns",
    )
    asserts.fails(
        lambda: testing.run(copyright.with_args(allowed_patterns = [123])),
        "allowed_patterns entries must be non-empty strings",
    )
    asserts.fails(
        lambda: testing.run(copyright.with_args(allowed_patterns = ["[invalid"])),
        "error parsing regexp",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(level = "fatal")),
        "invalid level",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(max_lines = 0)),
        "invalid max_lines",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(max_lines = "20")),
        "invalid max_lines",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(glob = "")),
        "glob pattern cannot be empty",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(glob = [123])),
        "glob patterns must be non-empty strings",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(glob = 123)),
        "invalid glob",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(exclude = "")),
        "exclude pattern cannot be empty",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(exclude = "!")),
        "exclude pattern cannot be empty",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(exclude = [123])),
        "exclude patterns must be non-empty strings",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(exclude = 123)),
        "invalid exclude",
    )
    asserts.fails(
        lambda: testing.run(_FUCHSIA_CHECK.with_args(message = "")),
        "invalid message",
    )
