#!/bin/sh
# Tests of scripts/go-toolchain.sh and the Makefile wiring: the checks must
# run with the exact toolchain go.mod names (toolchain line, else the go
# directive) regardless of the ambient environment, with QK_GOTOOLCHAIN as
# the one escape hatch.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOL="$ROOT/scripts/go-toolchain.sh"
T=$(mktemp -d)
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got $2, want $3"; fails=$((fails + 1)); fi; }

# t <name> <go.mod body> <want>
t() {
	printf '%s\n' "$2" > "$T/go.mod"
	got=$(unset QK_GOTOOLCHAIN; cd "$T" && sh "$TOOL")
	check "$1" "$got" "$3"
}

t "toolchain wins" 'module example.com/m

toolchain go1.26.11

go 1.26.0
' "go1.26.11"

t "toolchain default ignored" 'module example.com/m

toolchain default

go 1.26.0
' "go1.26.0"

t "go with patch" 'module example.com/m

go 1.26.0
' "go1.26.0"

t "go without patch: nothing forced" 'module example.com/m

go 1.26
' ""

t "rc version" 'module example.com/m

go 1.21rc2
' "go1.21rc2"

t "leading spaces and trailing comment" 'module example.com/m

   go 1.26.0 // pinned by ops
' "go1.26.0"

printf 'module example.com/m\r\n\r\ngo 1.26.0\r\n' > "$T/go.mod"
got=$(unset QK_GOTOOLCHAIN; cd "$T" && sh "$TOOL")
check "CRLF endings" "$got" "go1.26.0"

t "require block ignored" 'module example.com/m

require (
	golang.org/x/go 1.2.3
	golang.org/x/tools v0.30.0
)

go 1.26.0
' "go1.26.0"

t "retract block ignored" 'module example.com/m

retract (
	v1.0.0 // go 1.2
)

go 1.26.0
' "go1.26.0"

t "godebug block ignored" 'module example.com/m

godebug (
	default=go1.21
)

go 1.26.0
' "go1.26.0"

rm -f "$T/go.mod"
got=$(unset QK_GOTOOLCHAIN; cd "$T" && sh "$TOOL")
check "no go.mod" "$got" ""

printf 'module example.com/m\n' > "$T/go.mod"
got=$(unset QK_GOTOOLCHAIN; cd "$T" && sh "$TOOL")
check "no directive" "$got" ""

got=$(cd "$T" && QK_GOTOOLCHAIN=go1.27.4 sh "$TOOL")
check "QK_GOTOOLCHAIN override" "$got" "go1.27.4"

printf 'go 1.x\n' > "$T/go.mod"
out=$(unset QK_GOTOOLCHAIN; cd "$T" && sh "$TOOL" 2>/dev/null)
rc=$?
check "invalid version exit status" "$rc" "0"
check "invalid version output" "$out" ""

printf 'toolchain go1.26.11\n' > "$T/go.mod"
got=$(unset QK_GOTOOLCHAIN; cd / && sh "$TOOL" "$T/go.mod")
check "explicit path argument" "$got" "go1.26.11"

