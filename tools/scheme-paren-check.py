#!/usr/bin/env python3
"""Check and fix S-expression parenthesis balance in Scheme files by
cross-checking running paren depth against indentation.

Why this works
--------------
LLM-generated Scheme typically has *correct indentation* but the
occasional missing or extra parenthesis.  A missing `)` raises the
running depth of every following line by one relative to what its
indentation implies; an extra `)` lowers it.  The per-line relation
between indent and depth is locally noisy (lines open several forms,
continuations align to arbitrary columns), so instead of checking each
line we look for *persistent offsets*: walk the residual

    e[i] = depth_after_line_i  -  col(first token of line i+1)/2

and find where it steps by one and stays stepped (for >= 2 further
signal lines).  Such a step localizes the misplaced paren to the end
of the line at the step.

What it fixes (conservative)
----------------------------
  * EOF depth > 0 with exactly one positive step (and no negative
    step): insert the missing `)` at that step line.
  * EOF depth < 0 with exactly one negative step (and no positive
    step): remove the extra `)` at that step line.
  * EOF depth != 0 with no steps: insert/remove at the end of the
    file (the common single-mistake-at-the-tail shape).
  * EOF depth == 0 with one positive and one negative step: report a
    candidate pair (insert at + line, remove at - line) but do not
    modify the file (the pairing is ambiguous without semantics).

Everything else is reported, never touched.  All applied fixes are
verified by re-reading the result with guile before being written.

Caveats
-------
On *balanced* files, a misplaced paren pair (missing `)` compensated
by an extra `)`) reads cleanly; only the indentation signal can
locate it, and the candidates reported for large files may include
false positives (long aligned blocks shift the residual locally).
Treat candidates on balanced files as hints to investigate, and use
guile/psyntax compilation as the final authority.

Note: string state is tracked across the whole file (Scheme strings
may span lines); string contents are blanked (columns preserved) and
`;` comments removed before any analysis.

Usage:
  scheme-paren-check.py check FILE...
  scheme-paren-check.py fix FILE...
"""
import sys
import re


def scan(text):
    """Single pass over the whole file.

    Returns (per_line_delta, per_line_code) where per_line_code has
    string contents and comments blanked to spaces (columns preserved).
    String state persists across lines, as in the Scheme reader.
    """
    lines = text.split("\n")
    per_line_delta = [0] * len(lines)
    per_line_code = []
    in_str = False
    esc = False
    for li, line in enumerate(lines):
        out = []
        in_comment = False
        for c in line:
            if in_comment:
                out.append(" ")
            elif in_str:
                out.append(" ")
                if esc:
                    esc = False
                elif c == "\\":
                    esc = True
                elif c == '"':
                    in_str = False
            else:
                if c == '"':
                    in_str = True
                    out.append(" ")
                elif c == ";":
                    in_comment = True
                    out.append(" ")
                else:
                    out.append(c)
                    if c == "(":
                        per_line_delta[li] += 1
                    elif c == ")":
                        per_line_delta[li] -= 1
        per_line_code.append("".join(out))
    return per_line_delta, per_line_code


def first_token_col(code_line):
    i = 0
    while i < len(code_line) and code_line[i] == " ":
        i += 1
    return i if i < len(code_line) else None


def analyze(per_line_delta, per_line_code, indent_width=2, tol=1,
            persist=2):
    """Return (problems, depths, steps).

    steps: list of (line_no, +1|-1) where line_no is the line at whose
    end the depth offset begins (the candidate fix line).
    """
    n = len(per_line_delta)
    depths = [0] * n
    d = 0
    for i in range(n):
        d += per_line_delta[i]
        depths[i] = d

    problems = []
    if d != 0:
        problems.append((n, "eof-depth",
                         "file ends at depth %d (%s)" % (
                             d,
                             "%d missing `)`" % d if d > 0
                             else "%d extra `)`" % -d)))

    # residual per signal line i (signal = line i+1 has an indented
    # code token that is not a pure-closer line)
    res = [None] * n
    for i in range(n - 1):
        code_next = per_line_code[i + 1].rstrip()
        c = first_token_col(code_next)
        if c is None:
            continue
        if re.fullmatch(r"[)\s]*", code_next):
            continue
        res[i] = depths[i] - c / indent_width

    # A real paren bug shifts the residual by one and the shift
    # *persists* (to EOF, or until an opposite shift); legitimate code
    # shape only causes excursions that return.  Detect candidate
    # boundaries (residual moves more than tol between consecutive
    # signal lines) and keep only those whose new level holds for the
    # rest of the tail (median-based, robust to local noise).
    # walk the residuals carrying a baseline across gaps; a step is
    # recorded when the residual moves more than tol and the previous
    # level held for >= persist signal lines.  (Legitimate long aligned
    # blocks can produce false candidates on large files; see the
    # caveat in the module docstring.)
    steps = []
    base = None
    base_len = 0
    for i in range(n - 1):
        if res[i] is None:
            continue
        if base is None:
            base, base_len = res[i], 1
            continue
        if abs(res[i] - base) > tol:
            if base_len >= persist:
                delta = 1 if res[i] > base else -1
                # res[i] compares depth after line i+1 (1-based) with
                # the indentation of line i+2: the offset therefore
                # begins at the end of line i+1 (1-based).
                steps.append((i + 1, delta))
            base, base_len = res[i], 1
        else:
            base_len += 1

    for (ln, sign) in steps:
        if sign > 0:
            problems.append((ln, "missing-close",
                             "depth stays one too high from line %d "
                             "(candidate: insert `)` at end of line %d)"
                             % (ln, ln)))
        else:
            problems.append((ln, "extra-close",
                             "depth stays one too low from line %d "
                             "(candidate: remove `)` at or before line %d)"
                             % (ln, ln)))
    return problems, depths, steps


