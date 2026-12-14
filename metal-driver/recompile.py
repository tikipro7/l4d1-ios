#!/usr/bin/env python3
"""Recompiles the XeniOS graphics sources against the stand-in emulator headers.
usage: recompile.py <xenios build dir> <shim include dir> <object out dir>"""
import os, shlex, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
build, shim, out = sys.argv[1:4]
os.makedirs(out, exist_ok=True)
SKIP = ("trace_", "shader_compiler_main", "spirv_to_dxil", "metal_trace_dump")
jobs = []
for target in ("xenia-gpu", "xenia-gpu-metal"):
    text = subprocess.run(["ninja", "-C", build, "-t", "commands", target], capture_output=True, text=True).stdout
    for line in text.splitlines():
        if " -c " not in line or f"CMakeFiles/{target}.dir/" not in line:
            continue
        args = shlex.split(line.split(" && ")[0])
        source = args[-1]
        if not source.endswith((".cc", ".mm")) or any(s in os.path.basename(source) for s in SKIP):
            continue
        if f"/{target}.dir/" not in args[args.index("-o") + 1]:
            continue
        obj = os.path.join(out, target + "__" + os.path.basename(source) + ".o")
        cleaned, skip = [], 0
        for a in args[1:-1]:
            if skip: skip -= 1; continue
            if a in ("-MT", "-MF", "-o"): skip = 1; continue
            if a in ("-MD", "-c", "-g") or a.startswith("-flto"): continue
            cleaned.append(a)
        jobs.append((source, obj, [args[0], "-I" + shim, *cleaned, "-c", source, "-o", obj]))
def run(job):
    source, obj, cmd = job
    if os.path.exists(obj) and os.path.getmtime(obj) > max(os.path.getmtime(source), newest_shim):
        return source, 0, ""
    r = subprocess.run(cmd, cwd=build, capture_output=True, text=True)
    return source, r.returncode, r.stderr
newest_shim = max(os.path.getmtime(os.path.join(d, f)) for d, _, fs in os.walk(shim) for f in fs)
failed = 0
with ThreadPoolExecutor(12) as pool:
    for source, code, err in pool.map(run, jobs):
        if code:
            failed += 1
            errors = [l for l in err.splitlines() if "error:" in l][:6]
            print("FAIL", os.path.basename(source)); print("\n".join("   " + e[-230:] for e in errors))
print(f"{len(jobs)} sources, {failed} failed")
