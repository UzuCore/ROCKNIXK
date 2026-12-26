#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Prepare a user's own Switch dump, or reuse a matching completed pack."""
import configparser
import fcntl
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

TEST_ROOT = os.environ.get("ROCKNIX_PEANUTS_TEST_ROOT")
if TEST_ROOT:
    raw = Path(TEST_ROOT)
    scratch = raw.resolve(strict=True)
    # Do not allow the usual live data directories, their parent, or symlinks.
    if scratch != raw or scratch.parent != Path("/storage") or not re.fullmatch(r"peanuts-native-test-[A-Za-z0-9_-]+", scratch.name):
        raise RuntimeError("Invalid isolated test root (/storage/peanuts-native-test-NAME)")
    SHARED = scratch / "share"
    DATA = scratch / "data"
    CONFIG = scratch / "config"
    EDEN_CONFIG = scratch / "no-external-content.ini"
else:
    SHARED = Path("/usr/share/peanuts-native")
    DATA = Path("/storage/.local/share/peanuts-native")
    CONFIG = Path("/storage/.config/peanuts-native")
    EDEN_CONFIG = Path("/storage/.config/eden/qt-config.ini")
TOOLS = SHARED / "prepare/tools"
PROFILES = SHARED / "profiles"
IMPORTER = SHARED / "bin/nximport_cli"
COMPRESSED_EXTS = {".nsz", ".xcz"}
EXTS = {".nsp", ".xci"} | COMPRESSED_EXTS
TITLE = re.compile(r"01[0-9A-F]{14}\Z")
COMMIT = None

def profile_path(title, provisional):
    return provisional if provisional is not None else TOOLS / "games" / title

def current_shaders(pack, path, title, profile):
    """Accept only the release's exact Vulkan chain/profile; no stale or untrusted kit stamp."""
    import importlib
    import sys
    for folder in (TOOLS / "games", TOOLS / "packer"):
        if str(folder) not in sys.path:
            sys.path.insert(0, str(folder))
    game = importlib.import_module("game")
    chain = importlib.import_module("dmsh_chain")
    directory = profile_path(title, profile)
    header = (TOOLS / "engine/gfx/nvn/dmsh_chain_vk.h").read_text()
    vk = re.search(r'#define DMSH_VK_CHAIN "([0-9a-f]+)"', header)
    if not vk or path != (pack / "shaders" / ("v-" + vk.group(1)) / "dmsh_vk.lib").resolve():
        return False
    expected = chain.inputs(game.Game(directory))
    stamp = chain.read_stamp(str(path.parent))
    with path.open("rb") as f:
        h = f.read(72)
    return (len(h) == 72 and h[40:56].rstrip(b"\0").decode(errors="replace") == title
            and h[56:72].rstrip(b"\0").decode(errors="replace") == expected
            and stamp.get("game") == title and stamp.get("inputs") == expected)


def die(message):
    raise RuntimeError(message)


def rows(path):
    result = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        fields = line.split("\t")
        if len(fields) >= 2:
            result.setdefault(fields[0], []).append(fields[1:])
    return result


def first(meta, name):
    return meta.get(name, [[""]])[0][0]


