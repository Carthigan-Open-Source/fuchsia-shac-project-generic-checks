# Copyright 2026 The Fuchsia Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

"""IfThisThenThat (IFTTT) check.

Enforces that when a block of code wrapped in LINT.IfChange / LINT.ThenChange
comments changes in a commit, the files (or labeled blocks) listed in its
ThenChange comment change in the same commit too. See README.md for directive
syntax examples.

ThenChange paths are relative to the directory of the file containing the
block, unless they start with "/" or "//", in which case they are relative to
the root of the shac project. Multiple targets can be separated by "," (all
must change) or "|" (at least one must change). An empty target, such as
`LINT.ThenChange()`, declares a labeled block that other blocks can reference
without requiring anything else to change.

Checks every unsubmitted commit independently (plus uncommitted changes,
skipping merge commits), so stacked CLs and per-commit `NO_IFTTT=<reason>`
opt-outs are enforced accurately. Newly added or modified `ThenChange` target
paths are also verified to exist in the repository at that commit. Register the
check in the shac.star at the root of the repository so targets anywhere in the
repo are visible.
"""

_CLOSE_FOR_UNKNOWN_REGION_MSG = "error: found LINT.ThenChange with missing LINT.IfChange"
_UNCLOSED_REGION_MSG = "error: unclosed LINT.IfChange block"
_NESTED_REGION_MSG = "error: nested LINT.IfChange blocks are not allowed"
_MIXED_OPERATORS_MSG = "error: mixing , and | operators in a single LINT.ThenChange file list is not allowed"
_NO_LABEL_AND_NO_TARGET_MSG = "error: lint must have either IfChange label or ThenChange target"
_MALFORMED_REGION_CLOSE_MSG = "error: malformed LINT.ThenChange; expected LINT.ThenChange(path[:label], ...)"
_REGION_START_TYPO_FIX = "LINT.IfChange"
_REGION_CLOSE_TYPO_FIX = "LINT.ThenChange("

_LABEL_RE = r"[-_a-zA-Z.][-_a-zA-Z0-9.]*"
_PATH_CHARS = r"a-zA-Z0-9\-_/\.\+@~"
_LINE_COMMENT_RE = r"^\s*(//|#|<!--|/\*|\*)\s*"
_MD_LINE_COMMENT_RE = r"^\s*(//|<!--)\s*"
_MD_FENCE_RE = r"^( *)(`{3,}|~{3,})"
_HAS_ALNUM_RE = r"[A-Za-z0-9]"
_REGION_START_SUFFIX = r"LINT\.IfChange(?:\((" + _LABEL_RE + r")\))?\s*(?:-->|\*/)?\s*$"
_REGION_CLOSE_START_SUFFIX = r"LINT\.ThenChange\("
_REGION_CLOSE_SUFFIX = r"LINT\.ThenChange\(\s*((?:[" + _PATH_CHARS + r":]*(?:\s*[|,]\s*)?)*)\s*\)\s*(?:-->|\*/)?\s*$"
_REGION_START_TYPO_RE = r"(?i)lint.{0,3}ifchange"
_REGION_CLOSE_TYPO_RE = r"(?i)lint.{0,3}thenchange\w*\s*[(/]"
_TARGET_PARSING_RE = r"^([" + _PATH_CHARS + r"]*)(?::(" + _LABEL_RE + r"))?$"
_NO_IFTTT_LINE_RE = r"^NO_IFTTT=[ \t]*\S"
_TRAILER_LINE_RE = r"^[A-Za-z][A-Za-z0-9_-]*(:[ \t]|=)"

def _make_syntax(comment_re):
    return struct(
        comment_re = comment_re,
        start_re = comment_re + _REGION_START_SUFFIX,
        close_start_re = comment_re + _REGION_CLOSE_START_SUFFIX,
        close_re = comment_re + _REGION_CLOSE_SUFFIX,
    )

_DEFAULT_SYNTAX = _make_syntax(_LINE_COMMENT_RE)
_MD_SYNTAX = _make_syntax(_MD_LINE_COMMENT_RE)

