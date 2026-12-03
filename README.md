# quality-kit

Shared quality checks of the SenHub repositories: make targets, a pre-push hook, a reusable workflow of report-only checks, Semgrep rules and a gitleaks configuration. Everything runs locally or in CI. No code is sent to any external service: Semgrep runs with `--metrics=off` and without login, and coverage is computed locally.

## Contents

| Path | What |
|---|---|
| `templates/Makefile.mk` | `make check` (gofmt, vet, golangci-lint, govulncheck, gosec, race tests), `make qualite` (report only), `make hooks`. |
| `templates/lint-tools.env` | Pinned versions of golangci-lint, gosec and govulncheck, read by `make` and by CI. |
| `templates/pre-push` | The pre-push hook: `make check`, then the optional local checks of a directory outside the repository. When `make check` has to run, the pushed commits must be the clean checked-out HEAD (untracked files included), or the push is refused. Run `make check` before `git push`: when it already passed on exactly the pushed trees, the hook does not run it again. |
| `scripts/check-stamp.sh` | Records a passing `make check` by tree and tool versions, outside the repository (`~/.cache/quality-kit/checks`, private, 12 hours by default; other version commands in `.check-stamp-tools` at the repository root, one per line, each a command name and one flag among `--version`, `-version`, `-v`, `-V`), and tells the hook whether the pushed trees already passed. |
| `scripts/tools-check.sh` | Fails unless the installed golangci-lint, gosec and govulncheck match `lint-tools.env`; runs first in `make check`. |
| `scripts/race-lock.sh` | Runs a race-detector suite under a machine-wide lock: one suite at a time. Convention in `docs/race-lock.md`, tests in `tests/race-lock.sh`. |
| `scripts/qualite.sh` | The report-only checks: gitleaks, actionlint, zizmor, OSV-Scanner, coverage of changed lines, oasdiff, Semgrep, routes without access tests. Always exits 0. |
| `scripts/coverage-diff.py` | Coverage of the lines added or changed against the base branch, from a Go coverprofile. |
| `scripts/route-access.py` | HTTP routes that no test exercises with a 403 or 404 expectation. |
| `semgrep/` | House rules, each with its test file: HTTP client without timeout, `InsecureSkipVerify` not from an operator option, test that cannot fail, unconditional `t.Skip`. |
| `gitleaks.toml` | gitleaks configuration: the default rules, false positives excluded line by line. |
| `.github/workflows/qualite.yml` | Reusable workflow of the report-only checks. |
| `.github/workflows/ci.yml` | The kit's own tests: shellcheck, race lock, pre-push hook, check stamp, Semgrep rules, workflows. |

## Use in a repository

1. Copy `templates/Makefile.mk` into the Makefile (or include it), `templates/lint-tools.env` to the repository root, `templates/pre-push` to `scripts/hooks/pre-push`, `scripts/tools-check.sh`, `scripts/race-lock.sh` and `scripts/check-stamp.sh` to `scripts/`, `scripts/qualite.sh` and the two Python scripts to `scripts/qualite/`, `semgrep/` to `.semgrep/`, and `gitleaks.toml` to `.gitleaks.toml`.
2. Run `make hooks` once per clone, and set the shared lock path: `git config hooks.raceLock <path>`.
3. Call the reusable workflow from a pull-request workflow, pinned to a commit of this repository (see the header of `.github/workflows/qualite.yml`).

## Go toolchain

`make check` and the pre-push hook compile and analyse with the exact
toolchain go.mod names: the `toolchain` line, else the `go` directive
(scripts/go-toolchain.sh sets GOTOOLCHAIN). An ambient GOTOOLCHAIN in
your shell cannot change that (QK_GOTOOLCHAIN is the one override), so a head that passes locally also passes
in CI; override it for one run with `make check QK_GOTOOLCHAIN=go1.27.4`.
A bare `go 1.26` directive, or no go.mod, forces nothing and leaves the
shell's GOTOOLCHAIN in force (CI takes the latest 1.26.x): add a
`toolchain` line to pin it. Copied into a repository, the tests take
its Makefile and hook through `QK_MAKEFILE` and `QK_HOOK`.

## Lint tools

The lint tool versions live in `lint-tools.env` at the repository root:
`make tools` installs exactly those versions, and `make check` (through
`scripts/tools-check.sh`) refuses to run with any other version installed,
so a local check and CI always use the same golangci-lint, gosec and
govulncheck. The repository's CI must read the same file:

```yaml
      - name: Lint tool versions
        id: tools
        run: |
          set -eu
          . ./lint-tools.env
          for v in "$GOLANGCI_LINT_VERSION" "$GOSEC_VERSION" "$GOVULNCHECK_VERSION"; do
            case "$v" in
              v[0-9]*.[0-9]*.[0-9]*) ;;
              *) echo "::error::malformed version in lint-tools.env: $v"; exit 1 ;;
            esac
            case "$v" in
              *[!v0-9.]*) echo "::error::malformed version in lint-tools.env: $v"; exit 1 ;;
            esac
          done
          {
            echo "golangci_lint=$GOLANGCI_LINT_VERSION"
            echo "gosec=$GOSEC_VERSION"
            echo "govulncheck=$GOVULNCHECK_VERSION"
          } >> "$GITHUB_OUTPUT"
      - uses: golangci/golangci-lint-action@4afd733a84b1f43292c63897423277bb7f4313a9 # v8.0.0
        with:
          version: ${{ steps.tools.outputs.golangci_lint }}
      - run: go install golang.org/x/vuln/cmd/govulncheck@"$GOVULNCHECK_VERSION" && govulncheck ./...
        env:
          GOVULNCHECK_VERSION: ${{ steps.tools.outputs.govulncheck }}
      - run: go install github.com/securego/gosec/v2/cmd/gosec@"$GOSEC_VERSION" && gosec -quiet ./...
        env:
          GOSEC_VERSION: ${{ steps.tools.outputs.gosec }}
```

## Rules

- A new check enters in report mode. It becomes blocking once its noise is triaged.
- A false positive is excluded line by line, with its reason; a whole rule is never disabled.
- Third-party actions and tools are pinned: actions by commit, binaries by version and sha256.
- Jobs on persistent self-hosted runners never run for a pull request from a fork; the reusable workflow enforces it itself.
- `test-cannot-fail` treats a test that hands `t` to a helper as able to fail: a known blind spot, kept to avoid false positives.

## License

Apache License 2.0, see `LICENSE`.
