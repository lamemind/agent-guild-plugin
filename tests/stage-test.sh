#!/usr/bin/env bash
# Test of the stage detector on synthetic roots, built in a temporary folder.
#
# Each case builds a seat with its structure and its deliverables, runs stage.py on the seat and
# compares the exit code and the STAGE line with what is expected. In most cases the seat is the top
# level of a target and the root is architecture/; the last section moves the seat and the root. No
# real target: the real cases belong to the dry run with the blind agent.
#
# Usage: stage-test.sh        Exit: 0 if every case passes, 1 otherwise.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DETECTOR="$HERE/../bin/stage.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

CASES=0
FAILED=0

# expect <name> <expected exit> <expected stage, - if none> <seat> [stage.py arguments...]
expect() {
    local name=$1 expected_exit=$2 expected_stage=$3 seat=$4
    shift 4
    local output exit_code stage
    output="$(python3 "$DETECTOR" "$@" "$seat" 2>"$WORK/stderr")"
    exit_code=$?
    stage="$(sed -n 's/^STAGE=//p' <<<"$output")"
    CASES=$((CASES + 1))
    if [[ $exit_code == "$expected_exit" && "${stage:--}" == "$expected_stage" ]]; then
        echo "OK      $name"
    else
        echo "FAILED  $name: exit $exit_code (expected $expected_exit), stage ${stage:--} (expected $expected_stage)"
        sed 's/^/        /' "$WORK/stderr"
        FAILED=$((FAILED + 1))
    fi
}

# target <name>: creates an empty target and prints its path
target() {
    local path="$WORK/$1"
    mkdir -p "$path"
    echo "$path"
}

# structure <target> <object type>...: writes structure.json with the object types in their default paths
structure() {
    local target=$1
    shift
    python3 - "$target" "$@" <<'EOF'
import json, pathlib, sys
DEFAULTS = {
    "mandate": "architecture/mandate.md", "as-is": "architecture/as-is.md",
    "handover": "architecture/handover.md", "requirements": "architecture/requirements.md",
    "design": "architecture/design.md", "views": "architecture/views", "roadmap": "architecture/roadmap.md",
    "delivery": "architecture/delivery.md", "questions": "architecture/questions",
    "decisions": "architecture/decisions", "spikes": "architecture/spikes", "org-chart": "architecture/org-chart",
}
target, object_types = pathlib.Path(sys.argv[1]), sys.argv[2:]
structure = {"version": 1, "role": "solution-architect", "root": "architecture",
             "object-types": {object_type: DEFAULTS[object_type] for object_type in object_types}}
(target / "structure.json").write_text(json.dumps(structure, indent=2) + "\n")
EOF
}

# product <file> <field: value>...: writes an object with the given header
product() {
    local file=$1
    shift
    mkdir -p "$(dirname "$file")"
    { echo "---"; printf '%s\n' "$@"; echo "---"; echo "Text of the object."; } >"$file"
}

# approval <target> <id> [field: replacement value...]: writes a closed approval question
approval() {
    local target=$1 id=$2
    shift 2
    local fields=("type: question" "status: closed" "recipient: parent" "outcome: approved" "by: human")
    product "$target/architecture/questions/$id.md" "${fields[@]}" "$@"
}

A="$WORK"  # folder that holds the targets

# --- missing or malformed structure ---

t=$(target empty)
expect "missing structure: as-is" 0 as-is "$t"

t=$(target structure-option)
expect "--structure, an option the detector no longer takes: usage error" 2 - "$t" --structure "$A/none.json"

expect "seat that is not there: usage error" 2 - "$A/does-not-exist"

t=$(target broken-json)
echo '{ "version": 1, ' >"$t/structure.json"
expect "invalid JSON" 2 - "$t"

t=$(target unknown-role)
echo '{"version": 1, "role": "enterprise", "root": "architecture", "object-types": {}}' >"$t/structure.json"
expect "unknown role" 2 - "$t"

t=$(target unknown-key)
echo '{"version": 1, "role": "solution-architect", "root": "architecture", "blocks": {}}' >"$t/structure.json"
expect "unknown key in the structure: the old blocks" 2 - "$t"

