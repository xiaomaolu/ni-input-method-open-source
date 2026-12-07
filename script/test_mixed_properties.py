"""Check the production decoder against exhaustive segmentation on a small alphabet."""
from functools import lru_cache
from itertools import product
from math import log1p, isclose
from pathlib import Path
import subprocess
import tempfile

tokens = ("wo","b","y")
primary = {("b","y"):("bei you",3000), ("wo","b","y"):("wo bao yan",6000)}
extra = {("wo","b"):("wo ban",1200), ("wo","b","y"):("wo ben yuan",2000)}
@lru_cache(None)
def oracle(s):
    if not s:
        return [(0,0,())]
    found = [(n,score,(s[0],)+rest) for n,score,rest in oracle(s[1:])]
    for cost, rules in enumerate((primary, extra)):
        for k,(v,w) in rules.items():
            if s[:len(k)] != k:
                continue
            for n,sc,rest in oracle(s[len(k):]):
                if n+cost<=1:
                    found.append((n+cost,sc+log1p(w/1500)+0.45*(len(k)-1),tuple(v.split())+rest))
    return found

with tempfile.TemporaryDirectory() as d:
    d=Path(d)
    for name,rules in (("readings",primary),("alternatives",extra)):
        (d/f"mixed-{name}.tsv").write_text("".join("'".join(k)+"\t"+v.replace(" ","'")+f"\t{w}\n" for k,(v,w) in rules.items()))
    src=d/"test.cpp"
    src.write_text("""#include "MixedReadings.hpp"
#include <iostream>
#include <sstream>
int main(int argc,char**argv){aiime::MixedReadings r(argv[1]);std::string line;
while(std::getline(std::cin,line)){std::istringstream in(line);std::vector<std::string> s;
for(std::string t;in>>t;)s.push_back(t);auto p=r.paths(s);std::cout<<p.primary<<"\\t"<<p.alternate<<"\\n";}}
""")
    subprocess.run(["c++","-std=c++17","-I"+str(Path(__file__).resolve().parents[1]/"Sources/AIIMECore"),src,"-o",d/"test"],check=True)
    cases=[s for n in range(8) for s in product(tokens,repeat=n)]
    result=subprocess.check_output([d/"test",d],input="".join(" ".join(s)+"\n" for s in cases),text=True).splitlines()
    assert len(result)==len(cases)
    for s,line in zip(cases,result):
        for n,p in enumerate(line.split("\t")):
            paths=[(v,t) for k,v,t in oracle(s) if k==n]
            if not paths:
                assert not p,(s,p)
                continue
            best=max(v for v,t in paths)
            assert any(isclose(v,best) and "'".join(t)==p for v,t in paths),(s,p)
            assert all(a=="wo" and b==a or a!="wo" and b.startswith(a) for a,b in zip(s,p.split("'")))
    print(f"{len(cases)} generated inputs matched exhaustive search for both paths")
