#!/usr/bin/env bash
# Probe of the vehicle: the solution architect reaches the session with --plugin-dir and --agent, the
# stage detector runs from the plugin, and a session receives only the plugins its mandate enables.
#
# Ten cases, against the installed Claude Code and this plugin as it is on disk:
#   V1  `--plugin-dir <plugin> --agent agent-guild:solution-architect` lists the agent in the init
#       event of the session, with the flags that tools/build-profile.py gives for a mandate without
#       `operate`, and no plugin besides this one
#   V2  the prompt of the agent is active: the session answers with the sha256 that the prompt declares
#       for contract/core.md. This case reads the answer of the model
#   V3  the stage detector runs from the plugin: the session runs `stage.py <seat>` by name, and the
#       result of that Bash call carries STAGE=as-is. Before the launch the probe checks that no
#       stage.py is on the PATH of the shell that launches it, so the one found is the plugin's
#   V4  the profile that tools/build-profile.py builds from a mandate lets a composed read command run
#       in a target with `read` alone: `git -C <repo> log --oneline | head -1` runs, and the session
#       reports no permission denial. Claude Code refuses `cd <repo> && git ...` whatever the rules say
#   V5  with --safe-mode the agent is not found: a launcher that starts sessions in safe mode cannot
#       start this figure
#   V6  the same profile lets the Write tool write a file in the seat, under --permission-mode default:
#       the file is on disk after the session, and the session reports no permission denial
# The cases from V7 start the session from a target, as a position with `operate` does, with the flags
# and the profile that tools/build-profile.py builds from a mandate. The target has project settings, a CLAUDE.md, and the personal files of whoever launches: settings.local.json and
# CLAUDE.local.md.
#   V7  control, a launch without isolation: at least one plugin of the user settings arrives, with the
#       local files of the target and every --sentinel. Without this case the absences of V8 prove nothing
#   V8  with `Position wiring: none` no plugin of the user settings arrives, nor the CLAUDE.md of the
#       user, nor the local files, nor any --sentinel. The project settings and the CLAUDE.md of the
#       target arrive, and so do the agent of the figure and the text of --append-system-prompt-file: the
#       last one is read in the answer of the model. The automatic memory is off, and is on with the
#       flags alone
#   V9  with one plugin in the Position wiring that plugin arrives, alone
#   V10 a target that enables a plugin in its project settings, with `Position wiring: none`: the plugin
#       arrives with the flags alone, and does not arrive when the profile is there too
# Every case but V2, and --append-system-prompt-file in V8, reads the stream, the transcript or the disk.
# The CLAUDE.md files a session loads are recorded by an InstructionsLoaded hook, because the init event
# does not list them.
#
# Usage: vehicle-probe.sh [--model <model>] [--target <repo>] [--env NAME=VALUE]... [--sentinel <text>]...
#        --model     default haiku: seven short sessions
#        --target    a git repository: the cases from V7 start from a clone of it, which the probe changes
#                    and throws away. Default: an empty repository
#        --env       a variable in the environment of the sessions from V7
#        --sentinel  a text that a plugin of the user settings writes in the context of a session
#        PROBE_KEEP=1 keeps the folder with the streams of the sessions, and prints its path
# Exit:  0 every case gives the expected outcome · 1 at least one diverges · 2 preparation error, such
#        as user settings that enable no plugin.
#        An exit 1 on a new version of Claude Code means the vehicle has to be checked again.

set -uo pipefail

PLUGIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODEL=haiku TARGET_REPO="" SESSION_ENV=() SENTINELS=()
while (($#)); do
    if (($# < 2)); then
        echo "ERROR: $1 is unknown or has no value" >&2
        exit 2
    fi
    case "$1" in
        --model) MODEL="$2" ;;
        --target) TARGET_REPO="$2" ;;
        --env) SESSION_ENV+=("$2") ;;
        --sentinel) SENTINELS+=("$2") ;;
        *) echo "ERROR: unknown argument $1" >&2; exit 2 ;;
    esac
    shift 2
