# Verification

Date: 2026-12-11

Environment: Linux x86_64 host; x86_64 Termux userland generated from the
official Termux bootstrap and run under proot. OpenCode release: v2.5.1.

No personal paths, usernames or repository handles are part of this project.

## Test suite

```text
$ bash tests/run.sh
ok   manager syntax
ok   installer syntax
ok   build script syntax
ok   aarch64 shim checksum
ok   x86_64 shim checksum
ok   aarch64 netlock checksum
ok   x86_64 netlock checksum
ok   architecture mapping
ok   asset URL
ok   checksum URL
ok   version comparison
ok   launcher uses Termux shebang
ok   launcher clears LD_PRELOAD
ok   launcher disables autoupdate
ok   launcher disables model fetch
ok   launcher clears OTLP endpoint
ok   launcher enables network guard
ok   launcher has remote opt-out
ok   launcher has host allowlist
ok   launcher has OpenCode Go mode
ok   launcher forces private config
ok   manager uses Termux shebang
ok   netlock blocks remote hostnames
ok   netlock allows loopback
ok   netlock blocks unlisted numeric host
ok   netlock allows allowlisted host
ok   publish script syntax
ok   local sidecar checksum
ok   bad sidecar checksum is rejected
ok   install from versioned tarball
ok   offline install refuses without a source
ok   integration: install
ok   integration: service starts through shim
ok   integration: doctor
ok   integration: uninstall

47 passed, 0 failed, 0 skipped
```

`make check` also passes with `bash -n`, ShellCheck 0.11.0 and shfmt 3.11.0.

## Offline behavior

With no `--from` source and no `--download` flag, the manager refuses to
install and prints instructions instead of contacting the network:

```text
$ opencode-termux install --no-deps --no-ripgrep
err  Offline mode: no OpenCode archive was supplied.
```

The test suite checks this path.

## Real Termux userland

The glibc runtime was installed with Termux's package manager:

```text
$ pkg install glibc-repo
$ pkg update
$ pkg install glibc ca-certificates ripgrep git

$ $PREFIX/glibc/lib/ld-linux-x86-64.so.2 --version
ld.so (GNU libc for Android/com.termux) stable release version 2.44-0.
```

The new manager was then installed from a local binary with no network:

```text
$ cd ~/opencode-termux
$ bash install.sh --from "$HOME/opencode-v2.5.1.bin" \
    --no-deps --no-ripgrep --force

ok  Termux glibc runtime found
ok  Exec shim installed
==> Installing from local source: .../opencode-v2.5.1.bin
ok  OpenCode v2.5.1 installed
ok  Manager installed at $PREFIX/bin/opencode-termux
ok  Launcher written to $PREFIX/bin/opencode
ok  Launch check: opencode v2.5.1
```

```text
$ opencode --version
opencode v2.5.1

$ head -1 $PREFIX/bin/opencode
#!$PREFIX/bin/sh

$ head -1 $PREFIX/bin/opencode-termux
#!$PREFIX/bin/bash
```

The release tarball `dist/opencode-termux-1.1.1.tar.gz` was extracted in the
same Termux userland, and its `install.sh` produced the same result.

## Doctor

```text
$ opencode-termux doctor --offline
opencode-termux doctor
--------------------
manager:  1.1.1
prefix:   $PREFIX
arch:     x86_64

 ok  Termux environment
 ok  Supported architecture (x86_64)
 ok  glibc loader
 ok  glibc libraries
 ok  OpenCode binary
 ok  exec shim
 ok  local-only network guard
 ok  Remote network disabled by default
 ok  opencode launcher
 ok  opencode-termux manager
 ok  Installed version: v2.5.1
 ok  ripgrep available
 ok  git available
 ok  CA bundle
 ok  Launch check: opencode v2.5.1
 ok  Free space
 ok  Network checks skipped (offline default)

 ok  Everything looks good
```

## TUI and service

A pseudo-terminal run rendered the TUI:

```text
Starting background server...
Ask anything...
Build · Big Pickle          OpenCode          2.5.1
```

The background service self-spawn was rewritten by the shim:

```text
execshim: attached pid=111500
execshim: patched service spawn pid=111584

$ ss -ltnp | grep 45324
LISTEN ... 127.0.0.1:45324 ... ("ld-linux-x86-64",pid=111584,fd=9)
```

The service process was:

```text
$PREFIX/glibc/lib/ld-linux-x86-64.so.2 \
    $PREFIX/libexec/opencode/opencode.bin serve --service
```

Without the rewrite, the loader would have been asked to execute a program
named `serve` and would exit 127.

## Local-only network guard

The guard was tested directly on the host:

```text
$ LD_PRELOAD=netlock.so curl https://example.com
curl: (6) Could not resolve host: example.com

$ cat netlock.log
netlock: active pid=...
netlock: blocked resolve pid=... example.com

$ LD_PRELOAD=netlock.so curl http://127.0.0.1:48080/
200 OK
```

In the Termux userland, both the TUI process and the background service
loaded the guard:

```text
netlock: active pid=185778
netlock: active pid=185788

execshim: attached pid=185778
execshim: patched service spawn pid=185788
execshim: attached pid=185788
```

The TUI still rendered and the service still listened on loopback. Remote
provider access requires an explicit mode; it is off by default.

## OpenCode Go mode

`OT_ALLOW_REMOTE=opencode-go` keeps the guard loaded and allows only
`opencode.ai` and `models.opencode.ai`. The allowlist remembers resolved
addresses, so TCP, UDP and DNS still go through the guard.

```text
$ OT_ALLOW_REMOTE=opencode-go opencode --version
opencode v2.5.1

$ OT_ALLOW_REMOTE=opencode-go opencode-termux doctor --offline
 ok  local-only network guard
 ok  Remote network limited to OpenCode hosts
 ok  Launch check: opencode v2.5.1
 ok  Everything looks good
```

```text
$ OT_ALLOW_REMOTE=opencode-go opencode
netlock: active pid=209078
netlock: active pid=209088

TUI: Ask anything... / Build · Big Pickle / 2.5.1
```

The allowlist itself was tested without contacting a network:

```text
$ LD_PRELOAD=netlock.so python3 -c 'socket.getaddrinfo("192.0.2.1", 80)'
error: EAI_NONAME

$ LD_PRELOAD=netlock.so OT_ALLOW_HOSTS=192.0.2.1 \
    python3 -c 'socket.getaddrinfo("192.0.2.1", 80)'
ok
```

Every remote host not on the allowlist remains blocked.

## aarch64 release asset

The aarch64 asset was checked independently:

```text
SHA256SUMS entry:
6afc1b953127381518082622e338aec53d4f11f4840d99c3123e3b8845f23372  opencode-linux-arm64.tar.gz

sha256sum -c: OK

file: ELF 64-bit LSB executable, ARM aarch64, interpreter /lib/ld-linux-aarch64.so.1
readelf NEEDED: libc.so.6, ld-linux-aarch64.so.1,
                 libpthread.so.0, libdl.so.2, libm.so.6
GLIBC symbol versions: up to GLIBC_2.17
```

Termux's glibc package provides these libraries, so the unmodified aarch64
binary is compatible.

## Privacy checks

- `grep` over all text files finds no personal usernames, home paths or
  repository handles.
- The prebuilt shims are stripped; no source paths remain in the binaries.
- The manager contains no telemetry, self-update, analytics or crash-report
  code.
- The launcher unsets OTLP exporter variables and disables autoupdate.
- Model-catalog fetching is disabled unless `OT_ALLOW_MODELS_FETCH=1`.
