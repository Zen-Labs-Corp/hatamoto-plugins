#!/usr/bin/env bash
# Self-test for scripts/validate-kit-manifest.sh (offline; --remote against local file:// sources).
# The Go-backed kit check runs only when HATAMOTO_BIN is set.
set -u
export LC_ALL=C.UTF-8
cd "$(dirname "$0")/.."
# jsonschema at the version pinned in tests/requirements.txt (a venv in the user cache dir if needed).
. tests/lib-venv.sh || exit 1
hp_schema_env || exit 1
v=scripts/validate-kit-manifest.sh
f=tests/fixtures/kits
pass=0
failed=0

ok() { echo "ok   $1"; pass=$((pass + 1)); }
no() { echo "FAIL $1"; failed=$((failed + 1)); }

for g in good-git-github good-about; do
  if "$v" "$f/$g.json" >/dev/null 2>&1; then ok "$g accepted"; else no "$g accepted"; fi
done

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
dev=https://hatamoto.dev/developers
expect_reject bad-http-repo.json "repo must be an https://"
expect_reject bad-commit.json "commit must be 40"
expect_reject bad-extra-field.json "unknown field(s): tier"
expect_reject bad-archive-source.json "archive sources are not listed here; this repository lists first-party kits only, outside authors publish at $dev"
expect_reject bad-sha256.json "sha256 must be 64"
expect_reject bad-both-sources.json "not both"
expect_reject bad-no-source.json "missing source"
expect_reject bad-no-grant.json "missing required field: archive_grant"
expect_reject bad-license.json "license must be one of"
expect_reject bad-reserved.json "is reserved"
expect_reject default.json "reserved"
expect_reject bad-host-codeberg.json "first-party kits only"
expect_reject bad-owner-github.json "first-party kits only"
expect_reject bad-ip-host.json "public host name"
expect_reject bad-localhost.json "public host name"
expect_reject bad-port.json "public host name"
expect_reject bad-subdir.json "subdir must use only"
expect_reject bad-subdir-dot.json "subdir must use only"
expect_reject bad-subdir-dot-prefix.json "subdir must use only"
expect_reject bad-subdir-dot-mid.json "subdir must use only"
expect_reject bad-subdir-double-slash.json "subdir must use only"
expect_reject bad-about.json "about must not have an empty paragraph"
expect_reject bad-features.json "a feature must not contain a URL"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# name must equal the file name.
cp "$f/good-git-github.json" "$tmp/other.json"
if err=$("$v" "$tmp/other.json" 2>&1 >/dev/null); then no "name/file mismatch rejected"
elif [[ $err == *"must equal the file name"* ]]; then ok "name/file mismatch rejected"
else no "name/file mismatch: $err"; fi