def valid_pack(pack, title, version, commit, profile=None):
    try:
        meta = rows(pack / "pack.tsv")
        if (first(meta, "format"), first(meta, "target"), first(meta, "title_id"),
            first(meta, "version")) != ("1", "android", title, str(version)):
            return False
        stamp = first(meta, "packer")
        if not stamp or not commit.startswith(stamp) or len(stamp) < 12:
            return False
        if first(meta, "made_by") != "ROCKNIX Peanuts 0.2.3":
            return False
        modules = first(meta, "modules").split()
        if not modules or any(not re.fullmatch(r"[A-Za-z0-9_-]+", m) for m in modules):
            return False
        for m in modules:
            if any(not path.is_file() or path.stat().st_size == 0
                   for path in (pack / (m + ".patched.bin"), pack / (m + ".android.key"))):
                return False
        shader = first(meta, "shaders")
        capture_only = meta.get("rocknix_capture_only", [])
        if capture_only and (profile is None or shader or capture_only != [["glslc"]] or
                             (profile / "shader_map.tsv").is_file()):
            return False
        if shader:
            path = (pack / shader).resolve()
            if not path.is_relative_to(pack.resolve()) or not path.is_file() or path.stat().st_size == 0:
                return False
            if not current_shaders(pack, path, title, profile):
                return False
        elif not capture_only:
            # Ship pre-vetted fixed profiles only. A normal NVN title cannot warm
            # start with a pack missing its shader library.
            game_meta = rows(profile_path(title, profile) / "game.tsv")
            guest = first(game_meta, "guest_vulkan")
            shader_map = profile_path(title, profile) / "shader_map.tsv"
            if shader_map.is_file() and any(line.strip() and not line.startswith("#")
                                            for line in shader_map.read_text().splitlines()) and not guest:
                return False
        provisional = pack / "rocknix-provisional"
        if profile is not None:
            from provisional_peanuts import profile_signature
            if ((not shader and not capture_only) or not provisional.is_file() or
                    provisional.read_text().strip() != profile_signature(profile) or
                    not (pack / "profile.bin").is_file() or
                    (pack / "profile.bin").read_bytes() != (profile / "profile.bin").read_bytes()):
                return False
            ref = next(iter(sorted(PROFILES.glob("*.profile.bin"))), None)
            if ref is None:
                return False
        elif provisional.exists():
            return False
        else:
            ref = PROFILES / (title + ".profile.bin")
        if (pack / "profile.bin").is_file():
            with ref.open("rb") as f, (pack / "profile.bin").open("rb") as g:
                if ref.stat().st_size != (pack / "profile.bin").stat().st_size or f.read(8) != g.read(8):
                    return False
            if profile is None and (pack / "profile.bin").read_bytes() != ref.read_bytes():
                return False # external kit/variant not supported by this fixed-profile Linux port
        return True
    except (OSError, ValueError, IndexError, ImportError, AttributeError, SystemExit):
        return False


def safe_path(p):
    p = p.resolve(strict=True)
    if not p.is_file() or any(ch in str(p) for ch in ("|", "\t", "\r", "\n", "\0")):
        die(f"unsupported or missing file: {p}")
    return p


def inputs_for(rom):
    paths = [rom]
    sidecar = Path(str(rom) + ".files")
    if sidecar.is_file():
        for line in sidecar.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line and not line.startswith("#"):
                p = safe_path(rom.parent / line)
                if p.suffix.lower() not in EXTS:
                    die(f"only NSP/XCI/NSZ/XCZ can be in {sidecar.name}")
                if p not in paths:
                    paths.append(p)
    return paths


def fingerprint(paths, commit):
    record = []
    for p in paths:
        st = p.stat()
        record.append([str(p), st.st_size, st.st_mtime_ns])
    return hashlib.sha256(json.dumps([commit, record], ensure_ascii=False).encode()).hexdigest()


def keys_path():
    options = (CONFIG / "keys/prod.keys",)
    if not TEST_ROOT:
        options += (Path("/storage/roms/bios/nsw/prod.keys"), Path("/storage/roms/bios/prod.keys"),
                    Path("/storage/.local/share/eden/keys/prod.keys"))
    for p in options:
        if p.is_file() and p.stat().st_size:
            return p
    die("Own prod.keys required (peanuts-native/keys or the Switch BIOS folder)")


def check_title(title):
    if not TITLE.fullmatch(title) or not (PROFILES / (title + ".profile.bin")).is_file():
        die(f"No supported Peanuts Native 0.1.11-1 profile: {title}")


def run(args, env):
    print("+ " + str(args[0]) + " " + " ".join(str(x) for x in args[1:3]), flush=True)
    subprocess.run([str(x) for x in args], env=env, check=True)


