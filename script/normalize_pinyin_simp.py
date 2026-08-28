#!/usr/bin/env python3
"""Apply Ni's small, deterministic cleanup to upstream pinyin-simp."""

from __future__ import annotations

import argparse
import pathlib


OBSOLETE_M_ENTRIES = {"呣", "嘸", "呒"}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("dictionary", type=pathlib.Path)
    arguments = parser.parse_args()

    path = arguments.dictionary.resolve()
    lines = path.read_text(encoding="utf-8").splitlines()
    output: list[str] = []
    for line in lines:
        fields = line.split("\t")
        if (
            len(fields) >= 2
            and fields[0] in OBSOLETE_M_ENTRIES
            and fields[1] == "m"
        ):
            continue
        if line == 'version: "0.1"':
            line = 'version: "0.2"'
        output.append(line)

    rendered = "\n".join(output) + "\n"
    for entry in OBSOLETE_M_ENTRIES:
        if f"{entry}\tm\t" in rendered:
            raise RuntimeError(f"obsolete one-letter entry remains: {entry}")
    if 'version: "0.2"' not in rendered:
        raise RuntimeError("normalized pinyin-simp version is missing")

    with path.open("w", encoding="utf-8", newline="\n") as output_file:
        output_file.write(rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
