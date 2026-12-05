#!/usr/bin/env python3
"""Stage detector: reads the standard places of a seat and prints where the mandate starts from.

It reads the chains of the solution architect and of the enterprise architect, and the positions of
the org chart. The contract of the figures, in contract/ of this plugin, calls it the stage detector.

The seat is the folder of the structure file, `structure.json`, and the detector receives it as its
only path: `stage.py <seat>`. The seat lies inside a target, outside every target, or around them.
The detector reads only the structure file and the files of the object types the structure declares.
It never reads the harness, the mandate or the conversation: the stage is a fact of the root, not the
judgment of who works there.

Rules, from the contract of the figures:
- every path of the structure starts from the seat and points inside the root; the root is the seat
  itself (`"root": "."`) or a folder below it
- no structure: no role ever entered, the stage is the first of the chain
- a declared object type is a present object type: an object type without its file is an incoherent root
- the stage is the first of the chain whose deliverable is not closed; all closed = final stage
- an approved or signed-off deliverable carries the id of a question closed `approved`,
  addressed to the parent or to the human: approval is proved, not declared
- an adopted deliverable carries `source: <path>@<commit>` and counts as closed only if the
  handover is signed off and lists it in `parts`; the as-is does not close until the handover
  is signed off
- `parts` carries the adopted object types, or `none` alone when the handover adopts nothing; empty is
  an error, because it cannot be told apart from a forgotten field
- every position of the org chart carries `status`, one of grafted, launched, delivered, pruned
- every position of the org chart that carries a role carries `structure`, the path of the structure
  file of that role. The path starts from the seat of the parent, may leave it with `..` towards
  another target or a folder outside the targets, and ends in `structure.json`. It does not lie
  inside the path of an object type of the parent, and its folder does not lie inside the seat of the
  parent around the org chart of the parent: the child finds the seat of the parent by climbing from
  its position file up to the first structure file, and there it would find its own
- the paths of the object types of a child do not overlap the paths of the object types of the
  parent, nor contain the structure file of the parent. The detector prints the stage of each child
  that carries a role. A child with a broken root does not break the parent: its line says so

Output on stdout: `STAGE=<stage>`, then one line per stage of the chain, then one line
`POSITION=<name> ROLE=<role> STAGE=<stage> STRUCTURE=<path>` per child. Errors go to stderr,
all together, and then STAGE is not printed: the stage of an incoherent root cannot be read.

Exit: 0 stage read · 1 incoherent root · 2 malformed structure or usage error.
"""

import argparse
import dataclasses
import json
import os
import pathlib
import sys

STRUCTURE_FILE_NAME = "structure.json"
STRUCTURE_KEYS = {"version", "role", "root", "object-types", "lock"}
STRUCTURE_VERSION = 1

DRAFT = "draft"
ADOPTED = "adopted"
HANDOVER_TYPE = "handover"
HANDOVER_SIGNED = "signed-off"
NO_PARTS = "none"
QUESTIONS_TYPE = "questions"
QUESTION_CLOSED = "closed"
APPROVED = "approved"
APPROVERS = {"parent", "human"}
ORG_CHART_TYPE = "org-chart"
ITEM = "item"
POSITION_STATUSES = ("grafted", "launched", "delivered", "pruned")
FOLDER_TYPES = {QUESTIONS_TYPE, ORG_CHART_TYPE}

CHILD_INCOHERENT = "incoherent-root"
CHILD_MALFORMED = "malformed-structure"

EXIT_OK = 0
EXIT_INCOHERENT = 1
EXIT_MALFORMED = 2


@dataclasses.dataclass(frozen=True)
class Stage:
    name: str
    object_type: str
    closed_status: str
    needs_approval: bool = False


@dataclasses.dataclass(frozen=True)
class Chain:
    stages: tuple
    final_stage: str


AS_IS = Stage("as-is", object_type="as-is", closed_status="closed")
REQUIREMENTS = Stage("requirements", object_type="requirements", closed_status="sourced")
DESIGN = Stage("design", object_type="design", closed_status="approved", needs_approval=True)
ROADMAP = Stage("roadmap", object_type="roadmap", closed_status="closed")

