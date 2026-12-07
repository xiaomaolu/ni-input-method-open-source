#pragma once
#include <algorithm>
#include <cmath>
#include <fstream>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace aiime {
class MixedReadings {
  struct Reading { std::string full; int weight; };
  std::unordered_map<std::string, Reading> words;
 public:
  explicit MixedReadings(const std::string& dir) {
    std::ifstream f(dir + "/mixed-readings.tsv");
    for (std::string line; std::getline(f,line);) {
      auto a=line.find('\t'), b=line.rfind('\t');
      if (a==b) continue;
      words.emplace(line.substr(0,a),Reading{line.substr(a+1,b-a-1),std::atoi(line.c_str()+b+1)});
    }
  }
  // Dynamic programming over spans; untouched syllables remain available to
  // the grammar decoder. Full syllables are exact constraints in this index.
  std::string expand(const std::vector<std::string>& s) const {
    const auto n=s.size();
    std::vector<double> score(n+1);
    std::vector<std::string> path(n+1);
    for (size_t i=n;i-->0;) {
      auto join=[&](std::string v,size_t j){return j==n?v:v+"'"+path[j];};
      score[i]=score[i+1]; path[i]=join(s[i],i+1);
      std::string key=s[i];
      for (size_t j=i+1;j<n && j<i+4;++j) {
        key+="'"+s[j];
        auto it=words.find(key);
        if(it==words.end()) continue;
        double candidate=std::log1p(it->second.weight/1500.) + 0.45*(j-i)+score[j+1];
        if(candidate>score[i]) {score[i]=candidate;path[i]=join(it->second.full,j+1);}
      }
    }
    return path[0];
  }
};
}
