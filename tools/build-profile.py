#!/usr/bin/env python3
"""Builds the Claude Code settings of a position from the profile of its role and its mandate.

The role gives the template, profiles/<role>.json: the tools and the commands that read, by name and
without a path, which a session may run anywhere. The mandate gives the targets, in the table of its
Targets field. For every target the profile adds:
  - the folder of the target to permissions.additionalDirectories: the session reaches the files of the
    target without loading its configuration
  - `Bash(git -C <target> <command>:*)` for the git commands that read; on a target whose relation holds
    act or operate, also `add` and `commit`, and allow rules on Edit and Write for the whole target,
    because the contract lets the position write files there. Claude Code refuses `cd <target> && git ...` whatever the
    rules say, because a command that changes folder before git can pick up the hooks and the
    configuration of the repository: git runs in a target only as `git -C <target>`, and a rule per
    target names the path. `branch` lists the branches, and can also delete one: no rule tells the
    two apart
  - the same git rules for every submodule that the .gitmodules of the target declares, both on its
    absolute path and on its path relative to the target, which a session that changed folder into the
    target writes
  - on a target whose relation holds neither act nor operate, deny rules on Edit and Write for the
    whole target. They stop the file tools and the redirections of Bash, not a command that writes
    without a redirection: a session keeps a target read-only only if no rule allows such a command

The paths of the Targets table start from --base, by default the folder of the mandate file, as in a
mandate written by the human. For the mandate of a child, --base is the seat of the parent. --seat adds
a seat that lies outside every target, with Edit, Write and the git commands that commit.

Usage: build-profile.py <mandate> [--role solution-architect] [--base <folder>] [--seat <folder>]
Prints the settings as JSON on stdout, for `claude --settings`.
Exit: 0 settings printed · 1 the Targets table is missing or names no target · 2 usage error.
"""

import argparse
import json
import os
import pathlib
import re
import sys

PLUGIN_ROOT = pathlib.Path(__file__).resolve().parent.parent

READ_GIT = ("log", "show", "status", "diff", "ls-files", "ls-tree", "rev-parse", "blame", "describe",
            "cat-file", "shortlog", "grep", "branch")
WRITE_GIT = ("add", "commit")
WRITING_RELATIONS = {"act", "operate"}

FIELD_HEADING = re.compile(r"^##\s+(.+?)\s*#*\s*$")
TABLE_SEPARATOR = re.compile(r"^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$")


def targets_rows(mandate_path):
    """The rows of the Targets table, as (name, path, relations), skipping the header between two ---."""
    lines = mandate_path.read_text(encoding="utf-8").splitlines()
    if lines and lines[0].strip() == "---":
        closing = next((i for i in range(1, len(lines)) if lines[i].strip() == "---"), None)
        if closing is not None:
            lines = lines[closing + 1:]
    section, inside = [], False
    for line in lines:
        heading = FIELD_HEADING.match(line)
        if heading:
            inside = heading.group(1).replace("`", "").strip().lower() == "targets"
            continue
        if inside:
            section.append(line.strip())
    rows, columns = [], None
    for index, line in enumerate(section):
        if not line.startswith("|"):
            continue
        cells = [cell.strip().replace("`", "").strip() for cell in line.strip("|").split("|")]
        if columns is None:
            if index + 1 < len(section) and TABLE_SEPARATOR.match(section[index + 1]):
                columns = [cell.lower() for cell in cells]
            continue
        if TABLE_SEPARATOR.match(line):
            continue
        record = dict(zip(columns, cells))
        relations = {value.strip().lower() for value in record.get("relation", "").split(",") if value.strip()}
        rows.append((record.get("target", ""), record.get("path", ""), relations))
    return rows


def git_rules(folder, commands):
    return [f"Bash(git -C {folder} {command}:*)" for command in commands]


def submodules(folder):
    """The paths of the submodules that the .gitmodules of a target declares, relative to the target."""
    gitmodules = pathlib.Path(folder) / ".gitmodules"
    if not gitmodules.is_file():
        return []
    paths = []
    for line in gitmodules.read_text(encoding="utf-8").splitlines():
        key, separator, value = line.strip().partition("=")
        if separator and key.strip() == "path" and value.strip():
            paths.append(value.strip())
    return paths


def file_rules(folder):
    """The rules of the file tools on a whole folder: `//` starts an absolute path."""
    return [f"Edit(/{folder}/**)", f"Write(/{folder}/**)"]


def build(mandate_path, role, base, seat):
    profile = json.loads((PLUGIN_ROOT / "profiles" / f"{role}.json").read_text(encoding="utf-8"))
    permissions = profile.setdefault("permissions", {})
    allow = permissions.setdefault("allow", [])
    deny = permissions.setdefault("deny", [])
    directories = permissions.setdefault("additionalDirectories", [])
    rows = targets_rows(mandate_path)
    for name, path, relations in rows:
        folder = os.path.realpath(base / path)
        if folder not in directories:
            directories.append(folder)
        writes = bool(relations & WRITING_RELATIONS)
        commands = READ_GIT + (WRITE_GIT if writes else ())
        rules = git_rules(folder, commands)
        for submodule in submodules(folder):
            rules += git_rules(os.path.join(folder, submodule), commands) + git_rules(submodule, commands)
        if writes:
            rules += file_rules(folder)
        else:
            deny.extend(file_rules(folder))
        allow.extend(rule for rule in rules if rule not in allow)
    if seat is not None:
        folder = os.path.realpath(seat)
        if folder not in directories:
            directories.append(folder)
        allow.extend(rule for rule in git_rules(folder, READ_GIT + WRITE_GIT) + file_rules(folder) if rule not in allow)
    if not deny:
        del permissions["deny"]
    return profile, len(rows)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("mandate", help="the mandate file, or the file of the position that carries it")
    parser.add_argument("--role", default="solution-architect")
    parser.add_argument("--base", help="the folder the paths of the mandate start from (default: the folder of the mandate)")
    parser.add_argument("--seat", help="a seat outside every target, which the session writes and commits")
    arguments = parser.parse_args(argv)

    mandate_path = pathlib.Path(arguments.mandate)
    if not mandate_path.is_file():
        print(f"ERROR: the mandate {mandate_path} is not a file", file=sys.stderr)
        return 2
    if not (PLUGIN_ROOT / "profiles" / f"{arguments.role}.json").is_file():
        print(f"ERROR: no profile for the role {arguments.role} in profiles/", file=sys.stderr)
        return 2
    base = pathlib.Path(arguments.base) if arguments.base else mandate_path.resolve().parent
    profile, count = build(mandate_path, arguments.role, base, arguments.seat)
    if count == 0:
        print("ERROR: the mandate has no Targets table with a row", file=sys.stderr)
        return 1
    print(json.dumps(profile, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