CHAINS = {
    "solution-architect": Chain(
        stages=(
            AS_IS,
            REQUIREMENTS,
            DESIGN,
            ROADMAP,
            Stage("governance", object_type="delivery", closed_status="closed"),
        ),
        final_stage="delivered",
    ),
    # Both roles reach governance after the roadmap. The solution architect leaves it with the delivery;
    # the enterprise architect never leaves it, because its mandate has no end state.
    "enterprise-architect": Chain(
        stages=(
            AS_IS,
            REQUIREMENTS,
            DESIGN,
            ROADMAP,
        ),
        final_stage="governance",
    ),
}


class MalformedStructure(Exception):
    """The structure cannot be read: exit 2."""


@dataclasses.dataclass
class Structure:
    role: str
    root: pathlib.PurePosixPath
    object_types: dict


@dataclasses.dataclass
class Handover:
    signed: bool
    parts: frozenset


@dataclasses.dataclass
class StageReport:
    stage: Stage
    closed: bool
    label: str
    path: str


@dataclasses.dataclass
class ChildReport:
    position: str
    role: str
    stage: str
    structure: str


def read_header(path):
    """Returns the fields of the header between two `---` lines, or None if missing or malformed."""
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except (OSError, UnicodeDecodeError):
        return None
    if not lines or lines[0].strip() != "---":
        return None
    fields = {}
    for line in lines[1:]:
        if line.strip() == "---":
            return fields
        if not line.strip():
            continue
        key, separator, value = line.partition(":")
        if not separator or not key.strip():
            return None
        fields[key.strip()] = value.strip()
    return None


def split_list(value):
    return frozenset(item.strip() for item in value.split(",") if item.strip())


def is_inside(path, folder):
    """True if `path` is `folder` itself or lies below it."""
    return path.parts[: len(folder.parts)] == folder.parts


def overlaps(first, second):
    return is_inside(first, second) or is_inside(second, first)


def on_disk(seat, path):
    """The absolute path of `path` read from `seat`, with `..` and symbolic links resolved.

    Overlaps between the paths of two seats are checked on these paths, so a seat reached through
    a symbolic link is compared with the place it points to. A part of the path that does not exist
    yet is resolved by name.
    """
    return pathlib.Path(os.path.realpath(seat / path))


