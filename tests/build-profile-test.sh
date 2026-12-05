#!/usr/bin/env bash
# Test of tools/build-profile.py: the settings of a position, built from the profile of its role and
# from the Targets table of its mandate.
#
# A sample mandate names three targets: one with read alone, one with act, one with read and mandate.
# The cases read the JSON the builder prints: every target in additionalDirectories, the git rules
# per target that read on every target and commit only where the relation writes, the allow rules on
# Edit and Write where the relation writes and the deny rules where it does not; then the exits on a mandate without targets and on
# a mandate that does not exist.
#
# Usage: build-profile-test.sh        Exit: 0 every case gives the expected outcome, 1 otherwise.

set -u

PLUGIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$PLUGIN/tools/build-profile.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

passed=0
failed=0

# case_ <name> <expected exit> <text expected in the output, or ""> <command...>
case_() {
  local name="$1" expected_exit="$2" expected_text="$3"
  shift 3
  local output actual_exit
  output="$("$@" 2>&1)"
  actual_exit=$?
  if [[ "$actual_exit" == "$expected_exit" ]] && { [[ -z "$expected_text" ]] || grep -qF -- "$expected_text" <<<"$output"; }; then
    passed=$((passed + 1))
    printf 'OK    %s\n' "$name"
  else
    failed=$((failed + 1))
    printf 'FAILED %s — exit %s (expected %s), expected text «%s»\n%s\n' \
      "$name" "$actual_exit" "$expected_exit" "$expected_text" "$output"
  fi
}

mkdir -p "$WORK/start" "$WORK/library" "$WORK/service" "$WORK/docs" "$WORK/seat"
printf '[submodule "vendor-lib"]\n\tpath = vendor/lib\n\turl = ../lib.git\n' >"$WORK/service/.gitmodules"
LIBRARY="$(realpath "$WORK/library")" SERVICE="$(realpath "$WORK/service")" DOCS="$(realpath "$WORK/docs")"
SEAT="$(realpath "$WORK/seat")"

cat >"$WORK/start/mandate.md" <<'EOF'
# Mandate

## Intent

A sample.

## Targets

| Target | Path | Relation |
| --- | --- | --- |
| library | ../library | `read` |
| service | ../service | read, act |
| docs | ../docs | read, mandate |

## Root

default
EOF

python3 "$BUILD" "$WORK/start/mandate.md" --seat "$WORK/seat" >"$WORK/profile.json" 2>"$WORK/stderr"
case_ "the builder exits 0" 0 "" test -s "$WORK/profile.json"

has() {  # has <jq filter that yields true>
  jq -e "$1" "$WORK/profile.json" >/dev/null
}

case_ "every target and the seat are additional directories" 0 "" \
  has "[\"$LIBRARY\", \"$SERVICE\", \"$DOCS\", \"$SEAT\"] - .permissions.additionalDirectories == []"
case_ "the template rules stay" 0 "" has '.permissions.allow | index("Bash(stage.py:*)") != null'
case_ "git reads on a read target" 0 "" has ".permissions.allow | index(\"Bash(git -C $LIBRARY log:*)\") != null"
case_ "no commit on a read target" 1 "" has ".permissions.allow | index(\"Bash(git -C $LIBRARY commit:*)\") != null"
case_ "commit on an act target" 0 "" has ".permissions.allow | index(\"Bash(git -C $SERVICE commit:*)\") != null"
case_ "no commit on a mandate target" 1 "" has ".permissions.allow | index(\"Bash(git -C $DOCS commit:*)\") != null"
case_ "git reads on a submodule, by its absolute path" 0 "" has ".permissions.allow | index(\"Bash(git -C $SERVICE/vendor/lib log:*)\") != null"
case_ "git reads on a submodule, by its path relative to the target" 0 "" has '.permissions.allow | index("Bash(git -C vendor/lib log:*)") != null'
case_ "commit on a submodule of an act target" 0 "" has ".permissions.allow | index(\"Bash(git -C $SERVICE/vendor/lib commit:*)\") != null"
case_ "git branch on a read target" 0 "" has ".permissions.allow | index(\"Bash(git -C $LIBRARY branch:*)\") != null"
case_ "commit in the seat" 0 "" has ".permissions.allow | index(\"Bash(git -C $SEAT commit:*)\") != null"
case_ "Edit denied on a read target" 0 "" has ".permissions.deny | index(\"Edit(/$LIBRARY/**)\") != null"
case_ "Write denied on a mandate target" 0 "" has ".permissions.deny | index(\"Write(/$DOCS/**)\") != null"
case_ "nothing denied on an act target" 0 "" has "[.permissions.deny[] | select(contains(\"$SERVICE\"))] == []"
case_ "Edit allowed on an act target" 0 "" has ".permissions.allow | index(\"Edit(/$SERVICE/**)\") != null"
case_ "Write allowed in the seat" 0 "" has ".permissions.allow | index(\"Write(/$SEAT/**)\") != null"
case_ "no Edit allowed on a read target" 1 "" has ".permissions.allow | index(\"Edit(/$LIBRARY/**)\") != null"

{ printf -- '---\ntype: position\nrole: solution-architect\n---\n'; cat "$WORK/start/mandate.md"; } >"$WORK/start/position.md"
case_ "the header of a position file is skipped" 0 "$SERVICE" python3 "$BUILD" "$WORK/start/position.md"

mkdir -p "$WORK/parent-seat"
python3 "$BUILD" "$WORK/start/mandate.md" --base "$WORK/parent-seat/x" >"$WORK/based.json"
case_ "--base moves the start of the paths" 0 "" jq -e ".permissions.additionalDirectories | index(\"$(realpath -m "$WORK/parent-seat/library")\") != null" "$WORK/based.json"

printf '# Mandate\n\n## Intent\n\nNo targets.\n' >"$WORK/start/empty.md"
case_ "a mandate without targets exits 1" 1 "no Targets table" python3 "$BUILD" "$WORK/start/empty.md"
case_ "a missing mandate exits 2" 2 "is not a file" python3 "$BUILD" "$WORK/start/missing.md"
case_ "a role without a profile exits 2" 2 "no profile for the role" python3 "$BUILD" --role none "$WORK/start/mandate.md"

printf 'CASES=%s PASSED=%s FAILED=%s\n' "$((passed + failed))" "$passed" "$failed"
[[ "$failed" -eq 0 ]]
