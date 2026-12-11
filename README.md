# opencode-termux

Run the **official OpenCode binary** on Termux, using Termux's glibc runtime.
No proot, no root, no container, and no patched OpenCode binary.

This project is a local launcher only. It does not collect telemetry, does
not self-update, and does not reference any personal repository or account.

## Why this exists

OpenCode ships as a glibc-linked Bun executable. Termux uses Android's bionic
libc, so the stock binary fails with errors such as:

```text
libm.so.6: cannot open shared object file
```

Android has no `/lib/ld-linux-aarch64.so.1`. Termux's `glibc` package provides
a complete glibc runtime under `$PREFIX/glibc`, including that loader.
`opencode-termux` installs the runtime, stores the official OpenCode binary
unmodified, and starts it through the loader.

OpenCode v2 also starts a background service by re-executing
`process.execPath`. Under an explicit loader that path is the loader, so the
spawn becomes `ld-linux-aarch64.so.1 serve ...` and fails. A small preloaded
shim (`execshim.so`) rewrites only that spawn to include the real binary.

## Privacy

This manager:

- sends **no telemetry, analytics or crash reports**;
- has **no self-update and no phone-home**;
- contains **no personal repository, username or account**;
- makes **no network requests of its own** unless you pass `--download`;
- runs a **local-only network guard** for the OpenCode process by default:
  non-loopback DNS, TCP and UDP are refused;
- unsets OTLP exporter variables and disables OpenCode's autoupdate;
- disables OpenCode's model-catalog fetch by default;
- forces `share: disabled` and `update: disable` through
  `OPENCODE_CONFIG_CONTENT` unless you set your own content.

Network access happens only in these cases:

| Action | What is contacted | When |
|---|---|---|
| `opencode-termux install --download` | `api.github.com`, `github.com` | you pass the flag |
| `opencode-termux update --check --download` | `api.github.com` | you pass the flags |
| `pkg install ...` | Termux package mirrors | dependency install |
| OpenCode process | loopback only | always, by default |
| OpenCode process | `opencode.ai`, `models.opencode.ai` | `OT_ALLOW_REMOTE=opencode-go` |
| OpenCode process | any remote host | `OT_ALLOW_REMOTE=1` (not recommended) |

If you want model-catalog fetching, start OpenCode with
`OT_ALLOW_MODELS_FETCH=1`. In `opencode-go` mode the catalog host is already
allowed; in any other mode add `models.opencode.ai` to `OT_ALLOW_HOSTS`.

If you only use **OpenCode Go**:

```bash
OT_ALLOW_REMOTE=opencode-go opencode
```

The guard stays on and allows only `opencode.ai` and `models.opencode.ai`.
Your prompts go to OpenCode Go and nowhere else. Every other remote host is
still refused.

If you need a different remote provider, set `OT_ALLOW_REMOTE=1`. That
disables the network guard and any configured provider can receive your
prompts and context. For a local model, leave the guard on.

The guard covers the OpenCode process and its background service. Tools that
OpenCode spawns as Termux/bionic child processes are outside its scope; a
system-wide guarantee needs an Android firewall/VPN. See
[docs/PRIVACY.md](docs/PRIVACY.md) for the exact boundary and strict-mode
setup.

## Requirements

| | |
|---|---|
| Termux | F-Droid or GitHub release (not the outdated Play Store build) |
| Android | 9 or newer recommended |
| Architecture | `aarch64` (most phones) or `x86_64` (emulators) |
| Storage | about 800 MB free during install |
| Network | only for `pkg` and optional `--download` |

## Install

Copy this directory to Termux, then choose one of these paths.

### Offline (recommended)

On a machine you trust, download the official OpenCode release once:

```bash
# replace arm64 with x64 for an x86_64 Termux
curl -fLO https://github.com/anomalyco/opencode/releases/latest/download/opencode-linux-arm64.tar.gz
curl -fLO https://github.com/anomalyco/opencode/releases/latest/download/SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS
```

Copy the archive to the phone, then in Termux:

```bash
cd opencode-termux
bash install.sh --from /sdcard/Download/opencode-linux-arm64.tar.gz
```

The manager installs the glibc runtime with `pkg`, verifies the local archive
if a checksum file is supplied, installs the unmodified binary, and starts it
through the loader.

### Download on the phone

```bash
cd opencode-termux
bash install.sh --download
```

This explicitly allows the manager to contact `api.github.com` and
`github.com`. It verifies the official `SHA256SUMS` before installing.

### Then

```bash
opencode
```

Add a provider with `/connect` inside the TUI, or set an API key such as:

```bash
export ANTHROPIC_API_KEY="sk-..."
# or OPENAI_API_KEY, GEMINI_API_KEY, OPENROUTER_API_KEY, ...
```

OpenCode config lives in `~/.config/opencode/opencode.json`.

### Termux keyboard tip

