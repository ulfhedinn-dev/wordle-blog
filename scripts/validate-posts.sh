#!/usr/bin/env bash
# Validate _posts/*.md before they are published.
# Usage: validate-posts.sh [posts_dir]
#
# Checks per post: filename shape (YYYY-MM-DD-wordle-<num>-<answer>.md), required front matter
# fields, filename date == front matter date, date not in the future (Pacific time, like
# new-post.sh), filename number/answer == front matter, solved/guesses consistent.
# Across posts: wordle_number unique and strictly increasing with date.
#
# scripts/validate-posts.allow lists legacy files (one basename per line, # comments) that are
# exempt from all checks because they were published with bad data (fix the post, then remove the line).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
POSTS_DIR="${1:-$HERE/../_posts}"
ALLOW_FILE="${VALIDATE_POSTS_ALLOW:-$HERE/validate-posts.allow}"
TODAY="${VALIDATE_POSTS_TODAY:-$(TZ=America/Los_Angeles date +%Y-%m-%d)}"

errors=0
fail() { echo "ERROR: $1: $2" >&2; errors=$((errors + 1)); }

allowed() {
  [ -f "$ALLOW_FILE" ] && grep -qxF "$1" <(sed 's/#.*//; s/[[:space:]]*$//' "$ALLOW_FILE")
}

# Value of a top-level front matter key, or empty.
fm() { awk -v k="$2" 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} index($0,k":")==1{sub(/^[^:]*:[ \t]*/,""); print; exit}' "$1"; }

shopt -s nullglob
files=("$POSTS_DIR"/*.md)
if [ ${#files[@]} -eq 0 ]; then
  echo "ERROR: no posts found in $POSTS_DIR" >&2
  exit 1
fi

prev_num=""; prev_file=""
for path in "${files[@]}"; do   # glob order is date order because of the filename prefix
  f="$(basename "$path")"
  if ! [[ "$f" =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2})-wordle-([0-9]+)-([a-z]+)\.md$ ]]; then
    if [[ "$f" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}-[a-z0-9-]+\.md$ ]]; then continue; fi  # non-puzzle post, e.g. hello
    fail "$f" "filename must look like YYYY-MM-DD-wordle-<num>-<answer>.md"; continue
  fi
  fdate="${BASH_REMATCH[1]}"; fnum="${BASH_REMATCH[2]}"; fword="${BASH_REMATCH[3]}"

  if allowed "$f"; then continue; fi  # known-bad legacy post, see validate-posts.allow

  for key in layout title date wordle_number answer solved guesses share_text; do
    grep -q "^$key:" "$path" || fail "$f" "missing front matter field '$key'"
  done

  date_val="$(fm "$path" date)"; num="$(fm "$path" wordle_number)"
  answer="$(fm "$path" answer)"; solved="$(fm "$path" solved)"; guesses="$(fm "$path" guesses)"

  [ "${date_val%% *}" = "$fdate" ] || fail "$f" "filename date $fdate != front matter date '${date_val%% *}'"
  [[ "$fdate" > "$TODAY" ]] && fail "$f" "date $fdate is in the future (today is $TODAY Pacific)"
  [ "$(echo "$answer" | tr '[:upper:]' '[:lower:]')" = "$fword" ] || fail "$f" "answer '$answer' != filename word '$fword'"
  case "$solved" in true|false) ;; *) fail "$f" "solved must be true or false, got '$solved'" ;; esac
  if [[ "$guesses" =~ ^[0-6]$ ]]; then
    if [ "$solved" = true ] && [ "$guesses" = 0 ]; then fail "$f" "solved true but guesses 0"; fi
    if [ "$solved" = false ] && [ "$guesses" != 0 ] && [ "$guesses" != 6 ]; then fail "$f" "solved false but guesses $guesses"; fi
  else
    fail "$f" "guesses must be 0-6, got '$guesses'"
  fi

  [ "$num" = "$fnum" ] || fail "$f" "wordle_number '$num' != filename number $fnum"
  if [ -n "$prev_num" ] && [[ "$num" =~ ^[0-9]+$ ]] && [ "$num" -le "$prev_num" ]; then
    fail "$f" "wordle_number $num is not greater than $prev_num ($prev_file)"
  fi
  [[ "$num" =~ ^[0-9]+$ ]] && { prev_num="$num"; prev_file="$f"; }
done

if [ "$errors" -gt 0 ]; then echo "validate-posts: $errors problem(s)" >&2; exit 1; fi
echo "validate-posts: ${#files[@]} posts OK"
