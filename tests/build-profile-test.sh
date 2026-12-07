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
# A second group of cases is the gate on the plugins: a session receives only the plugins that the
# Position wiring of its mandate enables. Each case computes the plugins that would reach a session
# started from a target with the flags and the profile that the builder gives, when both the user who
# launches and the target enable plugins of their own. The computation follows what
# tests/vehicle-probe.sh observes on Claude Code: the sources that --setting-sources names add up, and
# the enabledPlugins of --settings prevail on all of them.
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
case_ "the automatic memory is off" 0 "" has '.autoMemoryEnabled == false'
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

# --- the gate on the plugins ---

mkdir -p "$WORK/app/.claude" "$WORK/plain"
printf '{"enabledPlugins": {"target-tool@shop": true, "shared@shop": true, "unused@shop": false}}\n' >"$WORK/app/.claude/settings.json"
printf '{"enabledPlugins": {"local-tool@shop": true}}\n' >"$WORK/app/.claude/settings.local.json"
printf '{"enabledPlugins": {"user-tool@shop": true, "shared@shop": true}}\n' >"$WORK/user-settings.json"

# wiring_mandate <relation> <target folder> <content of Position wiring>: writes the mandate of the case
wiring_mandate() {
  printf '# Mandate\n\n## Targets\n\n| Target | Path | Relation |\n| --- | --- | --- |\n| app | ../%s | %s |\n\n## Position wiring\n\n%s\n\n## Budget\n\nnone@later\n' \
    "$2" "$1" "$3" >"$WORK/start/wiring.md"
}

# reaching: the plugins that reach a session of the mandate of the case, sorted; or the error of the builder
reaching() {
  local line flags=() sources="user,project,local" files=() index
  python3 "$BUILD" "$WORK/start/wiring.md" >"$WORK/wiring.json" || return
  line="$(python3 "$BUILD" "$WORK/start/wiring.md" --launch-flags)" || return
  eval "flags=($line)"
  for ((index = 0; index < ${#flags[@]}; index++)); do
    [[ "${flags[index]}" == --setting-sources ]] && sources="${flags[index + 1]}"
  done
  [[ ",$sources," == *,user,* ]] && files+=("$WORK/user-settings.json")
  [[ ",$sources," == *,project,* ]] && files+=("$WORK/app/.claude/settings.json")
  [[ ",$sources," == *,local,* ]] && files+=("$WORK/app/.claude/settings.local.json")
  jq -rs 'map(.enabledPlugins // {}) | add | to_entries | map(select(.value) | .key) | sort | "[" + join(" ") + "]"' \
    "${files[@]}" "$WORK/wiring.json"
}

flags_are() {  # flags_are <expected line>
  [[ "$(python3 "$BUILD" "$WORK/start/wiring.md" --launch-flags)" == "$1" ]]
}

wiring_mandate operate app none
case_ "operate, wiring none: no plugin reaches the session" 0 "[]" reaching
case_ "operate: the session loads the project settings of the target" 0 "" flags_are "--setting-sources project"
wiring_mandate operate app wired@shop
case_ "operate, one plugin wired: that plugin alone" 0 "[wired@shop]" reaching
wiring_mandate operate app target-tool@shop
case_ "operate, a plugin of the target wired: that plugin alone" 0 "[target-tool@shop]" reaching
wiring_mandate operate app unused@shop
case_ "operate, a plugin that the target turns off wired: that plugin alone" 0 "[unused@shop]" reaching
wiring_mandate "read, operate" app '- `wired@shop`
- `shared@shop`'
case_ "operate, two plugins in a list" 0 "[shared@shop wired@shop]" reaching
wiring_mandate operate app '<!-- the plugins
of the position -->
none'
case_ "operate, a comment above none" 0 "[]" reaching
wiring_mandate operate app ''
case_ "operate, an empty wiring: no plugin reaches the session" 0 "[]" reaching
wiring_mandate operate plain none
case_ "operate on a target without settings" 0 "" flags_are "--setting-sources project"
wiring_mandate "read, act, mandate" app none
case_ "without operate, wiring none: no plugin reaches the session" 0 "[]" reaching
case_ "without operate: the session loads no settings" 0 "" flags_are "--setting-sources ''"
wiring_mandate read app wired@shop
case_ "without operate, one plugin wired: that plugin alone" 0 "[wired@shop]" reaching

wiring_mandate operate app "the plugins of the target"
case_ "a wiring that is not a list of plugins exits 1" 1 "Position wiring" python3 "$BUILD" "$WORK/start/wiring.md"
case_ "the same wiring stops --launch-flags" 1 "Position wiring" python3 "$BUILD" "$WORK/start/wiring.md" --launch-flags
wiring_mandate operate app 'none
wired@shop'
case_ "none next to a plugin exits 1" 1 "Position wiring" python3 "$BUILD" "$WORK/start/wiring.md"
mkdir -p "$WORK/broken/.claude"
printf '{"enabledPlugins": ' >"$WORK/broken/.claude/settings.json"
wiring_mandate operate broken none
case_ "settings of the target that are not JSON exit 1" 1 "broken/.claude/settings.json" python3 "$BUILD" "$WORK/start/wiring.md"
wiring_mandate operate app none
case_ "--launch-flags needs no profile of the role" 0 "--setting-sources project" python3 "$BUILD" "$WORK/start/wiring.md" --role none --launch-flags

printf 'CASES=%s PASSED=%s FAILED=%s\n' "$((passed + failed))" "$passed" "$failed"
[[ "$failed" -eq 0 ]]