def prepare_env(cache, keys, commit):
    env = dict(os.environ)
    runtime = SHARED / "prepare"
    env.update(
        PYTHONPATH=str(runtime / "python"), PYTHONDONTWRITEBYTECODE="1",
        DOTNET_ROOT=str(runtime / "dotnet"), DOTNET_CLI_HOME=str(cache),
        DOTNET_CLI_TELEMETRY_OPTOUT="1", DOTNET_NOLOGO="1",
        DOTNET_SYSTEM_GLOBALIZATION_INVARIANT="1",
        XLATE=str(TOOLS / "packer/dmsh_xlate_bin/dmsh_xlate"),
        SPIRV_VAL="/usr/lib/libSPIRV-Tools-shared.so",
        DM_NXIMPORT_LIB=str(SHARED / "lib/libnximport.so"),
        DM_REWRITE_NATIVE=str(SHARED / "lib/libdmsh_rwspin.so"),
        DMSH_VK_SPVN=str(SHARED / "lib/libdmsh_spvn.so"),
        DM_PACKER_COMMIT=commit[:12], TMPDIR=str(cache / "tmp"),
        XDG_CACHE_HOME=str(cache / "xdg-cache"), HOME=str(cache / "home"),
        PATH=str(runtime / "dotnet") + ":" + env.get("PATH", "/usr/bin:/bin"),
        PYTHONUNBUFFERED="1",
    )
    if keys:
        env["DM_NX_KEYS"] = str(keys)
    for folder in ("tmp", "xdg-cache", "home"):
        (cache / folder).mkdir(exist_ok=True)
    return env


def profile_builds(title, experimental=False):
    if not TITLE.fullmatch(title):
        die(f"Unsupported title ID: {title}")
    if experimental and not (PROFILES / (title + ".profile.bin")).is_file():
        return {}
    check_title(title)
    profile = TOOLS / "games" / title / "game.tsv"
    builds = {}
    for fields in rows(profile).get("build", []):
        if len(fields) >= 2 and re.fullmatch(r"v\d+", fields[0]):
            builds[int(fields[0][1:])] = fields[1]
    if not builds:
        die(f"No supported build rows in profile {title}")
    return builds


def check_version(title, version, direct=False, experimental=False):
    builds = profile_builds(title, experimental)
    if version not in builds:
        if experimental:
            return None
        name = first(rows(TOOLS / "games" / title / "game.tsv"), "name") or title
        supported = ", ".join(f"{label} (v{v})" for v, label in sorted(builds.items()))
        hint = (
            " Place the matching update NSP/XCI/NSZ/XCZ next to the game "
            "with its title ID in the filename, configure Eden external content folders, "
            "or list it in <base filename>.files."
            if direct else " Import your own base and matching update into a new NUP."
        )
        die(f"{name}: input v{version} does not match the Peanuts Native profile. "
            f"Supported: {supported}.{hint} No shaders were extracted.")
    return builds


def probe_inputs(paths, keys, env, strict=True):
    # nximport_cli can return success even when probing an individual file fails.
    # Associate its actual CNMT rows with every input, not with filename guesses.
    p = subprocess.run([str(IMPORTER), "--keys", str(keys), "probe", *map(str, paths)],
                       env=env, text=True, stdout=subprocess.PIPE, check=True)
    result = {path: [] for path in paths}
    current = None
    for line in p.stdout.splitlines():
        file_match = re.fullmatch(r"(.+)  \(\d+ titles?, [0-9.]+s\)", line)
        if file_match:
            current = Path(file_match.group(1)).resolve()
            continue
        title_match = re.match(
            r"^\s+title ([0-9A-Fa-f]{16})\s+app ([0-9A-Fa-f]{16})"
            r"\s+kind (base|update|dlc)\s+version (\d+)\s", line)
        if title_match and current in result:
            tid, app, kind, version = title_match.groups()
            result[current].append((tid.upper(), app.upper(), kind, int(version)))
    for path, titles in result.items():
        if not titles and strict:
            die(f"Could not identify game content in {path}")
    return result


def input_identity(probed):
    entries = [entry for titles in probed.values() for entry in titles]
    apps = {app for _, app, kind, _ in entries if kind in ("base", "update")}
    if len(apps) != 1 or any(app not in apps for _, app, _, _ in entries):
        die("Select one supported base game and only its own updates/DLC")
    title = apps.pop()
    version = max((v for _, _, kind, v in entries if kind == "update"), default=0)
    return title, version


