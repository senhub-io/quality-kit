#!/usr/bin/env python3
"""List HTTP routes registered in non-test Go code that no test function
exercises together with a 403 or 404 expectation.

Heuristic, report only: a route is covered when some Test function contains
the route's path (each {wildcard} matching any segment, or a %s verb) and a
403/404 marker. Prefix mounts (a path ending in "/" with no method, such as a
static file tree) are not listed. Exit 0 always.
"""
import pathlib
import re

ROUTE = re.compile(r'\.Handle(?:Func)?\(\s*"(?:(GET|POST|PUT|PATCH|DELETE|HEAD) )?(/[^"]*)"')
DENY = re.compile(r"StatusForbidden|StatusNotFound|\b40[34]\b")
TESTFUNC = re.compile(r"^func Test.*?(?=^func |\Z)", re.M | re.S)


def main():
    root = pathlib.Path(".")
    routes = set()
    tests = []
    for p in root.rglob("*.go"):
        if any(part.startswith(".") or part in ("vendor", "node_modules") for part in p.parts):
            continue
        text = p.read_text(errors="replace")
        if p.name.endswith("_test.go"):
            tests.extend(TESTFUNC.findall(text))
        else:
            for m in ROUTE.finditer(text):
                routes.add((m.group(1) or "ANY", m.group(2), str(p)))
    if not routes:
        print("no route registered")
        return
    bodies = [t for t in tests if DENY.search(t)]
    missing = []
    for method, path, src in sorted(routes, key=lambda r: (r[1], r[0])):
        if path.endswith("/") and method == "ANY":
            continue
        rx = re.compile(re.sub(r"\{[^}]*\}", r"(?:[^/\"` ]+|%[sdv])", re.escape(path).replace("\\{", "{").replace("\\}", "}")))
        if not any(rx.search(b) for b in bodies):
            missing.append((method, path, src))
    print(f"{len(routes)} routes registered, {len(missing)} without a test function naming the path next to a 403/404 expectation")
    for method, path, src in missing:
        print(f"  {method:6} {path}   ({src})")


if __name__ == "__main__":
    main()
