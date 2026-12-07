#!/usr/bin/env python3
"""Build Ni's compact modern Rime dictionary from a pinned Wanxiang source.

The upstream base dictionary is intentionally much larger than Ni needs.  This
script keeps high-confidence two-to-six-character entries, removes tone marks
from pinyin so the result matches Ni's existing full-pinyin schema, and writes
a deterministic dictionary that can be committed and shipped with the app.
"""

from __future__ import annotations

import argparse
import hashlib
import pathlib
import re
import sys
import unicodedata
import urllib.request


UPSTREAM_COMMIT = "10cba04177199845ce9c3fd4abc190947db39052"
UPSTREAM_URL = (
    "https://raw.githubusercontent.com/amzxyz/RIME-LMDG/"
    f"{UPSTREAM_COMMIT}/dicts/jichu.dict.yaml"
)
UPSTREAM_SHA256 = (
    "843dc975ef554d19917ec8d8b3fa4eea46d4d2536c014b97d74934fa5fd61786"
)
MINIMUM_WEIGHT = 100
MINIMUM_WORD_LENGTH = 2
MAXIMUM_WORD_LENGTH = 6

UMLAUT_TO_V = str.maketrans(
    {
        "ü": "v",
        "ǖ": "v",
        "ǘ": "v",
        "ǚ": "v",
        "ǜ": "v",
        "Ü": "v",
        "Ǖ": "v",
        "Ǘ": "v",
        "Ǚ": "v",
        "Ǜ": "v",
    }
)
VALID_PINYIN = re.compile(r"^[a-z]+(?: [a-z]+)*$")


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


def normalize_pinyin(value: str) -> str:
    value = value.translate(UMLAUT_TO_V).replace("u:", "v")
    decomposed = unicodedata.normalize("NFD", value)
    unmarked = "".join(
        character
        for character in decomposed
        if unicodedata.category(character) != "Mn"
    )
    return " ".join(unmarked.lower().split())


def read_source(source: pathlib.Path | None) -> bytes:
    if source is not None:
        return source.read_bytes()
    with urllib.request.urlopen(UPSTREAM_URL, timeout=120) as response:
        return response.read()


def collect_entries(source: bytes, data_root: pathlib.Path) -> list[tuple[str, str, int]]:
    entries: dict[tuple[str, str], int] = {}
    # Keep reviewed terms at their original weights. Match both word and reading.
    def rows(filename):
        for line in (data_root / filename).read_text(encoding="utf-8").splitlines():
            if line and not line.startswith("#") and "\t" in line:
                yield line.split("\t")
    reviewed = {(r[0], r[1]) for r in rows("ni_supplement.dict.yaml") if len(r) == 3}
    established = {r[0]: int(r[1]) for r in rows("essay-zh-hans.txt") if len(r) == 2 and r[1].isdigit()}
    for raw_line in source.decode("utf-8").splitlines():
        if not raw_line or raw_line.startswith("#") or "\t" not in raw_line:
            continue
        fields = raw_line.split("\t")
        if len(fields) < 3:
            continue
        word, raw_pinyin, raw_weight = fields[:3]
        try:
            weight = int(raw_weight)
        except ValueError:
            continue
        if weight < MINIMUM_WEIGHT:
            continue
        if not MINIMUM_WORD_LENGTH <= len(word) <= MAXIMUM_WORD_LENGTH:
            continue
        if not all(is_cjk_character(character) for character in word):
            continue
        pinyin = normalize_pinyin(raw_pinyin)
        if not VALID_PINYIN.fullmatch(pinyin):
            continue
        key = (word, pinyin)
        if key in reviewed:
            continue
        entries[key] = max(weight, entries.get(key, 0))

    strongest = {}
    for (_, reading), weight in entries.items():
        if weight >= 1000:
            strongest[reading] = max(weight, strongest.get(reading, 0))

    def ranked():
        for (word, reading), weight in entries.items():
            if weight < 1000:
                syllables = reading.split()
                # An exact phrase blocks Rime's sentence decoder. Leave everyday
                # combinations with a highly ambiguous suffix to the model.
                if len(word) >= 4 and len(word) == len(syllables) and word not in established:
                    head, tail = " ".join(syllables[:2]), " ".join(syllables[2:])
                    suffix_weight = entries.get((word[2:], tail), 0)
                    if (entries.get((word[:2], head), 0) >= 100_000
                            and suffix_weight >= 1000
                            and strongest.get(tail, 0) >= 2 * suffix_weight):
                        continue
                weight = max(1, weight // 8, established.get(word, 0))
            yield word, reading, weight

    return sorted(
        ranked(),
        key=lambda entry: (entry[1], -entry[2], entry[0]),
    )


def render(entries: list[tuple[str, str, int]]) -> str:
    header = f"""# Ni输入法现代词库层（自动生成，请勿手工编辑）
# encoding: utf-8
#
# Source: https://github.com/amzxyz/RIME-LMDG
# Commit: {UPSTREAM_COMMIT}
# License: CC BY 4.0 (see LICENSE.ni-modern-CC-BY-4.0)
# Transform: keep weight >= {MINIMUM_WEIGHT}, keep {MINIMUM_WORD_LENGTH}-{MAXIMUM_WORD_LENGTH} CJK characters,
#            strip pinyin tone marks, deduplicate identical word/code pairs.

---
name: ni_modern
version: "2026.12.06"
sort: by_weight
...

"""
    body = "".join(
        f"{word}\t{pinyin}\t{weight}\n" for word, pinyin, weight in entries
    )
    return header + body


def parse_arguments() -> argparse.Namespace:
    project_root = pathlib.Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--source",
        type=pathlib.Path,
        help="use an already-downloaded jichu.dict.yaml",
    )
    parser.add_argument(
        "--output",
        type=pathlib.Path,
        default=project_root / "resources/rime/ni_modern.dict.yaml",
    )
    parser.add_argument(
        "--allow-unverified-source",
        action="store_true",
        help="permit a source checksum other than the pinned upstream checksum",
    )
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
            "modern dictionary source checksum mismatch: "
            f"expected {UPSTREAM_SHA256}, got {actual_checksum}",
            file=sys.stderr,
        )
        return 1

    entries = collect_entries(source, pathlib.Path(__file__).resolve().parent.parent / "resources/rime")
    if len(entries) < 80_000:
        print(
            f"modern dictionary unexpectedly small: {len(entries)} entries",
            file=sys.stderr,
        )
        return 1

    output = arguments.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    rendered = render(entries)
    with output.open("w", encoding="utf-8", newline="\n") as output_file:
        output_file.write(rendered)
    print(
        f"wrote {len(entries)} entries to {output} "
        f"(sha256 {sha256(rendered.encode('utf-8'))})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
