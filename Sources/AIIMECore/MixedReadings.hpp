#pragma once
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <limits>
#include <string>
#include <unordered_map>
#include <vector>

namespace aiime {
class MixedReadings {
  struct Reading { std::string full; double score; };
  using Index = std::unordered_map<std::string, Reading>;
  Index words, alternatives;
  static Index load(const std::string& path) {
    Index index;
    std::ifstream f(path);
    for (std::string line; std::getline(f,line);) {
      auto a=line.find('\t'), b=line.rfind('\t');
      if (a==b) continue;
      index.emplace(line.substr(0,a),Reading{line.substr(a+1,b-a-1),
          std::log1p(std::atoi(line.c_str()+b+1)/1500.)});
    }
    return index;
  }
 public:
  explicit MixedReadings(const std::string& dir)
      : words(load(dir+"/mixed-readings.tsv")), alternatives(load(dir+"/mixed-alternatives.tsv")) {}
  struct Paths { std::string primary, alternate; };
  Paths paths(const std::vector<std::string>& s) const {
    struct Path { double score; std::string text; };
    const size_t n=s.size();
    std::vector<Path> primary(n+1), alternate(n+1,{-std::numeric_limits<double>::infinity(),{}});
    for (size_t i=n;i-->0;) {
      auto join=[&](const std::string& head,const std::string& tail){return tail.empty()?head:head+"'"+tail;};
      primary[i]={primary[i+1].score,join(s[i],primary[i+1].text)};
      if (std::isfinite(alternate[i+1].score))
        alternate[i]={alternate[i+1].score,join(s[i],alternate[i+1].text)};
      std::string key=s[i];
      for (size_t j=i+1;j<n && j<i+4;++j) {
        key+="'"+s[j];
        auto consider=[&](Path& dst,const Reading& r,const Path& suffix) {
          double score=r.score + 0.45*(j-i) + suffix.score;
          if (score>dst.score) dst={score,join(r.full,suffix.text)};
        };
        if(auto it=words.find(key);it!=words.end()) {
          consider(primary[i],it->second,primary[j+1]);
          consider(alternate[i],it->second,alternate[j+1]);
        }
        if(auto it=alternatives.find(key);it!=alternatives.end())
          consider(alternate[i],it->second,primary[j+1]);
      }
    }
    return {primary[0].text,alternate[0].text};
  }
};
}
