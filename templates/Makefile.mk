# Make targets of the shared checks, to include from a repository's Makefile
# (`include scripts/quality.mk`) or to copy into it. Go repositories.
#
#   make check    before every push: gofmt, vet, golangci-lint (gosec
#                 included), govulncheck, gosec, and the -race tests under
#                 the machine-wide lock (scripts/race-lock.sh). On success
#                 it records the tree via scripts/check-stamp.sh, so the
#                 pre-push hook can skip a push of the same tree; run
#                 `make check` before `git push` to benefit.
#   make qualite  report only, never fails: secrets, workflows,
#                 dependencies, coverage of changed lines, OpenAPI breaking
#                 changes, house rules, routes without access tests
#   make hooks    install scripts/hooks/pre-push
#   make tools    install the lint tools pinned in lint-tools.env
#   make tools-check  fail unless the installed lint tools match lint-tools.env

GO ?= go
include lint-tools.env
TEST_ENV = GOMAXPROCS=4
QUALITE_OPENAPI ?=
QK_GOTOOLCHAIN := $(shell sh scripts/go-toolchain.sh)
# A make assignment beats the environment on purpose: an ambient
# GOTOOLCHAIN must not change what the checks compile with; a
# command-line override still wins.
# Exported too, so scripts/check-stamp.sh keys the stamp on the same toolchain.
export QK_GOTOOLCHAIN
ifneq ($(QK_GOTOOLCHAIN),)
export GOTOOLCHAIN := $(QK_GOTOOLCHAIN)
endif

.PHONY: check fmt-check vet lint vuln sec test test-race audit hooks \
	tools tools-check qualite qualite-secrets qualite-history qualite-rules-test

check: tools-check fmt-check vet lint vuln sec test-race
	@scripts/check-stamp.sh record

tools:
	$(GO) install github.com/golangci/golangci-lint/v2/cmd/golangci-lint@$(GOLANGCI_LINT_VERSION)
	$(GO) install github.com/securego/gosec/v2/cmd/gosec@$(GOSEC_VERSION)
	$(GO) install golang.org/x/vuln/cmd/govulncheck@$(GOVULNCHECK_VERSION)

tools-check:
	@sh scripts/tools-check.sh

fmt-check:
	@test -z "$$(gofmt -l .)" || (gofmt -l . && exit 1)

vet:
	$(GO) vet ./...

lint:
	golangci-lint run ./...

vuln:
	govulncheck ./...

sec:
	gosec -quiet ./...

test:
	$(TEST_ENV) $(GO) test -p 2 -count=1 ./...

test-race:
	$(TEST_ENV) scripts/race-lock.sh $(GO) test -race -p 2 -count=1 ./...

# Standalone gosec over the whole tree, for a repository whose lint only
# fails on new findings while existing ones are being fixed.
audit:
	gosec -quiet ./...

hooks:
	git config core.hooksPath scripts/hooks

qualite:
	@QUALITE_OPENAPI=$(QUALITE_OPENAPI) scripts/qualite/qualite.sh

qualite-secrets:
	@scripts/qualite/qualite.sh secrets

qualite-history:
	@scripts/qualite/qualite.sh history

qualite-rules-test:
	cd .semgrep && semgrep --test --metrics=off .
