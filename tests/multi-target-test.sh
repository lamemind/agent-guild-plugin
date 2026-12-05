#!/usr/bin/env bash
# Three targets and four dispositions of the seat.
#
# Every disposition builds the same three targets, alpha, beta and gamma, in a folder of its own,
# and puts the seat of a role in a different place:
#   1. the seat at the top level of alpha, the root in architecture/
#   2. the seat in documentation/, a folder outside every target, the root equal to the seat
#   3. the seat in the folder that contains the three targets, the root equal to the seat
#   4. an enterprise architect with its seat at the top level of alpha, and a solution architect it
#      launched with its seat in beta: the field `structure` of the position leaves the seat of the
#      parent with ..
# In each disposition the detector exits 0 and prints the expected stage, in the fourth also the
# stage of the launched position; an object type declared without its file makes it exit 1.
#
# --detector runs the same cases on another copy of the detector, and PASSED_DISPOSITIONS tells which
# dispositions that copy reads: a detector that refuses a root equal to the folder it receives, or a
# `structure` that climbs up with .., passes only the first.
#
# Usage: multi-target-test.sh [--detector <stage.py>]
# Output: one line per case, then PASSED_DISPOSITIONS=<the dispositions whose cases all pass>.
# Exit: 0 if every case passes, 1 otherwise.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DETECTOR="$HERE/../bin/stage.py"
if [[ "${1:-}" == "--detector" ]]; then
    DETECTOR="$2"
fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

CASES=0
FAILED=0
declare -A DISPOSITION_FAILED=([1]=0 [2]=0 [3]=0 [4]=0)

# expect <disposition> <name> <expected exit> <expected stage, - if none> <expected line, - if none> <seat>
expect() {
    local disposition=$1 name=$2 expected_exit=$3 expected_stage=$4 expected_line=$5 seat=$6
    local output exit_code stage
    output="$(python3 "$DETECTOR" "$seat" 2>"$WORK/stderr")"
    exit_code=$?
    stage="$(sed -n 's/^STAGE=//p' <<<"$output")"
    CASES=$((CASES + 1))
    if [[ $exit_code == "$expected_exit" && "${stage:--}" == "$expected_stage" ]] \
        && { [[ "$expected_line" == - ]] || grep -qxF -- "$expected_line" <<<"$output"; }; then
        echo "OK      $disposition · $name"
    else
        echo "FAILED  $disposition · $name: exit $exit_code (expected $expected_exit), stage ${stage:--} (expected $expected_stage)"
        [[ "$expected_line" == - ]] || echo "        expected line: $expected_line"
        sed 's/^/        /' <<<"$output"
        sed 's/^/        /' "$WORK/stderr"
        FAILED=$((FAILED + 1))
        DISPOSITION_FAILED[$disposition]=1
    fi
}

# product <file> <field: value>...: an object with the given header
product() {
    local file=$1
    shift
    mkdir -p "$(dirname "$file")"
    { echo "---"; printf '%s\n' "$@"; echo "---"; echo "Text of the object."; } >"$file"
}

# targets <folder>: the three targets, each with a file of its own, and prints the folder
targets() {
    local folder="$WORK/$1" name
    for name in alpha beta gamma; do
        mkdir -p "$folder/$name/src"
        echo "# $name" >"$folder/$name/README.md"
        echo "print('$name')" >"$folder/$name/src/main.py"
    done
    echo "$folder"
}

# structure <seat> <role> <root> <object type>...: structure.json in the seat, every object type in its
# default name below the root
structure() {
    local seat=$1 role=$2 root=$3
    shift 3
    python3 - "$seat" "$role" "$root" "$@" <<'PYTHON'
import json, pathlib, sys
FILES = {"as-is", "handover", "requirements", "design", "roadmap", "delivery", "mandate"}
seat, role, root, object_types = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]
prefix = "" if root == "." else f"{root}/"
paths = {t: f"{prefix}{t}.md" if t in FILES else f"{prefix}{t}" for t in object_types}
seat.mkdir(parents=True, exist_ok=True)
(seat / "structure.json").write_text(json.dumps({"version": 1, "role": role, "root": root, "object-types": paths}, indent=2) + "\n")
PYTHON
}

