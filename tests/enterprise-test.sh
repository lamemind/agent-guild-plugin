#!/usr/bin/env bash
# The detector on the chain of the enterprise architect and on the positions of its org chart.
#
# Each case builds a seat in a temporary folder, runs stage.py on it and compares the exit code,
# the STAGE line and, where given, one POSITION line with what is expected. The path in the field
# `structure` of a position starts from the seat of the parent, and the paths of the structure of a
# child start from the seat of the child, the folder of its structure file. Synthetic roots only:
# the real target is the business of the dry run.
#
# Usage: enterprise-test.sh [--detector <stage.py>]      Exit: 0 every case passes, 1 otherwise.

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

# expect <name> <expected exit> <expected stage, - if none> <expected line, - if none, ! if no POSITION line> <seat> [args...]
expect() {
    local name=$1 expected_exit=$2 expected_stage=$3 expected_line=$4 seat=$5
    shift 5
    local output exit_code stage line_ok=1
    output="$(python3 "$DETECTOR" "$@" "$seat" 2>"$WORK/stderr")"
    exit_code=$?
    stage="$(sed -n 's/^STAGE=//p' <<<"$output")"
    case "$expected_line" in
        -) ;;
        !) grep -q '^POSITION=' <<<"$output" && line_ok=0 ;;
        *) grep -qxF -- "$expected_line" <<<"$output" || line_ok=0 ;;
    esac
    CASES=$((CASES + 1))
    if [[ $exit_code == "$expected_exit" && "${stage:--}" == "$expected_stage" && $line_ok == 1 ]]; then
        echo "OK      $name"
    else
        echo "FAILED  $name: exit $exit_code (expected $expected_exit), stage ${stage:--} (expected $expected_stage)"
        [[ "$expected_line" == - ]] || echo "        expected line: $expected_line"
        sed 's/^/        /' <<<"$output"
        sed 's/^/        /' "$WORK/stderr"
        FAILED=$((FAILED + 1))
    fi
}

target() {
    local path="$WORK/$1"
    mkdir -p "$path"
    echo "$path"
}

# structure <target> <role> <root> <object type>...: writes structure.json with the object types in their default path
structure() {
    local target=$1 role=$2 root=$3
    shift 3
    python3 - "$target" "$role" "$root" "$@" <<'EOF'
import json, pathlib, sys
FILES = {"as-is", "handover", "requirements", "design", "roadmap", "delivery", "mandate"}
target, role, root, object_types = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]
paths = {object_type: f"{root}/{object_type}.md" if object_type in FILES else f"{root}/{object_type}" for object_type in object_types}
structure = {"version": 1, "role": role, "root": root, "object-types": paths}
(target / "structure.json").write_text(json.dumps(structure, indent=2) + "\n")
EOF
}

product() {
    local file=$1
    shift
    mkdir -p "$(dirname "$file")"
    { echo "---"; printf '%s\n' "$@"; echo "---"; echo "Text of the object."; } >"$file"
}

approval() {  # approval <target> <root> <id> [field: replacement value...]
    local target=$1 root=$2 id=$3
    shift 3
    product "$target/$root/questions/$id.md" "type: question" "status: closed" "recipient: parent" \
        "outcome: approved" "by: human" "$@"
}

# governance_root <name>: an enterprise architect with every entry deliverable closed and an empty org chart
governance_root() {
    local t
    t=$(target "$1")
    structure "$t" enterprise-architect architecture as-is requirements design roadmap questions org-chart
    product "$t/architecture/as-is.md" "status: closed"
    product "$t/architecture/requirements.md" "status: sourced"
    product "$t/architecture/design.md" "status: approved" "approval: 20261126-1430-approve-design"
    approval "$t" architecture 20261126-1430-approve-design
    product "$t/architecture/roadmap.md" "status: closed"
    mkdir -p "$t/architecture/org-chart"
    echo "$t"
}

