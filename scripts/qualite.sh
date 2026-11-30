#!/usr/bin/env bash
# shellcheck disable=SC2329 # the steps are called by name, as run_<step>
# Report-only quality checks. Every step prints its findings and writes them
# under $QUALITE_OUT; the script always exits 0 so it can never fail
# `make check`, the pre-push hook or CI.
#
#   scripts/qualite/qualite.sh [step ...]
#   steps: secrets workflows deps coverage openapi semgrep routes history
#   no argument: every step except history (a one-off scan of the whole log).
#
# Pre-push entry: `scripts/qualite/qualite.sh secrets` (scans origin/main..HEAD).
set -u

cd "$(git rev-parse --show-toplevel)" || exit 0
BASE="${QUALITE_BASE:-origin/main}"
OUT="${QUALITE_OUT:-build/qualite}"
OPENAPI="${QUALITE_OPENAPI:-}"
COVER_MIN="${QUALITE_COVER_MIN:-70}"
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT"

step() { printf '\n== %s\n' "$1"; }
have() {
	command -v "$1" >/dev/null 2>&1 && return 0
	echo "SKIP: $1 is not installed"
	return 1
}

run_secrets() {
	step "gitleaks: commits in $BASE..HEAD"
	have gitleaks || return 0
	git rev-parse --verify -q "$BASE" >/dev/null || { echo "SKIP: $BASE not found"; return 0; }
	gitleaks git --no-banner --redact --exit-code 0 \
		--log-opts="$BASE..HEAD" \
		--report-format json --report-path "$OUT/gitleaks.json" . 2>&1 | tail -5
}

run_history() {
	step "gitleaks: whole history"
	have gitleaks || return 0
	gitleaks git --no-banner --redact --exit-code 0 \
		--report-format json --report-path "$OUT/gitleaks-history.json" . 2>&1 | tail -5
	echo "report: $OUT/gitleaks-history.json (values redacted)"
}

run_workflows() {
	step "actionlint"
	if have actionlint && [ -d .github/workflows ]; then
		actionlint -oneline 2>&1 | tee "$OUT/actionlint.txt"
	fi
	step "zizmor"
	if have zizmor && [ -d .github/workflows ]; then
		zizmor --no-online-audits --no-progress --format plain .github/workflows 2>&1 | tee "$OUT/zizmor.txt"
	fi
}

run_deps() {
	step "osv-scanner"
	have osv-scanner || return 0
	local lock=()
	for f in go.mod package-lock.json requirements.txt; do
		[ -f "$f" ] && lock+=("-L" "$f")
	done
	[ ${#lock[@]} -gt 0 ] || { echo "no lockfile"; return 0; }
	osv-scanner scan source "${lock[@]}" 2>&1 | tee "$OUT/osv.txt" | tail -40
}

run_coverage() {
	step "coverage of the lines changed against $BASE (threshold ${COVER_MIN}%)"
	git rev-parse --verify -q "$BASE" >/dev/null || { echo "SKIP: $BASE not found"; return 0; }
	GOMAXPROCS=4 go test -p 2 -count=1 -coverprofile="$OUT/cover.out" ./... >"$OUT/cover-test.log" 2>&1 \
		|| echo "note: some tests failed, see $OUT/cover-test.log; coverage is computed from what ran"
	[ -s "$OUT/cover.out" ] || { echo "SKIP: no coverprofile"; return 0; }
	python3 -I "$HERE/coverage-diff.py" --profile "$OUT/cover.out" --base "$BASE" --min "$COVER_MIN" \
		| tee "$OUT/coverage-diff.txt"
}

run_openapi() {
	[ -n "$OPENAPI" ] || return 0
	step "oasdiff: $OPENAPI against $BASE"
	have oasdiff || return 0
	git cat-file -e "$BASE:$OPENAPI" 2>/dev/null || { echo "SKIP: $OPENAPI absent from $BASE"; return 0; }
	local tmp
	tmp="$(mktemp -d)"
	git show "$BASE:$OPENAPI" >"$tmp/base.yaml"
	# oasdiff exits 0 with or without breaking changes; anything else means
	# it could not compare, which must not read as "no breaking change".
	if oasdiff breaking "$tmp/base.yaml" "$OPENAPI" >"$OUT/oasdiff.txt" 2>&1; then
		cat "$OUT/oasdiff.txt"
		[ -s "$OUT/oasdiff.txt" ] || echo "no breaking change"
	else
		echo "ERROR: oasdiff could not compare the documents:"
		cat "$OUT/oasdiff.txt"
	fi
	rm -rf "$tmp"
}

run_semgrep() {
	step "semgrep: house rules, metrics off, no login"
	have semgrep || return 0
	local rules="${QUALITE_RULES:-.semgrep}"
	[ -d "$rules" ] || { echo "SKIP: no rules in $rules"; return 0; }
	semgrep scan --metrics=off --disable-version-check --quiet --config "$rules" \
		--exclude "$rules" --text . 2>&1 | tee "$OUT/semgrep.txt"
}

run_routes() {
	step "routes registered without a 403/404 test"
	python3 -I "$HERE/route-access.py" | tee "$OUT/routes.txt"
}

steps=("$@")
[ ${#steps[@]} -gt 0 ] || steps=(secrets workflows deps coverage openapi semgrep routes)
for s in "${steps[@]}"; do
	"run_$s" || true
done
printf '\nquality report written under %s (report only, exit 0)\n' "$OUT"
exit 0
