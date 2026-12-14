#!/usr/bin/env python3
"""Prints the compile flags a XeniOS build tree uses for one source. usage: flags.py <build dir> <target> <source name>"""
import shlex, subprocess, sys
build, target, name = sys.argv[1:4]
text = subprocess.run(["ninja", "-C", build, "-t", "commands", target], capture_output=True, text=True).stdout
for line in text.splitlines():
    args = shlex.split(line.split(" && ")[0])
    if " -c " in line and args[-1].endswith("/" + name):
        out, skip = [], 0
        for a in args[1:-1]:
            if skip: skip -= 1; continue
            if a in ("-MT", "-MF", "-o"): skip = 1; continue
            if a in ("-MD", "-c", "-g") or a.startswith("-flto"): continue
            out.append(shlex.quote(a))
        print(" ".join(out)); break
