#pragma once
#include <array>
#include <vector>
#include <algorithm>
#include <charconv>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <string>
#include <unordered_map>

namespace aiime {
// The stored keys are correct spellings, never an enumerated list of typos.
// Per query, try one edit and rank dictionary matches by their existing weight.
class WordCorrection {
 public:
  explicit WordCorrection(const std::filesystem::path& root) {
    words_.reserve(125000);
    for (const char* file : {"pinyin_simp", "ni_modern", "ni_supplement", "ni_core"}) {
      std::ifstream input(root / (std::string(file) + ".dict.yaml"));
      for (std::string line; std::getline(input, line);) {
        auto a = line.find('\t'), b = line.find('\t', a == line.npos ? 0 : a + 1);
        if (a == line.npos || b == line.npos || line[0] == '#') continue;
        auto code = line.substr(a + 1, b - a - 1);
        bool phrase = code.find(' ') != code.npos;
        code.erase(std::remove(code.begin(), code.end(), ' '), code.end());
        if (code.empty() || code.find_first_not_of("abcdefghijklmnopqrstuvwxyz") != code.npos) continue;
        int weight = 0;
        std::from_chars(line.data()+b+1, line.data()+line.size(), weight);
        auto& entry = words_[code];
        if (phrase && weight > entry.weight) entry = {line.substr(0, a), weight};
      }
    }
  }
  std::string suggest(const std::string& raw) const {
    if (raw.size() < 5 || raw.size() > 48 || raw.find_first_not_of("abcdefghijklmnopqrstuvwxyz") != raw.npos ||
        words_.count(raw)) return {};
    const Entry* best = nullptr;
    auto consider = [&](const std::string& key) {
      auto it = words_.find(key);
      if (it != words_.end() && it->second.weight > 0 &&
          (!best || it->second.weight > best->weight)) best = &it->second;
    };
    for (size_t i = 0; i <= raw.size(); ++i) {
      auto v = raw;
      v.insert(i, 1, 'a');
      for (char c='a'; c <= 'z'; ++c) { v[i]=c; consider(v); }
      if (i == raw.size()) break;
      if (i + 1 < raw.size() && raw[i] != raw[i+1]) {
        v = raw; std::swap(v[i], v[i+1]); consider(v);
      }
      v = raw; v.erase(i,1); consider(v);
      v = raw;
      for (char c : neighbors(raw[i])) { v[i]=c; consider(v); }
    }
    return best ? best->text : std::string();
  }
 private:
  struct Entry { std::string text; int weight = 0; };
  std::unordered_map<std::string, Entry> words_;
  static const std::string& neighbors(char c) {
    static const auto table = [] {
      std::array<std::string,26> result;
      struct Key {char c; int row; double x;};
      std::vector<Key> keys;
      int row=0;
      for (std::string letters : {"qwertyuiop","asdfghjkl","zxcvbnm"}) {
        double x = row == 0 ? 0 : row == 1 ? 0.25 : 0.75;
        for (char k : letters) { keys.push_back({k,row,x}); ++x; }
        ++row;
      }
      for (auto a : keys) for (auto b : keys)
        if (a.c != b.c && std::abs(a.row-b.row) <= 1 &&
            std::abs(a.x-b.x) <= (a.row == b.row ? 1.0 : 0.75))
          result[a.c-'a'] += b.c;
      return result;
    }();
    return table[c-'a'];
  }
};
}
