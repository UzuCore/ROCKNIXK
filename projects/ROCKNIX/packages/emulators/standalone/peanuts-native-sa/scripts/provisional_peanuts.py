#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generate a private, unverified NVN profile from a direct game dump."""
import hashlib
import re
import shutil
import sys
from pathlib import Path


def profile_signature(profile):
    h = hashlib.sha256()
    for path in sorted(profile.glob("*.tsv")):
        h.update(path.name.encode() + b"\0" + path.read_bytes() + b"\0")
    return h.hexdigest()


def capture_signature(cache):
    """Fingerprint complete captures without depending on their write order or timestamps."""
    glslc = cache / "glslc_capture"
    nvn = cache / "nvn_shdump"
    files = []
    for path in sorted(glslc.glob("*.glslc")):
        if not re.fullmatch(r"[0-9a-f]{16}\.glslc", path.name):
            continue
        with path.open("rb") as f:
            head = f.read(0x48)
        if (len(head) == 0x48 and head[:4] == b"\x91\x68\x86\x19" and
                0x48 <= int.from_bytes(head[0x44:0x48], "little") == path.stat().st_size <= 64 << 20):
            files.append(path)
        else:
            print(f"Experimental: ignoring incomplete GLSLC capture {path.name}", flush=True)
    for code in sorted(nvn.glob("*.code")):
        ctl = code.with_suffix(".ctl")
        if (re.fullmatch(r"[0-9a-f]{16}\.code", code.name) and ctl.is_file() and
                0 < ctl.stat().st_size <= 0x880 and 0 < code.stat().st_size < 1 << 24):
            files.extend((ctl, code))
    h = hashlib.sha256()
    for path in files:
        with path.open("rb") as f:
            h.update(str(path.relative_to(cache)).encode() + b"\0")
            h.update(hashlib.file_digest(f, "sha256").digest())
    return h.hexdigest(), len(files)


def refresh_captured_shaders(cache, pack, ready, env):
    capture = cache / "glslc_capture"
    dumps = cache / "nvn_shdump"
    capture.mkdir(exist_ok=True)
    dumps.mkdir(exist_ok=True)
    env.update(DM_GLSLC_CAPTURE=str(capture), DM_NVN_SHDUMP_DIR=str(dumps))
    env.pop("DM_SPLIT_RESUME", None)
    stamp = cache / ".capture-key"
    digest, count = capture_signature(cache)
    old = stamp.read_text().strip() if stamp.is_file() else hashlib.sha256().hexdigest()
    if digest != old:
        print(f"Experimental: runtime shader captures changed ({count} files); refreshing shaders only", flush=True)
        ready.unlink(missing_ok=True)
        shutil.rmtree(pack.parent / "android-shaders" / "pkg", ignore_errors=True)
        env["ROCKNIX_PROVISIONAL_REFRESH"] = "1"
    return stamp, digest


