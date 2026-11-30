#!/usr/bin/env python3
"""Coverage of the lines added or changed against a base, from a Go coverprofile.

Only non-test .go files are considered. A changed line counts when at least
one coverage block spans it; it is covered when such a block ran. Lines no
block spans (comments, declarations) are ignored. Report only: exit 0.
"""
import argparse
import re
import subprocess
import sys


def changed_lines(base):
    merge_base = subprocess.run(
        ["git", "merge-base", base, "HEAD"], capture_output=True, text=True
    ).stdout.strip() or base
    diff = subprocess.run(
        ["git", "diff", "-U0", "--no-color", merge_base, "--", "*.go"],
        capture_output=True, text=True, check=True,
    ).stdout
    files, cur = {}, None
    for line in diff.splitlines():
        if line.startswith("+++ "):
            path = line[4:]
            cur = path[2:] if path.startswith("b/") else None
            if cur and (cur.endswith("_test.go") or cur.startswith(".")):
                cur = None
            if cur:
                files.setdefault(cur, set())
        elif line.startswith("@@") and cur:
            m = re.search(r"\+(\d+)(?:,(\d+))?", line)
            start, count = int(m.group(1)), int(m.group(2) or 1)
            files[cur].update(range(start, start + count))
    return files


def read_profile(path):
    blocks = {}
    with open(path) as fh:
        next(fh, None)
        for line in fh:
            m = re.match(r"(.+):(\d+)\.\d+,(\d+)\.\d+ \d+ (\d+)$", line.strip())
            if m:
                blocks.setdefault(m.group(1), []).append(
                    (int(m.group(2)), int(m.group(3)), int(m.group(4)) > 0)
                )
    return blocks


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile", required=True)
    ap.add_argument("--base", required=True)
    ap.add_argument("--min", type=float, default=70)
    args = ap.parse_args()

    blocks = read_profile(args.profile)
    module = ""
    try:
        with open("go.mod") as fh:
            module = re.search(r"^module\s+(\S+)", fh.read(), re.M).group(1)
    except (OSError, AttributeError):
        pass

    def lookup(rel):
        if module and module + "/" + rel in blocks:
            return blocks[module + "/" + rel]
        matches = [bl for name, bl in blocks.items() if name.endswith("/" + rel)]
        return matches[0] if len(matches) == 1 else None

    total = covered = 0
    rows = []
    absent = []
    for rel, lines in sorted(changed_lines(args.base).items()):
        bl = lookup(rel)
        if bl is None:
            absent.append(rel)
            continue
        t = c = 0
        miss = []
        for n in sorted(lines):
            spans = [b for b in bl if b[0] <= n <= b[1]]
            if not spans:
                continue
            t += 1
            if any(b[2] for b in spans):
                c += 1
            else:
                miss.append(n)
        if t:
            rows.append((rel, c, t, miss))
            total += t
            covered += c

    if absent:
        print("changed files absent from the coverprofile (not counted): " + ", ".join(absent))
    if not total:
        print("no changed Go line carries coverage (nothing to report)")
        return
    for rel, c, t, miss in rows:
        shown = ",".join(map(str, miss[:12])) + ("..." if len(miss) > 12 else "")
        print(f"{100 * c / t:5.1f}%  {c}/{t}  {rel}" + (f"  uncovered: {shown}" if miss else ""))
    pct = 100 * covered / total
    verdict = "above" if pct >= args.min else "BELOW"
    print(f"changed lines covered: {covered}/{total} = {pct:.1f}% ({verdict} the {args.min:g}% threshold, report only)")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # report only: never fail the caller
        print(f"coverage-diff: error, nothing measured: {exc}")