def adjacent_update_candidates(rom, title, paths):
    # The standard update title ID is base ID + 0x800. A filename is only
    # a cheap discovery hint; probe_inputs must verify the actual CNMT.
    update_id = f"{int(title, 16) + 0x800:016X}"
    tag = re.compile(r"(?<![0-9A-F])(?:" + title + "|" + update_id + r")(?![0-9A-F])", re.I)
    folders = [rom.parent]
    folders.extend(p for p in rom.parent.iterdir()
                   if p.is_dir() and p.name.lower() in ("update", "updates"))
    seen = set(paths)
    for folder in folders:
        for p in sorted(folder.iterdir()):
            if p.suffix.lower() not in EXTS or not p.is_file() or not tag.search(p.name):
                continue
            p = safe_path(p)
            if p not in seen:
                seen.add(p)
                yield p


def eden_content_dirs():
    ini = configparser.ConfigParser(interpolation=None, strict=False, delimiters=("=",))
    try:
        ini.read(EDEN_CONFIG, encoding="utf-8-sig")
        if not ini.has_section("UI"):
            return []
        section = ini["UI"]
        prefix = "paths\\external_content_dirs\\"
        size = int(section.get(prefix + "size", "0"))
        folders = []
        for i in range(1, min(max(size, 0), 4096) + 1):
            value = section.get(prefix + str(i) + "\\path", "").strip()
            if value.startswith('"') and value.endswith('"'):
                value = value[1:-1]
            if not value:
                continue
            value = re.sub(r'\\x([0-9a-fA-F]{1,4})|\\(\\|")',
                           lambda m: chr(int(m[1], 16)) if m[1] else m[2], value)
            folder = Path(value)
            if not folder.is_absolute() or not folder.is_dir():
                print(f"Skipping unavailable Eden content folder: {value}", flush=True)
                continue
            folder = folder.resolve()
            if folder not in folders:
                folders.append(folder)
        return folders
    except (OSError, ValueError, configparser.Error) as e:
        print(f"Cannot read Eden content folders: {e}", flush=True)
        return []


def external_candidates():
    for folder in eden_content_dirs():
        print(f"Eden external content folder: {folder}", flush=True)
        for parent, dirs, files in os.walk(folder, followlinks=False):
            dirs.sort()
            for name in sorted(files):
                p = Path(parent) / name
                if p.suffix.lower() in EXTS:
                    try:
                        yield safe_path(p)
                    except (OSError, RuntimeError):
                        continue