# position <target> <name> <field: value>...: a position file in the org chart
position() {
    local t=$1 name=$2
    shift 2
    product "$t/architecture/org-chart/$name.md" "type: position" "status: grafted" "parent: ea" "$@"
}

# child <parent seat> <child seat> <role> <status of the as-is>: a child structure in its seat, with the root
# equal to the seat and one deliverable
child() {
    local t=$1 seat=$2 role=$3 status=$4
    mkdir -p "$t/$seat"
    printf '{"version": 1, "role": "%s", "root": ".", "object-types": {"as-is": "as-is.md"}}\n' \
        "$role" >"$t/$seat/structure.json"
    product "$t/$seat/as-is.md" "status: $status"
}

# --- the chain of the enterprise architect ---

t=$(target empty)
expect "no structure, enterprise role: as-is" 0 as-is - "$t" --role enterprise-architect

t=$(target as-is-draft)
structure "$t" enterprise-architect architecture as-is
product "$t/architecture/as-is.md" "status: draft"
expect "as-is in draft" 0 as-is - "$t"

t=$(target design-draft)
structure "$t" enterprise-architect architecture as-is requirements design
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: draft"
expect "requirements sourced, design in draft: design" 0 design - "$t"

t=$(target approved-without-proof)
structure "$t" enterprise-architect architecture as-is requirements design questions
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: approved"
mkdir -p "$t/architecture/questions"
expect "design approved without approval" 1 - - "$t"

t=$(target roadmap-draft)
structure "$t" enterprise-architect architecture as-is requirements design roadmap questions
product "$t/architecture/as-is.md" "status: closed"
product "$t/architecture/requirements.md" "status: sourced"
product "$t/architecture/design.md" "status: approved" "approval: 20261126-1430-approve-design"
approval "$t" architecture 20261126-1430-approve-design
product "$t/architecture/roadmap.md" "status: draft"
expect "design approved, roadmap in draft: roadmap" 0 roadmap - "$t"

t=$(governance_root governance)
expect "roadmap closed: governance, no child" 0 governance ! "$t"

t=$(governance_root redesign)
product "$t/architecture/design.md" "status: draft" "approval: 20261126-1430-approve-design"
expect "redesign: design in draft with the roadmap closed" 0 design - "$t"

t=$(target roadmap-folder)
echo '{"version": 1, "role": "enterprise-architect", "root": "architecture", "object-types": {"roadmap": "architecture/roadmap"}}' >"$t/structure.json"
expect "roadmap declared as a folder" 2 - - "$t"

t=$(target org-chart-file)
echo '{"version": 1, "role": "enterprise-architect", "root": "architecture", "object-types": {"org-chart": "architecture/org-chart.md"}}' >"$t/structure.json"
expect "org chart declared as a file" 2 - - "$t"

t=$(target root-equal-to-the-seat)
echo '{"version": 1, "role": "enterprise-architect", "root": ".", "object-types": {"as-is": "as-is.md"}}' >"$t/structure.json"
product "$t/as-is.md" "status: draft"
expect "root equal to the seat" 0 as-is - "$t"

t=$(governance_root handover-roadmap-adopted)
structure "$t" enterprise-architect architecture as-is handover requirements design roadmap questions org-chart
product "$t/architecture/handover.md" "status: signed-off" "parts: roadmap" "approval: 20261126-0900-sign-off"
approval "$t" architecture 20261126-0900-sign-off
product "$t/architecture/roadmap.md" "origin: adopted" "source: docs/tasks.md@abc1234"
expect "roadmap adopted with the handover signed off: governance" 0 governance - "$t"

t=$(governance_root handover-part-of-another-chain)
structure "$t" enterprise-architect architecture as-is handover requirements design roadmap questions org-chart
product "$t/architecture/handover.md" "status: signed-off" "parts: delivery" "approval: 20261126-0900-sign-off"
approval "$t" architecture 20261126-0900-sign-off
expect "handover part that is an object type of another chain" 1 - - "$t"

# --- the positions of the org chart: faults of the parent, exit 1 ---

