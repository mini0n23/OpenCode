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

- unsets `OTEL_EXPORTER_OTLP_ENDPOINT` and `OTEL_EXPORTER_OTLP_HEADERS`;
- sets `OPENCODE_DISABLE_AUTOUPDATE=1`;
- sets `DO_NOT_TRACK=1`;
- sets `OPENCODE_DISABLE_MODELS_FETCH=1` unless `OT_ALLOW_MODELS_FETCH=1`
  is present in the environment.

## What OpenCode itself can do

OpenCode is a separate third-party program. A source audit of v2.5.1 shows
these network paths:

| Endpoint / feature | When it is used | Default in this launcher |
|---|---|---|
| Model provider API | when you send a prompt or connect a provider | your choice; required for remote models |
| `models.opencode.ai` model catalog | when model fetching is enabled | disabled |
| `opencode.ai/update/...` | updater | disabled |
| `opencode.ai/console`, auth and MCP OAuth URLs | console/auth/MCP sign-in actions | only if you run those actions |
| `api.github.com` / `github.com` | GitHub Copilot provider, GitHub integration, plugin install | only if you configure/use them |
| npm registry / Git remotes | package plugins | only if you install plugins |
| configured MCP servers | MCP tools | only if you configure them |
| session sharing | when `share` is `manual`/`auto` and you share | depends on your config |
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
3. Set `share` to `disabled` in `~/.config/opencode/opencode.json`.
4. Block Termux's network at the Android/VPN/firewall level. A wrapper cannot
   enforce this by itself.
5. Install fully offline:

   ```bash
   bash install.sh --from /path/to/opencode-linux-arm64.tar.gz \
       --no-deps --no-ripgrep
   ```

With those steps, the only network traffic is loopback to your local model.
That is an operating-system/firewall guarantee, not a promise from this
codebase.

## Bottom line

For the code I wrote: **yes, it is clean and does not leak.** For the entire
OpenCode + Android + AI-platform stack: **I cannot give an absolute green
light.** The honest guarantee is limited to the launcher and manager, plus the
specific OpenCode settings listed above.
