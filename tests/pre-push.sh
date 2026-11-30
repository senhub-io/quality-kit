#!/bin/sh
# Tests of templates/pre-push in a scratch repository: make check runs
# first, then the local checks of the pre-push.d directory, whose failure
# stops the push.
set -u
HOOK="${QK_HOOK:-$(cd "$(dirname "$0")/.." && pwd)/templates/pre-push}"
T=$(mktemp -d)
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got $2, want $3"; fails=$((fails + 1)); fi; }

git init -q "$T/repo"
printf 'check:\n\t@echo checked > checked.txt\n' > "$T/repo/Makefile"
mkdir "$T/d"
run() { (cd "$T/repo" && echo "refs/heads/x 1 refs/heads/x 0" | PRE_PUSH_D="$T/d" sh "$HOOK" origin url >/dev/null 2>&1); echo $?; }

check "no local check: push allowed" "$(run)" "0"
check "make check ran" "$(cat "$T/repo/checked.txt" 2>/dev/null)" "checked"

printf '#!/bin/sh\ncat > "%s/seen"\nexit 0\n' "$T" > "$T/d/10-ok"; chmod +x "$T/d/10-ok"
check "passing local check: push allowed" "$(run)" "0"
check "local check reads the pushed refs" "$(cut -d' ' -f1 "$T/seen")" "refs/heads/x"

printf '#!/bin/sh\nexit 1\n' > "$T/d/20-no"; chmod +x "$T/d/20-no"
check "failing local check: push refused" "$(run)" "1"

printf '#!/bin/sh\nexit 1\n' > "$T/d/20-no"; chmod -x "$T/d/20-no"
check "non-executable file ignored" "$(run)" "0"

printf 'check:\n\t@exit 2\n' > "$T/repo/Makefile"
check "make check failure: push refused" "$([ "$(run)" != 0 ] && echo refused || echo allowed)" "refused"

rm -rf "$T"
[ "$fails" -eq 0 ]
