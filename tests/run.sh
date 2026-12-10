#!/usr/bin/env bash
export LC_ALL=C.UTF-8
# Self-test for scripts/validate-manifest.sh (offline, no --remote).
set -u
cd "$(dirname "$0")/.."
# jsonschema at the version pinned in tests/requirements.txt (a venv in the user cache dir if needed).
. tests/lib-venv.sh || exit 1
hp_schema_env || exit 1
v=scripts/validate-manifest.sh
f=tests/fixtures
pass=0
failed=0

ok() { echo "ok   $1"; pass=$((pass + 1)); }
no() { echo "FAIL $1"; failed=$((failed + 1)); }

# good: exit 0.
if "$v" "$f/good.json" >/dev/null 2>&1; then ok "good.json accepted"; else no "good.json accepted"; fi

# com: the shape of a manifest from an outside author (no tier, an author, someone else's repo).
# The validator refuses it for the missing tier; the other listing rules still run on it, so the
# tests below that exercise them build from this shape and ignore the tier line (rules_err).
com='del(.tier) | del(.subdir) | .author = "acme" | .repo = "https://github.com/acme/hatamoto-good"'
# rules_err <file>: the validator's stderr without the missing-tier line (which must be there); empty when only the tier is wrong.
rules_err() { local out; out=$("$v" "$1" 2>&1 >/dev/null); [[ $out == *"missing required field: tier"* ]] || echo "expected the missing-tier failure, got: $out"; grep -v 'missing required field: tier' <<<"$out" || true; }

# bad: non-zero exit and an expected stderr substring.
expect_reject() {
  local file=$1 want=$2 err
  if err=$("$v" "$f/$file" 2>&1 >/dev/null); then
    no "$file rejected (exit 0)"
  elif [[ $err == *"$want"* ]]; then
    ok "$file rejected: $want"
  else
    no "$file rejected but stderr lacks \"$want\": $err"
  fi
}
expect_reject bad-name.json "name must match"
expect_reject bad-commit.json "commit must be 40"
expect_reject bad-repo.json "repo must be https://github.com"
expect_reject missing-sdk.json "missing required field: sdk"
expect_reject extra-field.json "unknown field(s): price"
expect_reject bad-title.json "title must be 1 to 40"
expect_reject bad-title-separators.json "more than one separator"
expect_reject bad-title-script.json "title mixes scripts"
expect_reject bad-title-words.json 'banned word "best"'
expect_reject missing-grant.json "missing required field: archive_grant"
expect_reject bad-grant.json "archive_grant must be true"
expect_reject bad-author.json "author must be absent for tier first-party"
expect_reject bad-name-brand.json 'name must not start with the brand "stripe"'
expect_reject bad-name-reserved.json 'name "seo" is reserved'
expect_reject bad-name-token.json 'contains the banned word "beta"'
expect_reject bad-license.json "license must be one of"

# name must equal the file name.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$f/good.json" "$tmp/other.json"
if err=$("$v" "$tmp/other.json" 2>&1 >/dev/null); then no "name/file mismatch rejected"
elif [[ $err == *"must equal the file name"* ]]; then ok "name/file mismatch rejected"
else no "name/file mismatch: $err"; fi

# Reserved first-party names (community-shaped manifests, no tier).
for r in gtm webhooks searchconsole hello google-analytics; do
  jq --arg n "$r" ".name = \$n | $com" "$f/good.json" > "$tmp/$r.json"
  if err=$("$v" "$tmp/$r.json" 2>&1 >/dev/null); then no "reserved name $r rejected"
  elif [[ $err == *"reserved for a first-party plugin"* ]]; then ok "reserved name $r rejected"
  else no "reserved name $r: $err"; fi
done

# First-party tier. fp <name> <owner> writes a manifest without author.
fp() { jq --arg n "$1" --arg r "https://github.com/$2/hatamoto-plugin-$1" '.name = $n | .repo = $r | .tier = "first-party" | del(.author)' "$f/good.json" > "$tmp/$1.json"; }
for n in searchconsole; do
  fp "$n" zenlabscorp
  if "$v" "$tmp/$n.json" >/dev/null 2>&1; then ok "first-party $n accepted"; else no "first-party $n accepted"; fi
done
fp searchconsole ZenLabsCorp
if "$v" "$tmp/searchconsole.json" >/dev/null 2>&1; then ok "first-party owner ZenLabsCorp accepted"; else no "first-party owner ZenLabsCorp accepted"; fi
fp searchconsole Zen-Labs-Corp
if "$v" "$tmp/searchconsole.json" >/dev/null 2>&1; then ok "first-party owner Zen-Labs-Corp accepted"; else no "first-party owner Zen-Labs-Corp accepted"; fi
fp acme-seo zenlabscorp
if "$v" "$tmp/acme-seo.json" >/dev/null 2>&1; then ok "first-party non-reserved name accepted"; else no "first-party non-reserved name accepted"; fi
# The first-party monorepo: owner Zen-Labs-Corp, one plugin per subdir.
jq --arg n searchconsole '.name = $n | .repo = "https://github.com/Zen-Labs-Corp/hatamoto-first-party" | .subdir = "plugins/searchconsole" | .tier = "first-party" | del(.author)' "$f/good.json" > "$tmp/searchconsole.json"
if "$v" "$tmp/searchconsole.json" >/dev/null 2>&1; then ok "first-party owner Zen-Labs-Corp with subdir accepted"; else no "first-party owner Zen-Labs-Corp with subdir accepted"; fi
# reject_fp <label> <want> <name> <jq filter over the first-party manifest> [owner]
reject_fp() {
  local label=$1 want=$2 n=$3 filter=$4 owner=${5:-zenlabscorp} err
  fp "$n" "$owner"
  jq "$filter" "$tmp/$n.json" > "$tmp/x.json" && mv "$tmp/x.json" "$tmp/$n.json"
  if err=$("$v" "$tmp/$n.json" 2>&1 >/dev/null); then no "$label rejected (exit 0)"
  elif [[ $err == *"$want"* ]]; then ok "$label rejected"
  else no "$label: $err"; fi
}
reject_fp "searchconsole first-party from acme" "tier first-party requires" searchconsole . acme
reject_fp "non-reserved first-party from acme" "tier first-party requires" acme-seo . acme
reject_fp "searchconsole from zenlabscorp without tier" "reserved for a first-party plugin" searchconsole 'del(.tier) | .author = "zenlabscorp"'
reject_fp "tier with author" "author must be absent" searchconsole '.author = "zenlabscorp"'
reject_fp "tier community" "tier must be" searchconsole '.tier = "community"'
reject_fp "tier junk" "tier must be" acme-seo '.tier = "x"'
reject_fp "tier non-string" "tier must be a string" acme-seo '.tier = true'
reject_fp "webhooks first-party from zenlabscorp" "reserved for a first-party plugin" webhooks .
reject_fp "hello first-party from zenlabscorp" "reserved for a first-party plugin" hello .
for o in zenlabscorp-evil zenlabscorpx zenlabscorp.evil xzenlabscorp zen-labs-corp-evil zen-labs-corpx xzen-labs-corp; do
  reject_fp "look-alike owner $o" "tier first-party requires" searchconsole . "$o"