def indexed_probes(paths, keys, env):
    if not paths:
        return {}
    DATA.mkdir(parents=True, exist_ok=True)
    index = DATA / "external-content-index.json"
    result = {}
    with (DATA / ".external-content-index.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        st = keys.stat()
        stamp = [COMMIT, str(keys), st.st_size, st.st_mtime_ns]
        try:
            cached = json.loads(index.read_text(encoding="utf-8"))
            records = cached["files"] if cached["stamp"] == stamp else {}
            if not isinstance(records, dict):
                records = {}
        except (OSError, ValueError, TypeError, KeyError):
            records = {}
        fresh, pending, stats = {}, [], {}
        for p in paths:
            try:
                st = p.stat()
            except OSError:
                continue
            signature = [st.st_size, st.st_mtime_ns]
            stats[p] = signature
            entry = records.get(str(p))
            if isinstance(entry, list) and len(entry) == 2 and entry[0] == signature and entry[1]:
                result[p] = entry[1]
                fresh[str(p)] = entry
            else:
                pending.append(p)
        if pending:
            print(f"Probing {len(pending)} new/changed NSP/XCI/NSZ/XCZ content files", flush=True)
        for i in range(0, len(pending), 32):
            try:
                scanned = probe_inputs(pending[i:i+32], keys, env, strict=False)
            except (OSError, subprocess.CalledProcessError) as e:
                print(f"External content probe failed: {e}", flush=True)
                continue
            for p, entries in scanned.items():
                if entries:
                    result[p] = entries
                    fresh[str(p)] = [stats[p], entries]
        tmp = index.with_suffix(".tmp")
        tmp.write_text(json.dumps({"stamp": stamp, "files": fresh}, ensure_ascii=False), encoding="utf-8")
        tmp.replace(index)
    return result


def select_direct_inputs(rom, paths, keys, env, experimental=False):
    probed = probe_inputs(paths, keys, env)
    title, version = input_identity(probed)
    builds = profile_builds(title, experimental)
    sidecar = Path(str(rom) + ".files")
    # Explicit lists override automatic discovery.
    if not sidecar.is_file():
        candidates = sorted((set(adjacent_update_candidates(rom, title, paths))
                             | set(external_candidates())) - set(paths))
        matches = {}
        for candidate, entries in indexed_probes(candidates, keys, env).items():
            if entries and all(app == title and kind in ("update", "dlc")
                               for _, app, kind, _ in entries):
                matches[candidate] = entries
        options = []
        for candidate, entries in matches.items():
            updates = [v for _, _, kind, v in entries if kind == "update"]
            if not updates:
                continue
            chosen = max(updates)
            if (chosen in builds or (experimental and version not in builds)) and chosen > version:
                options.append((chosen, candidate))
        if options:
            version, update = max(options, key=lambda item: (item[0] in builds, item[0], str(item[1])))
            paths = [*paths, update]
            print(f"Selected matching update {builds.get(version, 'experimental')} (v{version}): {update}", flush=True)
        check_version(title, version, direct=True, experimental=experimental)
        included = {tid for p in paths for tid, _, kind, _ in
                    (probed[p] if p in probed else matches[p]) if kind == "dlc"}
        dlc_options = []
        for candidate, entries in matches.items():
            if candidate in paths or any(kind == "update" and v > version for _, _, kind, v in entries):
                continue
            dlcs = [(tid, v) for tid, _, kind, v in entries if kind == "dlc"]
            if dlcs:
                dlc_options.append((max(v for _, v in dlcs), candidate, dlcs))
        for _, candidate, dlcs in sorted(dlc_options, key=lambda item: (-item[0], str(item[1]))):
            if all(tid in included for tid, _ in dlcs):
                continue
            paths = [*paths, candidate]
            included.update(tid for tid, _ in dlcs)
            print(f"Selected DLC: {candidate}", flush=True)
        actual = {p: probed[p] if p in probed else matches[p] for p in paths}
        if input_identity(actual) != (title, version):
            die("Selected external content changed the game version")
    check_version(title, version, direct=True, experimental=experimental)
    return title, version, paths


def import_compressed(cache, paths, keys, title, version, env, pack_dump):
    """The native importer handles NCZ; its direct RomFS reader does not.

    Keep one completed NUP per input fingerprint, including the selected update
    and DLC. Never modify or decompress over the original container.
    """
    source = cache / "imported.nup"

    def matching(path):
        app, versions, dlc = pack_dump.scan(path)
        if (f"{app:016X}", max(versions, default=0)) != (title, version):
            die("Imported NUP title/version differs from the selected content")
        return dlc

    if source.is_file():
        try:
            dlc = matching(source)
        except (OSError, ValueError, RuntimeError, pack_dump.Error):
            print("Compressed content: invalid cached NUP; importing again", flush=True)
        else:
            print(f"Compressed content: reusing {source}", flush=True)
            return source, dlc

    partial = cache / "importing.nup"
    partial.unlink(missing_ok=True)
    print("Compressed content: importing NSZ/XCZ and selected updates/DLC to cached NUP", flush=True)
    # Let the importer manage and clean up its own temporary NCZ files on
    # storage, not a RAM-backed /tmp. Its progress is recorded in prepare.log.
    import_env = dict(env)
    import_env.pop("NXIMPORT_TMPDIR", None)
    try:
        run([IMPORTER, "--keys", keys, "nup", partial, title, *paths], import_env)
        dlc = matching(partial)
        partial.replace(source)
    finally:
        partial.unlink(missing_ok=True)
    return source, dlc


def build_pack(source, title, version, pack, env, profile=None):
    if profile is None:
        sys.path.insert(0, str(TOOLS / "scripts"))
        from peanuts_build import pc_build

        # The locked upstream now records desktop shader preparation per title.
        # ROCKNIX already packages its ARM64 decoder; don't build tools at runtime.
        decode, reason = pc_build(title)
        if decode == "refuse":
            die(f"Upstream desktop packer has not validated this game: {reason}")
        if decode == "oodle":
            env["DM_OODLE_OOZ"] = str(SHARED / "bin/unoodle")
        shader_map = TOOLS / "games" / title / "shader_map.tsv"
        if (decode in ("oodle", "unreal") and shader_map.is_file()
                and "/ue_shaders/" in shader_map.read_text(errors="replace")):
            env["DM_UE_DECODE"] = str(pack.parent / "ue-decoded")
    jobs = max(1, min(4, os.cpu_count() or 1))
    run([sys.executable, TOOLS / "scripts/pack_android.py", source,
         "--version", version, "--out", pack, "-j", 2, "-J", jobs,
         "--made-by", "ROCKNIX Peanuts 0.2.3"], env)
    if profile is not None:
        from provisional_peanuts import finish
        finish(TOOLS, profile, pack, env, run)


def plan(rom, explicit_pack):
    global COMMIT
    COMMIT = first_source_commit()
    direct = rom.suffix.lower() in EXTS
    experimental = direct and os.environ.get("ROCKNIX_PEANUTS_EXPERIMENTAL") == "1"
    if not direct and rom.suffix.lower() != ".nup":
        die("Use NSP/XCI/NSZ/XCZ or NUP")
    paths = inputs_for(rom) if direct else [rom]
    keys = keys_path() if direct else None
    if direct:
        expected_title, expected_version, paths = select_direct_inputs(
            rom, paths, keys, dict(os.environ), experimental=experimental)
        experimental = experimental and expected_version not in profile_builds(expected_title, True)
    compressed = direct and any(p.suffix.lower() in COMPRESSED_EXTS for p in paths)
    key = fingerprint(paths, COMMIT)
    cache = DATA / ("experimental-packs" if experimental else "packs") / key
    cache.mkdir(parents=True, exist_ok=True)
    env = prepare_env(cache, keys, COMMIT)
    for name in ("DM_GAMES_DIR", "DM_GAMES_FIRST", "ROCKNIX_PROVISIONAL_PROFILE",
                 "ROCKNIX_PROVISIONAL_REFRESH", "DM_TABLES_STORE"):
        env.pop(name, None)
        os.environ.pop(name, None)
    os.environ.update(env)
    sys.path.insert(0, str(TOOLS / "engine/peanuts"))
    sys.path.insert(0, str(TOOLS / "scripts"))
    import nsp_romfs
    import pack_dump
    with (cache / ".prepare.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | (fcntl.LOCK_NB if experimental else 0))
        except BlockingIOError:
            die("Experimental game is already running or preparing")
        ready = cache / "ready.json"
        if compressed:
            title, version = expected_title, expected_version
            source, dlc = import_compressed(cache, paths, keys, title, version, env, pack_dump)
            romfs = str(source) + (f":update/{version}" if version else ":base")
            links = [(str(pack_dump.dlc_index(tid, int(title, 16))) + ".nup", str(source))
                     for tid in sorted(dlc)]
        elif direct:
            source = cache / "direct"
            manifest = source / "nsp-direct.tsv"
            cached = False
            if manifest.is_file():
                try:
                    m = nsp_romfs.parse_manifest(manifest)
                    used = {Path(x).resolve() for x in [m.base, m.update, *(v[1] for v in m.aoc.values())] if x}
                    cached = (bool(used) and used.issubset(set(paths))
                              and m.title_id == expected_title and m.version == expected_version)
                except (OSError, ValueError, RuntimeError):
                    cached = False
            if not cached:
                source.mkdir(exist_ok=True)
                run([IMPORTER, "--keys", keys, "exefs", source, expected_title, *paths], env)
                m = nsp_romfs.parse_manifest(manifest)
            if (m.title_id, m.version) != (expected_title, expected_version):
                die(f"Imported title/version differs from probe: {m.title_id} v{m.version}; "
                    f"expected {expected_title} v{expected_version}")
            title, version, romfs = m.title_id, m.version, m.romfs_spec()
            links = [(str(i) + ".nsp", str(v[1])) for i, v in sorted(m.aoc.items())]
        else:
            source = rom
            app, versions, dlc = pack_dump.scan(rom)
            title = f"{app:016X}"
            version = max(versions, default=0)
            romfs = str(rom) + (f":update/{version}" if version else ":base")
            links = [(str(pack_dump.dlc_index(tid, app)) + ".nup", str(rom)) for tid in sorted(dlc)]
        check_version(title, version, direct=direct, experimental=experimental)

        pack = cache / (title + "-work") / "android-pack"
        profile = None
        if experimental:
            from provisional_peanuts import generate, profile_signature, refresh_captured_shaders
            profile = CONFIG / "custom-profiles" / key / title
            generate(TOOLS, source, title, version, profile, rom.stem)
            env.update(DM_GAMES_DIR=str(profile.parent), DM_GAMES_FIRST="1",
                       ROCKNIX_PROVISIONAL_PROFILE=str(profile),
                       DMSH_VK_REQUIRE_ALL="1")
            # The open Oodle worker requires a separately validated reference shader map.
            for name in ("DM_OODLE_OOZ", "DM_OODLE_OOZ_LIB", "DM_OODLE_HOST",
                         "DM_OODLE_MODULES", "DM_UE_HOST", "DM_UE_HOST_LIB",
                         "DM_UE_MODULES", "DM_UE_DECODE", "DM_UE_SHADERS",
                         "DM_GLSLC_CAPTURE"):
                env.pop(name, None)
            signature = profile_signature(profile)
            state = cache / ".profile-key"
            if not state.is_file() or state.read_text().strip() != signature:
                ready.unlink(missing_ok=True)
                shutil.rmtree(pack.parent, ignore_errors=True)
                state.write_text(signature + "\n")
            if explicit_pack:
                die("Experimental mode builds its own pack; do not supply an external pack")
            capture_stamp, capture_digest = refresh_captured_shaders(cache, pack, ready, env)
            print(f"Experimental (unverified): {profile}", flush=True)
        candidates = [pack]
        if explicit_pack:
            if TEST_ROOT and not explicit_pack.resolve().is_relative_to(Path(TEST_ROOT)):
                die("Isolated test can only use a copied pack below test root")
            candidates.insert(0, explicit_pack)
        if not direct and not TEST_ROOT:
            candidates += [rom.parent / (title + "-work") / "android-pack",
                           rom.parent / "PeanutsNative/packs" / title,
                           Path("/storage/roms/switch/PeanutsNative/packs") / title]
        def ready_matches(p):
            if p != pack:
                return True
            try:
                return json.loads(ready.read_text()) == {"title_id": title, "version": version, "commit": COMMIT}
            except (ValueError, OSError):
                return False
        chosen = next((p for p in candidates if valid_pack(p, title, version, COMMIT, profile)
                       and ready_matches(p)), None)
        if chosen is None:
            print(f"Preparing {title} v{version} (first launch or changed input)", flush=True)
            ready.unlink(missing_ok=True)
            pack.mkdir(parents=True, exist_ok=True)
            try:
                build_pack(source, title, version, pack, env, profile)
            finally:
                if profile is not None:
                    state.write_text(profile_signature(profile) + "\n")
            if not valid_pack(pack, title, version, COMMIT, profile):
                die("Packer did not produce a complete, compatible pack")
            if fingerprint(paths, COMMIT) != key:
                die("Input changed during preparation; launch again")
            if profile is not None:
                temporary_capture = capture_stamp.with_suffix(".tmp")
                temporary_capture.write_text(capture_digest + "\n")
                temporary_capture.replace(capture_stamp)
            temporary = ready.with_suffix(".tmp")
            temporary.write_text(json.dumps({"title_id": title, "version": version, "commit": COMMIT}) + "\n")
            temporary.replace(ready)
            chosen = pack
        else:
            print(f"Reusing {chosen}", flush=True)
        return [title, str(version), str(chosen), romfs, str(keys or ""),
                *(x for pair in links for x in pair)]


def first_source_commit():
    for line in (SHARED / "source").read_text().splitlines():
        if line.startswith("commit ") and re.fullmatch(r"[0-9a-f]{40}", line[7:]):
            return line[7:]
    die("Missing Peanuts Native source version")


if __name__ == "__main__":
    try:
        rom = safe_path(Path(sys.argv[1]))
        output = Path(sys.argv[2])
        explicit = Path(sys.argv[3]).resolve(strict=True) if len(sys.argv) > 3 and sys.argv[3] else None
        result = plan(rom, explicit)
        output.write_bytes(b"".join(os.fsencode(x) + b"\0" for x in result))
    except Exception as e:
        print(f"[RED] Peanuts Native: {e}", file=sys.stderr, flush=True)
        sys.exit(2)
