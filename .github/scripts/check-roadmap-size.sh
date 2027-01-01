#!/usr/bin/env bash
# Fails when ROADMAP.md grows past 30 KB (30000 bytes), so it stays a page a
# person can read. Finished work moves word for word to docs/roadmap-history.md
# instead of growing the roadmap.
#
# Usage: check-roadmap-size.sh [repo root]   (default: the current folder)
set -euo pipefail

root="${1:-.}"
max_bytes=30000

cd "$root"

if [ ! -f ROADMAP.md ]; then
  echo "ok   no ROADMAP.md to check"
  exit 0
fi

bytes=$(wc -c < ROADMAP.md | tr -d ' ')
if [ "$bytes" -gt "$max_bytes" ]; then
  echo "::error file=ROADMAP.md::ROADMAP.md is $bytes bytes; the limit is $max_bytes. Move finished work word for word to docs/roadmap-history.md."
  exit 1
fi
echo "ok   ROADMAP.md: $bytes of $max_bytes bytes"