done
# tier on an acme-owned manifest with an author is refused too.
jq "$com | . + {\"tier\": \"first-party\"}" "$f/good.json" > "$tmp/good.json"
if "$v" "$tmp/good.json" >/dev/null 2>&1; then no "community manifest with tier rejected"; else ok "community manifest with tier rejected"; fi
# A manifest without a tier is refused and points outside authors to the developer portal.
dev=https://hatamoto.dev/developers
for r in gtm google-analytics; do
  for o in zenlabscorp ZenLabsCorp Zen-Labs-Corp; do
    reject_fp "$r never accepted from $o" "reserved for a first-party plugin" "$r" . "$o"
  done
  reject_fp "$r never accepted in the monorepo" "reserved for a first-party plugin" "$r" \
    ".repo = \"https://github.com/Zen-Labs-Corp/hatamoto-first-party\" | .subdir = \"plugins/$r\""
done
reject_fp "missing tier" "missing required field: tier (outside authors publish at $dev)" acme-seo 'del(.tier)'
reject_fp "community-style manifest" "$dev" acme-seo "$com" acme
reject_fp "tier community names the portal" "$dev" acme-seo '.tier = "community"'
reject_fp "first-party tier from another owner names the portal" "$dev" acme-seo . acme

# A listed brand owner may use the brand; another owner may not (community-shaped input).
jq ".name = \"acme-stripe\" | $com" "$f/good.json" > "$tmp/acme-stripe.json"
if [ -z "$(rules_err "$tmp/acme-stripe.json")" ]; then ok "accepts name acme-stripe (rules)"; else no "accepts name acme-stripe (rules)"; fi
jq ".name = \"google-sync\" | $com | .repo = \"https://github.com/Zen-Labs-Corp/x\"" "$f/good.json" > "$tmp/google-sync.json"
if [ -z "$(rules_err "$tmp/google-sync.json")" ]; then ok "brand owner may use the brand"; else no "brand owner may use the brand"; fi
jq ".name = \"google-sync\" | $com" "$f/good.json" > "$tmp/google-sync.json"
if [[ $(rules_err "$tmp/google-sync.json") == *"must not start with the brand"* ]]; then ok "brand rejected for another owner"; else no "brand rejected for another owner"; fi

# Look-alike names against sibling manifests (themes included) and reserved names.
mkdir -p "$tmp/lk/themes"
jq ".name = \"acme-sync\" | $com" "$f/good.json" > "$tmp/lk/acme-sync.json"
jq '.name = "searchconsole" | .repo = "https://github.com/Zen-Labs-Corp/x"' "$f/good.json" > "$tmp/lk/searchconsole.json"
echo '{}' > "$tmp/lk/themes/sumi-ink.json"
lk() { # lk <accept|reject> <name> [want]: a rejection must print the want substring.
  local err
  jq --arg n "$2" ".name = \$n | $com" "$f/good.json" > "$tmp/lk/$2.json"
  err=$(rules_err "$tmp/lk/$2.json")
  if [ -z "$err" ]; then [ "$1" = accept ] && ok "look-alike: accepts $2" || no "look-alike: accepts $2"
  elif [ "$1" = accept ]; then no "look-alike: accepts $2: $err"
  elif [[ $err == *"${3:-}"* ]]; then ok "look-alike: rejects $2"
  else no "look-alike: rejects $2: $err"; fi
}
if "$v" "$tmp/lk/searchconsole.json" >/dev/null 2>&1; then ok "look-alike: an existing manifest is not its own look-alike"; else no "look-alike: self"; fi
lk accept acme-other
lk reject gtn 'looks like "gtm"'
lk reject acme-synk 'looks like "acme-sync"'
lk reject acme-syn 'looks like "acme-sync"'
lk reject acmesync 'looks like "acme-sync"'
lk reject acme-sync2 'looks like "acme-sync"'
lk reject acm3-sync 'looks like "acme-sync"'
lk reject sumi-ink2 'looks like "sumi-ink"'
lk reject l0gin 'looks like "login"'

