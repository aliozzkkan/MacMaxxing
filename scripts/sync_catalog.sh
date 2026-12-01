#!/bin/zsh
# Mirrors the app repository's Catalog/ folder into another folder (for example a clone of the catalog repository).
# usage: scripts/sync_catalog.sh <target-folder>
# Local only: rsync, no network. Files in the target that are not in Catalog/ are deleted, except .git.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# -ne 1 || -z "$1" ]]; then
  echo "usage: scripts/sync_catalog.sh <target-folder>" >&2
  exit 2
fi
TARGET="$1"
if [[ ! -d "$TARGET" ]]; then
  echo "error: $TARGET is not a folder" >&2
  exit 2
fi
rsync -a --delete --exclude '.git/' "$ROOT/Catalog/" "$TARGET/"
echo "Catalog/ synced to $TARGET"
