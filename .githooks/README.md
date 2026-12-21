# Git Hooks

This directory contains Git hooks that can be installed to enforce repository policies.

## Pre-commit Hook

The `pre-commit` hook prevents commits when the repository bootstrap chain still contains the default placeholder URLs (`OWNER/REPO`).

### What it checks:

1. **`cloud-init/bootstrap.sh`** — ensures `REPO_URL` and `REPO_REF` variable assignments do not contain the `OWNER/REPO` placeholder
2. **`cloud-init/user-data.txt`** — ensures the `#include` URL does not contain the `OWNER/REPO` placeholder

### Installation

To install the pre-commit hook:

```bash
# From the repository root:
ln -sf ../../.githooks/pre-commit .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
```

Or manually:

```bash
cp .githooks/pre-commit .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
```

### How it works

If the placeholder is detected, the hook will block the commit and display:

```
ERROR: cloud-init/bootstrap.sh still contains OWNER/REPO placeholder in REPO_URL or REPO_REF.
Run: bin/set-repo OWNER/REPO [branch]
Then re-stage the modified files and commit again.
```

Or for user-data.txt:

```
ERROR: cloud-init/user-data.txt still contains OWNER/REPO placeholder in the #include URL.
Run: bin/set-repo OWNER/REPO [branch]
Then re-stage the modified files and commit again.
```

### Fixing the issue

Run the following to replace placeholders with your actual repository:

```bash
bin/set-repo YOUR_GITHUB_USERNAME/YOUR_REPO_NAME [branch]
git add cloud-init/bootstrap.sh cloud-init/user-data.txt
git commit -m "Set repository URL"
```

The hook will then allow the commit to proceed.
