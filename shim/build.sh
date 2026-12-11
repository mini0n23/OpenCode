#!/usr/bin/env bash
# Build the prebuilt shims for Termux (aarch64) and Linux x86_64.
#
# Requires one of:
#   - zig on PATH (recommended; no root or cross packages needed)
#   - aarch64-linux-gnu-gcc for the aarch64 files
#   - gcc for the x86_64 files
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/shim/prebuilt"

build_arch() {
    local arch="$1"
    shift
    local dir="$OUT/$arch"
    local name
    mkdir -p "$dir"

    for name in execshim netlock; do
        echo "==> building $arch/$name.so"
        "$@" -shared -fPIC -O2 -fno-stack-protector -Wall -Wextra \
            -Wl,-s -ldl -o "$dir/$name.so" "$ROOT/shim/$name.c"
        (
            cd "$dir"
            sha256sum "$name.so" >"$name.so.sha256"
        )
        file "$dir/$name.so"
        cat "$dir/$name.so.sha256"
    done
}

if command -v zig >/dev/null 2>&1; then
    build_arch aarch64 zig cc -target aarch64-linux-gnu.2.17
    build_arch x86_64 zig cc -target x86_64-linux-gnu.2.17
elif command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
    build_arch aarch64 aarch64-linux-gnu-gcc
    if command -v gcc >/dev/null 2>&1; then
        build_arch x86_64 gcc
    fi
elif command -v gcc >/dev/null 2>&1; then
    echo "warning: aarch64 cross compiler not found; building x86_64 only" >&2
    build_arch x86_64 gcc
else
    echo "error: install zig, or aarch64-linux-gnu-gcc + gcc" >&2
    exit 1
fi

echo
echo "Done. Commit shim/prebuilt/*/*.so{,.sha256}."
