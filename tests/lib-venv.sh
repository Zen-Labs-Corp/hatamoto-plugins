# tests/lib-venv.sh: sourced (not executed) by tests/run.sh, tests/run-themes.sh and tests/run-kits.sh
# after they cd to the repository root. Puts a python3 with the jsonschema version pinned in
# tests/requirements.txt first on PATH, creating a venv in the user cache directory when needed.
# Never exits: hp_schema_env returns 0 (ready, or skipping is allowed) or 1 (message printed).
# Callers do: hp_schema_env || exit 1
# Exports HP_SCHEMA_OK (1 = pinned jsonschema available, 0 = skipped) and HP_SCHEMA_PIN.

hp_has_pin() { # <python> <version>
  "$1" - "$2" <<'PY' >/dev/null 2>&1
import sys
from importlib.metadata import version
sys.exit(0 if version("jsonschema") == sys.argv[1] else 1)
PY
}

hp_schema_fail() { # <reason>: one message; returns 0 only when skipping is allowed
  if [ "${SCHEMA_TESTS_ALLOW_SKIP:-}" = 1 ]; then
    echo "tests: jsonschema==${HP_SCHEMA_PIN:-?} unavailable ($1); skipping the schema parity tests (SCHEMA_TESTS_ALLOW_SKIP=1)" >&2
    return 0
  fi
  echo "tests: jsonschema==${HP_SCHEMA_PIN:-?} is required and could not be installed ($1)." >&2
  echo "       Install it yourself, or set SCHEMA_TESTS_ALLOW_SKIP=1 to skip the schema parity tests." >&2
  return 1
}

hp_tail() { sed 's/^/         /' "$1" | tail -n 5 >&2; }

# Builds the venv in a temp dir next to <venv>, then renames it into place, so parallel first runs
# never touch each other's venv. A run that loses the race uses the winner's venv.
hp_make_venv() { # <venv> <pin>: returns 0 when <venv> has the pin (message printed otherwise)
  local venv=$1 pin=$2 tmp log
  mkdir -p "${venv%/*}" 2>/dev/null && tmp=$(mktemp -d "$venv.tmp.XXXXXX" 2>/dev/null) \
    || { hp_schema_fail "cannot create a directory next to $venv"; return; }
  log=$tmp/log
  if ! python3 -m venv "$tmp/v" >"$log" 2>&1; then
    echo "tests: 'python3 -m venv' failed:" >&2; hp_tail "$log"; rm -rf "$tmp"
    hp_schema_fail "venv creation failed; on Debian/Ubuntu install the python3-venv package"; return
  fi
  if ! "$tmp/v/bin/python3" -m pip install -q --disable-pip-version-check "jsonschema==$pin" >"$log" 2>&1; then
    echo "tests: pip install jsonschema==$pin failed:" >&2; hp_tail "$log"; rm -rf "$tmp"
    hp_schema_fail "pip install failed"; return
  fi
  if ! hp_has_pin "$tmp/v/bin/python3" "$pin"; then rm -rf "$tmp"; hp_schema_fail "installed jsonschema is not $pin"; return; fi
  [ -e "$venv" ] && ! hp_has_pin "$venv/bin/python3" "$pin" && mv "$venv" "$tmp/stale" 2>/dev/null
  if [ ! -e "$venv" ]; then mv -T "$tmp/v" "$venv" 2>/dev/null || mv "$tmp/v" "$venv" 2>/dev/null; fi
  rm -rf "$tmp"
  hp_has_pin "$venv/bin/python3" "$pin" || { hp_schema_fail "could not install the venv at $venv"; return; }
}

hp_schema_env() {
  local req=tests/requirements.txt pin venv cache shown
  if [ "${HP_SCHEMA_OK:-}" = 1 ] && hp_has_pin python3 "${HP_SCHEMA_PIN:-}"; then return 0; fi
  if [ "${HP_SCHEMA_OK:-}" = 0 ] && [ "${SCHEMA_TESTS_ALLOW_SKIP:-}" = 1 ]; then return 0; fi # parent already decided to skip
  HP_SCHEMA_OK=0; export HP_SCHEMA_OK
  pin=$(sed -n 's/^jsonschema==\([0-9][0-9.]*\)[[:space:]]*$/\1/p' "$req" 2>/dev/null | head -n 1)
  [[ $pin =~ ^[0-9]+(\.[0-9]+)*$ ]] || pin=
  if [ -z "$pin" ]; then hp_schema_fail "cannot read the jsonschema pin from $req"; return; fi
  HP_SCHEMA_PIN=$pin; export HP_SCHEMA_PIN
  if hp_has_pin python3 "$pin"; then HP_SCHEMA_OK=1; return 0; fi
  if [ -z "${XDG_CACHE_HOME:-}${HOME:-}" ]; then hp_schema_fail "neither XDG_CACHE_HOME nor HOME is set"; return; fi
  cache=${XDG_CACHE_HOME:-${HOME:-}/.cache}
  venv=$cache/hatamoto-plugins-tests/venv
  if ! hp_has_pin "$venv/bin/python3" "$pin"; then
    shown=${venv/#"${HOME:-/nonexistent}"/\~}
    echo "tests: jsonschema $pin not found, creating $shown (pip install jsonschema==$pin)" >&2
    hp_make_venv "$venv" "$pin" || return
  fi
  PATH=$venv/bin:$PATH; export PATH
  HP_SCHEMA_OK=1
  return 0
}