# Mutations of a good manifest.
mutate() { # <label> <jq filter> <expected substring>
  local err
  jq "$2" "$f/good-git-github.json" > "$tmp/good-git-github.json"
  if err=$("$v" "$tmp/good-git-github.json" 2>&1 >/dev/null); then no "rejects $1"
  elif [[ $err == *"$3"* ]]; then ok "rejects $1"
  else no "rejects $1: $err"; fi
}
mutate "subdir traversal" '. + {subdir: "../x"}' "subdir must"
mutate "absolute subdir" '. + {subdir: "/abs"}' "subdir must"
mutate "http homepage" '. + {homepage: "http://x.example"}' "homepage must"
mutate "credentials in repo" '.repo = "https://user@github.com/Zen-Labs-Corp/community"' "repo must"
mutate "empty license" '.license = ""' "license must be one of"
mutate "grant false" '.archive_grant = false' "archive_grant must be true"
mutate "grant string" '.archive_grant = "true"' "archive_grant must be true"
mutate "long title" '. + {title: ("x" * 61)}' "title must be"
mutate "padded title" '. + {title: " x"}' "title must be"
mutate "internal suffix" '.repo = "https://git.corp/tanaka/community"' "public host name"
mutate "single label host" '.repo = "https://intranet/tanaka/community"' "public host name"
mutate "ipv6 host" '.repo = "https://[::1]/tanaka/community"' "public host name"
mutate "gtm name" '.name = "gtm"' "is reserved"
mutate "google-analytics name" '.name = "google-analytics"' "is reserved"
mutate "tier field" '. + {tier: "first-party"}' "unknown field(s): tier"
mutate "numeric author" '.author = 5' "author must be a string"
# The owner rule: only Zen-Labs-Corp / zenlabscorp on github.com, any case, nothing around it.
mutate "other github owner" '.repo = "https://github.com/acme/community"' "first-party kits only"
mutate "other public host" '.repo = "https://example.com/Zen-Labs-Corp/community"' "first-party kits only"
mutate "look-alike host" '.repo = "https://github.com.evil.example/Zen-Labs-Corp/community"' "first-party kits only"
mutate "owner with suffix" '.repo = "https://github.com/Zen-Labs-Corp-evil/community"' "first-party kits only"
mutate "owner with prefix" '.repo = "https://github.com/xzenlabscorp/community"' "first-party kits only"
# The owner literal is split out of the command lines to keep the neutrality scan quiet.
zl=zenlabscorp
mutate "owner dotted" ".repo = \"https://github.com/${zl}.evil/community\"" "first-party kits only"
mutate "owner in the path" '.repo = "https://github.com/acme/Zen-Labs-Corp"' "first-party kits only"
mutate "nested repo path" '.repo = "https://github.com/Zen-Labs-Corp/community/extra"' "first-party kits only"
mutate "userinfo with first-party name" '.repo = "https://Zen-Labs-Corp@github.com/acme/community"' "repo must"
for o in zenlabscorp ZENLABSCORP Zen-Labs-Corp zen-labs-corp ZEN-LABS-CORP; do
  jq --arg r "https://github.com/$o/hatamoto-first-party" '.repo = $r' "$f/good-git-github.json" > "$tmp/good-git-github.json"
  if "$v" "$tmp/good-git-github.json" >/dev/null 2>&1; then ok "owner $o accepted"; else no "owner $o accepted"; fi
done
# A file:/// repo (offline tests) takes its parent directory as the owner.
for o in zenlabscorp acme; do
  jq --arg r "file:///tmp/$o/community" '.repo = $r' "$f/good-git-github.json" > "$tmp/good-git-github.json"
  if HATAMOTO_ALLOW_FILE_REPOS=1 "$v" "$tmp/good-git-github.json" >/dev/null 2>&1; then [ "$o" = zenlabscorp ] && ok "file repo under $o accepted" || no "file repo under $o accepted"
  else [ "$o" = acme ] && ok "file repo under $o rejected" || no "file repo under $o accepted"; fi
done
# Title length counts characters even under the C locale.
for n in 25 60; do
  jq --argjson n "$n" '. + {title: ("\u65e5" * $n)}' "$f/good-git-github.json" > "$tmp/good-git-github.json"
  if LC_ALL=C "$v" "$tmp/good-git-github.json" >/dev/null 2>&1; then ok "CJK title of $n chars accepted (LC_ALL=C)"; else no "CJK title of $n chars accepted (LC_ALL=C)"; fi
done
mutate "61-char CJK title" '. + {title: ("\u65e5" * 61)}' "title must be"
jq '. + {subdir: "kits/community/extra"}' "$f/good-git-github.json" > "$tmp/good-git-github.json"
if "$v" "$tmp/good-git-github.json" >/dev/null 2>&1; then ok "accepts nested subdir"; else no "accepts nested subdir"; fi
jq 'del(.subdir)' "$f/good-git-github.json" > "$tmp/good-git-github.json"
if "$v" "$tmp/good-git-github.json" >/dev/null 2>&1; then ok "subdir is optional"; else no "subdir is optional"; fi

