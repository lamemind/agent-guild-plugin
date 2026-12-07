#!/usr/bin/env python3
"""Checks that a mandate carries every field of its form, and carries it filled.

The check exists so that "the mandate is complete" is not the judgment of whoever receives it:
a missing or empty field is a question to the parent before any work, and here a command
names it.

A mandate is a Markdown file with one second-level heading per field. If the file opens with
a header between two `---` lines, like the file of a position, the header is skipped and the
mandate is the text below it.

The forms live in mandates/ at the top of the plugin, and they are the only copy of the fields: every
second-level heading of a form is a mandatory field; a table under a heading of the form asks,
under the same field of the mandate, for a table with those columns. Several forms add up in the
given order: --role <name> means mandates/core.md plus mandates/<name>.md.

A field is present when under its heading there is at least one line of content: not empty,
not an HTML comment, not the header or the separator of a table.

In the «Relation» column, the column of the Targets table, the cell holds one or more values separated by commas, each one of
read · act · operate · mandate: a target named without a relation is a missing relation. The check
reads only the table: a project named only in the prose of another field escapes it, and so does a
path that does not exist.

With --parent <mandate of the parent> the check also compares the two Targets tables, so that a position
does not widen its own rights through a child. Each row of the child is judged by its path, whatever the
name in the «Target» column:
  - a path equal to the one of a target where the parent holds mandate takes any relation
  - any other path inside a target of the parent, or inside the seat of the parent, takes read alone
  - a path outside all of them is not in the mandate of the parent
Every row of the parent with a path counts as a target. The paths are compared after resolving .. and
symbolic links, and the two tables start from different folders: --base is the folder the paths of the
checked mandate start from, that is the seat of the parent, and --parent-base the one of the mandate of
the parent. Without the option, each is the folder of its own file, which is right for a mandate written
by the human and wrong for the file of a position and for a registered copy of a mandate.

Usage: check-mandate.py --role <role> <mandate>
       check-mandate.py --role <role> <mandate> --parent <mandate of the parent> [--base <folder>] [--parent-base <folder>]
Exit: 0 if the mandate is complete and, with --parent, within the mandate of the parent; 1 if it is not
(one line per problem); 2 on usage error, a mandate of the parent that names no target included.
"""

import argparse
import os
import pathlib
import re
import sys

FORMS_DIRECTORY = pathlib.Path(__file__).resolve().parent.parent / "mandates"
CORE_FORM = FORMS_DIRECTORY / "core.md"

FIELD_HEADING = re.compile(r"^##\s+(.+?)\s*#*\s*$")
HTML_COMMENT = re.compile(r"<!--.*?-->", re.DOTALL)
TABLE_SEPARATOR = re.compile(r"^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$")


class Vocabulary:
    """A table column whose cells take values from a closed list."""

    def __init__(self, column, allowed, label, several):
        self.column = column
        self.allowed = allowed
        self.label = label
        self.several = several

    def bad_values(self, cell):
        """The values of the cell outside the list; an empty cell gives one empty value."""
        if self.several:
            values = [normalize_name(value) for value in cell.split(",") if value.strip()]
        else:
            values = [normalize_name(cell)]
        return [value for value in values or [""] if value not in self.allowed]


VOCABULARIES = (
    Vocabulary("relation", ("read", "act", "operate", "mandate"), "RELATION", several=True),
)


class Table:
    def __init__(self, columns, rows):
        self.columns = columns
        self.rows = rows


class Section:
    def __init__(self, title):
        self.title = title
        self.lines = []

    def content_lines(self):
        """The lines that count as content: no comments, no table headers or separators."""
        lines = [line.strip() for line in HTML_COMMENT.sub("", "\n".join(self.lines)).splitlines()]
        content = []
        for index, line in enumerate(lines):
            if not line or TABLE_SEPARATOR.match(line):
                continue
            if is_table_header(lines, index):
                continue
            content.append(line)
        return content

    def tables(self):
        lines = [line.strip() for line in HTML_COMMENT.sub("", "\n".join(self.lines)).splitlines()]
        tables = []
        index = 0
        while index < len(lines):
            if is_table_header(lines, index):
                columns = split_cells(lines[index])
                index += 2
                rows = []
                while index < len(lines) and lines[index].startswith("|"):
                    rows.append(split_cells(lines[index]))
                    index += 1
                tables.append(Table(columns, rows))
            else:
                index += 1
        return tables


