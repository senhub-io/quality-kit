#!/bin/sh
# Fail unless the locally installed lint tools match lint-tools.env.
set -eu

if root=$(git rev-parse --show-toplevel 2>/dev/null); then
	cd "$root"
else
	cd "$(dirname "$0")/.."
fi
# shellcheck source=/dev/null
. ./lint-tools.env

valid_version() {
	case "$1" in
		v[0-9]*.[0-9]*.[0-9]*) ;;
		*) echo "tools-check: malformed version in lint-tools.env: $1" >&2; exit 1 ;;
	esac
	case "$1" in
		*[!v0-9.]*) echo "tools-check: malformed version in lint-tools.env: $1" >&2; exit 1 ;;
	esac
}

valid_version "$GOLANGCI_LINT_VERSION"
valid_version "$GOSEC_VERSION"
valid_version "$GOVULNCHECK_VERSION"

check_tool() {
	name=$1
	module=$2
	expected=$3
	bin=$(command -v "$name" 2>/dev/null || true)
	if [ -z "$bin" ]; then
		echo "tools-check: $name is not installed (expected $expected); run make tools" >&2
		exit 1
	fi
	found=$(go version -m "$bin" 2>/dev/null | awk -v m="$module" '$1 == "mod" && $2 == m {print $3}')
	if [ "$found" != "$expected" ]; then
		echo "tools-check: $name at $bin is ${found:-not a go install build of $module}, expected $expected; run make tools" >&2
		exit 1
	fi
}

check_tool golangci-lint github.com/golangci/golangci-lint/v2 "$GOLANGCI_LINT_VERSION"
check_tool gosec github.com/securego/gosec/v2 "$GOSEC_VERSION"
check_tool govulncheck golang.org/x/vuln "$GOVULNCHECK_VERSION"
