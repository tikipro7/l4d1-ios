#!/usr/bin/env python3
"""Implement mtfsfi/mtvscr in ReXGlue-generated L4D1 module sources.

ReXGlue 0.13.1 emits REX_UNIMPLEMENTED for these PPC status-register
instructions; the Source engine FPU setup (mtfsfi 7,0 then mtvscr v0) hits
mtfsfi during early init and the throw aborts the app (seen 2026-12-14 after
appinstaller/filesystem_stdio registered). Patching the generated sources at
CMake configure time covers every module without needing each hook address.

Only the operand forms the engine uses are implemented; anything else fails
the build loudly instead of silently mistranslating.
"""

from pathlib import Path
import re
import sys

MARKER = re.compile(
    r'^(?P<indent>[ \t]*)REX_UNIMPLEMENTED\((?P<addr>0x[0-9A-Fa-f]+),\s*"(?P<op>mtfsfi|mtvscr)"\);[ \t]*$'
)
MTFSFI_OPERAND = re.compile(r"//\s*mtfsfi\s+(\d+)\s*,\s*(\d+)")
MTVSCR_OPERAND = re.compile(r"//\s*mtvscr\s+v(\d+)")


def replacement(op: str, context: str, where: str) -> str:
    if op == "mtfsfi":
        match = MTFSFI_OPERAND.search(context)
        if not match:
            raise RuntimeError(f"{where}: mtfsfi without operand comment, refusing to guess")
        field, imm = int(match.group(1)), int(match.group(2))
        if (field, imm) != (7, 0):
            raise RuntimeError(f"{where}: unsupported mtfsfi {field},{imm} (only 7,0 implemented)")
        # FPSCR field 7 = 0: IEEE mode, round to nearest = guest rounding mode 0.
        return "ctx.fpscr.StoreToHost(0);"
    match = MTVSCR_OPERAND.search(context)
    if not match:
        raise RuntimeError(f"{where}: mtvscr without operand comment, refusing to guess")
    return f"ctx.vscr.Write(ctx.v{match.group(1)}.u32[0]);"


def patch_file(path: Path) -> list[str]:
    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    patched = []
    for index, line in enumerate(lines):
        match = MARKER.match(line.rstrip("\r\n"))
        if not match:
            continue
        context = "".join(lines[max(0, index - 3) : index])
        where = f"{path}:{index + 1} {match.group('addr')}"
        lines[index] = f"{match.group('indent')}{replacement(match.group('op'), context, where)}\n"
        patched.append(f"{match.group('op')} at {match.group('addr')} in {path.name}")
    if patched:
        path.write_text("".join(lines), encoding="utf-8")
    return patched


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: patch_ppc_status_ops.py <generated-root>", file=sys.stderr)
        return 2
    root = Path(sys.argv[1])
    if not root.is_dir():
        print(f"[patch_ppc_status_ops] ERROR: {root} is not a directory", file=sys.stderr)
        return 1
    try:
        patched = [entry for path in sorted(root.rglob("*.cpp")) for entry in patch_file(path)]
    except RuntimeError as exc:
        print(f"[patch_ppc_status_ops] ERROR: {exc}", file=sys.stderr)
        return 1
    if not any(entry.startswith("mtfsfi") for entry in patched):
        # CMake reconfigures rerun this on already-patched sources; that is
        # fine. No marker AND no previous patch means codegen changed or the
        # tree is not where we think it is: fail before shipping another IPA.
        already = any(
            "ctx.fpscr.StoreToHost(0);" in path.read_text(encoding="utf-8", errors="ignore")
            for path in root.rglob("*.cpp")
        )
        if not already:
            print("[patch_ppc_status_ops] ERROR: no mtfsfi marker found to patch", file=sys.stderr)
            return 1
        print("[patch_ppc_status_ops] mtfsfi already implemented")
        return 0
    for entry in patched:
        print(f"[patch_ppc_status_ops] implemented {entry}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