def parse_structure(structure_path):
    try:
        data = json.loads(structure_path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        raise MalformedStructure(f"{structure_path}: not a readable JSON ({error})")
    if not isinstance(data, dict):
        raise MalformedStructure(f"{structure_path}: the structure is a JSON object")
    unknown_keys = set(data) - STRUCTURE_KEYS
    if unknown_keys:
        raise MalformedStructure(f"unknown keys in the structure: {', '.join(sorted(unknown_keys))}")
    if data.get("version") != STRUCTURE_VERSION:
        raise MalformedStructure(f"version {data.get('version')!r}: the detector reads version {STRUCTURE_VERSION}")
    role = data.get("role")
    if role not in CHAINS:
        raise MalformedStructure(f"unknown role {role!r}: the detector knows {', '.join(sorted(CHAINS))}")
    root = relative_path(data.get("root"), "root")
    object_types = data.get("object-types")
    if not isinstance(object_types, dict):
        raise MalformedStructure("`object-types` is an object that maps each object type to its path")
    parsed_types = {}
    for object_type, raw_path in object_types.items():
        path = relative_path(raw_path, f"object type {object_type}")
        if path == root or not is_inside(path, root):
            raise MalformedStructure(f"object type {object_type}: {path} lies outside the root {root}")
        parsed_types[object_type] = path
    file_types = {stage.object_type for stage in CHAINS[role].stages} | {HANDOVER_TYPE}
    for object_type, path in parsed_types.items():
        if object_type in file_types and path.suffix != ".md":
            raise MalformedStructure(f"object type {object_type}: it is a file, and its path ends in .md ({path})")
        if object_type in FOLDER_TYPES and path.suffix == ".md":
            raise MalformedStructure(f"object type {object_type}: it is a folder, one file per object ({path})")
    return Structure(role=role, root=root, object_types=parsed_types)


def relative_path(raw_path, what):
    """A path of the structure file: it starts from the seat and never climbs above it."""
    if not isinstance(raw_path, str) or not raw_path.strip():
        raise MalformedStructure(f"{what}: the path is missing")
    path = pathlib.PurePosixPath(raw_path.strip())
    if path.is_absolute() or ".." in path.parts:
        raise MalformedStructure(f"{what}: {raw_path} does not start from the seat")
    return path


class Detector:
    """Reads a root coherent with its structure and collects every incoherence found."""

    def __init__(self, seat, structure):
        self.seat = seat
        self.structure = structure
        self.chain = CHAINS[structure.role]
        self.errors = []

    def run(self):
        self.check_declared_object_types_exist()
        if self.errors:
            return None
        handover = self.read_handover()
        return [self.report_stage(stage, handover) for stage in self.chain.stages]

    def check_declared_object_types_exist(self):
        for object_type, path in self.structure.object_types.items():
            full_path = self.seat / path
            wants_file = path.suffix == ".md"
            present = full_path.is_file() if wants_file else full_path.is_dir()
            if not present:
                kind = "file" if wants_file else "folder"
                self.errors.append(f"object type {object_type}: declared, but the {kind} {path} is not there")

    def header_of(self, object_type):
        path = self.seat / self.structure.object_types[object_type]
        header = read_header(path)
        if header is None:
            self.errors.append(f"object type {object_type}: {self.structure.object_types[object_type]} has no header between two --- lines")
        return header

    def read_handover(self):
        if HANDOVER_TYPE not in self.structure.object_types:
            return None
        header = self.header_of(HANDOVER_TYPE)
        if header is None:
            return Handover(signed=False, parts=frozenset())
        status = header.get("status", "")
        if status not in (DRAFT, HANDOVER_SIGNED):
            self.errors.append(f"object type {HANDOVER_TYPE}: status {status!r}, expected {DRAFT} or {HANDOVER_SIGNED}")
            return Handover(signed=False, parts=frozenset())
        parts = split_list(header.get("parts", ""))
        if not parts:
            self.errors.append(f"object type {HANDOVER_TYPE}: empty `parts`: write the adopted object types, or {NO_PARTS}")
        elif NO_PARTS in parts:
            if len(parts) > 1:
                self.errors.append(f"object type {HANDOVER_TYPE}: `{NO_PARTS}` stands alone in `parts`")
            parts = frozenset()
        else:
            chain_types = {stage.object_type for stage in self.chain.stages}
            for part in sorted(parts - chain_types):
                self.errors.append(f"object type {HANDOVER_TYPE}: the part {part!r} is not an object type of the chain")
        signed = status == HANDOVER_SIGNED and self.approval_is_proven(HANDOVER_TYPE, header)
        return Handover(signed=signed, parts=parts)

    def approval_is_proven(self, object_type, header):
        """True if `approval` points to a question closed `approved` by the parent or the human."""
        question_id = header.get("approval", "")
        if not question_id:
            self.errors.append(f"object type {object_type}: approved without `approval`, the id of the question that proves it")
            return False
        if QUESTIONS_TYPE not in self.structure.object_types:
            self.errors.append(f"object type {object_type}: the approval {question_id} needs the object type {QUESTIONS_TYPE}, which the structure does not declare")
            return False
        question_path = self.seat / self.structure.object_types[QUESTIONS_TYPE] / f"{question_id}.md"
        if not question_path.is_file():
            self.errors.append(f"object type {object_type}: the approval question {question_id} is not in {self.structure.object_types[QUESTIONS_TYPE]}")
            return False
        question = read_header(question_path)
        if question is None:
            self.errors.append(f"object type {object_type}: the question {question_id} has no header between two --- lines")
            return False
        reasons = []
        if question.get("status") != QUESTION_CLOSED:
            reasons.append(f"status {question.get('status')!r} and not {QUESTION_CLOSED}")
        if question.get("outcome") != APPROVED:
            reasons.append(f"outcome {question.get('outcome')!r} and not {APPROVED}")
        if question.get("recipient") not in APPROVERS:
            reasons.append(f"recipient {question.get('recipient')!r} and not {' or '.join(sorted(APPROVERS))}")
        if not question.get("by"):
            reasons.append("no `by` who answered")
        if reasons:
            self.errors.append(f"object type {object_type}: the question {question_id} does not prove the approval: {'; '.join(reasons)}")
            return False
        return True

    def report_stage(self, stage, handover):
        path = self.structure.object_types.get(stage.object_type)
        if path is None:
            return StageReport(stage, closed=False, label="missing", path="-")
        header = self.header_of(stage.object_type)
        if header is None:
            return StageReport(stage, closed=False, label="unreadable", path=str(path))
        if header.get("origin") == ADOPTED:
            closed, label = self.adopted_status(stage, header, handover)
        else:
            closed, label = self.own_status(stage, header)
        if stage.object_type == self.chain.stages[0].object_type and handover is not None and not handover.signed:
            closed, label = False, f"{label}, handover without sign-off"
        return StageReport(stage, closed=closed, label=label, path=str(path))

    def adopted_status(self, stage, header, handover):
        source = header.get("source", "")
        location, separator, commit = source.rpartition("@")
        if not separator or not location or not commit:
            self.errors.append(f"object type {stage.object_type}: adopted without `source: <path>@<commit>`")
            return False, ADOPTED
        if handover is None:
            return False, f"{ADOPTED}, no handover"
        if stage.object_type not in handover.parts:
            return False, f"{ADOPTED}, outside the adopted parts"
        if not handover.signed:
            return False, f"{ADOPTED}, without sign-off"
        return True, f"{ADOPTED}, {HANDOVER_SIGNED}"

    def own_status(self, stage, header):
        status = header.get("status", "")
        if status not in (DRAFT, stage.closed_status):
            self.errors.append(f"object type {stage.object_type}: status {status!r}, expected {DRAFT} or {stage.closed_status}")
            return False, status or "no status"
        if status == DRAFT:
            return False, DRAFT
        if stage.needs_approval and not self.approval_is_proven(stage.object_type, header):
            return False, status
        return True, status

    def own_places(self):
        """The paths of the object types of this seat and its structure file, as absolute paths."""
        places = {object_type: on_disk(self.seat, path) for object_type, path in self.structure.object_types.items()}
        places[STRUCTURE_FILE_NAME] = on_disk(self.seat, STRUCTURE_FILE_NAME)
        return places

    def read_children(self):
        """One report per position of the org chart that carries a role.

        The parent is responsible for what it wrote in the position file: a header, a known
        status, a known role, a structure path that starts from its seat, ends in structure.json,
        stays out of its object types and keeps the climb of the child to the seat of the parent
        free. Those faults are errors of this root. What the child wrote in its own seat only sets
        the stage printed on the child line.
        """
        folder = self.structure.object_types.get(ORG_CHART_TYPE)
        if folder is None:
            return []
        places = self.own_places()
        object_type_places = {name: path for name, path in places.items() if name != STRUCTURE_FILE_NAME}
        seat = on_disk(self.seat, ".")
        org_chart = places[ORG_CHART_TYPE]
        children = []
        for position_file in sorted((self.seat / folder).glob("*.md")):
            header = read_header(position_file)
            where = f"object type {ORG_CHART_TYPE}: {folder / position_file.name}"
            if header is None:
                self.errors.append(f"{where} has no header between two --- lines")
                continue
            status = header.get("status", "")
            if status not in POSITION_STATUSES:
                self.errors.append(f"{where}: status {status!r}, expected one of {', '.join(POSITION_STATUSES)}")
                continue
            role = header.get("role", "")
            if role == ITEM:
                continue
            if role not in CHAINS:
                self.errors.append(f"{where}: unknown role {role!r}: the detector knows {', '.join(sorted(CHAINS))} and {ITEM}")
                continue
            raw_structure = header.get("structure", "")
            if not raw_structure:
                self.errors.append(f"{where}: a position of the role {role} carries `structure`, the path of its structure")
                continue
            structure_path = pathlib.PurePosixPath(raw_structure)
            if structure_path.is_absolute():
                self.errors.append(f"{where}: the structure {raw_structure} is an absolute path: it starts from your seat")
                continue
            if structure_path.name != STRUCTURE_FILE_NAME:
                self.errors.append(f"{where}: the structure {raw_structure} is not a structure file: its name is {STRUCTURE_FILE_NAME}")
                continue
            structure_file = on_disk(self.seat, structure_path)
            holders = sorted(name for name, path in object_type_places.items() if is_inside(structure_file, path))
            if holders:
                self.errors.append(f"{where}: the structure {raw_structure} lies inside the path of your object type {', '.join(holders)}")
                continue
            child_seat = structure_file.parent
            if is_inside(child_seat, seat) and is_inside(org_chart, child_seat):
                self.errors.append(f"{where}: the folder of the structure {raw_structure} lies inside your seat and contains your org chart {folder}: the child would find its own structure file when it climbs to your seat")
                continue
            stage = child_stage(structure_file, role, places.values())
            children.append(ChildReport(position_file.stem, role, stage, str(structure_path)))
        return children


def child_stage(structure_file, role, parent_places):
    """The stage of a child, or a label that says its root cannot be read.

    The child root is incoherent when its structure declares another role, when the path of one of
    its object types overlaps the path of an object type of the parent or contains the structure
    file of the parent, and when the child detector finds its root incoherent.
    """
    if not structure_file.exists():
        return CHAINS[role].stages[0].name
    try:
        structure = parse_structure(structure_file)
    except MalformedStructure:
        return CHILD_MALFORMED
    if structure.role != role:
        return CHILD_INCOHERENT
    child_seat = structure_file.parent
    child_places = [on_disk(child_seat, path) for path in structure.object_types.values()]
    if any(overlaps(child, parent) for child in child_places for parent in parent_places):
        return CHILD_INCOHERENT
    detector = Detector(child_seat, structure)
    reports = detector.run()
    if detector.errors:
        return CHILD_INCOHERENT
    return stage_of(reports, detector.chain.final_stage)


def stage_of(reports, final_stage):
    open_reports = [report for report in reports if not report.closed]
    return open_reports[0].stage.name if open_reports else final_stage


def print_report(reports, final_stage, children):
    print(f"STAGE={stage_of(reports, final_stage)}")
    name_width = max(len(report.stage.name) for report in reports)
    label_width = max(len(report.label) for report in reports)
    for report in reports:
        print(f"{report.stage.name:<{name_width}}  {report.label:<{label_width}}  {report.path}")
    for child in children:
        print(f"POSITION={child.position} ROLE={child.role} STAGE={child.stage} STRUCTURE={child.structure}")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Prints the starting stage of a seat by reading the standard places.")
    parser.add_argument("seat", nargs="?", default=".",
                        help=f"the seat, the folder of {STRUCTURE_FILE_NAME} (default: the current folder)")
    parser.add_argument("--role", default="solution-architect", choices=sorted(CHAINS),
                        help="the role of the mandate, which picks the chain when there is no structure yet")
    arguments = parser.parse_args(argv)

    seat = pathlib.Path(os.path.abspath(arguments.seat))
    if not seat.is_dir():
        print(f"ERROR: the seat {arguments.seat} is not a folder", file=sys.stderr)
        return EXIT_MALFORMED

    structure_path = seat / STRUCTURE_FILE_NAME
    if not structure_path.exists():
        first_stage = CHAINS[arguments.role].stages[0].name
        print(f"STAGE={first_stage}")
        print(f"no structure in {pathlib.Path(arguments.seat) / STRUCTURE_FILE_NAME}: no role ever entered")
        return EXIT_OK

    try:
        structure = parse_structure(structure_path)
    except MalformedStructure as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return EXIT_MALFORMED

    detector = Detector(seat, structure)
    reports = detector.run()
    children = detector.read_children() if reports is not None else []
    if detector.errors:
        for error in detector.errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return EXIT_INCOHERENT
    print_report(reports, detector.chain.final_stage, children)
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main())
