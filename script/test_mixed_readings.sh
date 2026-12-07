#!/bin/bash
# Isolated fixture. Does not require an installed input method or a user database.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf "b'y\tbei'you\t3000\nq'b'y\tqing'bao'yan\t18000\n" >"$tmp/mixed-readings.tsv"
cat >"$tmp/check.cpp" <<'CPP'
#include "MixedReadings.hpp"
#include <cassert>
int main(int argc, char** argv) {
  aiime::MixedReadings r(argv[1]);
  assert(r.paths({"wo","q","b","y","le"}).primary == "wo'qing'bao'yan'le");
  assert(r.paths({"ni","b","y","ma"}).primary == "ni'bei'you'ma");
  assert(r.paths({"ni","bu","y","ma"}).primary == "ni'bu'y'ma");
}
CPP
c++ -std=c++17 -I"$root/Sources/AIIMECore" "$tmp/check.cpp" -o "$tmp/check"
"$tmp/check" "$tmp"
python3 "$root/script/test_mixed_properties.py"
python3 "$root/script/test_correction_properties.py"
