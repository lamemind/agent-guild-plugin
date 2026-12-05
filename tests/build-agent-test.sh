#!/usr/bin/env bash
# Test of tools/build-agent.py --check: the gate on the copy of the contract in the agent prompt.
#
# Copies the plugin into a temporary folder and breaks one input at a time: the copy of the contract
# in the prompt, the contract after the prompt was generated, the frame, the prompt itself. Every case
# compares the exit code and the line that names the fault; the last case regenerates the prompt and
# the gate passes again.
#
# Usage: build-agent-test.sh        Exit: 0 every case gives the expected outcome, 1 otherwise.

set -u

PLUGIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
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

fresh() {  # fresh: a clean copy of the inputs of the generator in $WORK/p
  rm -rf "$WORK/p" && mkdir -p "$WORK/p"
  cp -r "$PLUGIN/agents" "$PLUGIN/contract" "$PLUGIN/prompt" "$PLUGIN/tools" "$WORK/p/"
}

BUILD="$WORK/p/tools/build-agent.py"
AGENT="$WORK/p/agents/solution-architect.md"

fresh
case_ "the prompt of the plugin passes" 0 "FAULTS=0" python3 "$BUILD" --check

fresh
sed -i '0,/^- \*\*Non chiedi ciò che non cambia la tua mossa\.\*\*/s//- **Chiedi sempre.**/' "$AGENT"
case_ "a rule changed in the copy of the core" 1 "COPY    contract/core.md" python3 "$BUILD" --check

fresh
sed -i '0,/^| as-is | lo stato attuale del sistema/s//| as-is | lo stato del sistema/' "$AGENT"
case_ "a cell changed in the copy of the part of the role" 1 "COPY    contract/solution-architect.md" python3 "$BUILD" --check

fresh
printf '\n- **Una regola nuova.**\n' >>"$WORK/p/contract/core.md"
case_ "the contract changed after the prompt" 1 "STALE   contract/core.md" python3 "$BUILD" --check

fresh
python3 - "$AGENT" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text = re.sub(r"^<!-- contract: contract/solution-architect\.md .*?^<!-- end of contract: contract/solution-architect\.md -->\n", "", text, flags=re.S | re.M)
open(path, "w", encoding="utf-8").write(text)
PY
case_ "the part of the role missing from the prompt" 1 "MISSING contract/solution-architect.md" python3 "$BUILD" --check

fresh
sed -i 's/^Sei una session su una position/Sei un agente su una position/' "$WORK/p/prompt/solution-architect.md"
case_ "the frame changed after the prompt" 1 "FRAME" python3 "$BUILD" --check

fresh
rm "$AGENT"
case_ "no prompt" 1 "MISSING agents/solution-architect.md" python3 "$BUILD" --check

fresh
printf '\n- **Una regola nuova.**\n' >>"$WORK/p/contract/core.md"
python3 "$BUILD" >/dev/null
case_ "the prompt regenerated after the change passes" 0 "FAULTS=0" python3 "$BUILD" --check

fresh
rm "$WORK/p/contract/core.md"
case_ "a contract file missing is a usage error" 2 "contract/core.md is missing" python3 "$BUILD" --check

printf 'CASES=%s PASSED=%s FAILED=%s\n' "$((passed + failed))" "$passed" "$failed"
[[ "$failed" -eq 0 ]]
