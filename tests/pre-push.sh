#!/bin/sh
# Tests of templates/pre-push in a scratch repository: make check runs
# first, then the local checks of the pre-push.d directory, whose failure
# stops the push.
set -u
HOOK="${QK_HOOK:-$(cd "$(dirname "$0")/.." && pwd)/templates/pre-push}"
T=$(mktemp -d)
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got $2, want $3"; fails=$((fails + 1)); fi; }
zeros=0000000000000000000000000000000000000000

git init -q "$T/repo"
printf 'check:\n\t@echo checked > checked.txt\n' > "$T/repo/Makefile"
printf 'checked.txt\n' > "$T/repo/.gitignore"
commit() {
	git -C "$T/repo" add -A
	git -C "$T/repo" -c user.name=t -c user.email=t@example.invalid commit -q -m "$1"
}
commit initial

run_sha() {
	(cd "$T/repo" && echo "refs/heads/x $1 refs/heads/x $zeros" | PRE_PUSH_D="$T/d" sh "$HOOK" origin url >/dev/null 2>&1)
	echo $?
}
run() { run_sha "$(git -C "$T/repo" rev-parse HEAD)"; }
run_delete() {
	h=$(git -C "$T/repo" rev-parse HEAD)
	(cd "$T/repo" && echo "(delete) $zeros refs/heads/x $h" | PRE_PUSH_D="$T/d" sh "$HOOK" origin url >/dev/null 2>&1)
	echo $?
}

check "no local check: push allowed" "$(run)" "0"
check "make check ran" "$(cat "$T/repo/checked.txt" 2>/dev/null)" "checked"

mkdir "$T/d"
printf '#!/bin/sh\ncat > "%s/seen"\nexit 0\n' "$T" > "$T/d/10-ok"; chmod +x "$T/d/10-ok"
check "passing local check: push allowed" "$(run)" "0"
check "local check reads the pushed refs" "$(cut -d' ' -f1 "$T/seen")" "refs/heads/x"

printf '#!/bin/sh\nexit 1\n' > "$T/d/20-no"; chmod +x "$T/d/20-no"
check "failing local check: push refused" "$(run)" "1"

chmod -x "$T/d/20-no"
check "non-executable file ignored" "$(run)" "0"

first=$(git -C "$T/repo" rev-parse HEAD)
printf '\n# second\n' >> "$T/repo/Makefile"
commit second
rm -f "$T/repo/checked.txt"
check "pushing another commit than HEAD: refused, make check not run" "$(run_sha "$first")/$([ -e "$T/repo/checked.txt" ] && echo recreated || echo absent)" "1/absent"

printf '\n# dirty\n' >> "$T/repo/Makefile"
check "dirty tracked file: refused" "$(run)" "1"
git -C "$T/repo" checkout -- Makefile

touch "$T/repo/untracked"
check "untracked file: refused, make check would compile it" "$(run)" "1"
rm -f "$T/repo/untracked"

git -C "$T/repo" -c user.name=t -c user.email=t@example.invalid tag -a -m v1 v1
check "annotated tag of the clean HEAD: allowed" "$(run_sha "$(git -C "$T/repo" rev-parse v1)")" "0"
git -C "$T/repo" tag -d v1 >/dev/null

rm -f "$T/repo/checked.txt"
check "delete-only push: allowed without make check" "$(run_delete)/$([ -e "$T/repo/checked.txt" ] && echo recreated || echo absent)" "0/absent"

printf 'check:\n\t@exit 2\n' > "$T/repo/Makefile"
commit "failing check"
check "make check failure: push refused" "$([ "$(run)" != 0 ] && echo refused || echo allowed)" "refused"

rm -rf "$T"
[ "$fails" -eq 0 ]
