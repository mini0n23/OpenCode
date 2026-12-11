#!/usr/bin/env bash
# Local regression tests for opencode-termux.
#
# These tests do not use the network. The integration test uses a real
# Linux x86_64 OpenCode binary when one is available.
#
# Some checks pass single-quoted snippets to `bash -c`; their variables are
# expanded by the child process, so SC2016 does not apply.
# shellcheck disable=SC2016
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
SKIP=0

pass() {
    PASS=$((PASS + 1))
    printf 'ok   %s\n' "$*"
}
fail() {
    FAIL=$((FAIL + 1))
    printf 'FAIL %s\n' "$*" >&2
}
skip() {
    SKIP=$((SKIP + 1))
    printf 'skip %s\n' "$*"
}
check() {
    local name="$1"
    shift
    if "$@"; then pass "$name"; else fail "$name"; fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/opencode-termux-tests.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------------------
# static checks
# ---------------------------------------------------------------------------
check "manager syntax" bash -n "$ROOT/bin/opencode-termux"
check "installer syntax" bash -n "$ROOT/install.sh"
check "build script syntax" bash -n "$ROOT/shim/build.sh"
check "publish script syntax" bash -n "$ROOT/scripts/publish.sh"
check "shim source present" test -f "$ROOT/shim/execshim.c"
check "netlock source present" test -f "$ROOT/shim/netlock.c"
check "aarch64 shim present" test -f "$ROOT/shim/prebuilt/aarch64/execshim.so"
check "x86_64 shim present" test -f "$ROOT/shim/prebuilt/x86_64/execshim.so"
check "aarch64 netlock present" test -f "$ROOT/shim/prebuilt/aarch64/netlock.so"
check "x86_64 netlock present" test -f "$ROOT/shim/prebuilt/x86_64/netlock.so"
check "aarch64 shim checksum" bash -c \
    "cd '$ROOT/shim/prebuilt/aarch64' && sha256sum -c execshim.so.sha256 >/dev/null"
check "x86_64 shim checksum" bash -c \
    "cd '$ROOT/shim/prebuilt/x86_64' && sha256sum -c execshim.so.sha256 >/dev/null"
check "aarch64 netlock checksum" bash -c \
    "cd '$ROOT/shim/prebuilt/aarch64' && sha256sum -c netlock.so.sha256 >/dev/null"
check "x86_64 netlock checksum" bash -c \
    "cd '$ROOT/shim/prebuilt/x86_64' && sha256sum -c netlock.so.sha256 >/dev/null"

# ---------------------------------------------------------------------------
# unit checks
# ---------------------------------------------------------------------------
export OT_ASSUME_TERMUX=1
export OT_PREFIX="$TMP/prefix"
export OT_HOME="$TMP/home"
export OT_ARCH=x86_64
export OT_CACHE="$TMP/cache"
mkdir -p "$OT_PREFIX/bin" "$OT_HOME" "$OT_CACHE"

# shellcheck disable=SC1091
source "$ROOT/bin/opencode-termux"
detect

check "architecture mapping" bash -c '
    source "$1/bin/opencode-termux"
    OT_ASSUME_TERMUX=1 OT_PREFIX="$2" OT_HOME="$3" OT_ARCH=x86_64 detect
    [[ "$OT_RELEASE_ARCH" == x64 ]]
    [[ "$OT_LOADER_NAME" == ld-linux-x86-64.so.2 ]]
' _ "$ROOT" "$OT_PREFIX" "$OT_HOME"

check "asset URL" bash -c '
    source "$1/bin/opencode-termux"
    OT_ASSUME_TERMUX=1 OT_PREFIX="$2" OT_HOME="$3" OT_ARCH=x86_64 detect
    [[ "$(asset_url 2.5.1)" == \
       "https://github.com/anomalyco/opencode/releases/download/v2.5.1/opencode-linux-x64.tar.gz" ]]
' _ "$ROOT" "$OT_PREFIX" "$OT_HOME"

check "checksum URL" bash -c '
    source "$1/bin/opencode-termux"
    OT_ASSUME_TERMUX=1 OT_PREFIX="$2" OT_HOME="$3" OT_ARCH=x86_64 detect
    [[ "$(sums_url 2.5.1)" == \
       "https://github.com/anomalyco/opencode/releases/download/v2.5.1/SHA256SUMS" ]]
' _ "$ROOT" "$OT_PREFIX" "$OT_HOME"

check "version comparison" bash -c '
    source "$1/bin/opencode-termux"
    version_newer 2.6.0 2.5.1
    ! version_newer 2.5.1 2.5.1
    ! version_newer 2.5.0 2.5.1
' _ "$ROOT"

mkdir -p "$OT_LIBEXEC"
write_launcher >/dev/null 2>&1
check "launcher uses Termux shebang" \
    test "$(head -n 1 "$OT_LAUNCHER")" = "#!$OT_PREFIX/bin/sh"
check "launcher clears LD_PRELOAD" \
    grep -q '^unset LD_PRELOAD' "$OT_LAUNCHER"
check "launcher disables autoupdate" \
    grep -q 'OPENCODE_DISABLE_AUTOUPDATE=1' "$OT_LAUNCHER"
check "launcher disables model fetch" \
    grep -q 'OPENCODE_DISABLE_MODELS_FETCH' "$OT_LAUNCHER"
check "launcher clears OTLP endpoint" \
    grep -q 'unset OTEL_EXPORTER_OTLP_ENDPOINT' "$OT_LAUNCHER"
check "launcher enables network guard" \
    grep -q 'OPENCODE_NETLOCK' "$OT_LAUNCHER"
check "launcher has remote opt-out" \
    grep -q 'OT_ALLOW_REMOTE' "$OT_LAUNCHER"
check "launcher has host allowlist" \
    grep -q 'OT_ALLOW_HOSTS' "$OT_LAUNCHER"
check "launcher has OpenCode Go mode" \
    grep -q 'opencode.ai,models.opencode.ai' "$OT_LAUNCHER"
check "launcher forces private config" \
    grep -q 'OPENCODE_CONFIG_CONTENT' "$OT_LAUNCHER"

install_manager >/dev/null 2>&1
check "manager uses Termux shebang" \
    test "$(head -n 1 "$OT_MANAGER")" = "#!$OT_PREFIX/bin/bash"

install_shim >/dev/null 2>&1
check "shim installed" test -f "$OT_SHIM"
check "netlock installed" test -f "$OT_NETLOCK"

if command -v curl >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
    NL="$ROOT/shim/prebuilt/x86_64/netlock.so"
    NL_LOG="$TMP/netlock.log"
    rm -f "$NL_LOG"

    if env -i PATH=/usr/bin:/bin \
        LD_PRELOAD="$NL" OPENCODE_NETLOCK_LOG="$NL_LOG" \
        http_proxy= https_proxy= \
        curl -sS --max-time 5 https://example.com -o /dev/null 2>/dev/null; then
        fail "netlock blocks remote hostnames"
    elif grep -q 'blocked resolve\|blocked connect' "$NL_LOG" 2>/dev/null; then
        pass "netlock blocks remote hostnames"
    else
        fail "netlock blocks remote hostnames"
    fi

    python3 -m http.server 48080 --bind 127.0.0.1 \
        >"$TMP/http.log" 2>&1 &
    http_pid=$!
    sleep 1
    if env -i PATH=/usr/bin:/bin \
        LD_PRELOAD="$NL" OPENCODE_NETLOCK_LOG="$NL_LOG" \
        curl -sS --max-time 5 http://127.0.0.1:48080/ -o /dev/null; then
        pass "netlock allows loopback"
    else
        fail "netlock allows loopback"
    fi
    kill "$http_pid" 2>/dev/null || true
    wait "$http_pid" 2>/dev/null || true

    if env -i PATH=/usr/bin:/bin \
        LD_PRELOAD="$NL" OPENCODE_NETLOCK_LOG="$NL_LOG" \
        python3 -c 'import socket; socket.getaddrinfo("192.0.2.1", 80)' \
        >/dev/null 2>&1; then
        fail "netlock blocks unlisted numeric host"
    else
        pass "netlock blocks unlisted numeric host"
    fi

    if env -i PATH=/usr/bin:/bin \
        LD_PRELOAD="$NL" OPENCODE_NETLOCK_LOG="$NL_LOG" \
        OT_ALLOW_HOSTS=192.0.2.1 \
        python3 -c 'import socket; socket.getaddrinfo("192.0.2.1", 80)' \
        >/dev/null 2>&1; then
        pass "netlock allows allowlisted host"
    else
        fail "netlock allows allowlisted host"
    fi
else
    skip "netlock behavior (curl and python3 required)"
fi

printf 'local source\n' >"$TMP/source.bin"
printf '%s  source.bin\n' "$(sha256sum "$TMP/source.bin" | awk '{print $1}')" \
    >"$TMP/source.bin.sha256"
check "local sidecar checksum" bash -c '
    source "$1/bin/opencode-termux"
    OT_ASSUME_TERMUX=1 OT_PREFIX="$2" OT_HOME="$3" OT_ARCH=x86_64 detect
    verify_local_source "$4"
' _ "$ROOT" "$OT_PREFIX" "$OT_HOME" "$TMP/source.bin"

printf '0000000000000000000000000000000000000000000000000000000000000000  source.bin\n' \
    >"$TMP/source.bin.sha256"
if bash -c '
    source "$1/bin/opencode-termux"
    OT_ASSUME_TERMUX=1 OT_PREFIX="$2" OT_HOME="$3" OT_ARCH=x86_64 detect
    verify_local_source "$4"
' _ "$ROOT" "$OT_PREFIX" "$OT_HOME" "$TMP/source.bin" >/dev/null 2>&1; then
    fail "bad sidecar checksum is rejected"
else
    pass "bad sidecar checksum is rejected"
fi

mkdir -p "$TMP/tarball"
printf '\177ELFfake local package\n' >"$TMP/tarball/opencode"
tar -czf "$TMP/fake-opencode.tar.gz.1.2.3" -C "$TMP/tarball" opencode
check "install from versioned tarball" bash -c '
    source "$1/bin/opencode-termux"
    OT_ASSUME_TERMUX=1 OT_PREFIX="$2" OT_HOME="$3" OT_ARCH=x86_64 detect
    OT_CACHE="$2/cache"
    OT_TARGET_VERSION=1.2.3
    mkdir -p "$OT_CACHE" "$OT_LIBEXEC" "$OT_STATE"
    install_binary_from "$4"
    [[ -f "$OT_BIN" ]]
    [[ "$(cat "$OT_VERSION_FILE")" == "1.2.3" ]]
' _ "$ROOT" "$TMP/tar/usr" "$TMP/tar/home" "$TMP/fake-opencode.tar.gz.1.2.3"

# ---------------------------------------------------------------------------
# offline refusal
# ---------------------------------------------------------------------------
OFFLINE="$TMP/offline"
mkdir -p "$OFFLINE/usr/bin" "$OFFLINE/usr/glibc" "$OFFLINE/home" \
    "$OFFLINE/etc/tls" "$OFFLINE/tmp"
ln -s /usr/lib/x86_64-linux-gnu "$OFFLINE/usr/glibc/lib"
: >"$OFFLINE/etc/tls/cert.pem"

if OT_PREFIX="$OFFLINE/usr" OT_HOME="$OFFLINE/home" \
    OT_CACHE="$OFFLINE/cache" OT_ASSUME_TERMUX=1 OT_ARCH=x86_64 \
    bash "$ROOT/bin/opencode-termux" install --no-deps --no-ripgrep \
    >"$TMP/offline.log" 2>&1; then
    fail "offline install refuses without a source"
else
    if grep -q "Offline mode" "$TMP/offline.log"; then
        pass "offline install refuses without a source"
    else
        fail "offline install refuses without a source"
        cat "$TMP/offline.log" >&2
    fi
fi

# ---------------------------------------------------------------------------
# integration with a real binary
# ---------------------------------------------------------------------------
HOST_BIN="${OT_TEST_BINARY:-$HOME/.opencode/bin/opencode}"
if [[ "$(uname -s)" != "Linux" || "$(uname -m)" != "x86_64" ]]; then
    skip "integration (Linux x86_64 only)"
elif [[ ! -x "$HOST_BIN" ]]; then
    skip "integration (set OT_TEST_BINARY to a Linux x86_64 OpenCode binary)"
else
    SB="$TMP/sandbox"
    mkdir -p "$SB/usr/bin" "$SB/usr/glibc" "$SB/home" "$SB/etc/tls" "$SB/tmp"
    ln -s /usr/lib/x86_64-linux-gnu "$SB/usr/glibc/lib"
    ln -s "$(command -v sh)" "$SB/usr/bin/sh"
    ln -s "$(command -v bash)" "$SB/usr/bin/bash"
    : >"$SB/etc/tls/cert.pem"

    if OT_PREFIX="$SB/usr" OT_HOME="$SB/home" OT_CACHE="$SB/cache" \
        OT_ASSUME_TERMUX=1 OT_ARCH=x86_64 \
        bash "$ROOT/bin/opencode-termux" install --from "$HOST_BIN" \
        --no-deps --no-ripgrep >"$TMP/install.log" 2>&1; then
        pass "integration: install"
    else
        fail "integration: install"
        cat "$TMP/install.log" >&2
    fi

    INSTALLED="$(cat "$SB/usr/var/lib/opencode-termux/version" 2>/dev/null || true)"
    check "integration: version recorded" test -n "$INSTALLED"
    check "integration: launcher works" bash -c \
        "[[ \"\$('$SB/usr/bin/opencode' --version)\" == *'$INSTALLED'* ]]"
    check "integration: manager works" bash -c \
        "[[ \"\$('$SB/usr/bin/opencode-termux' version)\" == *'opencode-termux'* ]]"
    check "integration: shim present" test -f "$SB/usr/libexec/opencode/execshim.so"

    isvc=(env -i
        PATH=/usr/bin:/bin
        HOME="$SB/home"
        XDG_DATA_HOME="$SB/home/.local/share"
        XDG_CONFIG_HOME="$SB/home/.config"
        XDG_CACHE_HOME="$SB/home/.cache"
        XDG_STATE_HOME="$SB/home/.local/state"
        TMPDIR="$SB/tmp")
    PORT=45321
    "${isvc[@]}" "$SB/usr/bin/opencode" service set port "$PORT" >/dev/null 2>&1
    if timeout 90 "${isvc[@]}" "$SB/usr/bin/opencode" service start \
        >"$TMP/service.log" 2>&1; then
        sleep 1
        pgrep -af "opencode.bin serve --service" >"$TMP/ps.txt" 2>/dev/null || true
        if grep -q "$SB/usr/libexec/opencode/opencode.bin" "$TMP/ps.txt"; then
            pass "integration: service starts through shim"
        else
            fail "integration: service starts through shim"
            cat "$TMP/service.log" >&2
        fi
        "${isvc[@]}" "$SB/usr/bin/opencode" service stop >/dev/null 2>&1 || true
    else
        fail "integration: service starts through shim"
        cat "$TMP/service.log" >&2
    fi

    if OT_PREFIX="$SB/usr" OT_HOME="$SB/home" OT_ASSUME_TERMUX=1 \
        OT_ARCH=x86_64 bash "$ROOT/bin/opencode-termux" doctor \
        >"$TMP/doctor.log" 2>&1; then
        pass "integration: doctor"
    else
        fail "integration: doctor"
        cat "$TMP/doctor.log" >&2
    fi

    if OT_PREFIX="$SB/usr" OT_HOME="$SB/home" OT_ASSUME_TERMUX=1 \
        OT_ARCH=x86_64 bash "$ROOT/bin/opencode-termux" uninstall --yes \
        >/dev/null 2>&1 &&
        [[ ! -e "$SB/usr/bin/opencode" && ! -e "$SB/usr/libexec/opencode" ]]; then
        pass "integration: uninstall"
    else
        fail "integration: uninstall"
    fi
fi

# ---------------------------------------------------------------------------
# summary
# ---------------------------------------------------------------------------
printf '\n%d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
[[ "$FAIL" -eq 0 ]]