t=$(governance_root role-without-structure)
position "$t" 20261126-1500-sa-import "role: solution-architect" "work-package: E1"
expect "position of a role without structure" 1 - - "$t"

t=$(governance_root unknown-role)
position "$t" 20261126-1500-x "role: segment-architect" "structure: changes/x/structure.json"
expect "position of an unknown role" 1 - - "$t"

t=$(governance_root position-without-header)
echo "text only" >"$t/architecture/org-chart/20261126-1500-x.md"
expect "position without header" 1 - - "$t"

t=$(governance_root structure-absolute)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: /tmp/sa-import/structure.json"
expect "structure of the child with an absolute path" 1 - - "$t"

t=$(governance_root structure-other-name)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: changes/sa-import/sa.json"
expect "structure of the child that is not named structure.json" 1 - - "$t"

t=$(governance_root structure-inside-an-object-type)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: architecture/questions/sa-import/structure.json"
expect "structure of the child inside the path of an object type of the parent" 1 - - "$t"

t=$(governance_root structure-through-a-link)
ln -s architecture/questions "$t/link"
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: link/sa-import/structure.json"
expect "structure of the child that reaches an object type of the parent through a symbolic link" 1 - - "$t"

t=$(governance_root structure-around-the-org-chart)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: architecture/structure.json"
expect "seat of the child inside the seat of the parent, around its org chart" 1 - - "$t"

t=$(governance_root structure-of-the-parent)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: structure.json"
expect "seat of the child equal to the seat of the parent" 1 - - "$t"

t=$(governance_root structure-inside-the-root)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: architecture/sa-import/structure.json"
expect "structure of the child inside the root of the parent, outside its object types" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=as-is STRUCTURE=architecture/sa-import/structure.json" "$t"

t=$(governance_root structure-climbs-up)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: ../outside/structure.json"
child "$t" ../outside solution-architect closed
expect "structure of the child that leaves the seat of the parent with .." 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=requirements STRUCTURE=../outside/structure.json" "$t"

t=$(governance_root position-without-status)
product "$t/architecture/org-chart/20261126-1500-sa-import.md" "type: position" "parent: ea" \
    "role: solution-architect" "structure: changes/sa-import/structure.json"
expect "position without status" 1 - - "$t"

t=$(governance_root position-unknown-status)
product "$t/architecture/org-chart/20261126-1500-sa-import.md" "type: position" "status: inserted" "parent: ea" \
    "role: solution-architect" "structure: changes/sa-import/structure.json"
expect "position with a status the contract does not know" 1 - - "$t"

t=$(governance_root item-unknown-status)
product "$t/architecture/org-chart/20261126-1500-item.md" "type: position" "status: active" "role: item"
expect "item position with a status the contract does not know" 1 - - "$t"

t=$(governance_root position-delivered)
product "$t/architecture/org-chart/20261126-1500-item.md" "type: position" "status: delivered" "role: item"
expect "item position delivered" 0 governance ! "$t"

# --- the positions of the org chart: the child line ---

t=$(governance_root item)
position "$t" 20261126-1500-item-deploy "role: item" "work-package: E2"
expect "item position: no line" 0 governance ! "$t"

t=$(governance_root child-without-structure)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: changes/sa-import/structure.json"
expect "child that never entered: the first stage of its chain" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=as-is STRUCTURE=changes/sa-import/structure.json" "$t"

t=$(governance_root child-delivered)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: changes/sa-import/structure.json"
mkdir -p "$t/changes/sa-import"
cat >"$t/changes/sa-import/structure.json" <<'EOF'
{"version": 1, "role": "solution-architect", "root": ".", "object-types": {
  "as-is": "as-is.md", "requirements": "requirements.md", "design": "design.md",
  "roadmap": "roadmap.md", "delivery": "delivery.md", "questions": "questions"}}