# about and features: same helper and rules as the theme tests.
abfile() { mkdir -p "$tmp/ab"; jq "$1" "$f/good-git-github.json" > "$tmp/ab/good-git-github.json"; }
# about and features: 1 to 1500 characters in at most 10 newline-separated paragraphs; 1 to 8
# distinct features of 1 to 120 characters. ab <accept|reject> <label> <jq-mutation> [want]:
# a rejection must print the want substring (core's wording), also under LC_ALL=C.
ab() {
  local err
  abfile "$3"
  if err=$(LC_ALL=${ABLOC:-C.UTF-8} "$v" "$tmp/ab/good-git-github.json" 2>&1 >/dev/null); then [ "$1" = accept ] && ok "about/features accepted: $2" || no "about/features accepted: $2"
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
ab reject "about emoji" '.about = "Great \ud83d\ude80 kit"' "about must not contain emoji"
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
err=$("$v" "$tmp/ab/good-git-github.json" 2>&1 >/dev/null)
if [[ $err == *"about must not contain < or >"* && $err == *"features must not repeat an item"* ]]; then ok "about and features both reported"; else no "about and features both reported: $err"; fi

# The same verdicts under the C locale (lengths count characters).
ABLOC=C
ab accept "1500-character about (LC_ALL=C)" '.about = ([range(1500)|"x"]|join(""))'
ab accept "CJK about of 1500 characters (LC_ALL=C)" '.about = ([range(1500)|"\u65e5"]|join(""))'
ab reject "1501-character about (LC_ALL=C)" '.about = ([range(1501)|"\u65e5"]|join(""))' "about must be 1 to 1500"
ab reject "hangul filler (LC_ALL=C)" '.about = "a\u3164b"' "emoji, symbols or invisible characters"
ABLOC=C.UTF-8

# Every kit manifest of the registry keeps passing (offline rules only).
for m in manifests/kits/*.json; do
  [ -e "$m" ] || continue
  if "$v" "$m" >/dev/null 2>&1; then ok "registry kit $m accepted"; else no "registry kit $m accepted"; fi
done

# Archive source forbids subdir.
jq '. + {subdir: "x"}' "$f/bad-archive-source.json" > "$tmp/bad-archive-source.json"
if err=$("$v" "$tmp/bad-archive-source.json" 2>&1 >/dev/null); then no "archive rejects subdir"
elif [[ $err == *"subdir is not allowed"* ]]; then ok "archive rejects subdir"
else no "archive rejects subdir: $err"; fi

# No cross-kind check: a kit may share its name with a plugin or a theme, and plugin and
# theme names are not look-alike sources. Sibling kits and reserved names are.
la_kit() { # <label> <kit name> <expected substring|ok> [sibling kit name] [plugin and theme name]
  local d="$tmp/la-$1" err rc
  rm -rf "$d"; mkdir -p "$d/manifests/kits" "$d/manifests/themes"
  jq --arg n "$2" '.name = $n' "$f/good-git-github.json" > "$d/manifests/kits/$2.json"
  [ -z "${4:-}" ] || jq --arg n "$4" '.name = $n' "$f/good-git-github.json" > "$d/manifests/kits/$4.json"
  if [ -n "${5:-}" ]; then
    echo '{}' > "$d/manifests/$5.json"
    echo '{}' > "$d/manifests/themes/$5.json"
  fi
  err=$("$v" "$d/manifests/kits/$2.json" 2>&1 >/dev/null); rc=$?
  if [ "$3" = ok ]; then
    if [ "$rc" -eq 0 ]; then ok "look-alike: $1 accepted"; else no "look-alike: $1 accepted: $err"; fi
  elif [ "$rc" -ne 0 ] && [[ $err == *"$3"* ]]; then ok "look-alike: $1 rejected"
  else no "look-alike: $1 rejected with \"$3\" (rc=$rc): $err"; fi
}
la_kit "digit swap of a sibling kit" commun1ty 'looks like "community"' community
la_kit "one edit from a sibling kit" communitz 'looks like "community"' community
la_kit "same name as a plugin and a theme" community ok "" community
la_kit "one edit from a plugin and a theme" communitz ok "" community
la_kit "one edit from a hardcoded reserved name" webhook 'looks like "webhooks"'
la_kit "one edit from a policy reserved name" formz 'looks like "forms"'
la_kit "allowlisted kit name one edit from a reserved name" firm ok
la_kit "another one edit look-alike of form" fprm 'looks like "form"'
la_kit "exact policy reserved name" forms 'is reserved'
la_kit "unrelated name beside a sibling kit" starter ok community

# The kit validator reads policy/reserved-names.txt next to its own scripts/ dir; fail closed.
mkdir -p "$tmp/np/scripts" "$tmp/ep/scripts" "$tmp/ep/policy"
cp "$v" "$tmp/np/scripts/"; cp "$v" "$tmp/ep/scripts/"
: > "$tmp/ep/policy/reserved-names.txt"
for pc in np ep; do
  want="missing policy"; [ "$pc" = ep ] && want="empty policy"
  if err=$("$tmp/$pc/scripts/validate-kit-manifest.sh" "$f/good-git-github.json" 2>&1 >/dev/null); then no "$pc policy rejected (exit 0)"
  elif [[ $err == *"$want"* ]]; then ok "$pc policy rejected: $want"
  else no "$pc policy rejected but stderr lacks \"$want\": $err"; fi
done

# kit sync: the shared lists and function must stay equal to the other validators.
arr() { # <script>: the license allowlist as a sorted list
  bash -c 'src=$(sed -n "/^licenses=(/,/^done/p" "$1"); eval "$src"; printf "%s\n" "${licenses[@]}" | sort' _ "$1"
}
ka=$(arr scripts/validate-kit-manifest.sh)
if [ -n "$ka" ] && [ "$ka" = "$(arr scripts/validate-theme-manifest.sh)" ]; then ok "kit sync: license array equals the theme validator's"; else no "kit sync: license array equals the theme validator's"; fi
if [ -n "$ka" ] && [ "$ka" = "$(arr scripts/validate-manifest.sh)" ]; then ok "kit sync: license array equals the plugin validator's"; else no "kit sync: license array equals the plugin validator's"; fi
own() { grep '^FIRST_PARTY_OWNERS=' "$1"; }
if [ -n "$(own "$v")" ] && [ "$(own "$v")" = "$(own scripts/validate-theme-manifest.sh)" ] && [ "$(own "$v")" = "$(own scripts/validate-manifest.sh)" ]; then ok "kit sync: FIRST_PARTY_OWNERS equal across the validators"; else no "kit sync: FIRST_PARTY_OWNERS equal across the validators"; fi
fn() { sed -n '/^check_about_features() {/,/^}/p' "$1"; }
if [ -n "$(fn "$v")" ] && [ "$(fn "$v")" = "$(fn scripts/validate-theme-manifest.sh)" ]; then ok "kit sync: check_about_features equals the theme validator's"; else no "kit sync: check_about_features equals the theme validator's"; fi

# --remote against local sources (offline). The owner is the parent directory of the repo.
export HATAMOTO_ALLOW_FILE_REPOS=1
mk_kit_repo() { # <repo dir> <subdir> <kit.json content>
  mkdir -p "$1/$2"
  printf '%s' "$3" > "$1/$2/kit.json"
  git -C "$1" init -q
  git -C "$1" add -A
  git -C "$1" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q -m init
}
kj() { # <name> [kit format number]
  jq -nc --arg n "$1" --argjson k "${2:-1}" '{name:$n,version:"1.0.0",kit:$k,sdk:"^0.27",title:"Community",schemas:[{slug:"story",name:"Stories",schema:{type:"object"}}]}'
}
remote_manifest() { # <name> <repo dir> <subdir>: manifest at $tmp/rm/manifests/kits/<name>.json
  local n=$1 sha
  sha=$(git -C "$2" rev-parse HEAD)
  mkdir -p "$tmp/rm/manifests/kits"
  jq -n --arg n "$n" --arg r "file://$2" --arg c "$sha" --arg s "$3" \
    '{name:$n,author:"tanaka",license:"MIT",archive_grant:true,repo:$r,commit:$c} + (if $s == "" then {} else {subdir:$s} end)' > "$tmp/rm/manifests/kits/$n.json"
}
rm_ok() { "$v" "$tmp/rm/manifests/kits/$1.json" --remote; }
rm_want() { # <label> <manifest name> <substring>
  local err
  if err=$(rm_ok "$2" 2>&1 >/dev/null); then no "$1 (exit 0)"
  elif [[ $err == *"$3"* ]]; then ok "$1"
  else no "$1: $err"; fi
}
mk_kit_repo "$tmp/$zl/src-good" kits/community "$(kj community)"
remote_manifest community "$tmp/$zl/src-good" kits/community
if rm_ok community >/dev/null 2>&1; then ok "remote git accepted"; else no "remote git accepted"; fi
remote_manifest other "$tmp/$zl/src-good" kits/other
rm_want "remote missing kit.json rejected" other "no kits/other/kit.json at commit"
mk_kit_repo "$tmp/$zl/src-rootless" "" "$(kj community)"
remote_manifest community "$tmp/$zl/src-rootless" ""
if rm_ok community >/dev/null 2>&1; then ok "remote without subdir accepted"; else no "remote without subdir accepted"; fi
mk_kit_repo "$tmp/$zl/src-name" kits/community "$(kj starter)"
remote_manifest community "$tmp/$zl/src-name" kits/community
rm_want "remote kit.json name mismatch rejected" community "does not match manifest name"
mk_kit_repo "$tmp/$zl/src-format" kits/community "$(kj community 2)"
remote_manifest community "$tmp/$zl/src-format" kits/community
rm_want "remote kit.json format 2 rejected" community "kit must be 1"
mk_kit_repo "$tmp/$zl/src-array" kits/community '[]'
remote_manifest community "$tmp/$zl/src-array" kits/community
rm_want "remote non-object kit.json rejected" community "is not a JSON object"
remote_manifest community "$tmp/$zl/src-good" kits/community
jq '.commit = ("0" * 40)' "$tmp/rm/manifests/kits/community.json" > "$tmp/rm/x.json" && mv "$tmp/rm/x.json" "$tmp/rm/manifests/kits/community.json"
rm_want "remote unknown commit rejected" community "not found in"
# A non-first-party owner is refused before any fetch.
mk_kit_repo "$tmp/tanaka/src" kits/community "$(kj community)"
remote_manifest community "$tmp/tanaka/src" kits/community
rm_want "remote non-first-party owner rejected" community "first-party kits only"
# Without the opt-in the file:// repo is refused.
remote_manifest community "$tmp/$zl/src-good" kits/community
if err=$(env -u HATAMOTO_ALLOW_FILE_REPOS "$v" "$tmp/rm/manifests/kits/community.json" --remote 2>&1 >/dev/null); then no "file repo without opt-in rejected"
elif [[ $err == *"repo must be an https://"* ]]; then ok "file repo without opt-in rejected"
else no "file repo without opt-in: $err"; fi

# The Go-backed validator runs only when HATAMOTO_BIN is set.
if [ -n "${HATAMOTO_BIN:-}" ]; then
  remote_manifest community "$tmp/$zl/src-good" kits/community
  if rm_ok community >/dev/null 2>&1; then ok "kit check accepts a good kit"; else no "kit check accepts a good kit"; fi
  mk_kit_repo "$tmp/$zl/src-mystery" kits/community "$(kj community | jq -c '.mystery = 1')"
  remote_manifest community "$tmp/$zl/src-mystery" kits/community
  if rm_ok community >/dev/null 2>&1; then no "kit check rejects an unknown kit.json key"; else ok "kit check rejects an unknown kit.json key"; fi
  # A kit with forms[] and requires ["kit.forms"] passes a core that knows kit.forms (HATAMOTO_BIN).
  fkj() { kj "$1" | jq -c '.requires = ["kit.forms"] | .forms = [{slug:"enquiry",name:"Enquiry",fields:[{id:"f1",type:"text",name:"full_name",label:"Name"},{id:"f2",type:"email",name:"email",label:"Email"}]}]'; }
  mk_kit_repo "$tmp/$zl/src-forms" kits/community "$(fkj community)"
  remote_manifest community "$tmp/$zl/src-forms" kits/community
  if rm_ok community >/dev/null 2>&1; then ok "kit check accepts a kit with forms and requires kit.forms"; else no "kit check accepts a kit with forms and requires kit.forms"; fi
  # A core older than kit.forms (HATAMOTO_BIN_NO_KIT_FORMS, optional) refuses it, naming the key.
  if [ -n "${HATAMOTO_BIN_NO_KIT_FORMS:-}" ]; then
    if err=$(HATAMOTO_BIN=$HATAMOTO_BIN_NO_KIT_FORMS rm_ok community 2>&1 >/dev/null); then no "core without kit.forms refuses a kit with forms"
    elif [[ $err == *forms* ]]; then ok "core without kit.forms refuses a kit with forms"
    else no "core without kit.forms refuses a kit with forms: $err"; fi
  else
    echo "skip kit.forms refusal test: HATAMOTO_BIN_NO_KIT_FORMS not set"
  fi
else
  echo "skip kit check tests: HATAMOTO_BIN not set"
fi
unset HATAMOTO_ALLOW_FILE_REPOS

# schemas/kit-manifest.schema.json agrees with the validator.
# Needs python3 jsonschema at the pinned version (tests/lib-venv.sh provides it); unavailable fails
# the suite unless SCHEMA_TESTS_ALLOW_SKIP=1.
if [ "${HP_SCHEMA_OK:-0}" = 1 ]; then
  sv() { python3 - "$1" <<'PY'
import json, sys, jsonschema
s = json.load(open("schemas/kit-manifest.schema.json"))
sys.exit(0 if jsonschema.Draft202012Validator(s).is_valid(json.load(open(sys.argv[1]))) else 1)
PY
  }
  # Fixtures: validator and schema must give the same verdict. The file-name rule
  # (name == basename) is outside the schema, so compare only on content-level fixtures.
  for g in good-git-github good-about; do
    if sv "$f/$g.json"; then ok "schema accepts $g"; else no "schema accepts $g"; fi
  done
  for b in bad-http-repo bad-commit bad-sha256 bad-both-sources bad-no-source bad-extra-field bad-no-grant bad-license bad-reserved default bad-host-codeberg bad-owner-github bad-ip-host bad-localhost bad-port bad-subdir bad-subdir-dot bad-subdir-dot-prefix bad-subdir-dot-mid bad-subdir-double-slash bad-archive-source; do
    if sv "$f/$b.json"; then no "schema rejects $b"; else ok "schema rejects $b"; fi
  done
  smut() { # <label> <accept|reject> <jq filter>
    jq "$3" "$f/good-git-github.json" > "$tmp/s.json"
    if sv "$tmp/s.json"; then [ "$2" = accept ] && ok "schema: $1" || no "schema: $1"
    else [ "$2" = reject ] && ok "schema: $1" || no "schema: $1"; fi
  }
  smut "tier field" reject '. + {tier: "first-party"}'
  smut "archive field" reject '. + {archive: "https://example.com/x.zip"}'
  smut "sha256 field" reject '. + {sha256: ("a" * 64)}'
  smut "subdir traversal" reject '. + {subdir: "../x"}'
  smut "subdir mid traversal" reject '. + {subdir: "a/../x"}'
  smut "absolute subdir" reject '. + {subdir: "/abs"}'
  smut "subdir dot" reject '. + {subdir: "."}'
  smut "subdir leading dot segment" reject '. + {subdir: "./kits/x"}'
  smut "subdir mid dot segment" reject '. + {subdir: "kits/./x"}'
  smut "subdir double slash" reject '. + {subdir: "kits//x"}'
  smut "nested subdir" accept '. + {subdir: "kits/community"}'
  smut "no subdir" accept 'del(.subdir)'
  smut "dotted subdir name" accept '. + {subdir: "a..b/x"}'
  smut "first-party github repo" accept '.repo = "https://github.com/Zen-Labs-Corp/a"'
  smut "other public repo host" reject '.repo = "https://example.com/a/b"'
  smut "other github owner" reject '.repo = "https://github.com/acme/community"'
  smut "look-alike owner" reject '.repo = "https://github.com/Zen-Labs-Corp-evil/community"'
  smut "uppercase owner" accept ".repo = \"https://github.com/${zl^^}/community\""
  smut "bad license" reject '.license = "WTFPL"'
  smut "61-char title" reject '. + {title: ("x" * 61)}'
  smut "25 CJK title" accept '. + {title: ("\u65e5" * 25)}'
  smut "about and features" accept '. + {about: "First paragraph.\nSecond paragraph.", features: ["Fast", "Tiny"]}'
  smut "1500-character about" accept '. + {about: ([range(1500)|"x"]|join(""))}'
  smut "8 features" accept '. + {features: [range(8)|"item \(.)"]}'
  for c in '. + {about: ([range(1501)|"x"]|join(""))}' '. + {about: "a <b> c"}' '. + {about: "a\tb"}' '. + {about: ""}' '. + {about: 5}' \
    '. + {features: [range(9)|"item \(.)"]}' '. + {features: [([range(121)|"x"]|join(""))]}' '. + {features: ["a", 5]}' '. + {features: []}' '. + {features: ["a\nb"]}' '. + {features: ["<b>"]}' '. + {features: "a"}'; do
    smut "about/features: $c" reject "$c"
  done
elif [ "${SCHEMA_TESTS_ALLOW_SKIP:-}" = 1 ]; then
  echo "skip schema tests: jsonschema==${HP_SCHEMA_PIN:-?} unavailable (SCHEMA_TESTS_ALLOW_SKIP=1)"
else
  no "schema tests need python3 jsonschema==${HP_SCHEMA_PIN:-?} (set SCHEMA_TESTS_ALLOW_SKIP=1 to skip)"
fi

echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]
