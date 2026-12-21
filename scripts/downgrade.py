#!/usr/bin/env python3
"""Downgrades a copy of the game with Open Downgrader's patches, as its own
patch engine does (internal/patch/patch.go): each file the patches' manifest
lists is patched with xdelta3 (Homebrew's) or replaced by the archive's file,
and checked against the MD5 it must have before it replaces the copy's. An
edition the manifest names by its exe gets its own files; another copy is
done file by file when each file it has is one the patches start from (or
done already). The radio's files (audio/) go together: if one of them can't
be done, they are all left as they are, so the stations and their index
still agree.

  scripts/downgrade.py <copy of the game> <patches folder> [--need-exe SHA256]

Open Downgrader is Ivan Potiienko's (xxanqw on GitHub), MIT. Its patches are
downloaded by MacAndreas (~/Library/Caches/MacAndreas/downgrader/Patches),
never shipped.

MacAndreas runs this on its copy of the game (in its caches) only: the game
folder itself is never changed. The copy's .exe is found by what it is
(scripts/exe.py), whatever its name, and made MacAndreas's 1.0 US exe
(scripts/exe-normalise.py, its intro-skip patch). --need-exe: the copy's .exe
must come out with this SHA-256, else it stops: nothing is built from another
exe. Exit status 0: the copy is downgraded (or needed nothing).
"""
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys

HASH = re.compile(r"^[0-9a-f]{32}$")
LAUNCHER_SHA256 = "73b4195d442f5e0ff82bbd27bc21c60c14acc215d4121fd19718a308785d273e"
LAA = "2b5066bd4097ac2944ce6a9cf8fe5677"


def module(name, file):
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location(name, os.path.join(here, file))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


EXE = module("exe", "exe.py")


def game_exe(copy):
    """The copy's .exe (scripts/exe.py: by what it is), or ''."""
    return EXE.find(copy) or ""


def is_exe(rel):
    """A manifest entry for the game's .exe (at the top, whatever its name)."""
    rel = rel.replace("\\", "/")
    return rel.lower().endswith(".exe") and "/" not in rel


def fail(msg):
    print(f"downgrade: {msg}", file=sys.stderr)
    sys.exit(1)


def digest(path, kind):
    h = hashlib.new(kind)
    try:
        with open(path, "rb") as f:
            for block in iter(lambda: f.read(1 << 20), b""):
                h.update(block)
    except FileNotFoundError:
        return ""
    return h.hexdigest()


def inside(root, rel):
    """rel under root, refusing absolute paths and '..' (the manifest is data)."""
    rel = rel.replace("\\", "/")
    parts = [p for p in rel.split("/") if p not in ("", ".")]
    if rel.startswith("/") or not parts or ".." in parts:
        fail(f"the manifest has an unsafe path: {rel!r}")
    return os.path.join(root, *parts)


def find(root, rel):
    """A path in the copy, whatever its case (as on Windows)."""
    path = root
    for part in rel.replace("\\", "/").split("/"):
        if not part:
            continue
        exact = os.path.join(path, part)
        if os.path.exists(exact):
            path = exact
            continue
        try:
            match = [n for n in os.listdir(path) if n.lower() == part.lower()]
        except OSError:
            match = []
        path = os.path.join(path, match[0] if match else part)
    return path


def load(patches):
    try:
        with open(os.path.join(patches, "manifest.json"), encoding="utf-8") as f:
            m = json.load(f)
    except (OSError, ValueError) as e:
        fail(f"no readable manifest.json in {patches}: {e}")
    if str(m.get("version")) not in ("2.0", "2.1") or not m.get("files"):
        fail("the patches' manifest isn't one this knows (version 2.x with files)")
    versions = {}
    for v in m.get("source_versions") or []:
        h = str(v.get("exe_hash", "")).lower()
        if not v.get("id") or not HASH.match(h):
            fail("the manifest's source editions are malformed")
        versions[v["id"]] = (v.get("name") or v["id"], h)
    for f in m["files"]:
        f["action"] = f.get("action") or "patch"
        f["source_hash"] = str(f.get("source_hash", "")).lower()
        f["target_hash"] = str(f.get("target_hash", "")).lower()
        if f["action"] not in ("patch", "copy") or not HASH.match(f["target_hash"]):
            fail(f"the manifest's entry for {f.get('path')!r} is malformed")
        for a in f.get("applicable_versions") or []:
            if a not in versions:
                fail(f"the manifest names an unknown edition for {f.get('path')!r}")
        inside(patches, f["path"])
    return m, versions


