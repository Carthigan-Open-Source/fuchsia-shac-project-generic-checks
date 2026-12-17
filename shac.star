# Copyright 2026 The Fuchsia Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

"""Checks for generic-checks itself."""

load("//copyright.star", "copyright")
load("//ifttt.star", "ifttt")

shac.register_check(copyright.with_args(
    allowed_patterns = [
        r"(?m)^Copyright \d{4} The Fuchsia Authors\.(?: All rights reserved\.)?\n" +
        r"Use of this source code is governed by a BSD-style license that can be\n" +
        r"found in the LICENSE file\.$",
    ],
))
shac.register_check(ifttt)
