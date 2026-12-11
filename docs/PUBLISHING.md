# Publishing to GitHub

The project itself contains no personal identifiers, but GitHub is an identity
service. Publishing a repository makes the **repository owner** visible, even
when the commits use a neutral author. Choose the account and visibility
before you push.

## Before you push

1. Decide whether the repository should be **private** or **public**.
   - Private is the safer default for personal use.
   - Public exposes the owning account and the code to everyone.
2. Use an account you are comfortable associating with this project. A
   dedicated account is the only way to keep your main identity out of the
   repository page.
3. Do not upload the old backup archive. It is outside this repository and
   contains the previous git metadata.
4. Check for secrets:

   ```bash
   git status --short
   git grep -nE '(/home/[^/]+|sk-[A-Za-z0-9]{10,}|ghp_[A-Za-z0-9]{20,})' || true
   git ls-files | grep -E '(^|/)(\.env|id_rsa|.*\.pem|.*\.key)$' || true
   ```

   The repository should be clean and the searches should print nothing.

## Option A: GitHub website + git

Create an **empty** repository at `https://github.com/new`:

- do not add a README, license, or `.gitignore`;
- choose Private or Public;
- copy the repository URL.

Then, from this directory:

```bash
cd opencode-termux
git remote add origin https://github.com/<your-account>/<repo>.git
git push -u origin main
```

If you use SSH instead of HTTPS:

```bash
git remote add origin git@github.com:<your-account>/<repo>.git
git push -u origin main
```

The local history already uses the neutral author
`opencode-termux <local@localhost>`. GitHub will show that author as
unverified and will not link it to your account, but the repository page still
shows the owning account.

## Option B: GitHub CLI

Authenticate once:

```bash
gh auth login
```

Then create and push in one step:

```bash
cd opencode-termux
gh repo create <your-account>/<repo> --private --source . --remote origin --push
```

Use `--public` instead of `--private` if you want it visible.

## Option C: the included script

The script asks for the account/repository as an argument and defaults to a
private repository:

```bash
cd opencode-termux
./scripts/publish.sh <your-account>/<repo>
```

It runs the tests, checks the working tree, creates the repository, pushes
`main`, and optionally creates a release. Flags:

```text
--public     create a public repository
--release    create a GitHub release from dist/*
--yes        skip the confirmation prompt
```

Examples:

```bash
./scripts/publish.sh my-account/opencode-termux --yes
./scripts/publish.sh my-account/opencode-termux --public --release --yes
```

## Releases

The installable archive is built locally:

```bash
dist/opencode-termux-1.0.0.tar.gz
dist/SHA256SUMS
```

It is gitignored and is not part of the repository history. To publish it as a
release:

```bash
gh release create v1.0.0 dist/* --title "v1.0.0" --generate-notes
```

Users can then download the tarball and install it with:

```bash
tar -xzf opencode-termux-1.0.0.tar.gz
cd opencode-termux-1.0.0
bash install.sh --from /path/to/opencode-linux-arm64.tar.gz
```

## Making it public later

Change the visibility in the repository settings. Do this only after checking
the account association and the commit history.

## What remains visible

- The repository owner and the account that pushed.
- Commit timestamps and the neutral author string.
- Any GitHub account activity associated with the push.

No code in this repository contains your username, home directory, API keys,
or a personal repository URL. The publishing account itself is outside the
project's control.