# Fail closed without the policy lists.
mkdir -p "$tmp/root/scripts" "$tmp/root2/scripts" "$tmp/root2/policy"
cp scripts/validate-manifest.sh "$tmp/root/scripts/"
cp scripts/validate-manifest.sh "$tmp/root2/scripts/"
cp policy/*.txt "$tmp/root2/policy/"; rm "$tmp/root2/policy/brands.txt"
for r in root root2; do
  if err=$("$tmp/$r/scripts/validate-manifest.sh" "$f/good.json" 2>&1 >/dev/null); then no "$r: missing policy rejected"
  elif [[ $err == *"missing policy"* ]]; then ok "$r: missing policy rejected"
  else no "$r: missing policy: $err"; fi
done

# Fail closed on an empty list (comments and blank lines only); placeholders may be empty.
for l in reserved-names banned-tokens banned-words brands placeholders; do
  mkdir -p "$tmp/root3/scripts" "$tmp/root3/policy"
  cp scripts/validate-manifest.sh "$tmp/root3/scripts/"
  cp policy/*.txt "$tmp/root3/policy/"
  printf '# nothing here\n\n' > "$tmp/root3/policy/$l.txt"
  err=$("$tmp/root3/scripts/validate-manifest.sh" "$f/good.json" 2>&1 >/dev/null); rc=$?
  if [ "$l" = placeholders ]; then
    [ "$rc" -eq 0 ] && ok "empty $l list accepted" || no "empty $l list accepted: $err"
  elif [ "$rc" -ne 0 ] && [[ $err == *"empty policy: $l.txt"* ]]; then ok "empty $l list rejected"
  else no "empty $l list rejected: $err"; fi
done

# Every manifest of the registry keeps passing (schema.json is not a manifest).
for m in manifests/*.json; do
  [ "$m" = manifests/schema.json ] && continue
  if "$v" "$m" >/dev/null 2>&1; then ok "registry manifest $m accepted"; else no "registry manifest $m accepted"; fi
done

# about and features: optional listing text. abfile <jq-mutation> builds $tmp/ab/good.json from good.json.
# The mutation is jq program text from this file (never from a manifest); long values come from jq.
abfile() { mkdir -p "$tmp/ab"; jq "$1" "$f/good.json" > "$tmp/ab/good.json"; }

# manifests/schema.json agrees on the same cases.
# Needs python3 jsonschema at the pinned version (tests/lib-venv.sh provides it); unavailable fails
# the suite unless SCHEMA_TESTS_ALLOW_SKIP=1.
if [ "${HP_SCHEMA_OK:-0}" = 1 ]; then
  sv() { python3 - "$1" <<'PY'
import json, sys, jsonschema
s = json.load(open("manifests/schema.json"))
sys.exit(0 if jsonschema.Draft202012Validator(s).is_valid(json.load(open(sys.argv[1]))) else 1)
PY
  }
  sc() { # sc <want accept|reject> <label> <file>
    if sv "$3"; then [ "$1" = accept ] && ok "schema: $2" || no "schema: $2"
    else [ "$1" = reject ] && ok "schema: $2" || no "schema: $2"; fi
  }
  sc accept "good.json" "$f/good.json"
  fp searchconsole zenlabscorp; sc accept "first-party searchconsole" "$tmp/searchconsole.json"
  fp searchconsole ZenLabsCorp; sc accept "first-party ZenLabsCorp" "$tmp/searchconsole.json"
  fp searchconsole Zen-Labs-Corp; sc accept "first-party Zen-Labs-Corp" "$tmp/searchconsole.json"
  fp searchconsole zen-labs-corp; sc accept "first-party zen-labs-corp" "$tmp/searchconsole.json"
  for o in zen-labs-corp-evil zen-labs-corpx zen-labs.corp xzen-labs-corp; do fp searchconsole "$o"; sc reject "look-alike $o" "$tmp/searchconsole.json"; done
  jq --arg t "$(printf 'x%.0s' $(seq 40))" '.title = $t' "$f/good.json" > "$tmp/x.json"; sc accept "40-character title" "$tmp/x.json"
  jq --arg t "$(printf 'x%.0s' $(seq 41))" '.title = $t' "$f/good.json" > "$tmp/x.json"; sc reject "41-character title" "$tmp/x.json"
  fp searchconsole acme; sc reject "first-party from acme" "$tmp/searchconsole.json"
  for o in zenlabscorp-evil zenlabscorpx zenlabscorp.evil; do fp searchconsole "$o"; sc reject "look-alike $o" "$tmp/searchconsole.json"; done
  fp searchconsole zenlabscorp; jq '.author = "zenlabscorp"' "$tmp/searchconsole.json" > "$tmp/x.json"; sc reject "tier with author" "$tmp/x.json"
  jq '.tier = "community"' "$tmp/searchconsole.json" > "$tmp/x.json"; sc reject "tier community" "$tmp/x.json"
  jq 'del(.tier)' "$f/good.json" > "$tmp/x.json"; sc reject "no tier" "$tmp/x.json"
  jq "$com" "$f/good.json" > "$tmp/x.json"; sc reject "community-style manifest" "$tmp/x.json"
  jq ".tier = \"x\" | .author = \"acme\"" "$f/good.json" > "$tmp/x.json"; sc reject "tier junk with author" "$tmp/x.json"
  for r in webhooks hello gtm searchconsole google-analytics; do
    jq --arg n "$r" ".name = \$n | $com" "$f/good.json" > "$tmp/x.json"; sc reject "community reserved name $r" "$tmp/x.json"
  done
  for r in webhooks hello gtm google-analytics; do fp "$r" zenlabscorp; sc reject "first-party reserved name $r" "$tmp/$r.json"; done
  fp searchconsole zenlabscorp; sc accept "first-party searchconsole" "$tmp/searchconsole.json"
  fp searchconsole acme; sc reject "first-party searchconsole from acme" "$tmp/searchconsole.json"
  abfile '.about = "First paragraph.\nSecond paragraph." | .features = ["Fast", "Tiny"]'; sc accept "about and features" "$tmp/ab/good.json"
  for case in '.about = ([range(1501)|"x"]|join(""))' '.about = "a <b> c"' '.about = "a\tb"' '.about = ""' '.about = 5' \
    '.features = [range(9)|"item \(.)"]' '.features = [([range(121)|"x"]|join(""))]' '.features = ["a", 5]' '.features = []' '.features = ["a\nb"]' '.features = ["<b>"]' '.features = "a"'; do
    abfile "$case"; sc reject "about/features: $case" "$tmp/ab/good.json"
  done
  abfile '.about = ([range(1500)|"x"]|join(""))'; sc accept "1500-character about" "$tmp/ab/good.json"
  abfile '.features = [range(8)|"item \(.)"]'; sc accept "8 features" "$tmp/ab/good.json"
elif [ "${SCHEMA_TESTS_ALLOW_SKIP:-}" = 1 ]; then
  echo "skip schema tests: jsonschema==${HP_SCHEMA_PIN:-?} unavailable (SCHEMA_TESTS_ALLOW_SKIP=1)"
else
  no "schema tests need python3 jsonschema==${HP_SCHEMA_PIN:-?} (set SCHEMA_TESTS_ALLOW_SKIP=1 to skip)"
fi

# archive_grant must be JSON true; every allowlisted license is accepted.
for case in '"archive_grant": false' '"archive_grant": null' '"archive_grant": 1'; do
  jq ". + {$case}" "$f/good.json" > "$tmp/good.json"
  if "$v" "$tmp/good.json" >/dev/null 2>&1; then no "rejects $case"; else ok "rejects $case"; fi
done
for l in MIT Apache-2.0 BSD-2-Clause BSD-3-Clause ISC MPL-2.0 GPL-2.0 GPL-2.0-only GPL-2.0-or-later GPL-3.0 GPL-3.0-only GPL-3.0-or-later LGPL-2.1 LGPL-2.1-only LGPL-2.1-or-later LGPL-3.0 LGPL-3.0-only LGPL-3.0-or-later AGPL-3.0 AGPL-3.0-only AGPL-3.0-or-later; do
  jq --arg l "$l" '. + {license: $l}' "$f/good.json" > "$tmp/good.json"
  if "$v" "$tmp/good.json" >/dev/null 2>&1; then ok "accepts license $l"; else no "accepts license $l"; fi
done
for l in WTFPL Proprietary "" mit "MIT OR Apache-2.0" AGPL-1.0; do
  jq --arg l "$l" '. + {license: $l}' "$f/good.json" > "$tmp/good.json"
  if "$v" "$tmp/good.json" >/dev/null 2>&1; then no "rejects license '$l'"; else ok "rejects license '$l'"; fi
done

# title: a display name, 1 to 40 characters, one script, no symbols; community titles share a word with the name.
# tt <accept|reject> <title> [first-party] [want] [name]: good.json (or a first-party searchconsole) with that
# title, and the name when given. A rejection must print the want substring.
tt() {
  local m=${5:-good} err
  mkdir -p "$tmp/tt"
  if [ -n "${3:-}" ]; then m=searchconsole; fp searchconsole zenlabscorp; jq --arg t "$2" '.title = $t' "$tmp/searchconsole.json" > "$tmp/tt/searchconsole.json"
  else jq --arg t "$2" --arg n "$m" ".title = \$t | .name = \$n | $com" "$f/good.json" > "$tmp/tt/$m.json"; fi
  if [ -n "${3:-}" ]; then err=$("$v" "$tmp/tt/$m.json" 2>&1 >/dev/null) || true; else err=$(rules_err "$tmp/tt/$m.json"); fi
  if [ -z "$err" ]; then [ "$1" = accept ] && ok "title accepted: $2" || no "title accepted: $2"
  elif [ "$1" = accept ]; then no "title accepted: $2: $err"
  elif [[ $err == *"${4:-}"* ]]; then ok "title rejected: $2"
  else no "title rejected: $2: $err"; fi
}
for t in "Good Helper" "Good" "Acme Sync for Stripe Good" "Good 1 Tools" "Good: Helper" "Good Helper!" "Good-Helper"; do tt accept "$t"; done
x40=$(printf 'x%.0s' $(seq 36)); tt accept "Good $(printf 'x%.0s' $(seq 35))"
tt reject "Good $x40"
tt reject "Good $(printf 'x%.0s' $(seq 37))"
tt reject "Lead Delivery: HubSpot, Zapier, Webhooks & Email" "" "more than one separator" lead-delivery
tt reject "Lead Delivery: HubSpot, Zapier, Webhooks & Email" "" "1 to 40 characters" lead-delivery
tt reject "Moksa Subscriptions 定期定額" "" "title mixes scripts" moksa
tt reject "Best Good Plugin"
tt reject "Good #1 Helper"
tt reject "Good Free Helper"
tt reject "Good PRO"
tt reject "Hatamoto Good"
tt reject "Good Wordpress"
tt reject "Stripe Good"
tt reject "Helper Tools"
tt reject "Good A: B: C"
tt reject "Good & Co, Helper"
tt reject "Good Helper$(printf '\u200b')"
tt reject "Good$(printf '\u202e')Helper"
tt reject "Good $(printf '\U0001F468\u200d\U0001F4BB')"
tt reject "Good $(printf '\U0001F600')"
tt reject "Good (Helper)"
tt reject "Good [Helper]"
tt reject "Good {Helper}"
tt reject "Good <Helper>"
tt reject "Good $(printf '\uff08x\uff09')"
tt reject "Good $(printf '\u300cx\u300d')"
tt reject "Good Dev$(printf '\u00a0')Tools"
tt reject "Good $(printf '\u0430')bc"
tt reject "Good Caf$(printf 'e\u0301')"
tt reject "Good $(printf '\uff42\uff45\uff53\uff54')"
tt reject "Good Tools $(printf '\u2605')"
tt reject "Good $(printf '\u0928\u092e\u0938\u094d\u0924\u0947')"
# Look-alike letters and digit-only words: a title is compared after folding to ASCII.
nm() { # nm <accept|reject> <name> <title> <want>
  jq --arg n "$2" --arg t "$3" ".name = \$n | .title = \$t | $com" "$f/good.json" > "$tmp/tt/$2.json"
  err=$(rules_err "$tmp/tt/$2.json")
  if [ -z "$err" ]; then [ "$1" = accept ] && ok "title accepted: $3" || no "title accepted: $3"
  elif [ "$1" = accept ]; then no "title accepted: $3: $err"
  elif [[ $err == *"$4"* ]]; then ok "title rejected: $3"
  else no "title rejected: $3: $err"; fi
}
mkdir -p "$tmp/tt"
nm reject pay-1 "$(printf '\u0430\u0440\u0440\u04cf\u0435') 1" "share a word"
nm reject pay-1 "$(printf '\u0261oogle') 1" 'must not start with the brand "google"'
nm reject acme-sync "Acme Sync PREM$(printf '\u0130')UM" 'banned word "premium"'
nm reject name-1 "Other 1" "share a word"
nm accept name-1 "Name 1" ""
# A brand is refused as a prefix of the first name token and of the first title word.
nm reject stripecheckout "Stripecheckout" 'title must not start with the brand "stripe"'
nm reject stripecheckout "Stripecheckout" 'name must not start with the brand "stripe"'
# Brand variants (digit swaps, hyphens) in names, titles and description words.
nm reject str1pe-sync "Str1pe Sync" 'name must not start with the brand "stripe"'
nm reject str-ipe "Str Ipe" 'name must not start with the brand "stripe"'
nm reject g00gle-sync "Sync G00gle" 'name must not start with the brand "google"'
nm reject checkout "Str1pe checkout" 'title must not start with the brand "stripe"'
nm reject sync-tool "Str-ipe Sync Tool" 'title must not start with the brand "stripe"'
nm reject sync-tool "S.tripe Sync Tool" 'title must not start with the brand "stripe"'
nm accept open-alerts "Open Alerts" ""
nm accept openal-player "OpenAL Player" ""
nm accept open-air-events "Open Air Events" ""
nm accept open-air-events "Open-Air Events" ""
nm reject sync-tool "Str-ipe: Sync Tool" 'title must not start with the brand "stripe"'
nm reject sync-tool "Str-ipe, Sync Tool" 'title must not start with the brand "stripe"'
nm reject sync-tool "Str-ipe/Sync Tool" 'title must not start with the brand "stripe"'
nm accept open-air-events "Open-Air Events" ""
nm accept open-air-events "Open Air: Events" ""
nm reject str-ipe-x "Str-ipe-x Sync" 'title must not start with the brand "stripe"'
nm reject open-ai-tool "Open Ai Tool" 'name must not start with the brand "openai"'
nm reject pay-1 "Str1pe 1" 'title must not start with the brand "stripe"'
nm accept viewer-3d "Viewer 3D" ""
nm accept five-sync "Five Sync 5g" ""
# Default_Ignorable fillers, non-ASCII domains and dash-run separators.
if [ "$(jq -n '"\u3164" | test("\\p{Default_Ignorable_Code_Point}")' 2>/dev/null)" = true ]; then ok "oniguruma knows Default_Ignorable_Code_Point"
else no "oniguruma lacks Default_Ignorable_Code_Point (the validator would reject every title and description)"; fi
for cp in '\u3164' '\u115f' '\u1160' '\uffa0'; do
  nm reject acme-sync "Acme$(printf "$cp")Sync" "invisible characters"
done
nm reject acme-sync "Acme -- Sync -- Notes" "more than one separator"
nm accept acme-sync "Acme -- Sync" ""
nm accept acme-sync "Acme--Sync" ""
# A spaced hyphen is a separator too.
nm reject leads "Leads - HubSpot - Zapier - Mailchimp" "more than one separator"
nm accept acme-sync "Acme - Sync" ""
# Modifier letters fold to nothing useful, so they are refused; Japanese iteration marks stay.
nm reject sync-tool "$(printf '\ua731\u1d1b\u0280\u026a\u1d18\u1d07') Sync Tool" 'title must not start with the brand "stripe"'
nm reject sync-tool "$(printf '\u02e2\u1d57\u02b3\u2071\u1d56\u1d49') Sync Tool" "invisible characters"
tt accept "$(printf '\u65e5\u3005\u30e1\u30e2\u309d\u30fc')" fp
# A Hangul-only title with a Hangul filler passes the script rules, so only the filler rule refuses it.
tt reject "$(printf '\ube14\ub85c\uadf8\u3164\ub3c4\uad6c')" fp "invisible characters"
# First-party titles still get the character, script and word rules, but need not share a word.
tt accept "Google Tag Manager" fp
tt accept "$(printf '\u65e5\u672c\u8a9e\u306e\u30bf\u30a4\u30c8\u30eb\u30fc')" fp
tt accept "$(printf '\u6f22\u5b57 \ud55c\uae00')" fp
tt accept "$(printf '\u65e5%.0s' $(seq 25))" fp
tt reject "$(printf '\u3072\u3089\u304c\u306a \ud55c\uae00')" fp
tt reject "Tag $(printf '\u0416')" fp
tt reject "Best Tag Manager" fp
tt reject "Tag (Manager)" fp
tt reject "Tag: Manager, Pro" fp
tt reject "$(printf 'x%.0s' $(seq 41))" fp
for case in '"title": "a\tb"' '"title": "a "' '"title": ""' '"title": " padded"' '"title": "a\u0007b"' "\"title\": \"$(printf 'x%.0s' $(seq 61))\"" '"title": 5'; do
  jq ". + {$case}" "$f/good.json" > "$tmp/good.json"
  if "$v" "$tmp/good.json" >/dev/null 2>&1; then no "rejects $case"; else ok "rejects $case"; fi
done

# about and features: 1 to 1500 characters in at most 10 newline-separated paragraphs; 1 to 8
# distinct features of 1 to 120 characters. ab <accept|reject> <label> <jq-mutation> [want]:
# a rejection must print the want substring (core's wording).
ab() {
  local err
  abfile "$3"
  if err=$("$v" "$tmp/ab/good.json" 2>&1 >/dev/null); then [ "$1" = accept ] && ok "about/features accepted: $2" || no "about/features accepted: $2"
  elif [ "$1" = accept ]; then no "about/features accepted: $2: $err"
  elif [[ $err == *"${4:-}"* ]]; then ok "about/features rejected: $2"
  else no "about/features rejected: $2: $err"; fi
}
x1501='([range(1501)|"x"]|join(""))'
ab accept "no fields" '.'
ab accept "both fields" '.about = "First paragraph.\nSecond paragraph." | .features = ["Fast", "Tiny"]'
ab accept "about only" '.about = "One paragraph."'
ab accept "features only" '.features = ["Fast"]'
ab accept "1500-character about" '.about = ([range(1500)|"x"]|join(""))'
ab accept "10 paragraphs" '.about = ([range(10)|"p"]|join("\n"))'
ab accept "8 features" '.features = [range(8)|"item \(.)"]'
ab accept "120-character feature" '.features = [([range(120)|"x"]|join(""))]'
ab accept "digits and CJK" '.about = "Works with 3D views.\n\u65e5\u672c\u8a9e\u3082\u4f7f\u3048\u307e\u3059" | .features = ["\u65e5\u672c\u8a9e"]'
ab accept "about unknown-key sweep" '.about = "ok"'
ab reject "abstract is still unknown" '.about = "ok" | .abstract = "x"' "unknown field(s): abstract"
ab reject "about too long" ".about = $x1501" "about must be 1 to 1500"
ab reject "about empty" '.about = ""' "about must be 1 to 1500"
ab reject "about not a string" '.about = 5' "about must be a string"
ab reject "about control char" '.about = "a\u0007b"' "about must not contain control"
ab reject "about tab" '.about = "a\tb"' "about must not contain control"
ab reject "about carriage return" '.about = "a\r\nb"' "about must not contain control"
ab reject "about DEL" '.about = "a\u007fb"' "about must not contain control"
ab reject "about C1 control" '.about = "a\u0085b"' "about must not contain control"
ab reject "about url" '.about = "see https://example.test/x"' "about must not contain a URL"
ab reject "about www" '.about = "see www.example.test"' "about must not contain a URL"
ab reject "about uppercase url" '.about = "see HTTPS://example.test"' "about must not contain a URL"
ab reject "about uppercase www" '.about = "see WWW.example.test"' "about must not contain a URL"
ab reject "about angle bracket" '.about = "a <b> c"' "about must not contain < or >"
ab reject "about empty paragraph" '.about = "one\n\ntwo"' "about must not have an empty paragraph"
ab reject "about trailing newline" '.about = "one\n"' "about must not have an empty paragraph"
ab reject "about edge space" '.about = " one"' "about must not start or end with whitespace"
ab reject "about trailing space" '.about = "one "' "about must not start or end with whitespace"
ab reject "about eleven paragraphs" '.about = ([range(11)|"p"]|join("\n"))' "about must have at most 10 paragraphs"
ab reject "about emoji" '.about = "Great \ud83d\ude80 plugin"' "about must not contain emoji"
ab reject "about zero-width edge" '.about = "\u200bone"' "emoji, symbols or invisible characters"
ab reject "about soft hyphen" '.about = "a\u00adb"' "emoji, symbols or invisible characters"
ab reject "about hangul filler" '.about = "a\u3164b"' "emoji, symbols or invisible characters"
ab reject "about modifier letter" '.about = "a\u02b0b"' "emoji, symbols or invisible characters"
ab reject "features not a list" '.features = "a"' "features must be a list of strings"
ab reject "features non-string item" '.features = ["a", 5]' "features must be a list of strings"
ab reject "features empty list" '.features = []' "features must list 1 to 8"
ab reject "features nine items" '.features = [range(9)|"item \(.)"]' "features must list 1 to 8"
ab reject "features long item" '.features = [([range(121)|"x"]|join(""))]' "each feature must be 1 to 120"
ab reject "features empty item" '.features = ["a", ""]' "each feature must be 1 to 120"
ab reject "features newline" '.features = ["a\nb"]' "a feature must not contain control"
ab reject "features DEL" '.features = ["a\u007fb"]' "a feature must not contain control"
ab reject "features C1 control" '.features = ["a\u0085b"]' "a feature must not contain control"
ab reject "features url" '.features = ["see https://example.test"]' "a feature must not contain a URL"
ab reject "features angle bracket" '.features = ["<b>"]' "a feature must not contain < or >"
ab reject "features edge space" '.features = ["a "]' "a feature must not start or end with whitespace"
ab reject "features duplicate" '.features = ["Fast", "fast"]' "features must not repeat an item"
ab reject "features emoji" '.features = ["Fast \ud83d\ude80"]' "a feature must not contain emoji"
ab reject "features hangul filler" '.features = ["a\u3164b"]' "emoji, symbols or invisible characters"
ab reject "features modifier letter" '.features = ["a\u02b0b"]' "emoji, symbols or invisible characters"
ab reject "features soft hyphen" '.features = ["a\u00adb"]' "emoji, symbols or invisible characters"
# Both groups are judged: a bad about and a bad feature each report.
abfile '.about = "a <b>" | .features = ["Fast", "fast"]'
err=$("$v" "$tmp/ab/good.json" 2>&1 >/dev/null)
if [[ $err == *"about must not contain < or >"* && $err == *"features must not repeat an item"* ]]; then ok "about and features both reported"; else no "about and features both reported: $err"; fi

# subdir traversal and homepage scheme.
for case in '"subdir": "../x"' '"subdir": "/abs"' '"homepage": "http://x.example"'; do
  jq ". + {$case}" "$f/good.json" > "$tmp/good.json"
  if "$v" "$tmp/good.json" >/dev/null 2>&1; then no "rejects $case"; else ok "rejects $case"; fi
done
jq '. + {"subdir": "plugins/seo"}' "$f/good.json" > "$tmp/good.json"
if "$v" "$tmp/good.json" >/dev/null 2>&1; then ok "accepts nested subdir"; else no "accepts nested subdir"; fi

# Description rules: --remote reads plugin.json at the pinned commit (file:/// repos, offline).
# rd <accept|reject> <label> <plugin.json description as JSON, or "-" for none> [want]
rd() {
  local raw
  if [ "$3" = "-" ]; then raw=$(jq -nc '{name: "descy", sdk: "^0.10"}')
  else raw=$(jq -nc --argjson d "$3" '{name: "descy", sdk: "^0.10", description: $d}'); fi
  rj "$1" "$2" "$raw" "${4:-}" description
}
# rj <accept|reject> <label> <raw plugin.json text> [want] [noun]: same fixture, raw plugin.json.
rj() {
  local want=$1 label=$2 raw=$3 msg=${4:-} noun=${5:-plugin.json} dir="$tmp/rd/zenlabscorp/descy" err
  rm -rf "$dir" "$tmp/rd/manifests"; mkdir -p "$dir" "$tmp/rd/manifests"
  printf '%s' "$raw" > "$dir/plugin.json"
  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q -m init
  jq --arg r "file://$dir" --arg c "$(git -C "$dir" rev-parse HEAD)" \
    '.name = "descy" | .repo = $r | .commit = $c | del(.subdir) | .title = "Descy Tools"' "$f/good.json" > "$tmp/rd/manifests/descy.json"
  if err=$(HATAMOTO_ALLOW_FILE_REPOS=1 "$v" "$tmp/rd/manifests/descy.json" --remote 2>&1 >/dev/null); then
    [ "$want" = accept ] && ok "$noun accepted: $label" || no "$noun accepted: $label"
  elif [ "$want" = accept ]; then no "$noun accepted: $label: $err"
  elif [[ $err == *"$msg"* ]]; then ok "$noun rejected: $label"
  else no "$noun rejected: $label: $err"; fi
}
# plugin.json shape: an array or a non-lowercase top-level key is refused before .name is read.
k='plugin.json keys must be lowercase identifiers'
rj reject "array" '[]' "$k"
rj reject "Description key" '{"name":"descy","sdk":"^0.10","Description":"A calendar sync tool"}' "$k"
rj reject "Name key" '{"Name":"descy","sdk":"^0.10"}' "$k"
rj reject "long-s key" '{"name":"descy","sdk":"^0.10","de\u017fcription":"A calendar sync tool"}' "$k"
rj reject "string" '"deſcription"' "$k"
rj reject "two values in the file" '{"Description":"spam"} {"name":"descy","sdk":"^0.10","description":"Adds a contact page to a site."}' "$k"
rj accept "lowercase object" '{"name":"descy","sdk":"^0.10","description":"Adds a contact page to a site."}'
# fold: maths alphanumerics, long s, Kelvin/Angstrom, small capitals, ligatures, Roman numerals.
eval "$(sed -n '/^fold_def=/,/^'"'"'$/p' "$v")"
fold_t() {
  local got
  got=$(jq -nr --arg t "$1" "$fold_def"'$t | fold' 2>&1)
  if [ "$got" = "$2" ]; then ok "fold $1 -> $2"; else no "fold $1 -> $2 (got: $got)"; fi
}
fold_t "$(printf '\U1D42C\U1D42D\U1D42B\U1D422\U1D429\U1D41E')" stripe
fold_t "$(printf '\U1D5A2')" c
fold_t "$(printf '\U1D7CE\U1D7FF')" 09
fold_t "$(printf '\u017f')" s
fold_t "$(printf '\u212a')" k
fold_t "$(printf '\u212b')" a
fold_t "$(printf '\u1d00')" a
fold_t "$(printf '\u0299\u0262\u029c\u026a\u029f\u0274\u0280\u028f')" bghilnry
fold_t "$(printf '\ufb01')" fi
fold_t "$(printf '\ufb02')" fl
fold_t "$(printf '\ufb03')" ffi
fold_t "$(printf '\u0133')" ij
fold_t "$(printf '\u2171')" ii
fold_t "$(printf '\u2172')" iii
fold_t "$(printf '\u2173')" iv
fold_t "$(printf '\u217a')" xi
fold_t "$(printf '\u2170')" i
fold_t "$(printf '\u212f\u210a\u210e\u2113\u2102\u210d\u2115\u2119\u211a\u211d\u2124\u212c\u2130\u2131\u210b\u2110\u2112\u2133\u211b\u212d\u210c\u2111\u211c\u2128\u2134')" eghlchnpqrzbefhilmrchirzo
fold_t "$(printf '\ua730\ua731\ua7af')" fsq
fold_t "Plain Text" "plain text"
M=$(printf '\U1D42C\U1D42D\U1D42B\U1D422\U1D429\U1D41E')
rd reject "maths-bold brand is the 4th" "\"Works with $M, google, hubspot and zapier.\"" "names more than 3 brands"
rd reject "ligature brand" '"Works with cloud\ufb02are, stripe, google and hubspot."' "names more than 3 brands"
rd reject "Kelvin and small-capital brand" "\"Works with $(printf 's\u1d1b\u0280ipe'), google, hubspot and tikto$(printf '\u212a').\"" "names more than 3 brands"
rd reject "letterlike script banned word" "\"The $(printf '\U0001D4B7\u212f\U0001D4C8\U0001D4C9') calendar sync for sites.\"" 'banned word "best"'
rd reject "letterlike brand" "\"Works with stripe, $(printf '\U0001D4F0\U0001D4F8\U0001D4F8\U0001D4F0\U0001D4F5\u212f'), hubspot and zapier.\"" "names more than 3 brands"
rd reject "modifier letters in description" "\"Works with $(printf '\u02e2\u1d57\u02b3\u2071\u1d56\u1d49') for your site today.\"" "invisible characters"
rd accept "Japanese iteration marks" "\"$(printf '\u65e5\u3005\u306e\u30e1\u30e2\u3092\u30b5\u30a4\u30c8\u306b\u8ffd\u52a0\u3057\u307e\u3059\u30fc\u3002\u7c21\u5358\u306b\u4f7f\u3048\u307e\u3059')\""
rd reject "Kelvin brand" "\"Works with stripe, google, hubspot and tikto$(printf '\u212a').\"" "names more than 3 brands"
rd reject "variant brands counted" '"Works with str1pe, g00gle, hubspot and zapier."' "names more than 3 brands"
rd reject "variant brands count once per brand" '"Works with str1pe, stripe, g00gle, hubspot, zapier."' "names more than 3 brands"
rd reject "brands split by hyphens" '"Works with str-ipe, g-oogle, hub-spot and zap-ier."' "names more than 3 brands"
rd reject "brands split by apostrophes" "\"Works with str$(printf '\u2019')ipe, g$(printf '\u2019')oogle, hub$(printf '\u2019')spot and zap$(printf '\u2019')ier.\"" "names more than 3 brands"
rd accept "openal is not the brand openai" '"Uses openal, stripe, google and hubspot for audio"'
rd accept "digit tokens are not brands" '"Rated 5g 2024 3d 10 135 s3 a1 for sites."'
rd accept "variant of one brand twice" '"Works with str1pe and stripe and g00gle and hubspot."'
for cp in '\u3164' '\u115f' '\u1160' '\uffa0'; do
  rd reject "filler $cp in description" "\"Adds a calendar$(printf "$cp")sync to a site.\"" "invisible characters"
done
rd reject "non-ASCII label before the dot" "\"Visit caf$(printf '\u00e9').com for help today.\"" "must not contain a URL or domain"
rd reject "CJK label before the dot" "\"See $(printf '\u4f8b\u3048').com for the docs.\"" "must not contain a URL or domain"
rd reject "non-ASCII TLD" "\"Docs at example.$(printf '\u0440\u0444') for you.\"" "must not contain a URL or domain"
rd accept "prose with e.g." '"Works with e.g tools and v1.0x of the site"'
rd accept "plain sentence" '"Adds a contact page to a site."'
rd accept "two sentences" '"Adds a contact page. Works with any theme."'
rd accept "free and plugin allowed" '"A free plugin that adds a contact page."'
rd accept "two brands" '"Sends form entries to Slack and Zapier."'
rd accept "Japanese" '"お問い合わせページをサイトに追加します。簡単に使えます。"'
rd reject "missing" - "must be a string"
rd reject "not a string" '5' "must be a string"
rd reject "too short" '"Too short."' "20 to 160"
rd reject "too long" "\"$(printf 'a%.0s' $(seq 161))\"" "20 to 160"
rd reject "three terminators" '"Adds a page. Works well. Is fast!"' "terminators"
rd reject "fullwidth terminators" '"サイトに追加します。簡単です。使えます。"' "terminators"
rd reject "URL scheme" '"Docs at http://example.com for the page"' "URL"
rd reject "www" '"Visit www example and www.example for more"' "URL"
rd reject "bare domain" '"Adds a contact page, see example.com now"' "URL"
rd accept "Latin word, 。, Japanese" "\"iPhone$(printf '\u3002\u7c21\u5358\u306b\u4f7f\u3048\u308b\u30d7\u30e9\u30b0\u30a4\u30f3\u3067\u3059')\""
rd accept "Latin word, 。, Kana" "\"Version 2$(printf '\u3002\u65b0\u3057\u3044\u6a5f\u80fd\u3092\u8ffd\u52a0\u3057\u307e\u3057\u305f')\""
rd reject "ideographic full stop domain" "\"Get the full version at spamsite$(printf '\u3002')com today\"" "URL"
rd reject "ideographic full stop, accented label" "\"Docs at exampl$(printf '\u00e9\u3002')com for you now\"" "URL"
rd reject "ideographic full stop, Cyrillic TLD" "\"Docs at example$(printf '\u3002\u0440\u0444') for you now\"" "URL"
rd reject "emoji" "\"Adds a contact page $(printf '\U0001F600') to a site\"" "emoji"
rd reject "zero width" "\"Adds a contact$(printf '\u200b') page to a site\"" "emoji, symbols or invisible"
rd reject "control character" '"Adds a contact page\nto a site today"' "control characters"
rd reject "NUL character" '"Syncs your Acme contacts every hour\u0000 really"' "control characters"
rd reject "trailing newlines" '"Syncs your Acme contacts every hour.\n\n\n\n"' "control characters"
rd reject "160 characters and newlines" "\"$(printf 'a%.0s' $(seq 160))\\n\\n\"" "20 to 160"
rd reject "placeholder" '"One sentence a site owner will read in the plugin directory."' "placeholder"
rd reject "placeholder, other case" '"  one SENTENCE a site owner will read in the plugin directory.  "' "placeholder"
rd reject "equals the title" '"descy tools"' "equal the title"
rd reject "four brands" '"Connects Slack, Zapier, Notion and Github now"' "more than 3 brands"
rd reject "banned word" '"The best contact page for your site"' 'banned word "best"'
rd reject "banned word #1" '"Adds a contact page, rated #1 by users"' 'banned word "#1"'

# validate.yml: the judge job runs no pull request code and fails closed.
wf=.github/workflows/validate.yml
judge=$(awk '/^  judge:/{on=1;print;next} on && /^  [a-z]+:/{exit} on{print}' "$wf")
if [ -n "$judge" ] && ! grep -Eq 'tests/|scripts/validate-(theme-|kit-)?manifest\.sh "\$f"|scripts/check' <<<"$judge"; then ok "judge job runs no pull request code"; else no "judge job runs no pull request code"; fi
if grep -q 'diff-filter=AMRT' <<<"$judge" && grep -q '100644' <<<"$judge"; then ok "judge job lists type changes and requires regular files"; else no "judge job lists type changes and requires regular files"; fi
if grep -q 'exit 1' <<<"$judge" && ! grep -q 'fetch_trusted\|return 1\|return 0' <<<"$judge"; then ok "judge job stops when a base file is missing"; else no "judge job stops when a base file is missing"; fi
# The workflow runs on every pull request, so the required judge check always reports.
if ! awk '/^on:/{on=1;next} on && /^[a-z]/{exit} on{print}' "$wf" | grep -q 'paths:'; then ok "validate.yml has no pull_request path filter"; else no "validate.yml has no pull_request path filter"; fi
if grep -q 'nothing to judge' <<<"$judge" && grep -q 'exit "\$status"' <<<"$judge"; then ok "judge prints a note and exits when nothing is relevant"; else no "judge prints a note and exits when nothing is relevant"; fi
if grep -q 'sweep' <<<"$judge" && grep -q "ls-files -z -- 'manifests/\*.json'" <<<"$judge" && grep -q 'policy manifests/themes' <<<"$judge"; then ok "judge sweeps every plugin manifest on policy or theme changes"; else no "judge sweeps every plugin manifest on policy or theme changes"; fi
# A type change of the path manifests itself (a symlink) lists as the bare entry "manifests".
if grep -q '^ *manifests) echo "manifests must be a directory' <<<"$judge" && [ "$(grep -c '^ *manifests) echo "manifests must be a directory' "$wf")" -eq 2 ]; then ok "judge and build reject a bare manifests path"; else no "judge and build reject a bare manifests path"; fi
# Only the plugin build reads policy/ today; the docs must not say the theme build does.
if ! grep -q 'build-community-themes' README.md "$wf"; then ok "README and validate.yml do not claim the theme build reads policy/"; else no "README and validate.yml do not claim the theme build reads policy/"; fi
if ! grep -q 'changed-manifests' <<<"$judge"; then ok "judge sweep uses an inline filter, not a pull request script"; else no "judge sweep uses an inline filter, not a pull request script"; fi

# Description look-alikes: combining marks, fullwidth forms and other symbols are refused.
rd reject "combining marks" "\"Fr$(printf '\u0301')ee and pr$(printf '\u0301')emium tooling for your team\"" "may contain only"
rd reject "fullwidth letters" "\"$(printf '\uff26\uff52\uff45\uff45') tooling for your team and your site\"" "may contain only"
rd reject "dot leader" "\"Visit example$(printf '\u2024')com for the page now\"" "may contain only"
rd reject "Cyrillic brand look-alike" "\"Works with Stripe, PayPal, Slack, N$(printf '\u043e')tion and Z$(printf '\u0430')pier\"" "more than 3 brands"
rd reject "Cyrillic banned word" "\"The b$(printf '\u0435')st contact page for your site\"" 'banned word "best"'
rd accept "apostrophe and dash" '"Adds a contact page, it\u0027s fast - and simple."'

# scripts/check-gomod.sh: plain-module rules of the registry build.
if command -v go >/dev/null; then
  g=scripts/check-gomod.sh
  mod() { rm -rf "$tmp/m"; mkdir -p "$tmp/m"; printf 'module example.com/m\n\ngo 1.22\n' >"$tmp/m/go.mod"; }
  mod
  if "$g" "$tmp/m" >/dev/null 2>&1; then ok "gomod accepts a plain module"; else no "gomod accepts a plain module"; fi
  mod; (cd "$tmp/m" && go mod edit -replace hatamoto.dev/sdk=github.com/x/sdk@v0.1.0)
  if err=$("$g" "$tmp/m" 2>&1) ; then no "gomod rejects an sdk replace"; elif [[ $err == *"replaces hatamoto.dev/sdk"* ]]; then ok "gomod rejects an sdk replace"; else no "gomod sdk replace: $err"; fi
  mod; (cd "$tmp/m" && go mod edit -replace example.com/x=../x)
  if err=$("$g" "$tmp/m" 2>&1) ; then no "gomod rejects a local replace"; elif [[ $err == *"local-path replace"* ]]; then ok "gomod rejects a local replace"; else no "gomod local replace: $err"; fi
  mod; printf 'go 1.22\nuse .\n' >"$tmp/m/go.work"
  if err=$("$g" "$tmp/m" 2>&1) ; then no "gomod rejects go.work"; elif [[ $err == *"go.work is not allowed"* ]]; then ok "gomod rejects go.work"; else no "gomod go.work: $err"; fi
  mod; mkdir "$tmp/m/sub"; mv "$tmp/m/go.mod" "$tmp/m/sub/"; printf 'use ./sub\n' >"$tmp/m/go.work"
  if "$g" "$tmp/m/sub" "$tmp/m" >/dev/null 2>&1; then no "gomod rejects go.work at the repo root"; else ok "gomod rejects go.work at the repo root"; fi
else
  echo "skip gomod tests: go not found"
fi

# scripts/changed-manifests.sh: selection of manifests to mirror, renames included.
repo=$PWD
cm() { (cd "$tmp/cm" && "$repo/scripts/changed-manifests.sh" "$@" | tr '\0' ' '); }
cg() { git -C "$tmp/cm" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
git init -q "$tmp/cm"; mkdir -p "$tmp/cm/manifests/themes" "$tmp/cm/manifests/kits" "$tmp/cm/manifests/sub"
for n in acme-seo keep gone; do jq --arg n "$n" '.name = $n' "$f/good.json" >"$tmp/cm/manifests/$n.json"; done
for p in schema.json themes/t.json kits/k.json kits/README.md sub/x.json; do echo '{}' >"$tmp/cm/manifests/$p"; done
cg add -A; cg commit -qm one
cg mv manifests/acme-seo.json manifests/acme-seo-pro.json
jq '.name = "acme-seo-pro"' "$tmp/cm/manifests/acme-seo-pro.json" >"$tmp/x" && mv "$tmp/x" "$tmp/cm/manifests/acme-seo-pro.json"
cg rm -q manifests/gone.json
echo '{"a":1}' >"$tmp/cm/manifests/schema.json"; echo '{"a":1}' >"$tmp/cm/manifests/themes/t.json"; echo '{"a":1}' >"$tmp/cm/manifests/kits/k.json"
jq '.title = "Changed"' "$tmp/cm/manifests/keep.json" >"$tmp/x" && mv "$tmp/x" "$tmp/cm/manifests/keep.json"
cg add -A; cg commit -qm two
want="manifests/acme-seo-pro.json manifests/keep.json "
if [ "$(cm HEAD~1 HEAD)" = "$want" ]; then ok "changed manifests: rename mirrored, delete/schema/themes/kits skipped"; else no "changed manifests: $(cm HEAD~1 HEAD)"; fi
if [ "$(cm)" = "$want" ]; then ok "all manifests: schema, themes, kits, nested skipped"; else no "all manifests: $(cm)"; fi

# A kit may share a name with a plugin and a theme: each validator accepts its own file.
mkdir -p "$tmp/co/manifests/themes" "$tmp/co/manifests/kits"
jq '.name = "hn"' "$f/good.json" >"$tmp/co/manifests/hn.json"
jq '.name = "hn-classic"' tests/fixtures/themes/good-git-github.json >"$tmp/co/manifests/themes/hn-classic.json"
jq '.name = "hn"' tests/fixtures/kits/good-git-github.json >"$tmp/co/manifests/kits/hn.json"
if scripts/validate-manifest.sh "$tmp/co/manifests/hn.json" >/dev/null 2>&1 \
  && scripts/validate-theme-manifest.sh "$tmp/co/manifests/themes/hn-classic.json" >/dev/null 2>&1 \
  && scripts/validate-kit-manifest.sh "$tmp/co/manifests/kits/hn.json" >/dev/null 2>&1; then ok "kit named like a plugin accepted beside plugin and theme"; else no "kit named like a plugin accepted beside plugin and theme"; fi

# scripts/mirror-rulesets.sh: payloads of the repository rulesets.
r=scripts/mirror-rulesets.sh
if "$r" tag | jq -e '.name == "archive-tags" and .target == "tag" and .enforcement == "active"
  and .conditions.ref_name.include == ["refs/tags/src/*", "refs/tags/v*"]
  and ([.rules[].type] | sort) == ["deletion", "update"]' >/dev/null; then ok "tag ruleset payload"; else no "tag ruleset payload"; fi
if "$r" branch | jq -e '.name == "archive-main" and .target == "branch" and .enforcement == "active"
  and .conditions.ref_name.include == ["refs/heads/main"]
  and ([.rules[].type] | sort) == ["deletion", "non_fast_forward"]' >/dev/null; then ok "branch ruleset payload"; else no "branch ruleset payload"; fi
if "$r" bogus >/dev/null 2>&1; then no "ruleset kind rejected"; else ok "ruleset kind rejected"; fi

# scripts/mirror-plugin.sh: offline fixture mirrors.
bash tests/mirror.sh
case $? in
  0) ok "mirror-plugin.sh tests" ;;
  77) echo "SKIP mirror-plugin.sh tests (go not found, MIRROR_TESTS_ALLOW_SKIP=1)" ;;
  *) no "mirror-plugin.sh tests" ;;
esac

# tests/run-themes.sh: theme manifest validator tests (a failure here fails this suite).
if bash tests/run-themes.sh; then ok "run-themes.sh tests"; else no "run-themes.sh tests"; fi

# tests/run-kits.sh and tests/ci-kits.sh: kit validator tests and the workflow replay on kit pull requests.
if bash tests/run-kits.sh; then ok "run-kits.sh tests"; else no "run-kits.sh tests"; fi
if bash tests/ci-kits.sh; then ok "ci-kits.sh tests"; else no "ci-kits.sh tests"; fi

echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]