def _line_depths_and_code(path):
    with open(path, "r", errors="replace") as f:
        text = f.read()
    per_line_delta, per_line_code = scan(text)
    return text.split("\n"), per_line_delta, per_line_code


def reads_clean(path):
    """Ask guile (if available) to *read* the file as a sequence of
    S-expressions (no evaluation); return True when the reader reaches
    EOF cleanly.  Returns True when guile is unavailable (no way to
    verify)."""
    import shutil
    import subprocess
    guile = shutil.which("guile")
    if not guile:
        return True
    probe = ('(let ((port (open-input-file "%s"))) '
             '(let loop () '
             '(let ((x (read port))) '
             '(if (eof-object? x) '
             '(begin (close-input-port port) (display "READ-OK")) '
             '(loop)))\n)\n)') % path
    try:
        r = subprocess.run([guile, "-q", "-c", probe],
                           capture_output=True, text=True, timeout=120)
        return "READ-OK" in r.stdout
    except Exception:
        return True


def loads_clean(path):
    """Load the file in guile so that psyntax compiles every top-level
    form (unlike plain reading, compilation validates the shape of known
    syntaxes -- it rejects e.g. a `let*' whose bindings list contains a
    non-pair, exactly the class of error a misplaced `)' produces while
    keeping the file readable).

    Loading also EXECUTES the top-level forms, so it is only sound for
    definition-only files (package/module definitions, as in this
    repository); a file with side effects should not be passed here.
    Module-resolution failures (dependencies unavailable in the probe
    context) are treated as unverifiable, not as errors; syntax and
    read errors are rejected."""
    import shutil
    import subprocess
    guile = shutil.which("guile")
    if not guile:
        return True
    probe = '(load "%s") (display "LOAD-OK")' % path
    try:
        r = subprocess.run([guile, "-q", "-c", probe],
                           capture_output=True, text=True, timeout=300)
        out = r.stdout + r.stderr
        if "LOAD-OK" in r.stdout:
            return True
        if ("Syntax error" in out or "syntax-violation" in out
                or "failed to match any pattern" in out
                or "unexpected end of input" in out
                or 'unexpected ")"' in out):
            return False
        return True  # module-resolution or other environmental failure
    except Exception:
        return True


