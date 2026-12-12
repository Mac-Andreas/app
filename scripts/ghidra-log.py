"""What Ghidra is doing, for the build's log (scripts/lift.sh).

Ghidra's headless analyser writes a long log (Java start-up, every warning of
its decompiler); it all goes to LOG, line by line as it comes (the
MacAndreas app reads it there too), and the build's log gets a few readable
lines: the file it loads, each stage of its analysis as it starts, what it
found, how long it took and its slowest analysers, the map saved.

  analyzeHeadless ... 2>&1 | python3 -u -I scripts/ghidra-log.py LOG NAME
"""
import re
import sys

log_path, name = sys.argv[1], sys.argv[2]

STAGES = [
    (re.compile(r"IMPORTING: file:"), f"loading {name}"),
    (re.compile(r"ANALYZING all memory and code"),
     "reading all its code: disassembling it, finding its functions and what each refers to"),
    (re.compile(r"Applied data type archive"), "giving it Windows' data types"),
    (re.compile(r"\(DecompileCallback\)|Decompiling [0-9a-f]+"),
     "decompiling functions to find their switch tables (the longest part)"),
    (re.compile(r"REPORT: Execute script: ExportFunctions"), "writing down its functions"),
    (re.compile(r"REPORT: Execute script: ExportJumpTables"), "writing down its jump tables"),
]
TIME = re.compile(r"^\s{2,}(\S.*?)\s+([0-9.]+) secs\s*$")
TOTAL = re.compile(r"Total Time\s+([0-9]+) secs")
FUNCTIONS = re.compile(r"ExportFunctions: (\d+) functions, (\d+) multi-chunk, (\d+) thunks")
TABLES = re.compile(r"ExportJumpTables: (\d+) resolved, (\d+) unresolved")


def say(text):
    print(f"Ghidra: {text}", flush=True)


def duration(s):
    m, s = divmod(int(s), 60)
    return f"{m} min {s} s" if m else f"{s} s"


seen = set()
times = []
with open(log_path, "w", encoding="utf-8", errors="replace") as log:
    for raw in sys.stdin.buffer:
        line = raw.decode("utf-8", "replace")
        log.write(line)
        log.flush()
        for i, (pattern, text) in enumerate(STAGES):
            if i not in seen and pattern.search(line):
                seen.add(i)
                say(text + "...")
        if m := TOTAL.search(line):
            slowest = ", ".join(f"{n} ({duration(t)})" for t, n in sorted(times, reverse=True)[:3])
            say(f"analysis done in {duration(int(m.group(1)))}" + (f"; the longest: {slowest}" if slowest else ""))
        elif m := TIME.match(line):
            times.append((float(m.group(2)), m.group(1)))
        elif m := FUNCTIONS.search(line):
            n, multi, thunks = (int(g) for g in m.groups())
            say(f"{n:,} functions found ({multi:,} in more than one piece, {thunks:,} thunks)")
        elif m := TABLES.search(line):
            ok, left = (int(g) for g in m.groups())
            say(f"{ok:,} jump tables found ({left:,} more read from the exe next)")
        elif "REPORT: Save succeeded" in line:
            say("its map saved, kept for the next builds")
        elif re.search(r"REPORT: .*failed", line):
            say(line.strip())