_MALFORMED_REGION_START_MSG = (
    "error: malformed LINT.IfChange; expected LINT.IfChange or " +
    "LINT.IfChange(label), where label matches " + _LABEL_RE
)

_OP_AND = "and"
_OP_OR = "or"

def _clean_posix_path(path):
    parts = []
    for part in path.split("/"):
        if not part or part == ".":
            continue
        if part == "..":
            if parts and parts[-1] != "..":
                parts.pop()
            else:
                parts.append("..")
        else:
            parts.append(part)
    return "/".join(parts)

def _resolve_path(source_file, target_path):
    """Resolves a target path relative to source_file, or from repo root if leading '/'."""
    if not target_path:
        return source_file
    if target_path.startswith("/"):
        return _clean_posix_path(target_path.lstrip("/"))
    slash_idx = source_file.rfind("/")
    if slash_idx == -1:
        return _clean_posix_path(target_path)
    return _clean_posix_path(source_file[:slash_idx] + "/" + target_path)

def _starts_comment(ctx, syntax, line, match):
    """Returns True if match appears immediately after a leading comment prefix."""
    m = ctx.re.match(syntax.comment_re, line)
    if not m:
        return False
    return line[m.offset + len(m.groups[0]):].startswith(match)

def _typo_fix_message(what_they_wrote, correction):
    return (
        "\"%s\" should be \"%s\", or the provided file path and/or label name contains invalid characters." %
        (what_they_wrote, correction)
    )

def _parse_targets(ctx, target_string):
    """Parses a ThenChange target list into (targets, op, err).

    Returns (None, None, None) for an empty target list (valid when the opening
    LINT.IfChange has a label), or (None, None, err) on syntax errors.
    """
    stripped = target_string.strip()
    if not stripped:
        return None, None, None

    has_pipe = "|" in stripped
    has_comma = "," in stripped
    if has_pipe and has_comma:
        return None, None, _MIXED_OPERATORS_MSG

    if has_pipe:
        op = _OP_OR
        sep = "|"
    else:
        op = _OP_AND
        sep = ","

    # Allow a single trailing separator (and whitespace around it).
    if stripped.endswith(sep):
        stripped = stripped[:-len(sep)].strip()
    target_strings = stripped.split(sep)

    targets = []
    for raw in target_strings:
        trimmed = raw.strip()
        if not trimmed:
            return None, None, _MALFORMED_REGION_CLOSE_MSG
        m = ctx.re.match(_TARGET_PARSING_RE, trimmed)
        if not m:
            return None, None, "error: \"%s\" is not in the format %s" % (raw, _TARGET_PARSING_RE)
        targets.append(struct(path = m.groups[1], label = m.groups[2]))
    return targets, op, None

def _scan_end_block(ctx, syntax, scanner, text):
    """Scans single- or multi-line LINT.ThenChange(...) blocks.

    Returns (closed_text, unclosed_err), where at most one is non-None.
    Preserves text after ')' so syntax.close_re validates trailing tokens.
    """
    scanner["is_start_line"] = False
    if not scanner["collected"]:
        m = ctx.re.match(syntax.close_start_re, text)
        if not m:
            return None, None
        scanner["is_start_line"] = True
        if ")" in text:
            return text, None
        prefix = m.groups[1]
        if prefix == "<!--":
            block_close = "-->"
        elif prefix in ("/*", "*"):
            block_close = "*/"
        else:
            block_close = ""
        if block_close and block_close in text:
            return None, "error: unclosed LINT.ThenChange("
        scanner["collected"] = text.strip()
        scanner["block_close"] = block_close
        return None, None

    if ctx.re.match(syntax.start_re, text):
        scanner["collected"] = ""
        scanner["block_close"] = ""
        return None, "error: unclosed LINT.ThenChange("

    block_close = scanner["block_close"]
    if block_close:
        body = text.strip()
        if block_close == "*/" and body.startswith("*") and not body.startswith("*/"):
            body = body[1:].strip()
        close_paren = body.find(")")
        comment_end = body.find(block_close)
        if close_paren == -1:
            if comment_end != -1:
                scanner["collected"] = ""
                scanner["block_close"] = ""
                return None, "error: unclosed LINT.ThenChange("
            if body:
                scanner["collected"] += " " + body
            return None, None
        if comment_end != -1 and comment_end < close_paren:
            scanner["collected"] = ""
            scanner["block_close"] = ""
            return None, "error: unclosed LINT.ThenChange("
        result = scanner["collected"] + " " + body
        scanner["collected"] = ""
        scanner["block_close"] = ""
        return result, None

    m = ctx.re.match(syntax.comment_re, text)
    if not m:
        # Left the comment block without finding a closing ')'.
        scanner["collected"] = ""
        return None, "error: unclosed LINT.ThenChange("
    body = text[m.offset + len(m.groups[0]):].strip()
    if ")" not in body:
        scanner["collected"] += " " + body
        return None, None
    result = scanner["collected"] + " " + body
    scanner["collected"] = ""
    return result, None

