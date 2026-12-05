#!/usr/bin/env python3
"""Generates the agent prompt of a figure from its frame and its contract, and checks the copy.

The prompt of the agent, agents/<figure>.md, is the frame in prompt/<figure>.md followed by the
contract word for word: the files that CONTRACTS lists for the figure, each one preceded by a comment
with its path and its sha256 hash and followed by a closing comment. The contract has one source,
contract/; the prompt carries a copy, and between a copy and its source an agent follows the copy,
stale or not. The check is what keeps the two equal.

Usage:
  build-agent.py [--figure <figure>]           writes agents/<figure>.md
  build-agent.py --check [--figure <figure>]   writes nothing, and compares agents/<figure>.md with
                                               what the generator would write

The check prints one line per fault:
  MISSING <file>  the prompt does not carry the file of the contract, or the prompt does not exist
  COPY    <file>  the copy in the prompt diverges from the contract at the sha256 the prompt declares
  STALE   <file>  the contract changed after the prompt was generated: its sha256 is not the declared one
  FRAME           the prompt differs from the frame and the contract it is generated from

Exit: 0 the prompt is what the generator writes · 1 the prompt diverges · 2 usage error or missing input.
"""

import argparse
import hashlib
import pathlib
import re
import sys

PLUGIN_ROOT = pathlib.Path(__file__).resolve().parent.parent

CONTRACTS = {
    "solution-architect": ("contract/core.md", "contract/solution-architect.md"),
}

BEGIN = "<!-- contract: {path} sha256: {digest} -->"
END = "<!-- end of contract: {path} -->"
BLOCK = re.compile(
    r"^<!-- contract: (?P<path>\S+) sha256: (?P<digest>[0-9a-f]{64}) -->\n"
    r"(?P<text>.*?)"
    r"^<!-- end of contract: (?P=path) -->$",
    re.DOTALL | re.MULTILINE,
)

EXIT_OK = 0
EXIT_DIVERGES = 1
EXIT_USAGE = 2


class MissingInput(Exception):
    """An input of the generator is not there: exit 2."""


def sha256(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def read(path):
    """The text of a file, byte for byte: no newline translation."""
    try:
        return path.read_bytes().decode("utf-8")
    except FileNotFoundError:
        raise MissingInput(f"{path.relative_to(PLUGIN_ROOT)} is missing")


def generate(figure):
    frame = read(PLUGIN_ROOT / "prompt" / f"{figure}.md")
    if not frame.endswith("\n"):
        frame += "\n"
    parts = [frame]
    for relative in CONTRACTS[figure]:
        text = read(PLUGIN_ROOT / relative)
        if not text.endswith("\n"):
            raise MissingInput(f"{relative} does not end with a newline: the copy could not end where the file ends")
        parts.append("\n" + BEGIN.format(path=relative, digest=sha256(text)) + "\n" + text + END.format(path=relative) + "\n")
    return "".join(parts)


def check(figure, agent_path):
    faults = []
    try:
        prompt = read(agent_path)
    except MissingInput:
        print(f"MISSING {agent_path.relative_to(PLUGIN_ROOT)}: the prompt does not exist")
        return EXIT_DIVERGES
    blocks = {match.group("path"): match for match in BLOCK.finditer(prompt)}
    for relative in CONTRACTS[figure]:
        block = blocks.get(relative)
        if block is None:
            faults.append(f"MISSING {relative}: the prompt does not carry it between its two comments")
            continue
        declared = block.group("digest")
        if sha256(block.group("text")) != declared:
            faults.append(f"COPY    {relative}: the copy in the prompt diverges from the contract at sha256 {declared}")
        current = sha256(read(PLUGIN_ROOT / relative))
        if current != declared:
            faults.append(f"STALE   {relative}: the prompt declares sha256 {declared}, the contract is now at {current}")
    if not faults and prompt != generate(figure):
        faults.append("FRAME   the prompt differs from the frame and the contract it is generated from")
    for fault in faults:
        print(fault)
    print(f"FIGURE={figure} FAULTS={len(faults)}")
    return EXIT_DIVERGES if faults else EXIT_OK


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--figure", default="solution-architect", choices=sorted(CONTRACTS))
    parser.add_argument("--check", action="store_true", help="write nothing; exit 1 if the prompt diverges")
    arguments = parser.parse_args(argv)

    agent_path = PLUGIN_ROOT / "agents" / f"{arguments.figure}.md"
    try:
        if arguments.check:
            return check(arguments.figure, agent_path)
        agent_path.parent.mkdir(exist_ok=True)
        agent_path.write_bytes(generate(arguments.figure).encode("utf-8"))
        print(f"wrote {agent_path.relative_to(PLUGIN_ROOT)}")
        return EXIT_OK
    except MissingInput as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return EXIT_USAGE


if __name__ == "__main__":
    sys.exit(main())