class ParentMandate:
    """What the Targets table of a child is compared with: the targets of the parent and its seat."""

    def __init__(self, mandate_path, base, seat):
        section = find_section(read_sections(mandate_path), "targets")
        self.targets = [(resolve(base, path), relations)
                        for _, path, relations in (target_rows(section) if section else []) if path]
        if not self.targets:
            raise ValueError(f"the mandate of the parent {mandate_path} names no target")
        self.seat = resolve(seat, ".")

    def problems(self, section):
        """One problem per row of the child that the mandate of the parent does not cover."""
        rows = target_rows(section) if section else []
        if not rows:
            return ["PARENT    Targets: no row to compare with the mandate of the parent"]
        problems = []
        for number, path, relations in rows:
            if not path:
                problems.append(f"PARENT    Targets: table row {number} has no path")
                continue
            folder = resolve(self.seat, path)
            if not any(folder.is_relative_to(place) for place in [self.seat, *(target for target, _ in self.targets)]):
                problems.append(f"PARENT    Targets: table row {number}, «{path}» is outside the targets and the seat "
                                f"of the parent ({folder})")
                continue
            if any(folder == target and "mandate" in granted for target, granted in self.targets):
                continue
            for relation in sorted(relations - {"read"}):
                problems.append(f"PARENT    Targets: table row {number}, «{relation}» on «{path}» takes a target where "
                                "the parent holds mandate")
        return problems


def resolve(base, path):
    return pathlib.Path(os.path.realpath(pathlib.Path(base) / path))


def target_rows(section):
    """The rows of a Targets field, as (number in its table, path, relations)."""
    rows = []
    for table in section.tables():
        names = [normalize_name(column) for column in table.columns]
        for number, row in enumerate(table.rows, 1):
            cells = dict(zip(names, row))
            path = cells.get("path", "").replace("`", "").strip()
            relations = {normalize_name(value) for value in cells.get("relation", "").split(",") if value.strip()}
            rows.append((number, path, relations))
    return rows


def find_section(sections, name):
    return next((section for section in sections if normalize_name(section.title) == name), None)


def is_table_header(lines, index):
    return (
        lines[index].startswith("|")
        and index + 1 < len(lines)
        and TABLE_SEPARATOR.match(lines[index + 1]) is not None
    )


def split_cells(line):
    return [cell.strip() for cell in line.strip().strip("|").split("|")]


def normalize_name(text):
    return text.replace("`", "").strip().lower()


def read_sections(path):
    """The second-level sections of a file, in order, skipping the header between two ---."""
    lines = pathlib.Path(path).read_text(encoding="utf-8").splitlines()
    if lines and lines[0].strip() == "---":
        closing = next((i for i in range(1, len(lines)) if lines[i].strip() == "---"), None)
        if closing is not None:
            lines = lines[closing + 1:]
    sections = []
    current = None
    for line in lines:
        heading = FIELD_HEADING.match(line)
        if heading:
            current = Section(heading.group(1))
            sections.append(current)
        elif line.startswith("# "):
            current = None
        elif current is not None:
            current.lines.append(line)
    return sections


def read_form(paths):
    """Mandatory fields, in order, and required columns per field, from the sum of the forms."""
    fields = {}
    for path in paths:
        sections = read_sections(path)
        if not sections:
            raise ValueError(f"the form {path} has no second-level headings")
        for section in sections:
            key = normalize_name(section.title)
            field = fields.setdefault(key, {"title": section.title, "columns": []})
            for table in section.tables():
                for column in table.columns:
                    if normalize_name(column) not in map(normalize_name, field["columns"]):
                        field["columns"].append(column)
    return fields


