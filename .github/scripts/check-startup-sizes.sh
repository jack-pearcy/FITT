#!/usr/bin/env bash
# Fails when a file every Claude Code session loads grows past its limit:
#   - any tracked CLAUDE.md, CLAUDE.local.md or .claude/rules/*.md: 200 lines
#   - ROADMAP.md, the handoff that steers sessions: 30 KB (30000 bytes)
# These load into every session, so their size is paid on every turn. The
# limits come from the owner's token standards; finished work moves word for
# word to docs/roadmap-history.md instead of growing the roadmap.
#
# Usage: check-startup-sizes.sh [repo root]   (default: the current folder)
set -euo pipefail

root="${1:-.}"
max_lines=200
max_bytes=30000
failed=0

cd "$root"

while IFS= read -r -d '' file; do
  if [ ! -f "$file" ]; then
    echo "::error file=$file::$file is tracked but cannot be read (a broken link?)."
    failed=1
    continue
  fi
  # awk counts a last line with no newline at the end; wc -l does not.
  lines=$(awk 'END { print NR }' "$file")
  if [ "$lines" -gt "$max_lines" ]; then
    echo "::error file=$file::$file has $lines lines; the limit is $max_lines. Make it a pointer and move the detail to a file read when needed."
    failed=1
  else
    echo "ok   $file: $lines of $max_lines lines"
  fi
done < <(git ls-files -z -- 'CLAUDE.md' '**/CLAUDE.md' 'CLAUDE.local.md' '**/CLAUDE.local.md' '.claude/rules/*.md')

if [ -f ROADMAP.md ]; then
  bytes=$(wc -c < ROADMAP.md | tr -d ' ')
  if [ "$bytes" -gt "$max_bytes" ]; then
    echo "::error file=ROADMAP.md::ROADMAP.md is $bytes bytes; the limit is $max_bytes. Move finished work word for word to docs/roadmap-history.md."
    failed=1
  else
    echo "ok   ROADMAP.md: $bytes of $max_bytes bytes"
  fi
fi

exit "$failed"
