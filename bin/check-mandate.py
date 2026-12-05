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

In the «Weight» column the value is one of decide · weigh · inform. In the «Relation» column, the
column of the Targets table, the cell holds one or more values separated by commas, each one of
read · act · operate · mandate: a target named without a relation is a missing relation. The check
reads only the table: a project named only in the prose of another field escapes it, and so does a
path that does not exist.

With --signed the Signature field must carry a line «Signed: <name> · <YYYY-MM-DD>».

Exit: 0 if the mandate is complete, 1 if something is missing (one line per problem), 2 on usage error.
"""

import argparse
import pathlib
import re
import sys

FORMS_DIRECTORY = pathlib.Path(__file__).resolve().parent.parent / "mandates"
CORE_FORM = FORMS_DIRECTORY / "core.md"

FIELD_HEADING = re.compile(r"^##\s+(.+?)\s*#*\s*$")
HTML_COMMENT = re.compile(r"<!--.*?-->", re.DOTALL)
TABLE_SEPARATOR = re.compile(r"^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$")
SIGNATURE = re.compile(r"^Signed:\s*\S.*\s·\s*\d{4}-\d{2}-\d{2}\s*$")

SIGNATURE_FIELD = "signature"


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
    Vocabulary("weight", ("decide", "weigh", "inform"), "WEIGHT", several=False),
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


def check(mandate_path, form_paths, require_signature):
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

    signed = None
    if SIGNATURE_FIELD in form:
        section = by_name.get(SIGNATURE_FIELD)
        signed = section is not None and any(SIGNATURE.match(line) for line in section.content_lines())
        if require_signature and not signed:
            problems.append("SIGNATURE the line «Signed: <name> · <YYYY-MM-DD>» is missing")
    elif require_signature:
        raise ValueError("--signed applies only to a form that has the Signature field")

    for problem in problems:
        print(problem)
    summary = f"FIELDS={len(form)} PROBLEMS={len(problems)}"
    if signed is not None:
        summary += f" SIGNED={'yes' if signed else 'no'}"
    print(summary)
    return 0 if not problems else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("mandate", help="the mandate file, or the file of the position that carries it")
    chooser = parser.add_mutually_exclusive_group(required=True)
    chooser.add_argument("--role", help="the role that receives the mandate: core.md plus mandates/<role>.md")
    chooser.add_argument("--form", action="append", metavar="FILE",
                         help="a form, repeatable: they add up in the given order")
    parser.add_argument("--signed", action="store_true",
                        help="the Signature field must carry «Signed: <name> · <YYYY-MM-DD>»")
    arguments = parser.parse_args()

    if arguments.role:
        role_form = FORMS_DIRECTORY / f"{arguments.role}.md"
        form_paths = [CORE_FORM, role_form]
    else:
        form_paths = [pathlib.Path(path) for path in arguments.form]

    for path in [*form_paths, pathlib.Path(arguments.mandate)]:
        if not path.is_file():
            print(f"file not found: {path}", file=sys.stderr)
            sys.exit(2)
    try:
        sys.exit(check(arguments.mandate, form_paths, arguments.signed))
    except ValueError as error:
        print(error, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
