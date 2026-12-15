#!/usr/bin/env bash
# Tests for validate-posts.sh and new-post.sh. Run from anywhere: scripts/test-scripts.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export VALIDATE_POSTS_TODAY=2026-06-15 VALIDATE_POSTS_ALLOW="$TMP/none"
pass=0; failed=0
ok() { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { failed=$((failed + 1)); echo "FAIL - $1"; }

post() { # dir file number date answer solved guesses
  mkdir -p "$1"
  printf -- '---\nlayout: post\ntitle: "t"\ndate: %s 07:00:00 -0700\nwordle_number: %s\nanswer: %s\nsolved: %s\nguesses: %s\nshare_text: |\n  x\n---\nbody\n' \
    "$4" "$3" "$5" "$6" "$7" > "$1/$2"
}
expect() { # name want(0|1) dir [grep pattern]
  out="$(bash "$HERE/validate-posts.sh" "$3" 2>&1)"; rc=$?
  if { [ "$2" = 0 ] && [ $rc -eq 0 ]; } || { [ "$2" = 1 ] && [ $rc -ne 0 ] && echo "$out" | grep -q "${4:-.}"; }; then ok "$1"; else bad "$1 (rc=$rc: $out)"; fi
}

D="$TMP/good"; post "$D" 2026-06-01-wordle-100-alpha.md 100 2026-06-01 ALPHA true 3; post "$D" 2026-06-02-wordle-101-bravo.md 101 2026-06-02 BRAVO false 6
expect "valid posts pass" 0 "$D"

D="$TMP/dupe"; post "$D" 2026-06-01-wordle-100-alpha.md 100 2026-06-01 ALPHA true 3; post "$D" 2026-06-02-wordle-100-bravo.md 100 2026-06-02 BRAVO true 3
expect "duplicate number rejected" 1 "$D" "not greater"

D="$TMP/order"; post "$D" 2026-06-01-wordle-200-alpha.md 200 2026-06-01 ALPHA true 3; post "$D" 2026-06-02-wordle-101-bravo.md 101 2026-06-02 BRAVO true 3
expect "decreasing number rejected" 1 "$D" "not greater"

D="$TMP/datemismatch"; post "$D" 2026-06-01-wordle-100-alpha.md 100 2026-06-02 ALPHA true 3
expect "filename/date mismatch rejected" 1 "$D" "filename date"

D="$TMP/future"; post "$D" 2026-06-16-wordle-100-alpha.md 100 2026-06-16 ALPHA true 3
expect "future date rejected" 1 "$D" "future"

D="$TMP/nomissing"; post "$D" 2026-06-01-wordle-100-alpha.md 100 2026-06-01 ALPHA true 3; sed -i.bak '/^answer:/d' "$D/2026-06-01-wordle-100-alpha.md"; rm "$D"/*.bak
expect "missing field rejected" 1 "$D" "missing front matter field 'answer'"

D="$TMP/numname"; post "$D" 2026-06-01-wordle-100-alpha.md 101 2026-06-01 ALPHA true 3
expect "filename/number mismatch rejected" 1 "$D" "!= filename number"

D="$TMP/swap"; post "$D" 2026-06-01-wordle-100-alpha.md 100 2026-06-01 ALPHA 4 true
expect "swapped solved/guesses rejected" 1 "$D" "solved must be"

D="$TMP/allow"; post "$D" 2026-06-01-wordle-100-alpha.md 100 2026-06-01 ALPHA true 3; post "$D" 2026-06-02-wordle-100-bravo.md 100 2026-06-02 BRAVO true 3
echo "2026-06-02-wordle-100-bravo.md # legacy" > "$TMP/allow.txt"
out="$(VALIDATE_POSTS_ALLOW="$TMP/allow.txt" bash "$HERE/validate-posts.sh" "$D" 2>&1)" && ok "allowlisted legacy post skipped" || bad "allowlist ($out)"

expect "empty dir rejected" 1 "$TMP/empty-nonexistent" "no posts"

# The real posts in this repo must validate (uses the committed allowlist).
out="$(VALIDATE_POSTS_ALLOW="$HERE/validate-posts.allow" VALIDATE_POSTS_TODAY=9999-01-01 bash "$HERE/validate-posts.sh" 2>&1)" && ok "repo posts valid" || bad "repo posts ($out)"

# new-post.sh smoke: copy into a throwaway repo with a bare remote; it must write a post that
# passes the validator, commit and push it.
R="$TMP/remote.git"; W="$TMP/work"
git init -q --bare "$R"; git clone -q "$R" "$W" 2>/dev/null
mkdir -p "$W/scripts" "$W/_posts"; cp "$HERE/new-post.sh" "$W/scripts/"
( cd "$W" && git config user.email t@t && git config user.name t && git commit -q --allow-empty -m init && git push -q origin HEAD 2>/dev/null )
today="$(TZ=America/Los_Angeles date +%Y-%m-%d)"
grid=$'⬛⬛⬛⬛⬛\n🟩🟩🟩🟩🟩'
if out="$(cd "$W" && VALIDATE_POSTS_TODAY=$today bash scripts/new-post.sh 1770 DRUNK 2 true "$grid" "Body." 2>&1)"; then
  f="$W/_posts/${today}-wordle-1770-drunk.md"
  [ -f "$f" ] && ok "new-post.sh writes post" || bad "new-post.sh file missing"
  VALIDATE_POSTS_TODAY=$today bash "$HERE/validate-posts.sh" "$W/_posts" >/dev/null 2>&1 && ok "new-post.sh output passes validator" || bad "new-post.sh output fails validator"
  [ "$(git -C "$R" log --oneline -1 --format=%s HEAD 2>/dev/null)" = "feat: Wordle #1770 DRUNK (2/6)" ] && ok "new-post.sh commits and pushes" || bad "new-post.sh push"
else bad "new-post.sh run ($out)"; fi
if (cd "$W" && bash scripts/new-post.sh 1771 ABCDE 3 >/dev/null 2>&1); then bad "new-post.sh with missing args should fail"; else ok "new-post.sh rejects missing args"; fi

echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]