Termux's soft keyboard cannot send `shift+tab`. If you want a different
"cycle agent" key, add this to `~/.config/opencode/cli.json`:

```json
{
  "$schema": "https://opencode.ai/v2/cli.json",
  "keybinds": {
    "agent.cycle": "tab"
  }
}
```

## Commands

```text
opencode-termux install       Install or replace OpenCode
opencode-termux update        Install a newer release
opencode-termux update --check --download
opencode-termux doctor        Check the installation
opencode-termux version       Show versions
opencode-termux path          Print paths
opencode-termux run [args]    Run OpenCode with arguments
opencode-termux uninstall     Remove OpenCode
```

Install/update options:

```text
--from <file>     local tarball or binary (offline)
--download        allow downloading the official release
--version <v>     pick a version
--force           reinstall files that already exist
--no-deps         do not install Termux packages
--no-ripgrep      do not install ripgrep
--no-verify       skip the final launch check
```

Uninstall options:

```text
--purge           also remove config, sessions and caches
--yes             do not ask for confirmation
```

Runtime privacy switches:

```text
OT_ALLOW_REMOTE=opencode-go  allow only OpenCode hosts (recommended for Go)
OT_ALLOW_REMOTE=1            allow all remote hosts (disables the guard)
OT_ALLOW_HOSTS=a,b           custom host allowlist for the guard
OT_ALLOW_MODELS_FETCH=1      allow fetching the model catalog
```

## How it works

```text
Termux shell
  └─ opencode launcher (generated POSIX sh)
       ├─ unsets LD_PRELOAD / LD_LIBRARY_PATH / LD_AUDIT
       ├─ exports the official binary path and privacy settings
       └─ execs $PREFIX/glibc/lib/ld-linux-*.so.1
            └─ $PREFIX/libexec/opencode/opencode.bin
                 └─ LD_PRELOAD=netlock.so execshim.so

Service self-spawn:
  loader "serve" ...  ->  loader opencode.bin "serve" ...  (shim rewrite)
  the service receives the same netlock + execshim preload
```

The binary is stored byte-for-byte as published. Do not `patchelf`, strip, or
rewrite its ELF headers; Bun single-file executables locate their payload at
fixed offsets and can crash if the layout changes.

More detail: [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md).

## Troubleshooting

**`glibc loader not found`**

```bash
pkg install glibc-repo
pkg update
pkg install glibc
```

**OpenCode does not launch**

Run:

```bash
opencode-termux doctor
```

If it reports a missing shim, reinstall from the project checkout so the
local prebuilt shim can be installed:

```bash
bash install.sh --from /path/to/opencode-linux-arm64.tar.gz --force
```

**Service port already in use**

OpenCode uses a fixed local port by default. If another service owns it:

```bash
opencode service set port 4096
opencode service start
```

**Remote provider cannot connect**

The default network guard allows only loopback. If you use **OpenCode Go**:

```bash
OT_ALLOW_REMOTE=opencode-go opencode
```

That keeps the guard on and allows only `opencode.ai` and
`models.opencode.ai`. For any other remote provider, `OT_ALLOW_REMOTE=1`
disables the guard; that provider will receive your prompts and context. For
a local model, keep the default.

**TLS or DNS errors**

```bash
pkg install ca-certificates
opencode-termux doctor
```

The launcher points `SSL_CERT_FILE` and `NODE_EXTRA_CA_CERTS` at Termux's CA
bundle when it exists.

**TUI is blank**

Use a truecolor terminal. Termux's default terminal is fine. Try:

```bash
export TERM=xterm-256color
```

If a stale service is running on another port, stop it and retry.

**Start over**

```bash
opencode-termux uninstall --yes
bash install.sh --from /path/to/opencode-linux-arm64.tar.gz --force
```

## Uninstall

```bash
opencode-termux uninstall
```

This removes the launcher, manager, binary and shim but keeps config and
sessions. To remove everything:

```bash
opencode-termux uninstall --purge
```

The shared glibc runtime and ripgrep are left installed because other tools
may use them.

## Hosting

See [docs/PUBLISHING.md](docs/PUBLISHING.md). The optional helper:

```bash
./scripts/publish.sh <account>/<repository>
```

defaults to a **private** repository, uses the account you pass as an
argument, runs the tests first, and never hardcodes your identity.

## Development

```bash
cd opencode-termux
bash tests/run.sh
```

The test suite does not use the network. Set `OT_TEST_BINARY` to a Linux
x86_64 OpenCode binary to run the integration test.

Rebuild the prebuilt shims:

```bash
./shim/build.sh
```

Requires `zig` on PATH, or `aarch64-linux-gnu-gcc` plus `gcc`.

## Credits

- [OpenCode](https://github.com/anomalyco/opencode), MIT, by Anomaly.
- Termux's glibc packages, maintained by the Termux community.

This project is unofficial and not affiliated with OpenCode or Termux.

## License

MIT. See [LICENSE](LICENSE).
