#!/usr/bin/env python3
"""Build a high-confidence Simplified Chinese Rime vocabulary for Ni."""

from __future__ import annotations

import argparse
import hashlib
import pathlib
import sys
import urllib.request


UPSTREAM_COMMIT = "dc06d4c96ae72ad46b29e3aa824a5d1e8f721fd0"
UPSTREAM_URL = (
    "https://raw.githubusercontent.com/rime/rime-essay-simp/"
    f"{UPSTREAM_COMMIT}/essay-zh-hans.txt"
)
UPSTREAM_SHA256 = (
    "93fc191743fc2b9b454a5cee0dde102afef1a566f4e7b32289f82580e4d8f3ac"
)
MINIMUM_WEIGHT = 50
MAXIMUM_PHRASE_LENGTH = 8


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def is_cjk_character(character: str) -> bool:
    value = ord(character)
    return (
        0x3400 <= value <= 0x4DBF
        or 0x4E00 <= value <= 0x9FFF
        or 0xF900 <= value <= 0xFAFF
        or 0x20000 <= value <= 0x2EBEF
    )


def read_source(source: pathlib.Path | None) -> bytes:
    if source is not None:
        return source.read_bytes()
    with urllib.request.urlopen(UPSTREAM_URL, timeout=120) as response:
        return response.read()


def supported_characters(pinyin_dictionary: pathlib.Path) -> set[str]:
    characters: set[str] = set()
    for line in pinyin_dictionary.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#") or "\t" not in line:
            continue
        word = line.split("\t", 1)[0]
        if len(word) == 1:
            characters.add(word)
    if len(characters) < 5_000:
        raise RuntimeError(
            "pinyin dictionary does not contain enough single-character codes"
        )
    return characters


def render(source: bytes, supported: set[str]) -> tuple[str, int]:
    output: list[str] = []
    for raw_line in source.decode("utf-8").splitlines():
        if not raw_line or raw_line.startswith("#") or "\t" not in raw_line:
            continue
        phrase, raw_weight = raw_line.rsplit("\t", 1)
        try:
            weight = int(raw_weight)
        except ValueError:
            continue
        if weight < MINIMUM_WEIGHT:
            continue
        if not 1 <= len(phrase) <= MAXIMUM_PHRASE_LENGTH:
            continue
        if not all(
            is_cjk_character(character) and character in supported
            for character in phrase
        ):
            continue
        output.append(f"{phrase}\t{weight}")
    return "\n".join(output) + "\n", len(output)


def parse_arguments() -> argparse.Namespace:
    project_root = pathlib.Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=pathlib.Path)
    parser.add_argument(
        "--pinyin-dictionary",
        type=pathlib.Path,
        default=project_root / "resources/rime/pinyin_simp.dict.yaml",
    )
    parser.add_argument(
        "--output",
        type=pathlib.Path,
        default=project_root / "resources/rime/essay-zh-hans.txt",
    )
    parser.add_argument("--allow-unverified-source", action="store_true")
    return parser.parse_args()


def main() -> int:
    arguments = parse_arguments()
    source = read_source(arguments.source)
    actual_checksum = sha256(source)
    if (
        actual_checksum != UPSTREAM_SHA256
        and not arguments.allow_unverified_source
    ):
        print(
            "essay source checksum mismatch: "
            f"expected {UPSTREAM_SHA256}, got {actual_checksum}",
            file=sys.stderr,
        )
        return 1

    rendered, count = render(
        source,
        supported_characters(arguments.pinyin_dictionary),
    )
    if count < 70_000:
        print(f"filtered essay unexpectedly small: {count} entries", file=sys.stderr)
        return 1

    output = arguments.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("w", encoding="utf-8", newline="\n") as output_file:
        output_file.write(rendered)
    print(
        f"wrote {count} entries to {output} "
        f"(sha256 {sha256(rendered.encode('utf-8'))})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