EOF
product "$t/changes/sa-import/as-is.md" "status: closed"
product "$t/changes/sa-import/requirements.md" "status: sourced"
product "$t/changes/sa-import/design.md" "status: approved" "approval: 20261126-1600-approve"
approval "$t" changes/sa-import 20261126-1600-approve
product "$t/changes/sa-import/roadmap.md" "status: closed"
product "$t/changes/sa-import/delivery.md" "status: closed"
expect "child delivered" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=delivered STRUCTURE=changes/sa-import/structure.json" "$t"

t=$(governance_root child-incoherent)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: changes/sa-import/structure.json"
child "$t" changes/sa-import solution-architect closed
rm "$t/changes/sa-import/as-is.md"
expect "child with an object type without file: the parent exits 0" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=incoherent-root STRUCTURE=changes/sa-import/structure.json" "$t"

t=$(governance_root child-broken-json)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: changes/sa-import/structure.json"
mkdir -p "$t/changes/sa-import" && echo '{ "version": ' >"$t/changes/sa-import/structure.json"
expect "child with a malformed structure" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=malformed-structure STRUCTURE=changes/sa-import/structure.json" "$t"

t=$(governance_root child-other-role)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: changes/sa-import/structure.json"
child "$t" changes/sa-import enterprise-architect closed
expect "child whose structure declares another role" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=incoherent-root STRUCTURE=changes/sa-import/structure.json" "$t"

t=$(governance_root root-of-the-child-below-its-seat)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: changes/sa-import/structure.json"
mkdir -p "$t/changes/sa-import"
printf '{"version": 1, "role": "solution-architect", "root": "architecture", "object-types": {"as-is": "architecture/as-is.md"}}\n' \
    >"$t/changes/sa-import/structure.json"
product "$t/changes/sa-import/architecture/as-is.md" "status: closed"
expect "root of the child in a folder below its seat" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=requirements STRUCTURE=changes/sa-import/structure.json" "$t"

t=$(target child-object-type-on-the-parent)
echo '{"version": 1, "role": "enterprise-architect", "root": ".", "object-types": {"as-is": "as-is.md", "design": "docs/design.md", "org-chart": "org-chart"}}' >"$t/structure.json"
product "$t/as-is.md" "status: draft"
product "$t/docs/design.md" "status: draft"
product "$t/org-chart/20261126-1500-sa.md" "type: position" "status: launched" "parent: ea" \
    "role: solution-architect" "structure: docs/structure.json"
printf '{"version": 1, "role": "solution-architect", "root": ".", "object-types": {"design": "design.md"}}\n' >"$t/docs/structure.json"
expect "object type of the child on the path of an object type of the parent" 0 as-is \
    "POSITION=20261126-1500-sa ROLE=solution-architect STAGE=incoherent-root STRUCTURE=docs/structure.json" "$t"

t=$(governance_root child-around-the-parent/seat)
position "$t" 20261126-1500-sa "role: solution-architect" "structure: ../structure.json"
printf '{"version": 1, "role": "solution-architect", "root": ".", "object-types": {"as-is": "as-is.md", "spikes": "seat"}}\n' \
    >"$t/../structure.json"
product "$t/../as-is.md" "status: draft"
expect "object type of the child that contains the seat of the parent" 0 governance \
    "POSITION=20261126-1500-sa ROLE=solution-architect STAGE=incoherent-root STRUCTURE=../structure.json" "$t"

t=$(governance_root two-children)
position "$t" 20261126-1500-sa-import "role: solution-architect" "structure: changes/sa-import/structure.json"
position "$t" 20261126-1501-ea-segment "role: enterprise-architect" "structure: changes/ea-segment/structure.json"
position "$t" 20261126-1502-item "role: item"
child "$t" changes/sa-import solution-architect closed
expect "two children: the first at requirements" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=requirements STRUCTURE=changes/sa-import/structure.json" "$t"
expect "two children: the segment position that never entered" 0 governance \
    "POSITION=20261126-1501-ea-segment ROLE=enterprise-architect STAGE=as-is STRUCTURE=changes/ea-segment/structure.json" "$t"

echo
echo "CASES=$CASES FAILED=$FAILED"
[[ $FAILED == 0 ]]
