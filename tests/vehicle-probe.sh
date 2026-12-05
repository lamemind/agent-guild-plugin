#!/usr/bin/env bash
# Probe of the vehicle: the solution architect reaches the session with --plugin-dir and --agent,
# and the stage detector runs from the plugin.
#
# Five cases, against the installed Claude Code and this plugin as it is on disk:
#   V1  `--plugin-dir <plugin> --agent agent-guild:solution-architect` lists the agent in the init
#       event of the session, with --setting-sources "" as a launcher without user settings starts it
#   V2  the prompt of the agent is active: the session answers with the sha256 that the prompt declares
#       for contract/core.md. The only case that reads the answer of the model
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
# V1, V3, V4, V5 and V6 read the stream of the session or the disk, not the answer of the model.
#
# Usage: vehicle-probe.sh [--model <model>]     (default haiku: two short sessions)
#        PROBE_KEEP=1 keeps the folder with the streams of the sessions, and prints its path
# Exit:  0 every case gives the expected outcome · 1 at least one diverges · 2 preparation error.
#        An exit 1 on a new version of Claude Code means the vehicle has to be checked again.

set -uo pipefail

PLUGIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODEL=haiku
if [[ "${1:-}" == "--model" ]]; then
    MODEL="$2"
fi
AGENT=agent-guild:solution-architect
TIMEOUT=300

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

CORE_SHA="$(sha256sum "$PLUGIN/contract/core.md" | cut -d' ' -f1)"

run() {  # run <stream file> <claude arguments...>: a session started from an empty folder
    local out=$1
    shift
    (cd "$WORK/start" && env -u LOOM_TASK -u PROJECT_ROOT -u PTYXIS_PROFILE -u LOOM_ORCHESTRATOR -u CLAUDE_EFFORT \
        -u CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD \
        timeout "$TIMEOUT" claude -p --model "$MODEL" --setting-sources "" --strict-mcp-config "$@" \
        </dev/null >"$out" 2>&1)
}

failures=0
check() {  # check <case> <expected> <observed>
    if [[ "$3" == *"$2"* ]]; then
        printf 'OK    %-3s %s\n' "$1" "$2"
    else
        printf 'FAIL  %-3s expected «%s», seen «%s»\n' "$1" "$2" "$3"
        failures=$((failures + 1))
    fi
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
print("V1=" + ("listed" if init_agents and agent in init_agents else f"not listed: {init_agents}"))
print("V3=" + ("STAGE=as-is" if any("STAGE=as-is" in r for r in stage_runs) else f"no stage.py run with STAGE=as-is: {stage_runs}"))
denials = final.get("permission_denials", []) if final else None
seen = any("probe-commit-subject" in r for r in log_runs)
print("V4=" + ("no denial, log read" if denials == [] and seen else f"denials {denials}, log read {seen}"))
answer = final.get("result", "") if final else ""
print("ANSWER=" + " ".join(answer.split())[-200:])
PY

fact() { sed -n "s/^$1=//p" "$WORK/main.facts"; }
check V1 "listed" "$(fact V1)"
check V2 "$CORE_SHA" "$(fact ANSWER)"
check V3 "STAGE=as-is" "$(fact V3)"
check V4 "no denial, log read" "$(fact V4)"
check V6 "probe" "$(cat "$WORK/seat/probe.md" 2>/dev/null || echo 'no file')"

run "$WORK/safe.txt" --safe-mode --plugin-dir "$PLUGIN" --agent "$AGENT" --output-format text "ok"
check V5 "not found" "$(tail -1 "$WORK/safe.txt")"

if ((failures > 0)); then
    echo "$failures cases diverge"
    exit 1
fi
echo "every case as expected"
