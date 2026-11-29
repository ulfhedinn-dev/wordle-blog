#!/usr/bin/env bash
# Check the live site is up and today's (Pacific) Wordle post is published.
# Usage: freshness_check.sh [site_url]
# Exits non-zero with a one-line reason on stdout's last line if anything is wrong.
set -euo pipefail

SITE="${1:-https://wordle.ulfhedinn.net}"
TODAY=$(TZ=America/Los_Angeles date +%F)

fetch() {
  # Retry once: one network blip shouldn't page the owner.
  curl -fsS --max-time 20 --retry 2 --retry-delay 10 --retry-all-errors "$1"
}

if ! fetch "${SITE}/" >/dev/null; then
  echo "Site is down: ${SITE}/ did not return 200."
  exit 1
fi

if ! FEED=$(fetch "${SITE}/feed.xml"); then
  echo "Feed is unavailable: ${SITE}/feed.xml did not return 200."
  exit 1
fi

# jekyll-feed emits <published> in UTC; compare each post's Pacific calendar date to today.
LATEST=""
while read -r ts; do
  day=$(TZ=America/Los_Angeles date -d "$ts" +%F)
  [ -z "$LATEST" ] && LATEST="$day"
  if [ "$day" = "$TODAY" ]; then
    echo "OK: today's post (${TODAY}) is live."
    exit 0
  fi
done < <(printf '%s' "$FEED" | grep -o '<published>[^<]*</published>' | sed -e 's/<[^>]*>//g')

echo "No Wordle post for ${TODAY} (Pacific) yet; the newest post is from ${LATEST:-unknown}."
exit 1
