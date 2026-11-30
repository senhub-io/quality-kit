#!/bin/sh
# Tests of templates/pre-push with scripts/check-stamp.sh: a push of a
# tree that passed `make check` skips the checks, everything else runs
# them. The marker file lives outside the repo so the tree stays clean.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${QK_HOOK:-$ROOT/templates/pre-push}"
T=$(mktemp -d)
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got $2, want $3"; fails=$((fails + 1)); fi; }

zeros=0000000000000000000000000000000000000000

git init -q "$T/repo"
git -C "$T/repo" config user.name test
git -C "$T/repo" config user.email test@example.com
mkdir "$T/repo/scripts" "$T/d" "$T/stamps"
cp "$ROOT/scripts/check-stamp.sh" "$T/repo/scripts/"
printf 'check:\n\t@echo ran > %s/marker.txt\n\t@scripts/check-stamp.sh record\n' "$T" \
	> "$T/repo/Makefile"
echo hi > "$T/repo/file"
(cd "$T/repo" && git add -A && git commit -qm first)

marker() { cat "$T/marker.txt" 2>/dev/null || echo absent; }
mkcheck() { (cd "$T/repo" && QK_STAMP_DIR="$T/stamps" make check >/dev/null 2>&1); echo $?; }
sha() { git -C "$T/repo" rev-parse HEAD; }
run() { (cd "$T/repo" && printf 'refs/heads/x %s refs/heads/x %s\n' "$1" "$zeros" \
	| QK_STAMP_DIR="$T/stamps" PRE_PUSH_D="$T/d" sh "$HOOK" origin url >/dev/null 2>&1); echo $?; }

s=$(sha)
mkcheck >/dev/null
rm -f "$T/marker.txt"
check "stamped tree: push allowed" "$(run "$s")" "0"
check "stamped tree: make check skipped" "$(marker)" "absent"

echo more >> "$T/repo/file"
(cd "$T/repo" && git add -A && git commit -qm second)
s=$(sha)
rm -f "$T/marker.txt"
check "new tree: push allowed" "$(run "$s")" "0"
check "new tree: make check ran" "$(marker)" "ran"

rm "$T/stamps/"*
rm -f "$T/marker.txt"
check "no stamp: push allowed" "$(run "$s")" "0"
check "no stamp: make check ran" "$(marker)" "ran"

mkcheck >/dev/null
stamp=$(ls "$T/stamps")
echo garbage > "$T/stamps/$stamp"
rm -f "$T/marker.txt"
check "corrupt stamp: push allowed" "$(run "$s")" "0"
check "corrupt stamp: make check ran" "$(marker)" "ran"

: > "$T/stamps/$stamp"
rm -f "$T/marker.txt"
check "empty stamp: push allowed" "$(run "$s")" "0"
check "empty stamp: make check ran" "$(marker)" "ran"

mkcheck >/dev/null
touch -t 202001010000 "$T/stamps/$stamp"
rm -f "$T/marker.txt"
check "stale stamp: push allowed" "$(run "$s")" "0"
check "stale stamp: make check ran" "$(marker)" "ran"
(cd "$T/repo" && QK_STAMP_DIR="$T/priv/checks" scripts/check-stamp.sh record)
check "stamp directory private" "$(find "$T/priv/checks" -maxdepth 0 -perm 700)" "$T/priv/checks"

rm "$T/stamps/"*
echo dirt > "$T/repo/dirty"
err=$(cd "$T/repo" && QK_STAMP_DIR="$T/stamps" scripts/check-stamp.sh record 2>&1)
check "dirty tree: warning" "$err" "check-stamp: working tree not clean, not recorded"
mkcheck >/dev/null
check "dirty tree: nothing recorded" "$(ls -A "$T/stamps")" ""
rm "$T/repo/dirty"
rm -f "$T/marker.txt"
check "after dirty check: push allowed" "$(run "$s")" "0"
check "after dirty check: make check ran" "$(marker)" "ran"

rm -f "$T/stamps/"*
printf 'check:\n\t@exit 2\n' > "$T/repo/Makefile"
check "failing make check: push refused" \
	"$([ "$(run "$s")" != 0 ] && echo refused || echo allowed)" "refused"
check "failing make check: nothing recorded" "$(ls -A "$T/stamps")" ""
printf 'check:\n\t@echo ran > %s/marker.txt\n\t@scripts/check-stamp.sh record\n' "$T" \
	> "$T/repo/Makefile"

mkcheck >/dev/null
rm -f "$T/marker.txt"
printf '#!/bin/sh\ntouch "%s/local-ran"\n' "$T" > "$T/d/10-local"; chmod +x "$T/d/10-local"
check "deletion only: push allowed" "$(run "$zeros")" "0"
check "deletion only: make check skipped" "$(marker)" "absent"
check "deletion only: local checks still run" "$([ -e "$T/local-ran" ] && echo ran || echo absent)" "ran"
rm -f "$T/d/10-local"

mkdir "$T/bin"
printf '#!/bin/sh\ncat "%s/ver"\n' "$T" > "$T/bin/faketool"; chmod +x "$T/bin/faketool"
echo 1.0 > "$T/ver"
echo "faketool --version" > "$T/repo/.check-stamp-tools"
(cd "$T/repo" && git add -A && git commit -qm tools)
s=$(sha)
PATH="$T/bin:$PATH"; export PATH
mkcheck >/dev/null
rm -f "$T/marker.txt"
check "extra tool unchanged: make check skipped" "$(run "$s"; marker)" "0
absent"
echo 2.0 > "$T/ver"
check "extra tool upgraded: make check ran" "$(run "$s"; marker)" "0
ran"

printf 'faketool --version; touch %s/pwned\r\nfaketool --version\r\n' "$T" > "$T/repo/.check-stamp-tools"
(cd "$T/repo" && git add -A && git commit -qm tools2)
mkcheck >/dev/null
check "unsafe tool line never run" "$([ -e "$T/pwned" ] && echo ran || echo refused)" "refused"
s=$(sha); rm -f "$T/marker.txt"
check "CRLF tool file still keys the stamp" "$(run "$s"; marker)" "0
absent"

printf 'touch %s/pwned2\nfaketool -rf --version\nfaketool --version\n' "$T" > "$T/repo/.check-stamp-tools"
(cd "$T/repo" && git add -A && git commit -qm tools3)
mkcheck >/dev/null
check "line without a version flag never run" "$([ -e "$T/pwned2" ] && echo ran || echo refused)" "refused"

printf 'sh -v\ntouch %s/pwned3\nsh version\n --version\n' "$T" > "$T/repo/.check-stamp-tools"
(cd "$T/repo" && git add -A && git commit -qm tools4)
mkcheck >/dev/null
check "a version flag never runs the rest of the file" "$([ -e "$T/pwned3" ] && echo ran || echo refused)" "refused"

check "HOME unset: record does not fail make check" "$( (cd "$T/repo" && env -u HOME -u XDG_CACHE_HOME -u QK_STAMP_DIR sh scripts/check-stamp.sh record 2>/dev/null); echo $?)" "0"
check "HOME unset: fresh asks for the full check" "$( (cd "$T/repo" && env -u HOME -u XDG_CACHE_HOME -u QK_STAMP_DIR sh scripts/check-stamp.sh fresh HEAD 2>/dev/null); echo $?)" "1"

check "fresh without commits fails" \
	"$( (cd "$T/repo" && QK_STAMP_DIR="$T/stamps" scripts/check-stamp.sh fresh >/dev/null 2>&1); echo $?)" "1"

rm -rf "$T"
[ "$fails" -eq 0 ]