def generate(tools, source, title, version, profile, name):
    sys.path.insert(0, str(tools / "games"))
    sys.path.insert(0, str(tools / "scripts"))
    import pack_dump
    import profile_guess as pg
    import game

    app, versions, _ = pack_dump.scan(source)
    if f"{app:016X}" != title or (version and version not in versions):
        raise RuntimeError("Provisional profile input identity changed")
    exe = pack_dump.version_part(source, versions, version, "exefs")
    romfs = pack_dump.version_part(source, versions, version, "romfs")
    if pack_dump.program_id(exe / "main.npdm") != app or not pg.aarch64(exe / "main.npdm"):
        raise RuntimeError("Experimental mode requires a Switch 1 ARM64 program")

    if not (profile / "game.tsv").is_file():
        print(f"Experimental: surveying {title} v{version} (code and RomFS headers)", flush=True)
        facts = pg.facts_of(exe, romfs)
        main = facts["mods"].get("main")
        if facts["ounce"] or not main or "nvnBootstrapLoader" not in main["imports"]:
            raise RuntimeError("Experimental mode currently requires a Switch 1 NVN game")
        guessed = pg.guess(facts)
        mods = guessed["modules"][0].split()
        if "sdk" not in mods or any(m not in facts["mods"] for m in mods):
            raise RuntimeError("Could not identify the game's required modules")
        name = re.sub(r"[\x00-\x1f\x7f]", " ", name).strip() or title
        name = name.encode("utf-8")[:127].decode("utf-8", "ignore")
        rom = facts["romfs"]
        groups = []
        seen = {"main", "other"}
        for folder, _ in rom["dirs"].most_common(24):
            if re.search(r"\s|=", folder):
                continue
            group = re.sub(r"[^a-z0-9]", "", folder.lower())[:16] or "g"
            while group in seen:
                group += "x"
            seen.add(group)
            groups.append(f"/{folder}/={group}")
        def usable_marker(path):
            return path and len(path.encode("utf-8")) < 192 and not any(c in path for c in "\t\r\n")
        marker = rom["biggest"][1]
        if not usable_marker(marker):
            marker = next((path.lstrip("/") for path, _, _ in pg.romfs_files(romfs)
                           if usable_marker(path.lstrip("/"))), "")
        if not marker:
            raise RuntimeError("No usable RomFS marker in the game")
        lines = [
            "# Experimental profile: automatic guesses, NOT a supported build",
            f"title_id\t{title}", f"program_id\t{title}", f"name\t{name}",
            f"ipa\t{title}.ipa", "app_category\tpublic.app-category.games",
            "\t".join(["build", f"v{version}", f"v{version}"] +
                      [f"{m}={facts['mods'][m]['bid']}" for m in mods]),
            f"package\tv{version}", f"shader_versions\tv{version}",
            f"romfs_marker\t{marker}", "zip_store\t.metallib",
        ]
        guessed.setdefault("shader_groups", (" ".join(groups) or "/=romfs", "RomFS groups"))
        guessed.setdefault("pad_layout", ("full", "Experimental controller layout"))
        for key, (value, reason) in guessed.items():
            if reason:
                lines.append("# " + reason)
            lines.append(f"{key}\t{value}")
        lines.append(f"shader_note\t{name} shaders (provisional profile)")
        profile.mkdir(parents=True, exist_ok=True)
        report = [
            f"# {name}: experimental survey", "",
            f"Title: {title}; version: {version}; SDK: {facts['sdk'] or 'unknown'}",
            f"Engine markers: {', '.join(sorted(facts['markers']))}",
            f"RomFS: {rom['n']} files, {rom['bytes']} bytes",
            "", "## Modules",
        ]
        report += [f"- {m}: {v['bid']}; {v['kind']}" for m, v in facts["mods"].items()]
        report += ["", "## Guessed settings"]
        report += [f"- {k}: {v} ({why})" for k, (v, why) in guessed.items()]
        report += ["", "No heap probe or gameplay validation has been performed."]
        (profile / "survey.md").write_text("\n".join(report) + "\n", encoding="utf-8")
        tmp = profile / "game.tsv.partial"
        tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
        tmp.replace(profile / "game.tsv")

    g = game.Game(profile)
    mods = g.words("modules")
    build = g.builds().get(f"v{version}", {})
    if (g.title_id != app or g.get("program_id") != title or
            g.values("guest_vulkan") or g.values("guest_spirv") or
            "main" not in mods or "sdk" not in mods or len(mods) != len(set(mods))):
        raise RuntimeError("Invalid experimental profile identity or modules")
    for m in mods:
        if not re.fullmatch(r"(main|sdk|subsdk[0-9]+)", m):
            raise RuntimeError(f"Invalid provisional module: {m}")
        with (exe / m).open("rb") as f:
            head = f.read(0x60)
        if head[:4] != b"NSO0" or head[0x40:0x50].hex() != build.get(m):
            raise RuntimeError(f"Experimental profile build differs from {m}")
    return profile


def finish(tools, profile, pack, env, run):
    import profile_guess as pg
    import game
    g = game.Game(profile)
    # The automatic memory guess is refined by the rewritten module sizes, not a live heap probe.
    if not g.values("mem_used") and int(g.get("sys_resource", "0"), 0) == 0:
        used = pg.mem_used(pack, g.words("modules"))
        if used:
            with (profile / "game.tsv").open("a", encoding="utf-8") as f:
                f.write(f"mem_used\t{used:#x}\n")
    shutil.copyfile(profile / "game.tsv", pack / "game.tsv")
    run([sys.executable, tools / "engine/peanuts/profile/gen_runtime_profile.py",
         "profile", profile.name, profile / "profile.bin"], env)
    shutil.copyfile(profile / "profile.bin", pack / "profile.bin")
    (pack / "profile.seed").write_bytes(b"")
    (pack / "rocknix-provisional").write_text(profile_signature(profile) + "\n")
