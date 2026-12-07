#!/usr/bin/env bash
# Download the Content Filter list binaries from the screenguard-lists data
# repo, verify their SHA-256 checksums, and place them in lists/.
#
# Usage: tools/fetch_lists.sh [RAW_BASE_URL]
#   RAW_BASE_URL defaults to the public screenguard-lists repo raw base.
# Exits non-zero on any download or checksum failure.
set -euo pipefail

BASE="${1:-https://raw.githubusercontent.com/YOUR_GITHUB_HANDLE/screenguard-lists/main}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lists"
mkdir -p "$DIR"

fetch() { # $1 = file name
  curl -fsSL "${BASE}/$1" -o "${DIR}/$1"
}

fetch CHECKSUMS
fetch pornstars.db
fetch domains.db

# Verify: CHECKSUMS lines are "<sha256>  <filename>".
cd "$DIR"
while read -r sum name; do
  [ -z "${sum:-}" ] && continue
  case "$name" in pornstars.db|domains.db) ;; *) continue ;; esac
  actual="$(sha256sum "$name" | cut -d' ' -f1)"
  if [ "$actual" != "$sum" ]; then
    echo "CHECKSUM MISMATCH: $name" >&2
    exit 1
  fi
  echo "ok: $name"
done < CHECKSUMS
