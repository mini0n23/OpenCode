#!/usr/bin/env bash
# Publish this repository to GitHub under an account/repository you choose.
#
# The account and repository are arguments; nothing is hardcoded.
# Defaults to a private repository.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO=""
PUBLIC=0
RELEASE=0
YES=0

usage() {
    cat <<'EOF'
Usage:
  ./scripts/publish.sh <account>/<repository> [options]

Options:
  --public     Create a public repository (default: private)
  --release    Create a GitHub release from dist/*
  --yes        Skip the confirmation prompt
  -h, --help   Show this help

Examples:
  ./scripts/publish.sh my-account/opencode-termux --yes
  ./scripts/publish.sh my-account/opencode-termux --public --release --yes
EOF
}

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

while (($# > 0)); do
    case "$1" in
        --public)
            PUBLIC=1
            shift
            ;;
        --release)
            RELEASE=1
            shift
            ;;
        --yes)
            YES=1
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        -*)
            die "unknown option: $1"
            ;;
        *)
            [[ -z "$REPO" ]] || die "only one repository argument is allowed"
            REPO="$1"
            shift
            ;;
    esac
done

[[ -n "$REPO" ]] || {
    usage >&2
    exit 1
}
[[ "$REPO" == */* ]] || die "repository must be <account>/<repository>"

cd "$ROOT"

command -v git >/dev/null 2>&1 || die "git is required"
command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) is required"
gh auth status >/dev/null 2>&1 || die "run 'gh auth login' first"

[[ -z "$(git status --porcelain)" ]] ||
    die "working tree is dirty; commit your changes first"

echo "==> running tests"
bash tests/run.sh

echo "==> checking for obvious secrets"
if git grep -nE '(sk-[A-Za-z0-9]{10,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16})' \
    -- . ':!dist' >/dev/null 2>&1; then
    die "a possible API key or token is tracked; remove it first"
fi
if git ls-files | grep -Eq '(^|/)(\.env|id_rsa|id_ed25519|.*\.pem|.*\.key)$'; then
    die "a private key or environment file is tracked; remove it first"
fi

version="$(sed -n 's/^APP_VERSION="\([^"]*\)".*/\1/p' bin/opencode-termux | head -n 1)"
[[ -n "$version" ]] || die "could not read APP_VERSION"

echo "==> building dist/opencode-termux-$version.tar.gz"
rm -rf dist
mkdir -p dist
git archive --format=tar.gz \
    --prefix="opencode-termux-$version/" \
    -o "dist/opencode-termux-$version.tar.gz" HEAD
(
    cd dist
    sha256sum ./* >SHA256SUMS
)
cat "dist/SHA256SUMS"

visibility="private"
[[ "$PUBLIC" == "1" ]] && visibility="public"

if [[ "$YES" != "1" ]]; then
    printf 'Publish %s as a %s repository? [y/N] ' "$REPO" "$visibility" >&2
    answer=""
    read -r answer || true
    [[ "$answer" =~ ^[yY]$ ]] || {
        echo "Cancelled."
        exit 0
    }
fi

echo "==> pushing main"
if gh repo view "$REPO" >/dev/null 2>&1; then
    if git remote get-url origin >/dev/null 2>&1; then
        git remote set-url origin "https://github.com/$REPO.git"
    else
        git remote add origin "https://github.com/$REPO.git"
    fi
    git push -u origin HEAD:main
else
    gh repo create "$REPO" "--$visibility" \
        --source . \
        --remote origin \
        --push \
        --description "Run OpenCode natively on Termux"
fi

if [[ "$RELEASE" == "1" ]]; then
    echo "==> creating release v$version"
    if gh release view "v$version" --repo "$REPO" >/dev/null 2>&1; then
        echo "release v$version already exists; skipping"
    else
        gh release create "v$version" dist/* \
            --repo "$REPO" \
            --title "v$version" \
            --generate-notes
    fi
fi

echo
echo "Published: https://github.com/$REPO"