t=$(target outside-root)
echo '{"version": 1, "role": "solution-architect", "root": "architecture", "object-types": {"as-is": "docs/as-is.md"}}' >"$t/structure.json"
expect "object type outside the root" 2 - "$t"

t=$(target climbs-up)
echo '{"version": 1, "role": "solution-architect", "root": "architecture", "object-types": {"as-is": "architecture/../as-is.md"}}' >"$t/structure.json"
expect "path that climbs up with .." 2 - "$t"

t=$(target deliverable-folder)
echo '{"version": 1, "role": "solution-architect", "root": "architecture", "object-types": {"as-is": "architecture/as-is"}}' >"$t/structure.json"
expect "stage deliverable declared as a folder" 2 - "$t"

# --- incoherent root ---

t=$(target object-type-without-file)
structure "$t" as-is requirements
product "$t/architecture/as-is.md" "status: closed"
expect "object type declared without its file" 1 - "$t"

t=$(target folder-without-folder)
structure "$t" as-is questions
product "$t/architecture/as-is.md" "status: draft"
expect "folder object type declared without the folder" 1 - "$t"

t=$(target without-header)
structure "$t" as-is
mkdir -p "$t/architecture" && echo "text only" >"$t/architecture/as-is.md"
expect "deliverable without header" 1 - "$t"

t=$(target unknown-status)
structure "$t" as-is requirements
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: closed"
expect "status the chain does not know" 1 - "$t"

# --- chain without handover ---

t=$(target as-is-draft)
structure "$t" as-is
product "$t/architecture/as-is.md" "status: draft"
expect "as-is in draft" 0 as-is "$t"

t=$(target requirements-missing)
structure "$t" as-is
product "$t/architecture/as-is.md" "status: closed"
expect "as-is closed, requirements missing" 0 requirements "$t"

t=$(target design-draft)
structure "$t" as-is requirements design
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: draft"
expect "requirements sourced, design in draft" 0 design "$t"

t=$(target approved-without-proof)
structure "$t" as-is requirements design questions
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: approved"
mkdir -p "$t/architecture/questions"
expect "design approved without approval" 1 - "$t"

t=$(target approved-question-open)
structure "$t" as-is requirements design questions
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: approved" "approval: 20261126-1430-approve-design"
product "$t/architecture/questions/20261126-1430-approve-design.md" "type: question" "status: open" "recipient: parent"
expect "design approved with the question still open" 1 - "$t"

t=$(target approved-by-spike)
structure "$t" as-is requirements design questions
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: approved" "approval: 20261126-1430-approve-design"
approval "$t" 20261126-1430-approve-design "recipient: spike"
expect "design approved by a question not addressed to the parent" 1 - "$t"

t=$(target approved-without-questions-type)
structure "$t" as-is requirements design
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: approved" "approval: 20261126-1430-approve-design"
expect "approval without the questions object type in the structure" 1 - "$t"

t=$(target roadmap)
structure "$t" as-is requirements design questions
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: approved" "approval: 20261126-1430-approve-design"
approval "$t" 20261126-1430-approve-design
expect "design approved and proved: roadmap" 0 roadmap "$t"

t=$(target governance)
structure "$t" as-is requirements design roadmap questions
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: approved" "approval: 20261126-1430-approve-design"
approval "$t" 20261126-1430-approve-design
product "$t/architecture/roadmap.md" "status: closed"
expect "roadmap closed: governance" 0 governance "$t"

product "$t/architecture/delivery.md" "status: closed"
structure "$t" as-is requirements design roadmap delivery questions
expect "delivery closed: delivered" 0 delivered "$t"

t=$(target redesign)
structure "$t" as-is requirements design roadmap questions
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: draft" "approval: 20261126-1430-approve-design"
approval "$t" 20261126-1430-approve-design
product "$t/architecture/roadmap.md" "status: closed"
expect "redesign: design back to draft with the roadmap closed" 0 design "$t"

# --- handover ---

