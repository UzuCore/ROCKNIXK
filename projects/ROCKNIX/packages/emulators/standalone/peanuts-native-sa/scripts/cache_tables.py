#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Populate a persistent, verified table store from any older local Peanuts source."""
import hashlib
import os
import pathlib
import sys
import tempfile

src, cache, store = map(pathlib.Path, sys.argv[1:])
store.mkdir(parents=True, exist_ok=True)
old = sorted(cache.glob("peanuts-native-sa-*"), reverse=True)
for mf in sorted((src / "kits/tables").glob("*.tsv")):
    for line in mf.read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        name, sha, sz = line.split("\t")
        size = int(sz)
        if name not in ("shader_map.tsv", "shader_pairs.tsv", "pso_manifest.tsv") or len(sha) != 40 or any(x not in "0123456789abcdef" for x in sha):
            raise RuntimeError("Bad pinned table manifest")
        def verify(p):
            if not p.is_file() or p.stat().st_size != size:
                return False
            h = hashlib.sha1(b"blob " + str(size).encode() + b"\0")
            with p.open("rb") as f:
                for chunk in iter(lambda: f.read(1048576), b""):
                    h.update(chunk)
            return h.hexdigest() == sha
        dest = store / sha / name
        if verify(dest):
            continue
        for source in old:
            for sub in ("dm/games", "games"):
                orig = source / sub / mf.stem / name
                if not verify(orig):
                    continue
                dest.parent.mkdir(parents=True, exist_ok=True)
                fd, temp = tempfile.mkstemp(prefix=name, dir=dest.parent)
                try:
                    with os.fdopen(fd, "wb") as out, orig.open("rb") as inp:
                        import shutil
                        shutil.copyfileobj(inp, out)
                    if not verify(pathlib.Path(temp)):
                        raise RuntimeError("Table changed during copy")
                    os.chmod(temp, 0o444)
                    os.replace(temp, dest)
                finally:
                    pathlib.Path(temp).unlink(missing_ok=True)
                break
            else:
                continue
            break
