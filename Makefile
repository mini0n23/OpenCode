SHELL := /usr/bin/env bash
.PHONY: test check shim fmt

test:
	bash tests/run.sh

check:
	bash -n bin/opencode-termux
	bash -n install.sh
	bash -n tests/run.sh
	bash -n shim/build.sh
	bash -n scripts/publish.sh
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck -x bin/opencode-termux install.sh tests/run.sh shim/build.sh scripts/publish.sh; \
	else \
		echo "shellcheck not installed; skipping"; \
	fi
	@if command -v shfmt >/dev/null 2>&1; then \
		shfmt -d -i 4 -ci bin/opencode-termux install.sh tests/run.sh shim/build.sh; \
	else \
		echo "shfmt not installed; skipping"; \
	fi

shim:
	./shim/build.sh

fmt:
	@if command -v shfmt >/dev/null 2>&1; then \
		shfmt -w -i 4 -ci bin/opencode-termux install.sh tests/run.sh shim/build.sh; \
	else \
		echo "shfmt not installed"; \
	fi
