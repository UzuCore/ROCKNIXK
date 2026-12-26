#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Stage the locked upstream packer and ARM64 runtime dependencies at image build time."""
import hashlib
import shutil
import sys
import tarfile
import urllib.request
import zipfile
from pathlib import Path

ASSETS = (
    ("https://files.pythonhosted.org/packages/45/d9/dbeadb9fcd461e608ce79b1cb647fed6baa812fa6e1c68b0ba5ef81291af/capstone-5.0.9-py3-none-manylinux_2_17_aarch64.manylinux2014_aarch64.whl",
     "sha256", "41772ad0c71aa5d3e97d541e802593c2e71fb94ac7e20d4202f97ce2a3eb8ed5"),
    ("https://files.pythonhosted.org/packages/67/79/a4e91872ab60f5e89bfad3e996ea7dc74a30f27253faf95865771225ccba/lz4-4.4.5-cp314-cp314-manylinux2014_aarch64.manylinux_2_17_aarch64.manylinux_2_28_aarch64.whl",
     "sha256", "3b84a42da86e8ad8537aabef062e7f661f4a877d1c74d65606c49d835d36d668"),
    ("https://files.pythonhosted.org/packages/e4/1f/54cc216f7d72f94a96209198b858d2d4c0182aee38a79c321ac12344334b/zbic-1.0.1.post1-cp314-cp314-manylinux2014_aarch64.manylinux_2_17_aarch64.manylinux_2_28_aarch64.whl",
     "sha256", "7265b40c1594ec1f75778e0ef76fec6c851d1a6ebc0ca951670dd9d88e4e24a5"),
    ("https://builds.dotnet.microsoft.com/dotnet/Runtime/10.0.15/dotnet-runtime-10.0.15-linux-arm64.tar.gz",
     "sha512", "e2e8b907d9eb6c239cccf5c1fe67fd9a72c56fddccedca9ba41c8a53ff034293b335fdd9f7ab504f09bf7b3f165e0d14e34fc9ea1f06cc0e86d0dfb06d274b6a"),
)


def digest(path, algo):
    with path.open("rb") as f:
        return hashlib.file_digest(f, algo).hexdigest()


def fetch(cache, url, algo, expected):
    path = cache / url.rsplit("/", 1)[-1]
    if path.is_file() and digest(path, algo) == expected:
        return path
    temporary = path.with_suffix(path.suffix + ".partial")
    try:
        with urllib.request.urlopen(url, timeout=120) as response, temporary.open("wb") as f:
            shutil.copyfileobj(response, f)
        if digest(temporary, algo) != expected:
            raise RuntimeError(f"checksum mismatch: {path.name}")
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)
    return path


def stage(src, out, cache):
    cache.mkdir(parents=True, exist_ok=True)
    assets = [fetch(cache, *a) for a in ASSETS]
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    py = out / "python"
    py.mkdir()
    for wheel in assets[:-1]:
        with zipfile.ZipFile(wheel) as z:
            z.extractall(py)
    runtime = out / "dotnet"
    runtime.mkdir()
    with tarfile.open(assets[-1]) as t:
        t.extractall(runtime, filter="data")

    repo = out / "tools"
    repo.mkdir()
    # Package only profiles pinned to this source release. The official table
    # manifests enumerate exact Git blob IDs; no unverified external .pnk
    # content or mutable runtime feed is accepted by this static Linux port.
    shutil.copytree(src / "scripts", repo / "scripts", ignore=shutil.ignore_patterns("__pycache__"))
    shutil.copytree(src / "engine", repo / "engine", ignore=shutil.ignore_patterns("__pycache__", "*.rej"))
    shutil.copytree(src / "packer", repo / "packer", ignore=shutil.ignore_patterns("__pycache__"))
    shutil.copytree(src / "third_party", repo / "third_party",
                    ignore=shutil.ignore_patterns("__pycache__", "rust-vendor"))
    shutil.copytree(src / "release", repo / "release")
    games = repo / "games"
    games.mkdir()
    titles = set((src / "release/release-titles.txt").read_text().split())
    sys.path.insert(0, str(src / "games"))
    import game
    for f in (src / "games").iterdir():
        if f.is_file():
            shutil.copy2(f, games / f.name)
        elif f.name in titles:
            shutil.copytree(f, games / f.name, ignore=shutil.ignore_patterns(
                "__pycache__", "README.md", "vk_prewarm.bin", "vk_programs.bin", "mod_ports"))
            for table in game.LARGE_TABLES:
                source = game.table_path(f, table) # verifies the pinned manifest's Git blob hash
                if source.is_file():
                    shutil.copy2(source, games / f.name / table)
        elif (f / "patches.py").is_file():
            (games / f.name).mkdir(exist_ok=True)
            shutil.copy2(f / "patches.py", games / f.name / "patches.py")
    shutil.copy2(src / "LICENSE", repo / "LICENSE")


if __name__ == "__main__":
    stage(*(Path(s).resolve() for s in sys.argv[1:]))
