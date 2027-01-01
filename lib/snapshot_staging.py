#!/usr/bin/env python3
import json
import os
import shutil
import sys
from pathlib import Path


def scan(root: Path):
    snap = {}
    if not root.exists():
        return snap
    for dirpath, dirnames, filenames in os.walk(root):
        dp = Path(dirpath)
        if dp == root:
            dirnames[:] = [d for d in dirnames if not d.startswith("root-")]
        for name in filenames + dirnames:
            p = dp / name
            if p.is_symlink():
                st = p.lstat()
                snap[str(p.relative_to(root))] = ["l", os.readlink(p), st.st_mtime_ns]
            elif p.is_file():
                st = p.stat()
                snap[str(p.relative_to(root))] = ["f", st.st_size, st.st_mtime_ns]
    return snap


def cmd_before(snap_path: Path, roots):
    data = {name: scan(Path(path)) for name, path in roots}
    snap_path.write_text(json.dumps(data))


def cmd_after(snap_path: Path, out_dir: Path, roots):
    before = json.loads(snap_path.read_text())
    for name, path in roots:
        root = Path(path)
        after = scan(root)
        prev = before.get(name, {})
        dst_root = out_dir / name
        for rel, meta in after.items():
            if prev.get(rel) == meta:
                continue
            src = root / rel
            dst = dst_root / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            if dst.is_symlink() or dst.exists():
                dst.unlink()
            if src.is_symlink():
                os.symlink(os.readlink(src), dst)
            else:
                shutil.copy2(src, dst)


def main():
    mode = sys.argv[1]
    snap_path = Path(sys.argv[2])
    if mode == "before":
        roots = [arg.split("=", 1) for arg in sys.argv[3:]]
        cmd_before(snap_path, roots)
    elif mode == "after":
        out_dir = Path(sys.argv[3])
        roots = [arg.split("=", 1) for arg in sys.argv[4:]]
        cmd_after(snap_path, out_dir, roots)
    else:
        raise SystemExit(f"Unknown mode: {mode}")


if __name__ == "__main__":
    main()
