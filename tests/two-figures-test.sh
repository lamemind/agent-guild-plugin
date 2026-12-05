#!/usr/bin/env bash
# Two roles on the same target.
#
# Builds one target with two roots: the enterprise architect at the top, its seat at the top level
# of the target, and a solution architect it launched, with its seat in changes/sa-import/ and its
# root equal to its seat. Runs the detector on each seat: exit 0 and the stage of each role. An object
# type declared without its file, in either root, makes the detector exit 1.
#
# --detector runs the same cases on another copy of the detector: a detector that knows only the
# chain of the solution architect fails them.
#
# Usage: two-figures-test.sh [--detector <stage.py>]      Exit: 0 every case passes, 1 otherwise.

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

# expect <name> <expected exit> <expected stage, - if none> <expected line, - if none> <seat> [detector arguments...]
expect() {
    local name=$1 expected_exit=$2 expected_stage=$3 expected_line=$4 seat=$5
    shift 5
    local output exit_code stage
    output="$(python3 "$DETECTOR" "$@" "$seat" 2>"$WORK/stderr")"
    exit_code=$?
    stage="$(sed -n 's/^STAGE=//p' <<<"$output")"
    CASES=$((CASES + 1))
    if [[ $exit_code == "$expected_exit" && "${stage:--}" == "$expected_stage" ]] \
        && { [[ "$expected_line" == - ]] || grep -qxF -- "$expected_line" <<<"$output"; }; then
        echo "OK      $name"
    else
        echo "FAILED  $name: exit $exit_code (expected $expected_exit), stage ${stage:--} (expected $expected_stage)"
        [[ "$expected_line" == - ]] || echo "        expected line: $expected_line"
        sed 's/^/        /' <<<"$output"
        sed 's/^/        /' "$WORK/stderr"
        FAILED=$((FAILED + 1))
    fi
}

# product <file> <field: value>...
product() {
    local file=$1
    shift
    mkdir -p "$(dirname "$file")"
    { echo "---"; printf '%s\n' "$@"; echo "---"; echo "Text of the object."; } >"$file"
}

# two_roots <name>: a target with the enterprise architect in governance and a solution architect in requirements
two_roots() {
    local t="$WORK/$1"
    mkdir -p "$t"
    cat >"$t/structure.json" <<'EOF'
{
  "version": 1,
  "role": "enterprise-architect",
  "root": "architecture",
  "object-types": {
    "as-is": "architecture/as-is.md",
    "requirements": "architecture/requirements.md",
    "design": "architecture/design.md",
    "roadmap": "architecture/roadmap.md",
    "questions": "architecture/questions",
    "org-chart": "architecture/org-chart"
  }
}
EOF
    product "$t/architecture/as-is.md" "status: closed"
    product "$t/architecture/requirements.md" "status: sourced"
    product "$t/architecture/design.md" "status: approved" "approval: 20261126-1430-approve-design"
    product "$t/architecture/questions/20261126-1430-approve-design.md" \
        "type: question" "status: closed" "recipient: parent" "outcome: approved" "by: human"
    product "$t/architecture/roadmap.md" "status: closed"
    product "$t/architecture/org-chart/20261126-1500-sa-import.md" \
        "type: position" "status: launched" "role: solution-architect" "parent: ea" "work-package: E1" \
        "structure: changes/sa-import/structure.json"
    mkdir -p "$t/changes/sa-import"
    cat >"$t/changes/sa-import/structure.json" <<'EOF'
{
  "version": 1,
  "role": "solution-architect",
  "root": ".",
  "object-types": {
    "as-is": "as-is.md",
    "requirements": "requirements.md"
  }
}
EOF
    product "$t/changes/sa-import/as-is.md" "status: closed"
    product "$t/changes/sa-import/requirements.md" "status: draft"
    echo "$t"
}

SA_SEAT=changes/sa-import
SA_STRUCTURE=$SA_SEAT/structure.json

t=$(two_roots two-roots)
expect "first structure, the enterprise role: governance" 0 governance - "$t"
expect "first structure, the line of the child" 0 governance \
    "POSITION=20261126-1500-sa-import ROLE=solution-architect STAGE=requirements STRUCTURE=$SA_STRUCTURE" "$t"
expect "second structure, the solution architect: requirements" 0 requirements - "$t/$SA_SEAT"

t=$(two_roots object-type-missing-enterprise)
rm "$t/architecture/roadmap.md"
expect "object type without file in the enterprise root" 1 - - "$t"

t=$(two_roots object-type-missing-solution)
rm "$t/changes/sa-import/requirements.md"
expect "object type without file in the root of the solution architect" 1 - - "$t/$SA_SEAT"

echo
echo "CASES=$CASES FAILED=$FAILED"
[[ $FAILED == 0 ]]