def edition_of(copy, versions):
    h = digest(game_exe(copy), "md5")
    for vid, (vname, vh) in versions.items():
        if h and h == vh:
            return vid, vname
    return None, None


def sources_of(f):
    """The MD5s a file's patch starts from."""
    hs = {f["source_hash"]} if HASH.match(f["source_hash"]) else set()
    hs |= {str(x.get("hash", "")).lower() for x in f.get("sources") or []}
    return hs


def is_radio(rel):
    """The radio's files: its streams and their index (audio/), kept together."""
    return rel.replace("\\", "/").lower().startswith("audio/")


def make_ours(copy):
    """The copy's .exe, the common 1.0 US one, made MacAndreas's (exe-normalise.py)."""
    norm = module("exe_normalise", "exe-normalise.py")
    exe = game_exe(copy)
    if exe and digest(exe, "sha256") == norm.COMMON10_SHA256:
        tmp = exe + ".ours"
        try:
            norm.normalise(exe, tmp)
        except (OSError, ValueError) as e:
            fail(f"your .exe couldn't be made MacAndreas's 1.0 US exe: {e}")
        os.replace(tmp, exe)
        print("Your .exe: 1.0 US, with MacAndreas's intro-skip patch.")


def check_exe(copy, need):
    if need is None:
        return
    got = digest(game_exe(copy), "sha256")
    if got != need:
        fail("the downgraded .exe isn't the 1.0 US exe MacAndreas is made from "
             f"(SHA-256 {got or 'none'}, want {need}): nothing is built from it")


