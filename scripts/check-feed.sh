#!/usr/bin/env bash
# After `jekyll build`: the Atom feed must list the newest post.
# Usage: check-feed.sh [site_dir]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SITE="${1:-$ROOT/_site}"
newest="$(ls "$ROOT"/_posts/*.md | sort | tail -1)"
num="$(sed -n 's/^wordle_number: *//p' "$newest" | head -1)"
[ -f "$SITE/feed.xml" ] || { echo "ERROR: $SITE/feed.xml not built" >&2; exit 1; }
if ! grep -q "Wordle #$num:" "$SITE/feed.xml"; then
  echo "ERROR: feed.xml does not contain newest post (Wordle #$num, $(basename "$newest"))" >&2
  exit 1
fi
echo "check-feed: newest post (Wordle #$num) is in feed.xml"