# approved_design <root folder>: a design approved by a question closed `approved` by the human
approved_design() {
    product "$1/design.md" "status: approved" "approval: 20261203-0900-approve-design"
    product "$1/questions/20261203-0900-approve-design.md" "type: question" "status: closed" \
        "recipient: parent" "outcome: approved" "by: human"
}

# --- 1. the seat at the top level of a target, the root in architecture/ ---

d=$(targets one)
structure "$d/alpha" solution-architect architecture as-is requirements
product "$d/alpha/architecture/as-is.md" "status: closed"
product "$d/alpha/architecture/requirements.md" "status: draft"
expect 1 "seat at the top level of alpha, root architecture/: requirements" 0 requirements - "$d/alpha"
rm "$d/alpha/architecture/requirements.md"
expect 1 "object type declared without its file" 1 - - "$d/alpha"

# --- 2. the seat in a folder outside every target, the root equal to the seat ---

d=$(targets two)
structure "$d/documentation" solution-architect . as-is requirements design
product "$d/documentation/as-is.md" "status: closed"
product "$d/documentation/requirements.md" "status: sourced"
product "$d/documentation/design.md" "status: draft"
expect 2 "seat in documentation/ outside the targets, root equal to the seat: design" 0 design - "$d/documentation"
rm "$d/documentation/design.md"
expect 2 "object type declared without its file" 1 - - "$d/documentation"

# --- 3. the seat in the folder that contains the targets, the root equal to the seat ---

d=$(targets three)
structure "$d" solution-architect . as-is requirements design roadmap questions
product "$d/as-is.md" "status: closed"
product "$d/requirements.md" "status: sourced"
approved_design "$d"
product "$d/roadmap.md" "status: draft"
expect 3 "seat around alpha, beta and gamma, root equal to the seat: roadmap" 0 roadmap - "$d"
rm "$d/roadmap.md"
expect 3 "object type declared without its file" 1 - - "$d"

# --- 4. a position launched with its seat in another target ---

POSITION=20261203-1000-sa-beta
CHILD_STRUCTURE=../beta/structure.json
d=$(targets four)
structure "$d/alpha" enterprise-architect architecture as-is requirements design roadmap questions org-chart
product "$d/alpha/architecture/as-is.md" "status: closed"
product "$d/alpha/architecture/requirements.md" "status: sourced"
approved_design "$d/alpha/architecture"
product "$d/alpha/architecture/roadmap.md" "status: closed"
product "$d/alpha/architecture/org-chart/$POSITION.md" "type: position" "status: launched" "parent: ea" \
    "role: solution-architect" "work-package: W1" "structure: $CHILD_STRUCTURE"
structure "$d/beta" solution-architect architecture as-is requirements design
product "$d/beta/architecture/as-is.md" "status: closed"
product "$d/beta/architecture/requirements.md" "status: sourced"
product "$d/beta/architecture/design.md" "status: draft"
expect 4 "enterprise architect in alpha: governance, and the line of the solution architect in beta at design" \
    0 governance "POSITION=$POSITION ROLE=solution-architect STAGE=design STRUCTURE=$CHILD_STRUCTURE" "$d/alpha"
expect 4 "the seat of the solution architect in beta, read directly: design" 0 design - "$d/beta"
rm "$d/beta/architecture/design.md"
expect 4 "object type of the child without its file: the parent exits 0, the child line says so" \
    0 governance "POSITION=$POSITION ROLE=solution-architect STAGE=incoherent-root STRUCTURE=$CHILD_STRUCTURE" "$d/alpha"
expect 4 "object type of the child without its file, the seat of the child read directly" 1 - - "$d/beta"
rm "$d/alpha/architecture/roadmap.md"
expect 4 "object type of the parent without its file" 1 - - "$d/alpha"

passed=()
for disposition in 1 2 3 4; do
    [[ ${DISPOSITION_FAILED[$disposition]} == 0 ]] && passed+=("$disposition")
done
echo
echo "CASES=$CASES FAILED=$FAILED"
echo "PASSED_DISPOSITIONS=$(IFS=,; echo "${passed[*]}")"
[[ $FAILED == 0 ]]
