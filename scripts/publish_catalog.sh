#!/bin/zsh
# Publishes Catalog/ to the catalog repository.
# Default is a DRY RUN: it prints what would happen and runs no network command.
# Only `--confirm` clones the repository, syncs Catalog/ into it, commits and pushes to main.
# The repository must already exist (gh repo create aliozzkkan/macmaxxing-widgets --public).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPOSITORY="${CATALOG_REPOSITORY:-aliozzkkan/macmaxxing-widgets}"
CONFIRM=0
for argument in "$@"; do
  case "$argument" in
    --confirm) CONFIRM=1 ;;
    *) echo "usage: scripts/publish_catalog.sh [--confirm]" >&2; exit 2 ;;
  esac
done

FILE_COUNT="$(cd "$ROOT/Catalog" && find . -type f ! -name .DS_Store | wc -l | tr -d ' ')"

if [[ "$CONFIRM" -ne 1 ]]; then
  echo "DRY RUN (nothing is cloned, committed or pushed)"
  echo "  repository to push to : $REPOSITORY (must already exist)"
  echo "  files that would be pushed: $FILE_COUNT (from Catalog/)"
  echo "  validator-ref         : $(tr -d '[:space:]' < "$ROOT/Catalog/validator-ref")"
  echo "Run with --confirm to publish."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
gh repo clone "$REPOSITORY" "$WORK/repo"
"$ROOT/scripts/sync_catalog.sh" "$WORK/repo"
cd "$WORK/repo"
git add -A
if git diff --cached --quiet; then
  echo "Nothing to publish: the repository already matches Catalog/."
  exit 0
fi
git commit -m "Sync catalog from the MacMaxxing repository"
git push origin HEAD:main
echo "Published $FILE_COUNT files to $REPOSITORY."