def _parse_regions(ctx, filepath, content):
    """Parses IFTTT regions and syntax/typo findings from file content."""
    lines = content.splitlines()
    is_md = filepath.endswith(".md")
    syntax = _MD_SYNTAX if is_md else _DEFAULT_SYNTAX
    results = []
    findings = []
    declared_labels = set()
    unclosed = None
    nested = 0
    fence_char = ""
    fence_len = 0
    fence_indent = 0
    end_scanner = {
        "collected": "",
        "block_close": "",
        "is_start_line": False,
        "start_line": 0,
        "start_line_len": 0,
    }

    for idx, text in enumerate(lines):
        line_num = idx + 1

        if is_md:
            fm = ctx.re.match(_MD_FENCE_RE, text)
            if not fence_char:
                if fm:
                    indent = len(fm.groups[1])
                    marker = fm.groups[2]
                    rest = text[fm.offset + len(fm.groups[0]):]
                    if marker[0] != "`" or "`" not in rest:
                        fence_char = marker[0]
                        fence_len = len(marker)
                        fence_indent = indent
                        continue
            else:
                if fm:
                    indent = len(fm.groups[1])
                    marker = fm.groups[2]
                    rest = text[fm.offset + len(fm.groups[0]):]
                    if (
                        indent <= fence_indent + 3 and
                        marker[0] == fence_char and
                        len(marker) >= fence_len and
                        not rest.strip()
                    ):
                        fence_char = ""
                        fence_len = 0
                        fence_indent = 0
                continue

        # Fast path: skip regex matching on lines that cannot contain a
        # directive or continue a multi-line ThenChange block.
        if not end_scanner["collected"] and "lint" not in text.lower():
            continue

        closed_text, unclosed_then_err = _scan_end_block(ctx, syntax, end_scanner, text)
        if end_scanner["is_start_line"]:
            end_scanner["start_line"] = line_num
            end_scanner["start_line_len"] = len(text)
            if unclosed != None and nested == 0:
                unclosed["then_start"] = line_num

        if unclosed_then_err:
            findings.append(struct(
                message = unclosed_then_err,
                filepath = filepath,
                line = end_scanner["start_line"],
                col = 1,
                end_col = end_scanner["start_line_len"] + 1,
            ))
            if nested > 0:
                nested -= 1
            else:
                unclosed = None
            if end_scanner["is_start_line"]:
                continue

        if closed_text != None:
            m = ctx.re.match(syntax.close_re, closed_text)
            if m:
                if unclosed == None:
                    findings.append(struct(
                        message = _CLOSE_FOR_UNKNOWN_REGION_MSG,
                        filepath = filepath,
                        line = line_num,
                        col = 1,
                        end_col = len(text) + 1,
                    ))
                elif nested > 0:
                    nested -= 1
                else:
                    targets, op, err = _parse_targets(ctx, m.groups[2])
                    if err:
                        findings.append(struct(
                            message = err,
                            filepath = filepath,
                            line = line_num,
                            col = 1,
                            end_col = len(text) + 1,
                        ))
                    elif not targets and not unclosed["label"]:
                        findings.append(struct(
                            message = _NO_LABEL_AND_NO_TARGET_MSG,
                            filepath = filepath,
                            line = line_num,
                            col = 1,
                            end_col = len(text) + 1,
                        ))
                    else:
                        unclosed["targets"] = targets or []
                        unclosed["op"] = op
                        unclosed["ends_at"] = line_num
                        unclosed["ending_line_len"] = len(text)
                        unclosed["body"] = "\n".join(lines[unclosed["declared_at"]:unclosed["then_start"] - 1])
                        results.append(unclosed)
                    unclosed = None
            else:
                findings.append(struct(
                    message = _MALFORMED_REGION_CLOSE_MSG,
                    filepath = filepath,
                    line = line_num,
                    col = 1,
                    end_col = len(text) + 1,
                ))
                if nested > 0:
                    nested -= 1
                else:
                    unclosed = None
            continue

        if end_scanner["collected"]:
            # Still inside a multi-line LINT.ThenChange(...); do not check
            # target paths against start/close typo regexes.
            continue

        m = ctx.re.match(_REGION_CLOSE_TYPO_RE, text)
        if m and _starts_comment(ctx, syntax, text, m.groups[0]):
            findings.append(struct(
                message = _typo_fix_message(m.groups[0], _REGION_CLOSE_TYPO_FIX),
                filepath = filepath,
                line = line_num,
                col = 1,
                end_col = len(text) + 1,
            ))

        m = ctx.re.match(syntax.start_re, text)
        if m:
            if unclosed != None:
                findings.append(struct(
                    message = _NESTED_REGION_MSG,
                    filepath = filepath,
                    line = line_num,
                    col = 1,
                    end_col = len(text) + 1,
                ))
                nested += 1
            else:
                label = m.groups[2]
                unclosed = {
                    "file": filepath,
                    "label": label,
                    "targets": [],
                    "new_targets": [],
                    "op": None,
                    "has_changes": False,
                    "pre_existing": False,
                    "declared_at": line_num,
                    "then_start": 0,
                    "ends_at": 0,
                    "body": "",
                    "decl_line_len": len(text),
                    "ending_line_len": 0,
                }
                if label:
                    if label in declared_labels:
                        findings.append(struct(
                            message = "label \"%s\" is already declared in this file" % label,
                            filepath = filepath,
                            line = line_num,
                            col = 1,
                            end_col = len(text) + 1,
                        ))
                    else:
                        declared_labels.add(label)
        else:
            m = ctx.re.match(_REGION_START_TYPO_RE, text)
            if m and _starts_comment(ctx, syntax, text, m.groups[0]):
                if m.groups[0] == _REGION_START_TYPO_FIX:
                    msg = _MALFORMED_REGION_START_MSG
                else:
                    msg = _typo_fix_message(m.groups[0], _REGION_START_TYPO_FIX)
                findings.append(struct(
                    message = msg,
                    filepath = filepath,
                    line = line_num,
                    col = 1,
                    end_col = len(text) + 1,
                ))

    if end_scanner["collected"]:
        findings.append(struct(
            message = "error: unclosed LINT.ThenChange(",
            filepath = filepath,
            line = end_scanner["start_line"],
            col = 1,
            end_col = end_scanner["start_line_len"] + 1,
        ))
        unclosed = None

    if unclosed != None:
        findings.append(struct(
            message = _UNCLOSED_REGION_MSG,
            filepath = filepath,
            line = unclosed["declared_at"],
            col = 1,
            end_col = unclosed["decl_line_len"] + 1,
        ))

    return results, findings

