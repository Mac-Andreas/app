#!/usr/bin/env python3
"""The translated files the optimiser takes an hour over, compiled lighter.

    scripts/slow-files.py <generated dir> <level>    (from scripts/lift.sh)

A plugin's code full of indirect returns becomes functions that each end in
a table of the places they may return to (switch (c.ret_to) {...}, one long
line each): CLEO+'s file has 509 of them, and clang at -O2 spent an hour on
it alone, on one core, while the rest of the game took minutes. Files with
more than 200 such lines (no other file has more than 60) are listed in
<generated dir>/slow.cmake, compiled at <level> (CMakeLists.txt includes
it); written only when it changes (no needless rebuilds).
"""
import glob
import os
import sys

LONG = 2000
TABLES = 200


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    gen, level = sys.argv[1:]
    slow = []
    for path in sorted(glob.glob(os.path.join(gen, "gen_*.cpp"))):
        n = 0
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if len(line) > LONG:
                    n += 1
        if n > TABLES:
            slow.append((os.path.basename(path), n))
    text = "# Translated files the optimiser takes very long over (scripts/slow-files.py).\n"
    for name, n in slow:
        text += (f'set_source_files_properties("${{CMAKE_CURRENT_SOURCE_DIR}}/generated/{name}" '
                 f'PROPERTIES COMPILE_OPTIONS "{level}")  # {n} return tables\n')
    out = os.path.join(gen, "slow.cmake")
    try:
        same = open(out, encoding="utf-8").read() == text
    except OSError:
        same = False
    if not same:
        with open(out, "w", encoding="utf-8") as f:
            f.write(text)
    if slow:
        print("Compiled lighter (" + level + ", slow to optimise): " + ", ".join(name for name, _ in slow))
    return 0


if __name__ == "__main__":
    sys.exit(main())