# handover_target <name> <handover status> <parts> <design status>: as-is closed, requirements and roadmap adopted
handover_target() {
    local name=$1 handover_status=$2 parts=$3 design_status=$4
    local t
    t=$(target "$name")
    structure "$t" as-is handover requirements design roadmap questions
    product "$t/architecture/as-is.md" "status: closed"
    product "$t/architecture/handover.md" "status: $handover_status" "parts: $parts" "approval: 20261126-0900-sign-off"
    approval "$t" 20261126-0900-sign-off
    product "$t/architecture/requirements.md" "origin: adopted" "source: docs/spec/v3.yaml@abc1234"
    product "$t/architecture/roadmap.md" "origin: adopted" "source: docs/tasks.md@abc1234"
    product "$t/architecture/design.md" "status: $design_status" "approval: 20261126-1430-approve-design"
    approval "$t" 20261126-1430-approve-design
    echo "$t"
}

t=$(handover_target handover-without-sign-off draft "requirements, roadmap" draft)
expect "handover without sign-off: as-is" 0 as-is "$t"

t=$(handover_target handover-signed-off-design-draft signed-off "requirements, roadmap" draft)
expect "handover signed off, design in draft: design" 0 design "$t"

t=$(handover_target handover-signed-off-design-approved signed-off "requirements, roadmap" approved)
expect "handover signed off, design approved: governance" 0 governance "$t"

t=$(handover_target roadmap-outside-parts signed-off "requirements" approved)
expect "roadmap adopted but outside the adopted parts: roadmap" 0 roadmap "$t"

t=$(handover_target unknown-part signed-off "requirements, epics" approved)
expect "handover part that is not an object type of the chain: the old epics" 1 - "$t"

t=$(handover_target sign-off-rejected signed-off "requirements, roadmap" approved)
approval "$t" 20261126-0900-sign-off "outcome: rejected"
expect "sign-off declared with the question rejected" 1 - "$t"

t=$(handover_target adopted-without-source signed-off "requirements, roadmap" approved)
product "$t/architecture/requirements.md" "origin: adopted" "source: docs/spec/v3.yaml"
expect "adopted deliverable without commit in the source" 1 - "$t"

# handover_none <name> <parts>: as-is closed, handover signed off with the given parts, nothing else
handover_none() {
    local t
    t=$(target "$1")
    structure "$t" as-is handover questions
    product "$t/architecture/as-is.md" "status: closed"
    product "$t/architecture/handover.md" "status: signed-off" "parts:$2" "approval: 20261126-0900-sign-off"
    approval "$t" 20261126-0900-sign-off
    echo "$t"
}

t=$(handover_none handover-without-parts " none")
expect "signed-off handover that adopts nothing: requirements" 0 requirements "$t"

t=$(handover_none empty-parts "")
expect "handover with empty parts" 1 - "$t"

t=$(handover_none none-with-others " none, requirements")
expect "none together with other parts" 1 - "$t"

t=$(target adopted-without-handover)
structure "$t" as-is requirements
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "origin: adopted" "source: docs/spec/v3.yaml@abc1234"
expect "adopted deliverable without handover: requirements" 0 requirements "$t"

# --- the seat and the root ---

t=$(target seat-below-the-top-level)
mkdir -p "$t/docs"
structure "$t/docs" as-is
product "$t/docs/architecture/as-is.md" "status: closed"
expect "seat in a folder of the target: the paths start from the seat" 0 requirements "$t/docs"
expect "the top level of the same target is a seat without structure" 0 as-is "$t"

t=$(target root-equal-to-the-seat)
echo '{"version": 1, "role": "solution-architect", "root": ".", "object-types": {"as-is": "as-is.md", "requirements": "requirements.md"}}' >"$t/structure.json"
product "$t/as-is.md" "status: closed"
product "$t/requirements.md" "status: draft"
expect "root equal to the seat" 0 requirements "$t"

rm "$t/requirements.md"
expect "root equal to the seat, object type declared without its file" 1 - "$t"

t=$(target root-climbs-up)
echo '{"version": 1, "role": "solution-architect", "root": "../architecture", "object-types": {}}' >"$t/structure.json"
expect "root above the seat" 2 - "$t"

t=$(target object-type-is-the-root)
echo '{"version": 1, "role": "solution-architect", "root": ".", "object-types": {"questions": "."}}' >"$t/structure.json"
expect "object type whose path is the root" 2 - "$t"

echo
echo "CASES=$CASES FAILED=$FAILED"
[[ $FAILED == 0 ]]
