"""Generate single-edit misses and exact hits without using the user's dictionary."""
from pathlib import Path
from string import ascii_lowercase
import random, subprocess, tempfile
rng=random.Random(83)
with tempfile.TemporaryDirectory() as directory:
    d=Path(directory)
    # Keep spelling neighborhoods separate. Each generated miss has one possible answer.
    words={}
    while len(words)<24:
        raw="".join(rng.choices(ascii_lowercase,k=9))
        if all(len(set(raw)&set(other))<=4 for other in words):
            words[raw]=f"候选{len(words)}"
    (d/"ni_core.dict.yaml").write_text("".join(f"{w}\t{k[:4]} {k[4:]}\t900\n" for k,w in words.items()))
    source=d/"test.cpp"; source.write_text("""#include "WordCorrection.hpp"
#include <iostream>
int main(int argc,char**argv){aiime::WordCorrection wc(argv[1]);for(std::string raw;std::getline(std::cin,raw);)
std::cout<<wc.suggest(raw)<<"\\n";}
""")
    subprocess.run(["c++","-O2","-std=c++17","-I"+str(Path(__file__).resolve().parents[1]/"Sources/AIIMECore"),source,"-o",d/"test"],check=True)
    expected={}
    rows=("qwertyuiop","asdfghjkl","zxcvbnm")
    for raw,word in words.items():
        for i,c in enumerate(raw):
            edits=[raw[:i]+raw[i+1:],raw[:i]+c+raw[i:]]
            if i+1<len(raw):edits.append(raw[:i]+raw[i:i+2][::-1]+raw[i+2:])
            row=next(r for r in rows if c in r)
            edits.extend(raw[:i]+n+raw[i+1:] for n in row if abs(row.index(n)-row.index(c))==1)
            for edit in edits:
                if edit!=raw: expected[edit]=word
        expected[raw]=""
        for outside in ("@"+raw,raw.upper(),raw[:4],raw*6): expected[outside]=""
    got=subprocess.check_output([d/"test",d],text=True,input="\n".join(expected)+"\n").splitlines()
    assert len(got)==len(expected)
    for (raw,want),actual in zip(expected.items(),got): assert want==actual,(raw,want,actual)
    print(len(got),"generated correction and pass-through cases passed")
