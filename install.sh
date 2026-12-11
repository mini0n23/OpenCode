#!/usr/bin/env bash
# Install opencode-termux from this checkout.
#
# Usage:
#   bash install.sh [install options]
#
# The manager is local-first. Without --download it will not make network
# requests of its own; use --from to install a local OpenCode archive.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! -f "$here/bin/opencode-termux" ]]; then
    echo "install.sh must be run from the opencode-termux checkout." >&2
    exit 1
fi

exec bash "$here/bin/opencode-termux" install "$@"
