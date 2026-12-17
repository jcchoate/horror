#!/usr/bin/env python3
"""Split docs/horror.riv into FastCDC content-addressed chunks + manifest for browser delta caching."""
import argparse
import hashlib
import json
import os
import random
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
RIV_PATH = DOCS / "horror.riv"
CHUNKS_DIR = DOCS / "chunks"
MANIFEST_PATH = DOCS / "riv-manifest.json"

random.seed(42)
GEAR = [random.getrandbits(32) for _ in range(256)]


def fastcdc(data: bytes, min_s: int = 32768, avg_s: int = 98304, max_s: int = 393216):
    mask_s = (1 << 17) - 1
    mask_l = (1 << 15) - 1
    chunks = []
    pos, n = 0, len(data)
    while pos < n:
        end = min(n, pos + max_s)
        cut = end
        if n - pos > min_s:
            h = 0
            norm = min(n, pos + avg_s)
            i = pos + min_s
            while i < norm:
                h = ((h << 1) + GEAR[data[i]]) & 0xFFFFFFFF
                if (h & mask_s) == 0:
                    cut = i + 1
                    break
                i += 1
            else:
                while i < end:
                    h = ((h << 1) + GEAR[data[i]]) & 0xFFFFFFFF
                    if (h & mask_l) == 0:
                        cut = i + 1
                        break
                    i += 1
        chunk = data[pos:cut]
        digest = hashlib.sha256(chunk).hexdigest()[:16]
        chunks.append((digest, chunk))
        pos = cut
    return chunks


def build_chunks():
    data = RIV_PATH.read_bytes()
    file_hash = hashlib.sha256(data).hexdigest()[:16]
    CHUNKS_DIR.mkdir(parents=True, exist_ok=True)
    parts = fastcdc(data)
    keep = set()
    manifest_chunks = []
    for h, raw in parts:
        keep.add(f"{h}.bin")
        out = CHUNKS_DIR / f"{h}.bin"
        if not out.exists() or out.stat().st_size != len(raw):
            out.write_bytes(raw)
        manifest_chunks.append({"h": h, "s": len(raw)})

    pruned = 0
    for existing in CHUNKS_DIR.iterdir():
        if existing.is_file() and existing.name not in keep:
            existing.unlink()
            pruned += 1

    manifest = {
        "version": file_hash,
        "size": len(data),
        "chunks": manifest_chunks,
    }
    MANIFEST_PATH.write_text(json.dumps(manifest, separators=(",", ":")))
    print(f"Chunked horror.riv ({len(data)} B, v={file_hash}): {len(manifest_chunks)} chunks, pruned {pruned} old")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--publish", action="store_true", help="Run rive . --publish and copy to docs/horror.riv first")
    args = ap.parse_args()
    if args.publish:
        rive_bin = os.environ.get("RIVE_BIN") or shutil.which("rive") or str(Path.home() / ".rive/bin/rive")
        subprocess.run([rive_bin, ".", "--publish"], cwd=ROOT, check=True)
        shutil.copy2(ROOT / "build" / "Kill the Light.riv", RIV_PATH)
    build_chunks()


if __name__ == "__main__":
    main()
