# Privacy and network behavior

## What I can vouch for

The code in this repository — the manager, installer, generated launcher and
tests — contains:

- no telemetry, analytics or crash reporting;
- no self-update or phone-home;
- no personal identifiers, repository handles or home paths;
- no network request unless you explicitly pass `--download`, or unless
  `pkg` is used to install Termux packages.

The generated launcher also:

- loads a **local-only network guard** (`netlock.so`) into the OpenCode
  process and its background service by default. Non-loopback DNS, TCP and
  UDP are refused;
- unsets `OTEL_EXPORTER_OTLP_ENDPOINT` and `OTEL_EXPORTER_OTLP_HEADERS`;
- sets `OPENCODE_DISABLE_AUTOUPDATE=1`;
- sets `DO_NOT_TRACK=1`;
- sets `OPENCODE_DISABLE_MODELS_FETCH=1` unless `OT_ALLOW_MODELS_FETCH=1`
  is present in the environment;
- sets `OPENCODE_CONFIG_CONTENT` to `{"share":"disabled","update":"disable"}`
  when you have not set your own content, so session sharing and updates are
  disabled by default.

## What OpenCode itself can do

OpenCode is a separate third-party program. A source audit of v2.5.1 shows
these network paths:

| Endpoint / feature | When it is used | Default in this launcher |
|---|---|---|
| Any non-loopback DNS/TCP/UDP from the OpenCode process | any remote feature | **blocked by netlock.so** |
| `opencode.ai` (OpenCode Go inference/auth) | OpenCode Go prompts/actions | allowed only in `opencode-go` mode |
| `models.opencode.ai` model catalog | when model fetching is enabled | disabled; allowed in `opencode-go` mode if enabled |
| Other model provider APIs | when you send a prompt or connect a provider | blocked unless `OT_ALLOW_REMOTE=1` |
| `opencode.ai/update/...` | updater | disabled |
| `opencode.ai/console`, auth and MCP OAuth URLs | console/auth/MCP sign-in actions | only if you run those actions with remote enabled |
| `api.github.com` / `github.com` | GitHub Copilot provider, GitHub integration, plugin install | only if you configure/use them with remote enabled |
| npm registry / Git remotes | package plugins | only if you install plugins with remote enabled |
| configured MCP servers | MCP tools | only if you configure them with remote enabled |
| session sharing | when `share` is `manual`/`auto` and you share | forced `disabled` by default |
| OTLP collector | when an OTLP endpoint is set | unset by the launcher |

The CLI does not enable an OTLP exporter unless an endpoint is configured.
The desktop application has separate Sentry code, but this project runs the
CLI/TUI binary.

## What no launcher can guarantee

- **The AI platform hosting this conversation** sees the conversation. That
  is outside this repository.
- **Termux package mirrors** see package requests when `pkg` runs.
- **GitHub** sees requests when you pass `--download` or use GitHub features.
- **The model provider you configure** sees your prompts and the context
  OpenCode sends.
- **OpenCode's full source** may contain paths not covered by this audit.
  I cannot honestly certify every line of a third-party binary.

## Strict mode

For the strongest practical separation:

1. Use a **local model server** (for example, a local llama.cpp server) and
   configure OpenCode to use `http://127.0.0.1:<port>`.
2. Do not configure remote providers, plugins, MCP servers or GitHub
   integration.
3. Keep the default guard on. Do not set `OT_ALLOW_REMOTE=1`; for OpenCode Go
   use `OT_ALLOW_REMOTE=opencode-go` instead.
4. Block Termux's network at the Android/VPN/firewall level. The preload guard
   covers the OpenCode process and service; an OS firewall also covers child
   tools such as shell commands, git and MCP servers.
5. Install fully offline:

   ```bash
   bash install.sh --from /path/to/opencode-linux-arm64.tar.gz \
       --no-deps --no-ripgrep
   ```

With those steps, the OpenCode process can only use loopback, and the OS
firewall closes the remaining child-tool path.

## OpenCode Go only

If OpenCode Go is the only provider you use:

```bash
OT_ALLOW_REMOTE=opencode-go opencode
```

The guard stays loaded and allows only `opencode.ai` and
`models.opencode.ai`. Every other remote host is refused. Your prompts go to
OpenCode Go, and no other provider or service receives them from the OpenCode
process.

This is the recommended remote mode. It is not the same as `OT_ALLOW_REMOTE=1`,
which disables the guard for all hosts.

## Other remote providers

For a non-OpenCode provider:

```bash
OT_ALLOW_REMOTE=1 opencode
```

This disables `netlock.so` for that process. The provider will receive your
prompts and context. That is a deliberate trade-off, not a leak from the
launcher.

## Bottom line

For the OpenCode process: **yes, it is guarded local-only by default, and
OpenCode Go can be allowlisted without opening anything else.** For the
entire OpenCode + Android + AI-platform stack: **the last step is an OS
firewall for child tools and the platform itself.** I cannot honestly certify
the operating system or the AI platform from inside this repository.