def _resolved_targets(region):
    return [(_resolve_path(region["file"], t.path), t.label) for t in region["targets"]]

def _stripped_lines(body):
    return [line.strip() for line in body.splitlines() if line.strip()]

def _region_meta(ctx, region):
    resolved = _resolved_targets(region)
    stripped = _stripped_lines(region["body"])
    meaningful = set([line for line in stripped if ctx.re.match(_HAS_ALNUM_RE, line)])
    return struct(
        targets = set(resolved),
        target_paths = set([p for p, _ in resolved]),
        stripped = stripped,
        meaningful = meaningful,
    )

def _region_pair_score(old_r, new_r, old_meta, new_meta):
    """Scores how strongly old_r and new_r represent the same block (0 = unrelated).

    Weights preserve two invariants:
    - exact_body (300) > exact_target (250), so one exact untouched match (550)
      outscores two shifted or cross-paired target-only matches (500).
    - Scaling by 100 keeps the line-distance tie-breaker (<= 50) from flipping
      any score order or driving a positive match non-positive.
    """
    body_score = 0
    if old_r["body"] == new_r["body"] and old_meta.stripped:
        body_score = 300
    elif old_meta.stripped and old_meta.stripped == new_meta.stripped:
        body_score = 240
    elif old_meta.meaningful and new_meta.meaningful:
        shared = len([line for line in new_meta.meaningful if line in old_meta.meaningful])
        if shared > 0:
            union = len(old_meta.meaningful) + len(new_meta.meaningful) - shared
            body_score = max(1, (shared * 150) // union)

    target_score = 0
    if old_meta.targets and new_meta.targets:
        if old_meta.targets == new_meta.targets:
            target_score = 250
        else:
            shared_paths = len([p for p in new_meta.target_paths if p in old_meta.target_paths])
            if shared_paths > 0:
                union_paths = len(old_meta.target_paths) + len(new_meta.target_paths) - shared_paths
                shared_full = len([t for t in new_meta.targets if t in old_meta.targets])
                max_targets = max(len(old_meta.targets), len(new_meta.targets))
                target_score = max(
                    1,
                    (shared_paths * 175) // union_paths + (shared_full * 50) // max_targets,
                )

    if body_score == 0 and target_score == 0:
        return 0

    dist = old_r["declared_at"] - new_r["declared_at"]
    if dist < 0:
        dist = -dist
    return (body_score + target_score) * 100 - min(dist, 50)

def _align_regions(ctx, rem_old, rem_new):
    """Returns 1-to-1 (old_r, new_r) pairs, preferring in-order alignment.

    Runs monotone sequence alignment first (without a flat pair-count bonus, so
    weak shifted pairs cannot outscore exact matches), then greedily pairs any
    leftover unmatched blocks with strong matches so reordered blocks still match.
    """
    m = len(rem_old)
    n = len(rem_new)
    if m == 0 or n == 0:
        return []

    old_metas = [_region_meta(ctx, r) for r in rem_old]
    new_metas = [_region_meta(ctx, r) for r in rem_new]

    if m * n > 10000:
        # Fallback for pathological files with hundreds of blocks: anchor exact
        # untouched matches in O(m + n) first so a newly added block at the top
        # cannot steal an untouched block's slot and cascade down the file.
        pairs = []
        used_old = set()
        used_new = set()
        exact_old = {}
        for i in range(m):
            key = (rem_old[i]["body"], tuple(sorted(old_metas[i].targets)))
            if key not in exact_old:
                exact_old[key] = []
            exact_old[key].append(i)
        for nj in range(n):
            key = (rem_new[nj]["body"], tuple(sorted(new_metas[nj].targets)))
            bucket = exact_old.get(key)
            if bucket:
                oi = bucket.pop(0)
                used_old.add(oi)
                used_new.add(nj)
                pairs.append((rem_old[oi], rem_new[nj]))
        for nj in range(n):
            if nj in used_new:
                continue
            best_i = -1
            best_s = 0
            for i in range(m):
                if i in used_old:
                    continue
                s = _region_pair_score(rem_old[i], rem_new[nj], old_metas[i], new_metas[nj])
                if s > best_s:
                    best_s = s
                    best_i = i
            if best_i != -1:
                used_old.add(best_i)
                pairs.append((rem_old[best_i], rem_new[nj]))
        return pairs

    scores = [
        [_region_pair_score(rem_old[i], rem_new[j], old_metas[i], new_metas[j]) for j in range(n)]
        for i in range(m)
    ]

    dp = [[0] * (n + 1) for _ in range(m + 1)]
    choice = [[0] * (n + 1) for _ in range(m + 1)]
    for i in range(1, m + 1):
        for j in range(1, n + 1):
            best = dp[i - 1][j]
            act = 1
            if dp[i][j - 1] > best:
                best = dp[i][j - 1]
                act = 2
            s = scores[i - 1][j - 1]
            if s > 0 and dp[i - 1][j - 1] + s > best:
                best = dp[i - 1][j - 1] + s
                act = 3
            dp[i][j] = best
            choice[i][j] = act

    matched_old = set()
    matched_new = set()
    pairs = []
    i = m
    j = n
    for _ in range(m + n):
        if i == 0 or j == 0:
            break
        act = choice[i][j]
        if act == 3:
            matched_old.add(i - 1)
            matched_new.add(j - 1)
            pairs.append((rem_old[i - 1], rem_new[j - 1]))
            i -= 1
            j -= 1
        elif act == 1:
            i -= 1
        else:
            j -= 1

    # Match remaining blocks that were reordered across an already-paired block
    # (for example, two swapped blocks). Require a strong score (>= 20000, e.g.
    # matching targets or identical/re-indented body) so unrelated deleted and
    # added blocks at opposite ends of a file do not pair on a stray shared line.
    leftover = []
    for oi in range(m):
        if oi in matched_old:
            continue
        for nj in range(n):
            if nj in matched_new:
                continue
            s = scores[oi][nj]
            if s >= 20000:
                leftover.append((-s, oi, nj))
    for _, oi, nj in sorted(leftover):
        if oi in matched_old or nj in matched_new:
            continue
        matched_old.add(oi)
        matched_new.add(nj)
        pairs.append((rem_old[oi], rem_new[nj]))

    return pairs

def _record_matched_region(path, old_r, new_r, is_rename):
    new_r["pre_existing"] = True
    new_r["has_changes"] = old_r["body"] != new_r["body"]
    old_paths = set([
        _resolve_path(path, t.path)
        for t in old_r["targets"]
        if not (is_rename and t.path and not t.path.startswith("/"))
    ])
    new_r["new_targets"] = [t for t in new_r["targets"] if _resolve_path(path, t.path) not in old_paths]

def _mark_changed_regions(ctx, path, meta, regions):
    """Populates `pre_existing`, `has_changes`, and `new_targets` on each region.

    Uses meta.affected_lines(changed_only = True) as a fast path when no
    directive markers moved and every block has added/modified body lines;
    otherwise aligns all blocks against meta.old_content() to handle pure
    deletions, re-indentation, relabeling, hunk sliding, syntax fixes, and
    newly added or modified ThenChange targets.
    """
    if not regions:
        return
    if meta.action in ("A", "C"):
        for r in regions:
            r["new_targets"] = list(r["targets"])
        return

    is_rename = meta.action == "R"
    fast_ok = not is_rename
    if fast_ok:
        changed_lines = set([num for num, _ in meta.affected_lines(changed_only = True)])
        for r in regions:
            marker_changed = (
                r["declared_at"] in changed_lines or
                any([n in changed_lines for n in range(r["then_start"], r["ends_at"] + 1)])
            )
            body_added = any([n in changed_lines for n in range(r["declared_at"] + 1, r["then_start"])])
            if marker_changed or not body_added:
                fast_ok = False
                break
    if fast_ok:
        for r in regions:
            r["pre_existing"] = True
            r["has_changes"] = True
        return

    old_raw = meta.old_content()
    old_regions = []
    if old_raw != None and 0 not in old_raw:
        old_regions, _ = _parse_regions(ctx, path, str(old_raw))

    if old_regions:
        old_by_label = {}
        for idx, old_r in enumerate(old_regions):
            if old_r["label"] and old_r["label"] not in old_by_label:
                old_by_label[old_r["label"]] = idx

        matched_old = set()
        rem_new = []
        for r in regions:
            if r["label"] and r["label"] in old_by_label:
                oi = old_by_label[r["label"]]
                matched_old.add(oi)
                _record_matched_region(path, old_regions[oi], r, is_rename)
            else:
                rem_new.append(r)

        rem_old = [old_r for idx, old_r in enumerate(old_regions) if idx not in matched_old]
        for old_r, new_r in _align_regions(ctx, rem_old, rem_new):
            _record_matched_region(path, old_r, new_r, is_rename)

    for r in regions:
        if not r["pre_existing"]:
            r["new_targets"] = list(r["targets"])

def _has_no_ifttt_opt_out(ctx, message):
    """Returns True if message contains NO_IFTTT=<reason> as a paragraph or trailer."""
    lines = message.splitlines()
    if len(lines) <= 1:
        return False
    prev_blank = False
    in_trailer_block = False
    for line in lines[1:]:
        if not line.strip():
            prev_blank = True
            in_trailer_block = False
            continue
        if prev_blank or in_trailer_block:
            if ctx.re.match(_NO_IFTTT_LINE_RE, line):
                return True
            if in_trailer_block and line[0] in (" ", "\t"):
                in_trailer_block = True
            else:
                in_trailer_block = bool(ctx.re.match(_TRAILER_LINE_RE, line))
        else:
            in_trailer_block = False
        prev_blank = False
    return False

def _targets_missing_changes(region, changed_paths, opaque_paths, changed_labels):
    """Returns formatted `/path[:label]` strings for unsatisfied targets in region.

    opaque_paths contains binary and deleted files whose internal labels cannot
    be parsed; changing or deleting them satisfies labeled targets in that file.
    """
    targets = region["targets"]
    if not targets:
        return []

    missing = []
    for target in targets:
        target_path = _resolve_path(region["file"], target.path)
        if not target.label:
            changed = target_path in changed_paths
        else:
            changed = (
                target_path in opaque_paths or
                (target_path, target.label) in changed_labels
            )
        if not changed:
            formatted = "/" + target_path
            if target.label:
                formatted += ":" + target.label
            missing.append(formatted)

    if region["op"] == _OP_OR:
        if len(missing) < len(targets):
            return []
        return missing
    return missing

def _emit_commit_finding(ctx, commit, finding, level, can_emit_inline):
    """Emits finding inline when safe on HEAD/working tree, else at check level."""
    if can_emit_inline:
        ctx.emit.finding(
            level = level,
            message = finding.message,
            filepath = finding.filepath,
            line = finding.line,
            col = finding.col,
            end_col = finding.end_col,
        )
        return

    if commit.hash:
        subject = commit.message.splitlines()[0] if commit.message else ""
        prefix = "Commit %s (%s) — %s:%d: " % (commit.hash[:12], subject, finding.filepath, finding.line)
    else:
        prefix = "Uncommitted changes — %s:%d: " % (finding.filepath, finding.line)
    ctx.emit.finding(
        level = level,
        message = prefix + finding.message,
    )

def _ifttt(ctx, level = "error", glob = None):
    """Enforces LINT.IfChange / LINT.ThenChange blocks on every unsubmitted commit.

    Args:
      ctx: A ctx instance.
      level: The level of findings to emit for blocks whose targets did not
        change or whose newly added/modified target paths do not exist.
        Directive syntax errors are always emitted as errors.
      glob: Optional glob string or list of glob strings passed to
        `commit.changed_files(glob = glob)` to select which files are parsed for
        IFTTT directives. Excluded files still count as changed when referenced
        as targets by non-excluded files.
    """
    if level not in ("notice", "warning", "error"):
        fail("invalid level %r; expected 'notice', 'warning', or 'error'" % level)
    commits = ctx.scm.commits(include_uncommitted = True)
    if not commits:
        return

    all_files = None

    # Tracks whether paths existed before newer commits already visited in this
    # newest-first walk, so stacked commits check target existence against their
    # own tree rather than the final working tree.
    later_state = {}
    uncommitted_paths = set()
    head_hash = ""
    for c in commits:
        if c.hash == "":
            uncommitted_paths = set(c.changed_files(include_deleted = True, include_symlinks = True))
        elif not head_hash:
            head_hash = c.hash

    for commit in commits:
        if commit.is_merge:
            continue
        changed_files = commit.changed_files(include_deleted = True, include_symlinks = True)
        if not changed_files:
            continue
        if _has_no_ifttt_opt_out(ctx, commit.message):
            for p, m in changed_files.items():
                later_state[p] = m.action not in ("A", "C", "R")
            continue

        files_to_check = (
            commit.changed_files(glob = glob, include_deleted = True) if glob != None else commit.changed_files(include_deleted = True)
        )
        changed_paths = set(changed_files)
        opaque_paths = set()
        regions = []
        syntax_findings = []
        target_findings = []

        for path, meta in files_to_check.items():
            if meta.action == "D":
                opaque_paths.add(path)
                continue
            raw_bytes = commit.read_file(path)
            if 0 in raw_bytes:
                opaque_paths.add(path)
                continue
            raw = str(raw_bytes)
            file_regions, file_findings = _parse_regions(ctx, path, raw)
            _mark_changed_regions(ctx, path, meta, file_regions)
            regions.extend(file_regions)
            syntax_findings.extend(file_findings)

        nonexistent_by_region = {}
        for idx, region in enumerate(regions):
            if not region["new_targets"]:
                continue
            seen_missing = set()
            for target in region["new_targets"]:
                target_path = _resolve_path(region["file"], target.path)
                if target_path in seen_missing:
                    continue
                if target_path in changed_files:
                    exists = changed_files[target_path].action != "D"
                elif target_path in later_state:
                    exists = later_state[target_path]
                else:
                    if all_files == None:
                        all_files = set(ctx.scm.all_files(include_symlinks = True))
                    exists = target_path in all_files
                if not exists:
                    seen_missing.add(target_path)
                    target_findings.append(struct(
                        message = "LINT.ThenChange target /%s does not exist in this repository" % target_path,
                        filepath = region["file"],
                        line = region["ends_at"],
                        col = 1,
                        end_col = region["ending_line_len"] + 1,
                    ))
            if seen_missing:
                nonexistent_by_region[idx] = seen_missing

        changed_labels = set()
        for region in regions:
            if region["label"] and (region["has_changes"] or not region["pre_existing"]):
                changed_labels.add((region["file"], region["label"]))

        for idx, region in enumerate(regions):
            if not region["has_changes"]:
                continue
            missing = _targets_missing_changes(region, changed_paths, opaque_paths, changed_labels)
            if idx in nonexistent_by_region:
                nonexistent = nonexistent_by_region[idx]
                missing = [m for m in missing if m[1:].split(":")[0] not in nonexistent]
            if not missing:
                continue
            if region["op"] == _OP_OR:
                target_clause = "at least one of these targets: " + ", ".join(missing)
            elif len(missing) == 1:
                target_clause = missing[0]
            else:
                target_clause = "these targets: " + ", ".join(missing)
            target_findings.append(struct(
                message = (
                    "Changes in the preceding block may need to be reflected in %s. " +
                    "If this does not apply, add 'NO_IFTTT=some reason...' to your commit message"
                ) % target_clause,
                filepath = region["file"],
                line = region["ends_at"],
                col = 1,
                end_col = region["ending_line_len"] + 1,
            ))

        if (syntax_findings or target_findings) and all_files == None:
            all_files = set(ctx.scm.all_files(include_symlinks = True))

        for finding_level, group in [("error", syntax_findings), (level, target_findings)]:
            for finding in group:
                can_inline = (
                    finding.filepath in all_files and
                    (
                        commit.hash == "" or
                        (commit.hash == head_hash and finding.filepath not in uncommitted_paths)
                    )
                )
                _emit_commit_finding(ctx, commit, finding, finding_level, can_inline)

        for p, m in changed_files.items():
            later_state[p] = m.action not in ("A", "C", "R")

ifttt = shac.check(_ifttt)
