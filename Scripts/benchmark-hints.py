#!/usr/bin/env python3
"""Native Apple Silicon A/B benchmark of actual hint source (no UI/history)."""
import argparse, hashlib, json, os, re, statistics, subprocess, sys, tempfile
from pathlib import Path

ROOT=Path(__file__).resolve().parent.parent
BASE="d9e5be018fd92602f858fb60b4b88cc5419f9e57"
KEYBOARD="Sources/MacKeyCore/Keyboard.swift"
PAIRS=7


def stat_value(stderr,label):
    m=re.search(r"^\s*(\d+)\s+"+re.escape(label)+r"\s*$",stderr,re.M)
    return int(m.group(1)) if m else None


def compile_both(folder):
    prior=folder/"BeforeKeyboard.swift"
    prior.write_bytes(subprocess.check_output(["git","show",f"{BASE}:{KEYBOARD}"],cwd=ROOT))
    core=sorted((ROOT/"Sources/MacKeyCore").glob("*.swift"))
    sources=[p for p in core if p.name!="Keyboard.swift"]+[ROOT/"Sources/MacKey/LayoutCatalog.swift"]
    # Common implementation files must match the exact published version.
    for path in sources:
        previous=subprocess.check_output(["git","show",f"{BASE}:{path.relative_to(ROOT)}"],cwd=ROOT)
        if previous!=path.read_bytes(): raise RuntimeError(f"Unrelated core delta: {path.name}")
    binaries={}
    for label,source in [("before",prior),("after",ROOT/KEYBOARD)]:
        binary=folder/(label+"-hint")
        subprocess.run(["xcrun","swiftc","-swift-version","6","-parse-as-library","-O","-module-cache-path",str(folder/"modules"),
                        *map(str,sources),str(source),str(ROOT/"Scripts/benchmark-hints.swift"),"-o",str(binary)],check=True,timeout=180)
        binaries[label]=binary
    return binaries


def run(folder,binary,tag):
    result=folder/(tag+".json")
    p=subprocess.run(["/usr/bin/time","-l",str(binary),str(result)],text=True,capture_output=True,check=True,timeout=90,env={**os.environ,"LC_ALL":"C"})
    row=json.loads(p.stdout)
    data=result.read_bytes(); result.unlink()
    row.update({"exact_hint_sha256":hashlib.sha256(data).hexdigest(),
                "max_rss_bytes_time_l":stat_value(p.stderr,"maximum resident set size"),
                "peak_footprint_bytes_time_l":stat_value(p.stderr,"peak memory footprint")})
    return row,data


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--report",type=Path,required=True)
    args=ap.parse_args()
    if sys.platform!="darwin" or args.report.exists(): ap.error("Requires native macOS and a new report path")
    report={"baseline":BASE,"candidate":subprocess.check_output(["git","rev-parse","HEAD"],cwd=ROOT,text=True).strip(),
            "swift":subprocess.check_output(["xcrun","swift","--version"],text=True).strip(),
            "sw_vers":subprocess.check_output(["sw_vers"],text=True).strip(),
            "arch":subprocess.check_output(["uname","-m"],text=True).strip(),"pairs":PAIRS,"trials":[]}
    with tempfile.TemporaryDirectory(prefix="mackey-hint-benchmark-") as tmp:
        folder=Path(tmp); binaries=compile_both(folder)
        a,reference=run(folder,binaries["before"],"warmup-before")
        b,data=run(folder,binaries["after"],"warmup-after")
        if reference!=data or a["checksum"]!=b["checksum"]: raise RuntimeError("Warmup hint parity failed")
        for index in range(PAIRS):
            order=("before","after") if index%2==0 else ("after","before")
            pair={"order":list(order)}
            for label in order:
                metrics,data=run(folder,binaries[label],f"{index}-{label}")
                if data!=reference: raise RuntimeError("Exact hint tuple mismatch")
                pair[label]=metrics
            for key in ("exact_hint_sha256","checksum","cases","lookups","layouts","shapes"):
                if pair["before"][key]!=pair["after"][key]: raise RuntimeError(f"Parity failure {key}")
            report["trials"].append(pair)
    for key in ("wall_s","cpu_s","max_rss_bytes_time_l","peak_footprint_bytes_time_l"):
        report[key]={}
        for label in ("before","after"):
            values=[row[label][key] for row in report["trials"]]
            report[key][label]=({"median":statistics.median(values),"min":min(values),"max":max(values)}
                                if all(value is not None for value in values) else None)
    args.report.parent.mkdir(parents=True,exist_ok=True)
    args.report.write_text(json.dumps(report,indent=2)+"\n")
    print("PASS exact hint tuple parity (all native layout/shape targets and synthetic duplicate layers)")
    print(json.dumps({key:value for key,value in report.items() if key!="trials"},indent=2))


if __name__=="__main__":
    main()