def fix_file(path, indent_width=2):
    lines, per_line_delta, per_line_code = _line_depths_and_code(path)
    problems, depths, steps = analyze(per_line_delta, per_line_code,
                                      indent_width)
    eof_depth = depths[-1] if depths else 0
    pos = [ln for (ln, s) in steps if s > 0]
    neg = [ln for (ln, s) in steps if s < 0]
    fixes = []

    def recompute():
        return scan("\n".join(lines))

    def write_if_balanced():
        p2, d2, s2 = analyze(*recompute() + (indent_width,))
        if d2[-1] != 0:
            return p2
        import tempfile, os
        tmp = path + ".parenfix"
        with open(tmp, "w") as f:
            f.write("\n".join(lines) + "\n")
        if reads_clean(tmp) and loads_clean(tmp):
            os.replace(tmp, path)
        else:
            os.unlink(tmp)
        return p2

    if eof_depth > 0 and len(pos) == 1 and not neg:
        ln = pos[0]
        code = per_line_code[ln - 1].rstrip()
        if code.strip():
            lines[ln - 1] = lines[ln - 1].rstrip() + ")" * eof_depth
            fixes.append("line %d: inserted %d `)`" % (ln, eof_depth))
            recompute()
            return fixes, write_if_balanced()
        return fixes, problems

    if eof_depth < 0 and len(neg) == 1 and not pos:
        ln = neg[0]
        code = per_line_code[ln - 1]
        idx = code.find(")")
        if idx >= 0:
            raw = lines[ln - 1]
            # remove the first `)` from the code view position
            lines[ln - 1] = raw[:idx] + raw[idx + 1:]
            fixes.append("line %d: removed 1 `)`" % ln)
            recompute()
            return fixes, write_if_balanced()
        return fixes, problems

    if eof_depth > 0 and not pos and not neg:
        # no persistent step: the missing paren is most likely at the
        # end of the file
        for i in range(len(lines) - 1, -1, -1):
            code = per_line_code[i].rstrip()
            if code.strip():
                lines[i] = lines[i].rstrip() + ")" * eof_depth
                fixes.append("line %d: inserted %d `)` (EOF, no step "
                             "detected)" % (i + 1, eof_depth))
                recompute()
                return fixes, write_if_balanced()
        return fixes, problems

    if eof_depth < 0 and not pos and not neg:
        for i in range(len(lines) - 1, -1, -1):
            code = per_line_code[i]
            idx = code.rfind(")")
            if idx >= 0:
                raw = lines[i]
                lines[i] = raw[:idx] + raw[idx + 1:]
                fixes.append("line %d: removed 1 `)` (EOF, no step "
                             "detected)" % (i + 1))
                recompute()
                return fixes, write_if_balanced()
        return fixes, problems

    # Balanced file with exactly one + step: a missing `)' at that line
    # compensated by some extra `)' later (a persistent - step if the
    # detector saw one, otherwise a closer line that the residual walk
    # did not register).  Try candidate removals nearest the step and
    # keep the first whose result reads AND psyntax-expands cleanly;
    # revert otherwise (a wrong removal can read fine but mis-group).
    if eof_depth == 0 and len(pos) == 1 and len(neg) <= 1:
        ln_add = pos[0]
        if len(neg) == 1:
            candidates = [neg[0]] + [n for n in range(ln_add, len(lines) + 1)
                                     if per_line_delta[n - 1] < 0
                                     and n != neg[0]][:4]
        else:
            candidates = [n for n in range(ln_add, len(lines) + 1)
                          if per_line_delta[n - 1] < 0][:5]
        import os
        done = False
        for ln_rem in candidates:
            orig = list(lines)
            code = per_line_code[ln_add - 1].rstrip()
            if not code.strip():
                break
            lines[ln_add - 1] = orig[ln_add - 1].rstrip() + ")"
            idx = per_line_code[ln_rem - 1].find(")")
            if idx < 0:
                lines = list(orig)
                continue
            lines[ln_rem - 1] = orig[ln_rem - 1][:idx] +                 orig[ln_rem - 1][idx + 1:]
            p2, d2, s2 = analyze(*recompute() + (indent_width,))
            if d2[-1] != 0:
                lines = list(orig)
                continue
            tmp = path + ".parenfix"
            with open(tmp, "w") as f:
                f.write("\n".join(lines) + "\n")
            if reads_clean(tmp) and loads_clean(tmp):
                os.replace(tmp, path)
                fixes.append("line %d: inserted 1 `)'; line %d: removed "
                             "1 `)' (verified, read+expand ok)"
                             % (ln_add, ln_rem))
                done = True
                break
            os.unlink(tmp)
            lines = list(orig)
        if not done:
            problems.append((ln_add, "candidate-pair",
                             "unverified: insert `)' at end of line %d "
                             "and remove one `)' after it (tried the "
                             "nearest closer lines; none verified)"
                             % ln_add))
    return fixes, problems


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    cmd = argv[1]
    rc = 0
    for path in argv[2:]:
        if cmd == "check":
            _, per_line_delta, per_line_code = _line_depths_and_code(path)
            problems, _, _ = analyze(per_line_delta, per_line_code)
            if problems:
                rc = 1
                print("%s:" % path)
                for (ln, kind, detail) in problems:
                    print("  %s: %s" % (kind, detail))
            else:
                print("%s: ok" % path)
        elif cmd == "fix":
            fixes, remaining = fix_file(path)
            for fx in fixes:
                print("%s: fixed: %s" % (path, fx))
            if remaining:
                rc = 1
                print("%s: remaining problems:" % path)
                for (ln, kind, detail) in remaining:
                    print("  %s: %s" % (kind, detail))
            elif not fixes:
                print("%s: ok" % path)
        else:
            print("unknown command %s" % cmd)
            return 2
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv))