def main():
    sys.stdout.reconfigure(line_buffering=True)
    args = sys.argv[1:]
    need = None
    if "--need-exe" in args:
        i = args.index("--need-exe")
        need = args[i + 1].lower() if i + 1 < len(args) else ""
        del args[i : i + 2]
        if need is not None and not re.match(r"^[0-9a-f]{64}$", need):
            fail("--need-exe takes a SHA-256")
    if len(args) != 2:
        fail("usage: scripts/downgrade.py <copy of the game> <patches folder> [--need-exe SHA256]")
    copy, patches = (os.path.abspath(a) for a in args)
    if "/Library/Caches/" not in copy + "/" and not os.environ.get("MACANDREAS_DOWNGRADE_ANYWHERE"):
        fail(f"{copy} isn't MacAndreas's copy of the game (in its caches): the game folder is never changed")
    m, versions = load(patches)
    xdelta = shutil.which("xdelta3") or "/opt/homebrew/bin/xdelta3"
    edition, name = edition_of(copy, versions)
    if not edition and all(digest(find(copy, f["path"]), "md5") == f["target_hash"] for f in m["files"]
                           if not is_exe(f["path"])):
        make_ours(copy)
        check_exe(copy, need)
        print("Your copy needs no downgrade.")
        return
    files = [f for f in m["files"] if not edition or not f.get("applicable_versions")
             or edition in f["applicable_versions"]]
    if not edition:
        exe_sha = digest(game_exe(copy), "sha256")
        name = ("the launcher edition" if exe_sha == LAUNCHER_SHA256
                else "your copy, file by file")
    print(f"== Downgrading your game ({name}, with Open Downgrader's patches)")
    print(f"Checking {len(files)} files.")
    hashes = {f["path"]: digest(find(copy, f["path"]), "md5") for f in files if not is_exe(f["path"])}
    if not edition:
        wrong = [f["path"] for f in files if f["path"] in hashes and not is_radio(f["path"])
                 and hashes[f["path"]] != f["target_hash"] and hashes[f["path"]] not in sources_of(f)]
        if wrong:
            fail(f"its .exe isn't an edition these patches downgrade, and {len(wrong)} of its files aren't "
                 f"ones they start from ({', '.join(wrong[:4])}{'…' if len(wrong) > 4 else ''}): nothing was changed")
    keep_radio = False
    for f in files:
        rel = f["path"]
        if not is_radio(rel) or rel not in hashes:
            continue
        h = hashes[rel]
        if h == f["target_hash"] or h in sources_of(f):
            continue
        src = find(copy, rel)
        delta = next((x["patch"] for x in f.get("sources") or [] if x.get("patch")), rel + ".xdelta")
        trial = os.path.join(os.path.dirname(src) or copy, f".downgrade-trial-{os.getpid()}.tmp")
        ok = False
        if h and os.path.exists(xdelta):
            r = subprocess.run([xdelta, "-d", "-f", "-s", src, inside(patches, delta), trial], capture_output=True)
            ok = r.returncode == 0 and digest(trial, "md5") == f["target_hash"]
        if os.path.exists(trial):
            os.remove(trial)
        print(f"{rel}: not one the patches start from; its patch {'works' if ok else 'does not work'} on it")
        if not ok:
            keep_radio = True
    if keep_radio:
        print("Radio left as this copy's: its track index doesn't match the downgrade's (audio/ unchanged).")
    done = failed = 0
    for k, f in enumerate(files, 1):
        rel = f["path"]
        at = f"[{k}/{len(files)}] {rel}"
        if keep_radio and is_radio(rel):
            print(f"{at}: left as it is (the radio)")
            continue
        exe = is_exe(rel)
        src = (game_exe(copy) or find(copy, rel)) if exe else find(copy, rel)
        h = digest(src, "md5")
        targets = [src]
        if h == f["target_hash"] or (exe and h == LAA):
            print(f"{at}: done already")
            done += 1
            continue
        out = os.path.join(os.path.dirname(src) or copy, f".downgrade-{os.getpid()}.tmp")
        try:
            if f["action"] == "copy":
                payload = inside(patches, f.get("payload") or rel)
                shutil.copyfile(payload, out)
            else:
                if not h:
                    raise RuntimeError("the file isn't there")
                delta = None
                for s in f.get("sources") or []:
                    if str(s.get("hash", "")).lower() == h and s.get("patch"):
                        delta = s["patch"]
                if delta is None:
                    delta = next((s["patch"] for s in f.get("sources") or [] if s.get("patch")), rel + ".xdelta")
                delta = inside(patches, delta)
                if not os.path.exists(xdelta):
                    raise RuntimeError("xdelta3 isn't installed (brew install xdelta)")
                r = subprocess.run([xdelta, "-d", "-f", "-s", src, delta, out], capture_output=True, text=True)
                if r.returncode != 0:
                    raise RuntimeError(f"xdelta3: {(r.stderr or r.stdout).strip()}")
            got = digest(out, "md5")
            if got != f["target_hash"]:
                raise RuntimeError(f"the result isn't the file it should be (MD5 {got}, want {f['target_hash']})")
            for t in targets:
                if t != targets[-1]:
                    shutil.copyfile(out, t + ".tmp")
                    os.replace(t + ".tmp", t)
                else:
                    os.replace(out, t)
            print(f"{at}: done")
            done += 1
        except Exception as e:
            failed += 1
            print(f"{at}: not downgraded: {e}", file=sys.stderr)
        finally:
            if os.path.exists(out):
                os.remove(out)
    if failed:
        fail(f"{failed} file(s) couldn't be downgraded; nothing is built from this copy")
    make_ours(copy)
    check_exe(copy, need)
    print(f"Downgraded: {done} files.")


if __name__ == "__main__":
    main()