def check_vocabularies(title, tables):
    """One problem per value outside the closed list of its column, an empty cell included."""
    problems = []
    for table in tables:
        names = [normalize_name(column) for column in table.columns]
        for vocabulary in VOCABULARIES:
            if vocabulary.column not in names:
                continue
            position = names.index(vocabulary.column)
            for row_number, row in enumerate(table.rows, 1):
                cell = row[position] if position < len(row) else ""
                for value in vocabulary.bad_values(cell):
                    problems.append(f"{vocabulary.label:<9} {title}: table row {row_number}, «{value}» is not "
                                    + " · ".join(vocabulary.allowed))
    return problems


def check(mandate_path, form_paths, parent=None):
    form = read_form(form_paths)
    sections = read_sections(mandate_path)
    problems = []

    by_name = {}
    for section in sections:
        key = normalize_name(section.title)
        if key in by_name:
            problems.append(f"DUPLICATE {section.title}")
        else:
            by_name[key] = section

    for key, field in form.items():
        section = by_name.get(key)
        if section is None:
            problems.append(f"MISSING   {field['title']}")
            continue
        if not section.content_lines():
            problems.append(f"EMPTY     {field['title']}")
            continue
        tables = section.tables()
        present_columns = {normalize_name(column) for table in tables for column in table.columns}
        for column in field["columns"]:
            if normalize_name(column) not in present_columns:
                problems.append(f"COLUMN    {field['title']}: the column «{column}» is missing")
        problems.extend(check_vocabularies(field["title"], tables))

    if parent is not None:
        problems.extend(parent.problems(by_name.get("targets")))

    for problem in problems:
        print(problem)
    print(f"FIELDS={len(form)} PROBLEMS={len(problems)}")
    return 0 if not problems else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("mandate", help="the mandate file, or the file of the position that carries it")
    chooser = parser.add_mutually_exclusive_group(required=True)
    chooser.add_argument("--role", help="the role that receives the mandate: core.md plus mandates/<role>.md")
    chooser.add_argument("--form", action="append", metavar="FILE",
                         help="a form, repeatable: they add up in the given order")
    parser.add_argument("--parent", metavar="MANDATE", help="the mandate of the parent, to compare the targets with")
    parser.add_argument("--base", metavar="FOLDER",
                        help="with --parent, the seat of the parent, where the paths of the mandate start from "
                             "(default: the folder of the mandate)")
    parser.add_argument("--parent-base", metavar="FOLDER",
                        help="with --parent, where the paths of the mandate of the parent start from "
                             "(default: the folder of that mandate)")
    arguments = parser.parse_args()
    if arguments.parent is None and (arguments.base is not None or arguments.parent_base is not None):
        parser.error("--base and --parent-base go with --parent")

    if arguments.role:
        role_form = FORMS_DIRECTORY / f"{arguments.role}.md"
        form_paths = [CORE_FORM, role_form]
    else:
        form_paths = [pathlib.Path(path) for path in arguments.form]

    mandate_path = pathlib.Path(arguments.mandate)
    parent_path = pathlib.Path(arguments.parent) if arguments.parent is not None else None
    for path in [*form_paths, mandate_path, *([parent_path] if parent_path else [])]:
        if not path.is_file():
            print(f"file not found: {path}", file=sys.stderr)
            sys.exit(2)
    for folder in (arguments.base, arguments.parent_base):
        if folder is not None and not os.path.isdir(folder):
            print(f"folder not found: {folder}", file=sys.stderr)
            sys.exit(2)
    try:
        parent = None
        if parent_path:
            seat = arguments.base or mandate_path.resolve().parent
            parent = ParentMandate(parent_path, arguments.parent_base or parent_path.resolve().parent, seat)
        sys.exit(check(mandate_path, form_paths, parent))
    except ValueError as error:
        print(error, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
