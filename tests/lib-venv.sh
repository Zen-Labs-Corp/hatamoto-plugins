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

hp_schema_env() {
  local req=tests/requirements.txt pin venv cache shown
  if [ "${HP_SCHEMA_OK:-}" = 1 ] && hp_has_pin python3 "${HP_SCHEMA_PIN:-}"; then return 0; fi
  if [ "${HP_SCHEMA_OK:-}" = 0 ] && [ "${SCHEMA_TESTS_ALLOW_SKIP:-}" = 1 ]; then return 0; fi # parent already decided to skip
  HP_SCHEMA_OK=0; export HP_SCHEMA_OK
  pin=$(sed -n 's/^jsonschema==\([0-9][0-9.]*\)[[:space:]]*$/\1/p' "$req" 2>/dev/null | head -n 1)
  if [ -z "$pin" ]; then hp_schema_fail "cannot read the jsonschema pin from $req"; return; fi
  HP_SCHEMA_PIN=$pin; export HP_SCHEMA_PIN
  if hp_has_pin python3 "$pin"; then HP_SCHEMA_OK=1; return 0; fi
  if [ -z "${XDG_CACHE_HOME:-}${HOME:-}" ]; then hp_schema_fail "neither XDG_CACHE_HOME nor HOME is set"; return; fi
  cache=${XDG_CACHE_HOME:-${HOME:-}/.cache}
  venv=$cache/hatamoto-plugins-tests/venv
  if ! hp_has_pin "$venv/bin/python3" "$pin"; then
    shown=${venv/#"${HOME:-/nonexistent}"/\~}
    echo "tests: jsonschema $pin not found, creating $shown (pip install -r $req)" >&2
    if ! { python3 -m venv --clear "$venv" && "$venv/bin/python3" -m pip install -q --disable-pip-version-check -r "$req"; } >/dev/null 2>&1 \
       || ! hp_has_pin "$venv/bin/python3" "$pin"; then
      hp_schema_fail "pip install -r $req failed"; return
    fi
  fi
  PATH=$venv/bin:$PATH; export PATH
  HP_SCHEMA_OK=1
  return 0
}
