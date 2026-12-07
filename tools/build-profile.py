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

A session receives only the plugins that the Position wiring of its mandate enables, and two pieces
keep the others out:
  - --launch-flags prints the flags that choose the settings the session loads: `--setting-sources
    project` when the mandate holds a row with operate, because the session starts from one of those targets
    and works with its instructions and settings; `--setting-sources ''` otherwise. Both leave out the
    personal level of whoever launches, the user and the local settings, without knowing the plugins
    they enable
  - the profile turns on, in enabledPlugins, every plugin of the wiring, and turns off every other
    plugin that the project settings of a target with operate enable. A value in --settings prevails on
    the one of every other settings file
The Position wiring holds `none`, or one plugin per line as `<plugin>@<marketplace>`, the form of the
keys of enabledPlugins. A missing or empty field enables no plugin: the field check is the one that
reports it. The builder does not know which plugins are installed: Claude Code starts without a plugin
that is enabled and not installed, and reports no error.

The profile turns off the automatic memory of Claude Code, in autoMemoryEnabled: a position keeps its
state in its root alone. The launch flags leave out the user settings, so a user who turned it off there
would find it on again.

The paths of the Targets table start from --base, by default the folder of the mandate file, as in a
mandate written by the human. For the mandate of a child, --base is the seat of the parent. --seat adds
a seat that lies outside every target, with Edit, Write and the git commands that commit.

Usage: build-profile.py <mandate> [--role solution-architect] [--base <folder>] [--seat <folder>]
       build-profile.py <mandate> --launch-flags [--base <folder>]
Prints the settings as JSON on stdout, for `claude --settings`; with --launch-flags, the flags for the
same command on one line, quoted for the shell.
Exit: 0 settings or flags printed · 1 the mandate cannot give them: the Targets table is missing or names
no target, the Position wiring is malformed, or the project settings of a target with operate cannot be
read · 2 usage error.
"""

import argparse
import json
import os
import pathlib
import re
import shlex
import sys

PLUGIN_ROOT = pathlib.Path(__file__).resolve().parent.parent

READ_GIT = ("log", "show", "status", "diff", "ls-files", "ls-tree", "rev-parse", "blame", "describe",
            "cat-file", "shortlog", "grep", "branch")
WRITE_GIT = ("add", "commit")
WRITING_RELATIONS = {"act", "operate"}

FIELD_HEADING = re.compile(r"^##\s+(.+?)\s*#*\s*$")
HTML_COMMENT = re.compile(r"<!--.*?-->", re.DOTALL)
PLUGIN_ID = re.compile(r"^[\w.-]+@[\w.-]+$")
TABLE_SEPARATOR = re.compile(r"^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$")


class BadMandate(Exception):
    """The mandate cannot give the profile: exit 1."""


def field_lines(mandate_path, name):
    """The lines under the heading of a field, without comments, skipping the header between two ---."""
    lines = mandate_path.read_text(encoding="utf-8").splitlines()
    if lines and lines[0].strip() == "---":
        closing = next((i for i in range(1, len(lines)) if lines[i].strip() == "---"), None)
        if closing is not None:
            lines = lines[closing + 1:]
    section, inside = [], False
    for line in lines:
        heading = FIELD_HEADING.match(line)
        if heading:
            inside = heading.group(1).replace("`", "").strip().lower() == name
            continue
        if inside:
            section.append(line)
    return [line.strip() for line in HTML_COMMENT.sub("", "\n".join(section)).splitlines()]


def targets_rows(mandate_path):
    """The rows of the Targets table, as (name, path, relations)."""
    section = field_lines(mandate_path, "targets")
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


def wired_plugins(mandate_path):
    """The plugins that the Position wiring of the mandate enables."""
    values = [line.removeprefix("- ").replace("`", "").strip() for line in field_lines(mandate_path, "position wiring")]
    values = [value for value in values if value]
    if [value.lower() for value in values] in ([], ["none"]):
        return []
    for value in values:
        if not PLUGIN_ID.match(value):
            raise BadMandate(f"the Position wiring holds «{value}»: it takes none alone, or one <plugin>@<marketplace> per line")
    return values


def target_plugins(folder):
    """The plugins that the project settings of a target name."""
    settings = pathlib.Path(folder) / ".claude" / "settings.json"
    if not settings.is_file():
        return []
    try:
        return list(json.loads(settings.read_text(encoding="utf-8")).get("enabledPlugins", {}))
    except (ValueError, AttributeError, TypeError) as error:
        raise BadMandate(f"the plugins that {settings} enables cannot be read: {error}")


def launch_flags(rows):
    """The flags that keep the personal settings of whoever launches out of the session."""
    operates = any("operate" in relations for _, _, relations in rows)
    return ["--setting-sources", "project" if operates else ""]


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


def build(rows, wired, role, base, seat):
    profile = json.loads((PLUGIN_ROOT / "profiles" / f"{role}.json").read_text(encoding="utf-8"))
    profile["autoMemoryEnabled"] = False
    permissions = profile.setdefault("permissions", {})
    allow = permissions.setdefault("allow", [])
    deny = permissions.setdefault("deny", [])
    directories = permissions.setdefault("additionalDirectories", [])
    enabled = profile.setdefault("enabledPlugins", {})
    for name, path, relations in rows:
        folder = os.path.realpath(base / path)
        if "operate" in relations:
            enabled.update((plugin, False) for plugin in target_plugins(folder))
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
    enabled.update((plugin, True) for plugin in wired)
    if not deny:
        del permissions["deny"]
    return profile


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("mandate", help="the mandate file, or the file of the position that carries it")
    parser.add_argument("--role", default="solution-architect")
    parser.add_argument("--base", help="the folder the paths of the mandate start from (default: the folder of the mandate)")
    parser.add_argument("--seat", help="a seat outside every target, which the session writes and commits")
    parser.add_argument("--launch-flags", action="store_true",
                        help="print the flags of the launch instead of the settings")
    arguments = parser.parse_args(argv)

    mandate_path = pathlib.Path(arguments.mandate)
    if not mandate_path.is_file():
        print(f"ERROR: the mandate {mandate_path} is not a file", file=sys.stderr)
        return 2
    if not arguments.launch_flags and not (PLUGIN_ROOT / "profiles" / f"{arguments.role}.json").is_file():
        print(f"ERROR: no profile for the role {arguments.role} in profiles/", file=sys.stderr)
        return 2
    base = pathlib.Path(arguments.base) if arguments.base else mandate_path.resolve().parent
    try:
        rows = targets_rows(mandate_path)
        if not rows:
            raise BadMandate("the mandate has no Targets table with a row")
        wired = wired_plugins(mandate_path)
        if arguments.launch_flags:
            print(shlex.join(launch_flags(rows)))
        else:
            profile = build(rows, wired, arguments.role, base, arguments.seat)
            print(json.dumps(profile, indent=2, ensure_ascii=False))
    except BadMandate as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
