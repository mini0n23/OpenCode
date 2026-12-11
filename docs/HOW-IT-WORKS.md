# How opencode-termux works

## The libc mismatch

Termux runs on Android's bionic libc. The official OpenCode builds are Linux
ELF executables linked against glibc and request an interpreter such as
`/lib/ld-linux-aarch64.so.1`. Android does not have `/lib`, and adding
`LD_LIBRARY_PATH` cannot fix a missing program interpreter. The kernel rejects
the file before `main()` runs.

Termux's `glibc` package installs a real glibc tree under `$PREFIX/glibc`:

```text
$PREFIX/glibc/lib/ld-linux-aarch64.so.1
$PREFIX/glibc/lib/libc.so.6
$PREFIX/glibc/lib/libm.so.6
...
```

The launcher invokes that loader explicitly, with the glibc library directory:

```sh
exec "$PREFIX/glibc/lib/ld-linux-aarch64.so.1" \
    --library-path "$PREFIX/glibc/lib" \
    "$PREFIX/libexec/opencode/opencode.bin" "$@"
```

The OpenCode file itself is never modified. Bun single-file executables use
fixed offsets for their embedded payload, so tools such as `patchelf` can
break them.

## Why there is an exec shim

OpenCode v2 starts a background service by spawning itself:

```text
[process.execPath, "serve", "--service", ...]
```

When a binary is started through an explicit loader, `process.execPath` is the
loader, not the OpenCode binary. The child command therefore becomes:

```text
ld-linux-aarch64.so.1 serve --service ...
```

The loader tries to open a program named `serve` and exits with status 127.
`execshim.so` is a tiny glibc shared object preloaded into the OpenCode
process. It interposes the exec and spawn libc calls. When the requested path
is a glibc loader and the first argument is `serve`, it inserts the real
OpenCode path:

```text
ld-linux-aarch64.so.1 opencode.bin serve --service ...
```

Every other exec is passed through unchanged.

Two details keep the shim contained:

- A constructor unsets `LD_PRELOAD` in the current environment, because bionic
  tools such as `git`, `rg` and MCP servers cannot load a glibc object.
- A rewritten spawn receives a copy of the environment with `LD_PRELOAD`
  removed for the same reason.

The shim targets glibc 2.17 symbols and works with Termux's newer glibc
runtime.

## Files

```text
$PREFIX/bin/opencode                     generated launcher (POSIX sh)
$PREFIX/bin/opencode-termux              manager CLI (bash)
$PREFIX/libexec/opencode/opencode.bin    official binary, unmodified
$PREFIX/libexec/opencode/execshim.so     exec/spawn shim
$PREFIX/libexec/opencode/netlock.so      local-only network guard
$PREFIX/var/lib/opencode-termux/version  installed version record
$PREFIX/var/cache/opencode-termux        optional local archives
$PREFIX/glibc/...                        shared Termux glibc runtime
~/.config/opencode                       normal OpenCode config
```

## Local-only network guard

`netlock.so` is loaded before OpenCode together with `execshim.so`. It
interposes `connect`, `getaddrinfo`, `sendto` and `sendmsg`:

- Unix sockets and loopback addresses are allowed;
- non-loopback TCP connects are refused with `ENETUNREACH`;
- non-loopback UDP sends are refused;
- hostname resolution for anything other than loopback/localhost is refused
  before a DNS request is made.

`OT_ALLOW_HOSTS` adds exact hostnames to the allowlist. When an allowed name
is resolved, its addresses are remembered and TCP/UDP connections to those
addresses are permitted. The launcher's `OT_ALLOW_REMOTE=opencode-go` mode
sets this to `opencode.ai,models.opencode.ai`.

The service self-spawn is a glibc process, so `execshim.so` adds the netlock
and exec shim back into the service environment. Both the TUI process and the
background service are covered.

Set `OT_ALLOW_REMOTE=1` to start without the guard. That is required for a
non-OpenCode remote provider and is an explicit trade-off.

The guard covers the OpenCode process. Child tools that OpenCode spawns as
Termux/bionic processes are outside a glibc preload; use an Android firewall
or VPN for a system-wide guarantee.

## Privacy choices

The generated launcher:

- unsets `LD_PRELOAD`, `LD_LIBRARY_PATH` and `LD_AUDIT` before starting;
- loads the local-only network guard by default;
- unsets `OTEL_EXPORTER_OTLP_ENDPOINT` and `OTEL_EXPORTER_OTLP_HEADERS`, so
  OpenCode cannot export logs or traces to an OTLP collector;
- sets `OPENCODE_DISABLE_AUTOUPDATE=1`;
- sets `DO_NOT_TRACK=1`;
- sets `OPENCODE_DISABLE_MODELS_FETCH=1` unless `OT_ALLOW_MODELS_FETCH=1` is
  present in the environment;
- sets `OPENCODE_CONFIG_CONTENT` to disable sharing and updates when the user
  has not supplied their own content.

The manager itself has no telemetry, self-update, or account. It contacts the
network only for an explicit `--download` and leaves `pkg` to Termux when
dependencies are installed.

With the guard on, OpenCode can only use loopback. A remote model provider
requires `OT_ALLOW_REMOTE=1`.

## Limits

- A physical Android device is required for the final runtime; this project
  cannot emulate Android's app sandbox.
- The glibc package is shared with other Termux applications.
- The wrapper does not change OpenCode's own configuration, credentials, or
  provider settings.
- Removing the glibc package after installation breaks the launcher; remove
  only when no other glibc program needs it.
