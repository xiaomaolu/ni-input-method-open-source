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
  assert(r.expand({"wo","q","b","y","le"}) == "wo'qing'bao'yan'le");
  assert(r.expand({"ni","b","y","ma"}) == "ni'bei'you'ma");
  assert(r.expand({"ni","bu","y","ma"}) == "ni'bu'y'ma");
}
CPP
c++ -std=c++17 -I"$root/Sources/AIIMECore" "$tmp/check.cpp" -o "$tmp/check"
"$tmp/check" "$tmp"
