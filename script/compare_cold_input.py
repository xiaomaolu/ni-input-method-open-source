"""Compare displayed pages in two local native SwiftPM debug builds on macOS.

Usage: python3 script/compare_cold_input.py B81_CHECKOUT B82_CHECKOUT
Requires both checkouts built with swift test --build-system native, and the
installed Ni app for common framework/translation resources. Each build uses its
own Rime resources, and --diagnose-session creates an empty learning directory.
Only the diagnostic entry point is replaced in the temporary benchmark binary.
"""
import json
import os
import plistlib
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "Tests/Fixtures"
INSTALLED = Path("/Library/Input Methods/AIIME.app/Contents")


def measure(checkout, tmp, cases=FIXTURES/"b82-cold-input.tsv"):
    tmp.mkdir()
    contents = tmp / "RankCheck.app/Contents"
    exe = contents / "MacOS/RankCheck"
    exe.parent.mkdir(parents=True)
    resources = contents / "Resources"
    resources.mkdir()
    for resource in (INSTALLED / "Resources").iterdir():
        source = checkout / "resources/rime" if resource.name == "RimeData" else resource
        (resources / resource.name).symlink_to(source)
    (contents / "Frameworks").symlink_to(INSTALLED / "Frameworks")
    (contents / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleExecutable": exe.name, "CFBundleIdentifier": "local.ni.rankcheck."+tmp.name,
        "CFBundlePackageType": "APPL"
    }))
    manifest = (checkout / ".build/debug.yaml").read_text()
    commands = [json.loads(line.split("args: ", 1)[1])
                for line in manifest.splitlines() if line.startswith("    args: [")]
    compile_cmd = next(cmd for cmd in commands if any(x.endswith("Shim.m") for x in cmd))
    link_cmd = next(cmd for cmd in commands if "-o" in cmd and cmd[cmd.index("-o")+1].endswith("/debug/AIIME"))
    source = Path(compile_cmd[compile_cmd.index("-c")+1])
    original_obj = compile_cmd[compile_cmd.index("-o")+1]
    shim = tmp / "probe.m"
    shim.write_text("#define AIIMEVerifyInputSessionBridge NiOriginalDiagnostic\n" + source.read_text()
                    + "\n#undef AIIMEVerifyInputSessionBridge\n" + (FIXTURES/"cold_input_probe.m").read_text())
    for flag, path in [("-c", shim), ("-MF", tmp/"probe.d"), ("-o", tmp/"probe.o")]:
        compile_cmd[compile_cmd.index(flag)+1] = str(path)
    subprocess.run(compile_cmd, check=True)
    idx = next(i for i, arg in enumerate(link_cmd) if arg.endswith(".LinkFileList"))
    objects = tmp / "objects"
    objects.write_text(Path(link_cmd[idx][1:]).read_text().replace(original_obj, str(tmp/"probe.o")))
    link_cmd[idx] = "@"+str(objects)
    link_cmd[link_cmd.index("-o")+1] = str(exe)
    subprocess.run(link_cmd, check=True)
    output = subprocess.check_output([exe, "--diagnose-session"], text=True, env={
        **os.environ, "NI_CASES": str(cases)
    })
    return [json.loads(line) for line in output.splitlines() if line.startswith("{")]


def rank(row):
    return row["page"].index(row["want"])+1 if row["want"] in row["page"] else 999


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    cases = Path(sys.argv[3]).resolve() if len(sys.argv) == 4 else FIXTURES/"b82-cold-input.tsv"
    with tempfile.TemporaryDirectory(prefix="ni-cold-") as directory:
        old, new = [measure(Path(arg).resolve(), Path(directory)/str(i), cases)
                    for i, arg in enumerate(sys.argv[1:3])]
    assert len(new) == len(old) == len(cases.read_text().splitlines())
    for a,b in zip(old,new):
        assert a["raw"] == b["raw"]
        print(b["group"], b["raw"], rank(a), rank(b), sep="\t")
    for rows in (old,new):
        ms = [v for row in rows for v in row["ms"]]
        print("top1/top3/page", *(sum(rank(row) <= k for row in rows) for k in (1,3,998)),
              "p95_ms", round(statistics.quantiles(ms,n=100)[94],2))
    sys.exit(any(rank(a)==1 and rank(b)!=1 for a,b in zip(old,new)))
