#!/usr/bin/env bash
# Test of check-mandate.py: a complete mandate passes, every form defect stops it.
#
# A sample mandate of the solution architect, written here without the names of an instance, names
# three projects in the Targets table. Each case starts from it, breaks it in one place, and checks
# the exit and the line that names the defect. The last cases check the forms themselves: empty,
# they do not pass; and they name no tool.
#
# Usage: bash mandate-test.sh        exit 0 if every case gives the expected outcome

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$HERE/../bin/check-mandate.py"
FORMS="$HERE/../mandates"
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

# drops a second-level section: from its heading to the next heading
without_section() {
  awk -v title="## $2" '$0 == title {skip = 1; next} /^## / {skip = 0} !skip' "$1"
}

cat >"$WORK/sa.md" <<'EOF'
# Mandato — position `sa-import`

## Intent

Il modulo di import legge i file dei fornitori senza perdere righe.

## End state

Ogni file del banco di prova si importa senza righe scartate.

## Superior architecture

architecture/design.md, work package 20261126-1200-import-senza-perdite

## Targets

| Target | Path | Relation |
| --- | --- | --- |
| servizio | ../../../servizio | read, mandate |
| fornitori | ../../../fornitori | `read` |
| documentazione | ../../../documentazione | act |

## Root

changes/import/structure.json; la root coincide con la seat

## Scope

Il modulo di import e i suoi test.

## Out of scope

Lo schema del database; il modulo di export.

## Constraints

Non cambi il formato dei file in ingresso.

## Acceptance criteria

1. `make test-import` esce 0 sul banco di prova.

## Budget

10 ore di session.

## Delegated authority

Leggere tutto il target; scrivere nella root; innestare position item nel proprio subtree.

## Irreversible

Nessuna oltre quelle del core.

## Escalation conditions

Un impatto fuori dallo scope; il 75% del budget speso.

## Kill criteria

Budget esaurito.

## Harness

none

## Position wiring

none
EOF

# — change mandate —
case_ "SA complete passes" 0 "FIELDS=16 PROBLEMS=0" python3 "$CHECK" --role solution-architect "$WORK/sa.md"

without_section "$WORK/sa.md" "Targets" >"$WORK/sa-without-targets.md"
case_ "SA without the Targets field" 1 "MISSING   Targets" python3 "$CHECK" --role solution-architect "$WORK/sa-without-targets.md"

sed 's/^| fornitori | ..\/..\/..\/fornitori | `read` |$/| fornitori | ..\/..\/..\/fornitori | |/' "$WORK/sa.md" >"$WORK/sa-target-without-relation.md"
case_ "SA, a target without relation" 1 "RELATION  Targets: table row 2, «» is not read · act · operate · mandate" \
  python3 "$CHECK" --role solution-architect "$WORK/sa-target-without-relation.md"

sed 's/^| documentazione | ..\/..\/..\/documentazione | act |$/| documentazione | ..\/..\/..\/documentazione | write |/' "$WORK/sa.md" >"$WORK/sa-relation-outside.md"
case_ "SA, a relation outside the vocabulary" 1 "RELATION  Targets: table row 3, «write» is not" \
  python3 "$CHECK" --role solution-architect "$WORK/sa-relation-outside.md"

sed 's/^| servizio | ..\/..\/..\/servizio | read, mandate |$/| servizio | ..\/..\/..\/servizio | read, direct |/' "$WORK/sa.md" >"$WORK/sa-one-value-outside.md"
case_ "SA, a cell with one value inside and one outside the vocabulary" 1 "RELATION  Targets: table row 1, «direct» is not" \
  python3 "$CHECK" --role solution-architect "$WORK/sa-one-value-outside.md"

sed 's/^| Target | Path | Relation |$/| Target | Path |/' "$WORK/sa.md" >"$WORK/sa-without-relation-column.md"
case_ "SA, Targets without the Relation column" 1 "COLUMN    Targets: the column «Relation» is missing" \
  python3 "$CHECK" --role solution-architect "$WORK/sa-without-relation-column.md"

sed '/^| servizio |/d; /^| fornitori |/d; /^| documentazione |/d' "$WORK/sa.md" >"$WORK/sa-targets-header-only.md"
case_ "SA, a Targets table with the header only is empty" 1 "EMPTY     Targets" \
  python3 "$CHECK" --role solution-architect "$WORK/sa-targets-header-only.md"

without_section "$WORK/sa.md" "Constraints" >"$WORK/sa-without-constraints.md"
case_ "SA without a field" 1 "MISSING   Constraints" python3 "$CHECK" --role solution-architect "$WORK/sa-without-constraints.md"

sed 's/^Il modulo di import e i suoi test\.$/<!-- da scrivere -->/' "$WORK/sa.md" >"$WORK/sa-scope-comment.md"
case_ "SA with a comment-only field" 1 "EMPTY     Scope" python3 "$CHECK" --role solution-architect "$WORK/sa-scope-comment.md"

{ cat "$WORK/sa.md"; printf '\n## Budget\n\n5 ore.\n'; } >"$WORK/sa-duplicate.md"
case_ "SA with a duplicate field" 1 "DUPLICATE Budget" python3 "$CHECK" --role solution-architect "$WORK/sa-duplicate.md"

{ printf -- '---\ntype: position\nrole: solution-architect\nparent: ea-servizio\n---\n'; cat "$WORK/sa.md"; } >"$WORK/position.md"
case_ "position file with header passes" 0 "PROBLEMS=0" python3 "$CHECK" --role solution-architect "$WORK/position.md"

# — the forms —
case_ "the core form, empty, does not pass" 1 "FIELDS=13 PROBLEMS=13" python3 "$CHECK" --form "$FORMS/core.md" "$FORMS/core.md"

cat "$FORMS/core.md" "$FORMS/solution-architect.md" >"$WORK/forms-sa.md"
case_ "the SA forms, empty, do not pass" 1 "FIELDS=16 PROBLEMS=16" python3 "$CHECK" --role solution-architect "$WORK/forms-sa.md"

case_ "the forms name no tool" 1 "" grep -r -n -i -E 'antfarm|loom-works' "$FORMS"

# — usage errors —
case_ "missing mandate" 2 "file not found" python3 "$CHECK" --role solution-architect "$WORK/does-not-exist.md"
case_ "missing role" 2 "file not found" python3 "$CHECK" --role none "$WORK/sa.md"
case_ "--signed on a form without Signature" 2 "applies only to a form that has the Signature field" python3 "$CHECK" --role solution-architect --signed "$WORK/sa.md"

printf 'CASES=%s PASSED=%s FAILED=%s\n' "$((passed + failed))" "$passed" "$failed"
[[ "$failed" -eq 0 ]]