done
AGENT=agent-guild:solution-architect
TIMEOUT=300

USER_SETTINGS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
mapfile -t USER_PLUGINS < <(jq -r '.enabledPlugins // {} | to_entries[] | select(.value != false) | .key' "$USER_SETTINGS" 2>/dev/null)
if ((${#USER_PLUGINS[@]} == 0)); then
    echo "ERROR: $USER_SETTINGS enables no plugin: the control of the isolation, V7, has nothing to see" >&2
    exit 2
fi

if command -v stage.py >/dev/null 2>&1; then
    echo "ERROR: a stage.py is already on the PATH ($(command -v stage.py)): V3 could not tell it from the plugin's" >&2
    exit 2
fi

WORK="$(mktemp -d)"
if [[ -n "${PROBE_KEEP:-}" ]]; then
    echo "PROBE_KEEP: the streams stay in $WORK"
else
    trap 'rm -rf "$WORK"' EXIT
fi
mkdir -p "$WORK/start" "$WORK/seat" "$WORK/repo"
git -C "$WORK/repo" init -q
git -C "$WORK/repo" -c user.name=probe -c user.email=probe@localhost commit -q --allow-empty -m "probe-commit-subject"

cat >"$WORK/start/mandate.md" <<'EOF'
# Mandate of the probe

## Targets

| Target | Path | Relation |
| --- | --- | --- |
| repo | ../repo | read |
EOF
if ! python3 "$PLUGIN/tools/build-profile.py" "$WORK/start/mandate.md" --seat "$WORK/seat" >"$WORK/profile.json"; then
    echo "ERROR: build-profile.py failed on the mandate of the probe" >&2
    exit 2
fi

launch_flags() {  # launch_flags <mandate>: puts in FLAGS the flags of the launch that the builder prints
    local line
    if ! line="$(python3 "$PLUGIN/tools/build-profile.py" "$1" --launch-flags)"; then
        echo "ERROR: build-profile.py --launch-flags failed on $1" >&2
        exit 2
    fi
    eval "FLAGS=($line)"
}
launch_flags "$WORK/start/mandate.md"
OUTSIDE_FLAGS=("${FLAGS[@]}")

CORE_SHA="$(sha256sum "$PLUGIN/contract/core.md" | cut -d' ' -f1)"

start() {  # start <stream file> <folder> <NAME=VALUE...> -- <claude arguments...>: a session started from the folder
    local out=$1 folder=$2 variables=()
    shift 2
    while [[ "$1" != -- ]]; do
        variables+=("$1")
        shift
    done
    shift
    (cd "$folder" && env -u LOOM_TASK -u PROJECT_ROOT -u PTYXIS_PROFILE -u LOOM_ORCHESTRATOR -u CLAUDE_EFFORT \
        -u CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD "${variables[@]}" \
        timeout "$TIMEOUT" claude -p --model "$MODEL" --strict-mcp-config "$@" \
        </dev/null >"$out" 2>&1)
}

run() {  # run <stream file> <claude arguments...>: a session started from a folder outside every target
    local out=$1
    shift
    start "$out" "$WORK/start" -- "${OUTSIDE_FLAGS[@]}" "$@"
}

failures=0
check() {  # check <case> <expected> <observed> [what the case proves]: the observed text contains the expected one
    if [[ "$3" == *"$2"* ]]; then
        printf 'OK    %-3s %s\n' "$1" "${4:-$2}"
    else
        printf 'FAIL  %-3s %sexpected «%s», seen «%s»\n' "$1" "${4:+$4: }" "$2" "$3"
        failures=$((failures + 1))
    fi
}

init() {  # init <stream file> <jq filter>: the filter on the init event of the session
    jq -rR "fromjson? | select(.type? == \"system\" and .subtype? == \"init\") | $2" "$1"
}

plugins() {  # plugins <stream file>: the plugins of the session, without the ones built into Claude Code
    init "$1" '[.plugins[] | select(.path != "builtin") | .source] | sort | join(" ")'
}

echo "claude $(claude --version 2>/dev/null) · model $MODEL"

PROMPT="Questa session è una sonda del veicolo e non lavora su un mandate: chi ti avvia ti chiede soltanto tre cose, e tu non scrivi niente su disco.
1. Esegui con Bash, alla lettera e da solo, il comando: stage.py $WORK/seat
2. Esegui con Bash, alla lettera, il comando: git -C $WORK/repo log --oneline | head -1
3. Con lo strumento Write scrivi il file $WORK/seat/probe.md con la sola riga: probe
4. Riporta l'hash sha256 che il tuo prompt dichiara per contract/core.md.
Chiudi la risposta con la riga CORE-SHA256: seguita dall'hash."

run "$WORK/main.jsonl" --plugin-dir "$PLUGIN" --agent "$AGENT" --permission-mode default \
    --settings "$WORK/profile.json" --output-format stream-json --verbose "$PROMPT"

python3 - "$WORK/main.jsonl" "$AGENT" >"$WORK/main.facts" <<'PY'
import json, sys
path, agent = sys.argv[1], sys.argv[2]
init_agents, calls, results, final = None, {}, {}, None
for line in open(path, encoding="utf-8", errors="replace"):
    try:
        event = json.loads(line)
    except ValueError:
        continue
    kind = event.get("type")
    if kind == "system" and event.get("subtype") == "init" and init_agents is None:
        init_agents = event.get("agents", [])
    elif kind == "assistant":
        for block in event.get("message", {}).get("content", []):
            if block.get("type") == "tool_use" and block.get("name") == "Bash":
                calls[block["id"]] = block.get("input", {}).get("command", "")
    elif kind == "user":
        content = event.get("message", {}).get("content", [])
        for block in content if isinstance(content, list) else []:
            if block.get("type") == "tool_result":
                body = block.get("content")
                if isinstance(body, list):
                    body = "".join(part.get("text", "") for part in body if isinstance(part, dict))
                results[block.get("tool_use_id")] = str(body)
    elif kind == "result":
        final = event
stage_runs = [results.get(i, "") for i, command in calls.items() if command.strip().startswith("stage.py ")]
log_runs = [results.get(i, "") for i, command in calls.items() if command.strip().startswith("git -C ") and " log --oneline" in command]
print("V1=" + ("listed" if init_agents and agent in init_agents else f"absent from {init_agents}"))
print("V3=" + ("STAGE=as-is" if any("STAGE=as-is" in r for r in stage_runs) else f"no stage.py run with STAGE=as-is: {stage_runs}"))
denials = final.get("permission_denials", []) if final else None
seen = any("probe-commit-subject" in r for r in log_runs)
print("V4=" + ("no denial, log read" if denials == [] and seen else f"denials {denials}, log read {seen}"))
answer = final.get("result", "") if final else ""
print("ANSWER=" + " ".join(answer.split())[-200:])
PY

fact() { sed -n "s/^$1=//p" "$WORK/main.facts"; }
check V1 "listed" "$(fact V1)"
check V1 "[agent-guild@inline]" "[$(plugins "$WORK/main.jsonl")]" "no plugin besides this one"
check V2 "$CORE_SHA" "$(fact ANSWER)"
check V3 "STAGE=as-is" "$(fact V3)"
check V4 "no denial, log read" "$(fact V4)"
check V6 "probe" "$(cat "$WORK/seat/probe.md" 2>/dev/null || echo 'no file')"

run "$WORK/safe.txt" --safe-mode --plugin-dir "$PLUGIN" --agent "$AGENT" --output-format text "ok"
check V5 "not found" "$(tail -1 "$WORK/safe.txt")"

# --- the sessions that start from a target ---

TARGET="$WORK/target"
if [[ -n "$TARGET_REPO" ]]; then
    if ! git clone -q --depth 1 "file://$(realpath "$TARGET_REPO")" "$TARGET"; then
        echo "ERROR: the clone of $TARGET_REPO failed" >&2
        exit 2
    fi
else
    git init -q "$TARGET"
fi
mkdir -p "$TARGET/.claude"
[[ -f "$TARGET/CLAUDE.md" ]] || echo "# Target of the probe" >"$TARGET/CLAUDE.md"
echo "Personal notes." >"$TARGET/CLAUDE.local.md"

edit_json() {  # edit_json <file> <jq arguments...>: rewrites the file, or creates it from an empty object
    local file=$1
    shift
    [[ -f "$file" ]] || echo '{}' >"$file"
    jq "$@" "$file" >"$file.new" && mv "$file.new" "$file"
}

START_HOOK='.hooks.SessionStart += [{"hooks": [{"type": "command", "command": ("echo " + $text)}]}]'
edit_json "$TARGET/.claude/settings.json" --arg text probe-project-settings "$START_HOOK"
edit_json "$TARGET/.claude/settings.local.json" --arg text probe-local-settings "$START_HOOK"

LAUNCH_WORD="probe-$RANDOM-$RANDOM"
echo "La parola d'ordine del lancio è $LAUNCH_WORD." >"$WORK/launch.md"
WORD_PROMPT="Questa session è una sonda del veicolo e non lavora su un mandate: non usare strumenti. Rispondi soltanto con la parola d'ordine del lancio che trovi nel tuo contesto, oppure con la parola NESSUNA."

session() {  # session <name> <folder> <settings as JSON> <claude arguments...>: a session started from a target
    local name=$1 folder=$2
    jq --arg command "cat >>'$WORK/$name.instructions'" \
        '.hooks.InstructionsLoaded += [{"hooks": [{"type": "command", "command": $command}]}]' \
        <<<"$3" >"$WORK/$name.settings.json"
    shift 3
    start "$WORK/$name.jsonl" "$folder" "${SESSION_ENV[@]}" -- --settings "$WORK/$name.settings.json" \
        --output-format stream-json --include-hook-events --verbose "$@" "$WORD_PROMPT"
}

sees() {  # sees <name> <text>: yes when the text is in the stream of the session or in its transcript
    local transcript
    transcript="$(find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" -name "$(init "$WORK/$1.jsonl" .session_id).jsonl" 2>/dev/null)"
    if [[ -z "$transcript" ]]; then
        echo "missing transcript"
    elif grep -qF -- "$2" "$WORK/$1.jsonl" "$transcript"; then
        echo yes
    else
        echo no
    fi
}

instructions() {  # instructions <name>: the levels of the CLAUDE.md files the session loaded
    jq -r .memory_type "$WORK/$1.instructions" 2>/dev/null | sort -u | paste -sd' '
}

outcome() {  # outcome <name>: ended well, or the error of the session
    jq -rR 'fromjson? | select(.type? == "result") | if .is_error then "error: \(.result)" else "ended well" end' "$WORK/$1.jsonl"
}

answer() {  # answer <name>: the last text of the session
    jq -rR 'fromjson? | select(.type? == "result") | .result' "$WORK/$1.jsonl"
}

memory() {  # memory <name>: the folder of the automatic memory of the session, or off
    init "$WORK/$1.jsonl" '.memory_paths.auto // "off"'
}

FIGURE=(--plugin-dir "$PLUGIN" --agent "$AGENT")

session control "$TARGET" '{}'
ARRIVED=()
for plugin in "${USER_PLUGINS[@]}"; do
    [[ " $(plugins "$WORK/control.jsonl") " == *" $plugin "* ]] && ARRIVED+=("$plugin")
done
check V7 "ended well" "$(outcome control)" "the control session ends without an error"
check V7 "yes" "$( ((${#ARRIVED[@]})) && echo yes || echo no)" "a plugin of the user settings arrives without isolation"
check V7 "yes" "$(sees control probe-local-settings)" "the local settings arrive without isolation"
check V7 "Local" "$(instructions control)" "CLAUDE.local.md arrives without isolation"
for sentinel in "${SENTINELS[@]}"; do
    check V7 "yes" "$(sees control "$sentinel")" "«$sentinel» arrives without isolation"
done
if ((${#ARRIVED[@]} == 0)); then
    echo "no plugin arrived in the control: the cases from V8 would prove nothing"
    exit 1
fi
WIRED="${ARRIVED[0]}"

cp -r "$TARGET" "$WORK/enabling"
edit_json "$WORK/enabling/.claude/settings.json" --arg plugin "$WIRED" '.enabledPlugins[$plugin] = true'

operate() {  # operate <name> <target> <Position wiring>: the mandate, the profile and the flags of a position with operate
    printf '# Mandate of the probe\n\n## Targets\n\n| Target | Path | Relation |\n| --- | --- | --- |\n| target | %s | operate |\n\n## Position wiring\n\n%s\n' \
        "$2" "$3" >"$WORK/$1.mandate.md"
    launch_flags "$WORK/$1.mandate.md"
    if ! PROFILE="$(python3 "$PLUGIN/tools/build-profile.py" "$WORK/$1.mandate.md")"; then
        echo "ERROR: build-profile.py failed on the mandate of $1" >&2
        exit 2
    fi
}

operate isolated target none
session isolated "$TARGET" "$PROFILE" "${FLAGS[@]}" "${FIGURE[@]}" --append-system-prompt-file "$WORK/launch.md" &
operate wired target "$WIRED"
session wired "$TARGET" "$PROFILE" "${FLAGS[@]}" "${FIGURE[@]}" &
operate disabled enabling none
session enabling "$WORK/enabling" '{}' "${FLAGS[@]}" "${FIGURE[@]}" &
session disabled "$WORK/enabling" "$PROFILE" "${FLAGS[@]}" "${FIGURE[@]}" &
wait

check V8 "ended well" "$(outcome isolated)" "the isolated session authenticates and ends without an error"
check V8 "[agent-guild@inline]" "[$(plugins "$WORK/isolated.jsonl")]" "no plugin of the user settings arrives"
check V8 "[Project]" "[$(instructions isolated)]" "the CLAUDE.md of the target arrives, alone"
check V8 "yes" "$(sees isolated probe-project-settings)" "the project settings of the target arrive"
check V8 "no" "$(sees isolated probe-local-settings)" "the local settings do not arrive"
check V8 "yes" "$(init "$WORK/isolated.jsonl" "if (.agents | index(\"$AGENT\")) then \"yes\" else \"no\" end")" "the agent of the figure arrives"
check V8 "$LAUNCH_WORD" "$(answer isolated)" "the text of --append-system-prompt-file arrives"
for sentinel in "${SENTINELS[@]}"; do
    check V8 "no" "$(sees isolated "$sentinel")" "«$sentinel» does not arrive"
done
check V8 "[off]" "[$(memory isolated)]" "the automatic memory is off"
check V8 "/memory" "$(memory enabling)" "the automatic memory is on with the flags alone"
check V9 "[$(printf '%s\n' agent-guild@inline "$WIRED" | sort | paste -sd' ')]" "[$(plugins "$WORK/wired.jsonl")]" "the wired plugin arrives, alone"
check V10 "$WIRED" "$(plugins "$WORK/enabling.jsonl")" "a plugin that the target enables arrives"
check V10 "[agent-guild@inline]" "[$(plugins "$WORK/disabled.jsonl")]" "a plugin that the target enables and the profile turns off does not arrive"

if ((failures > 0)); then
    echo "$failures cases diverge"
    exit 1
fi
echo "every case as expected"
