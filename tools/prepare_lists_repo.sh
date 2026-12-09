#!/usr/bin/env bash
# Assemble the screenguard-lists data-repo payload from the canonical lists
# source. The owner creates the public repo and pushes OUT_DIR's contents.
#
# Usage: tools/prepare_lists_repo.sh [OUT_DIR] SOURCE_LISTS_DIR
#   SOURCE_LISTS_DIR is required: the directory holding pornstars.db and
#   domains.db. No default — no upstream path is hardcoded into this repo.
set -euo pipefail

OUT="${1:-/tmp/screenguard-lists}"
SRC="${2:?usage: prepare_lists_repo.sh [OUT_DIR] SOURCE_LISTS_DIR}"

mkdir -p "$OUT"
cp "$SRC/pornstars.db" "$OUT/pornstars.db"
cp "$SRC/domains.db" "$OUT/domains.db"
( cd "$OUT" && sha256sum pornstars.db domains.db > CHECKSUMS )
echo "Payload ready in $OUT:"
ls -l "$OUT"
echo
echo "Push to the public screenguard-lists repo:"
echo "  git init && git add . && git commit -m 'lists: <date>' && git push"