# The Makefile wiring: a make assignment must beat the environment, and a
# command-line variable must still override everything.
if command -v make >/dev/null 2>&1; then
	mkdir -p "$T/mk/scripts"
	cp "$TOOL" "$T/mk/scripts/go-toolchain.sh"
	printf 'toolchain go1.26.11\n' > "$T/mk/go.mod"
	# shellcheck disable=SC2016 # Make text, expanded by make, not here
	{ sed -n '/^QK_GOTOOLCHAIN :=/,/^endif/p' "${QK_MAKEFILE:-$ROOT/templates/Makefile.mk}"; printf 'show:; @echo "$$GOTOOLCHAIN $$QK_GOTOOLCHAIN"\n'; } > "$T/mk/Makefile"
	got=$(unset QK_GOTOOLCHAIN; cd "$T/mk" && GOTOOLCHAIN=go1.99.0 make -s show)
	check "make beats ambient GOTOOLCHAIN" "$got" "go1.26.11 go1.26.11"
	got=$(unset QK_GOTOOLCHAIN; cd "$T/mk" && make -s show QK_GOTOOLCHAIN=go1.27.4)
	check "make command-line override" "$got" "go1.27.4 go1.27.4"
	# A go.mod with only a go directive, with a patch: that version.
	printf 'go 1.26.3\n' > "$T/mk/go.mod"
	got=$(unset QK_GOTOOLCHAIN; cd "$T/mk" && GOTOOLCHAIN=go1.99.0 make -s show 2>/dev/null)
	check "make go directive only" "$got" "go1.26.3 go1.26.3"
	# Without a patch, nothing is forced: the shell's value stays.
	printf 'go 1.26\n' > "$T/mk/go.mod"
	got=$(unset QK_GOTOOLCHAIN; cd "$T/mk" && GOTOOLCHAIN=go1.99.0 make -s show 2>"$T/mk/err")
	check "make bare go directive" "$got" "go1.99.0 "
	grep -q 'without a patch' "$T/mk/err" && w=yes || w=no
	check "make bare go directive warns" "$w" "yes"
else
	echo "ok   make tests (make not found, skipped)"
fi

# The check-stamp wiring: the stamp key must follow the resolved toolchain
# (the go.mod toolchain line), not whatever GOTOOLCHAIN the environment
# carries, and a different toolchain must mean a different key.
if command -v git >/dev/null 2>&1; then
	S=$(mktemp -d)
	mkdir -p "$S/repo/scripts" "$S/bin"
	printf 'toolchain go1.26.11\n' > "$S/repo/go.mod"
	cp "$ROOT/scripts/check-stamp.sh" "$S/repo/scripts/check-stamp.sh"
	cp "$TOOL" "$S/repo/scripts/go-toolchain.sh"
	touch "$S/repo/file.txt"
	# A go that reports whatever GOTOOLCHAIN says, and fixed-version linters.
	cat > "$S/bin/go" <<'EOF'
#!/bin/sh
if [ "${1:-}" = version ]; then
	echo "go version ${GOTOOLCHAIN:-}"
fi
EOF
	for tool in golangci-lint govulncheck gosec; do
		printf '#!/bin/sh\necho "%s version 1.2.3 (stub)"\n' "$tool" > "$S/bin/$tool"
	done
	chmod +x "$S/bin/"*
	(
		cd "$S/repo" || exit 1
		git init -q
		git add go.mod file.txt scripts
		git -c user.email=tests@example.com -c user.name=tests commit -qm init
	)
	sha=$(cd "$S/repo" && git rev-parse HEAD)
	(
		cd "$S/repo" || exit 1
		env GO= QK_GOTOOLCHAIN= QK_STAMP_DIR="$S/stamps" \
			PATH="$S/bin:$PATH" GOTOOLCHAIN=go1.99.0 \
			sh scripts/check-stamp.sh record
	)
	(
		cd "$S/repo" || exit 1
		env GO= QK_GOTOOLCHAIN= QK_STAMP_DIR="$S/stamps" \
			PATH="$S/bin:$PATH" GOTOOLCHAIN=go1.98.0 \
			sh scripts/check-stamp.sh fresh "$sha"
	)
	check "stamp fresh ignores ambient GOTOOLCHAIN" "$?" "0"
	(
		cd "$S/repo" || exit 1
		env GO= QK_GOTOOLCHAIN=go1.27.4 QK_STAMP_DIR="$S/stamps" \
			PATH="$S/bin:$PATH" GOTOOLCHAIN=go1.98.0 \
			sh scripts/check-stamp.sh fresh "$sha"
	)
	check "stamp key changes with toolchain" "$?" "1"
	rm -rf "$S"
else
	echo "ok   check-stamp wiring (git not found, skipped)"
fi

rm -rf "$T"
if [ "$fails" -gt 0 ]; then
	exit 1
fi
