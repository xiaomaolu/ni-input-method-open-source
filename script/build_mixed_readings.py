"""Build bounded whole-word reading hypotheses from the shipped CC-BY vocabulary."""
import collections
from pathlib import Path
from itertools import product

root = Path(__file__).resolve().parents[1] / 'resources/rime'
patterns = collections.defaultdict(dict)
for line in (root / 'ni_modern.dict.yaml').open():
    parts = line.rstrip().split('\t')
    if len(parts) != 3 or not parts[2].isdigit():
        continue
    word, reading, weight = parts
    syll = reading.split()
    weight = int(weight)
    if not (2 <= len(syll) <= 4 and len(syll) == len(word) and weight >= 600):
        continue
    for tokens in product(*[(s, s[0]) if len(s) > 1 else (s,) for s in syll]):
        key = "'".join(tokens)
        if list(tokens) == syll:
            continue
        bucket = patterns[key]
        bucket[reading] = max(weight, bucket.get(reading, 0))
with (root / 'mixed-readings.tsv').open('w') as f, (root / 'mixed-alternatives.tsv').open('w') as alternatives:
    for key, bucket in sorted(patterns.items()):
        ranked = sorted(bucket.items(), key=lambda p: (-p[1], p[0]))
        best, weight = ranked[0]
        second = ranked[1][1] if len(ranked) > 1 else 0
        if weight >= 1500 and weight >= 1.6 * second:
            print(key, best.replace(' ', "'"), weight, sep='\t', file=f)
        # Only branch when a full syllable anchors the abbreviated span.
        if any(len(t) > 1 for t in key.split("'")) and second and weight >= 1500:
            confident = weight >= 1.6 * second
            other, support = ranked[1 if confident else 0]
            if support >= max(600, weight / 4):
                print(key, other.replace(' ', "'"), support, sep='\t', file=alternatives)
