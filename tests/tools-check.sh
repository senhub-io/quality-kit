#!/bin/sh
# Tests of scripts/tools-check.sh: the installed lint tools must match
# lint-tools.env exactly. A fake `go` answers `go version -m` from a
# control file, so no network and no real Go are needed.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d)
export T
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got $2, want $3"; fails=$((fails + 1)); fi; }

git init -q "$T/repo"
mkdir "$T/repo/scripts" "$T/bin"
cp "$ROOT/scripts/tools-check.sh" "$T/repo/scripts/"

cat > "$T/bin/go" <<'EOF'
#!/bin/sh
echo called >> "$T/go-called"
[ "$#" -eq 3 ] && [ "$1" = version ] && [ "$2" = -m ] || exit 1
bin=$3
echo "$bin: go1.27.4"
while IFS=' ' read -r b m v; do
	[ "$b" = "$bin" ] || continue
	if [ "$m" != none ]; then
		printf '\tmod\t%s\t%s\th1:fake=\n' "$m" "$v"
	fi
	exit 0
done < "$T/control"
EOF
chmod +x "$T/bin/go"
for t in golangci-lint gosec govulncheck; do
	: > "$T/bin/$t"
	chmod +x "$T/bin/$t"
done

write_env() {
	printf 'GOLANGCI_LINT_VERSION=%s\nGOSEC_VERSION=%s\nGOVULNCHECK_VERSION=%s\n' \
		"$1" "$2" "$3" > "$T/repo/lint-tools.env"
}

write_control() {
	printf '%s github.com/golangci/golangci-lint/v2 %s\n' "$T/bin/golangci-lint" "$1" > "$T/control"
	printf '%s github.com/securego/gosec/v2 %s\n' "$T/bin/gosec" "$2" >> "$T/control"
	printf '%s golang.org/x/vuln %s\n' "$T/bin/govulncheck" "$3" >> "$T/control"
}

run() { (cd "$T/repo" && PATH="$T/bin:/usr/bin:/bin" sh scripts/tools-check.sh >"$T/out" 2>&1); echo $?; }

write_env v2.15.0 v2.30.0 v1.10.0
write_control v2.15.0 v2.30.0 v1.10.0
rm -f "$T/go-called"
check "matching versions: exit 0" "$(run)" "0"
check "matching versions: the three tools probed" "$(wc -l < "$T/go-called" | tr -d ' ')" "3"

write_control v2.14.0 v2.30.0 v1.10.0
check "wrong golangci-lint: exit 1" "$(run)" "1"
if grep -q 'golangci-lint at .* is v2.14.0, expected v2.15.0' "$T/out"; then r=yes; else r=no; fi
check "wrong golangci-lint: message names the tool" "$r" "yes"

write_control v2.15.0 v2.30.0 v1.10.0
mkdir "$T/bin2"
cp "$T/bin/go" "$T/bin2/"
for t in golangci-lint govulncheck; do cp "$T/bin/$t" "$T/bin2/$t"; done
printf '%s github.com/golangci/golangci-lint/v2 v2.15.0\n' "$T/bin2/golangci-lint" >> "$T/control"
printf '%s golang.org/x/vuln v1.10.0\n' "$T/bin2/govulncheck" >> "$T/control"
out=$(cd "$T/repo" && PATH="$T/bin2:/usr/bin:/bin" sh scripts/tools-check.sh 2>&1); rc=$?
check "missing gosec: exit 1" "$rc" "1"
case "$out" in *"gosec is not installed"*) r=yes ;; *) r=no ;; esac
check "missing gosec: message names the tool" "$r" "yes"

printf '%s none none\n' "$T/bin/gosec" > "$T/control"
printf '%s github.com/golangci/golangci-lint/v2 v2.15.0\n' "$T/bin/golangci-lint" >> "$T/control"
printf '%s golang.org/x/vuln v1.10.0\n' "$T/bin/govulncheck" >> "$T/control"
check "binary without mod line: exit 1" "$(run)" "1"
case "$(cat "$T/out")" in *"not a go install build of github.com/securego/gosec/v2"*) r=yes ;; *) r=no ;; esac
check "binary without mod line: message says not a go install build" "$r" "yes"

# shellcheck disable=SC2016 # the literal $(id) must reach the script unexpanded
for v in latest v2.15 'v2.15.0$(id)'; do
	write_env "$v" v2.30.0 v1.10.0
	write_control v2.15.0 v2.30.0 v1.10.0
	rm -f "$T/go-called"
	check "malformed version $v: exit 1" "$(run)" "1"
	if [ -e "$T/go-called" ]; then r=ran; else r=skipped; fi
	check "malformed version $v: nothing executed" "$r" "skipped"
done

rm -rf "$T"
[ "$fails" -eq 0 ]
