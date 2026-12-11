#!/usr/bin/env bash
# Build the prebuilt exec shim for Termux (aarch64) and Linux x86_64.
#
# Requires one of:
#   - zig on PATH (recommended; no root or cross packages needed)
#   - aarch64-linux-gnu-gcc for the aarch64 shim
#   - gcc for the x86_64 shim
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/shim/execshim.c"
OUT="$ROOT/shim/prebuilt"

compile() {
    local arch="$1" cc="$2"
    shift 2
    local dir="$OUT/$arch"
    mkdir -p "$dir"
    echo "==> building $arch shim with $cc"
    "$cc" "$@" -shared -fPIC -O2 -fno-stack-protector -Wall -Wextra \
        -Wl,-s -ldl -o "$dir/execshim.so" "$SRC"
    (cd "$dir" && sha256sum execshim.so >execshim.so.sha256)
    file "$dir/execshim.so"
    cat "$dir/execshim.so.sha256"
}

if command -v zig >/dev/null 2>&1; then
    compile aarch64 zig cc -target aarch64-linux-gnu.2.17
    compile x86_64 zig cc -target x86_64-linux-gnu.2.17
elif command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
    compile aarch64 aarch64-linux-gnu-gcc
    if command -v gcc >/dev/null 2>&1; then
        compile x86_64 gcc
    fi
elif command -v gcc >/dev/null 2>&1; then
    echo "warning: aarch64 cross compiler not found; building x86_64 only" >&2
    compile x86_64 gcc
else
    echo "error: install zig, or aarch64-linux-gnu-gcc + gcc" >&2
    exit 1
fi

echo
echo "Done. Commit shim/prebuilt/*/execshim.so{,.sha256}."
