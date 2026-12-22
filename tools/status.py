"""Check whether TerrainZoom needs anything. Changes nothing; exit code 1 while something is left to do.

Usage: python tools/status.py            (from any folder)
       python tools/status.py --accept   after reviewing changed game code: remember it as checked
Needs git, a signed-in gh and LuaJIT.
"""
import filecmp
import json
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import build_tiles

ROOT = Path(__file__).resolve().parent.parent
ADDON = ROOT / "TerrainZoom"
WOW = Path(r"C:\Program Files (x86)\World of Warcraft")
CLIENT, PRODUCT = "_forever_", "wowf"
INSTALLED = WOW / CLIENT / "Interface" / "AddOns" / "TerrainZoom"
GAME_REPO, GAME_BRANCH = "Gethe/wow-ui-source", "forever"
REVIEWED = ROOT / "tools" / "reviewed_game_files.json"
FIXTURE = "Blizzard_MapCanvas/MapCanvas_ScrollContainerMixin.lua"
# The game code this addon hooks or relies on
GAME_FILES = [FIXTURE, "Blizzard_MapCanvas/Blizzard_MapCanvas.lua", "Blizzard_MapCanvas/MapCanvas_DataProviderBase.lua",
              "Blizzard_WorldMap/Blizzard_WorldMap.lua", "Blizzard_WorldMap/QuestLogOwnerMixin.lua",
              "Blizzard_SharedMapDataProviders/SharedMapPoiTemplates.lua"]
TILES = ("Dramacydal/TerrainWorldMap", "Data_Forever/mapdata_tiles_continents.lua")


def run(*args, **kwargs):
    result = subprocess.run(args, capture_output=True, text=True, encoding="utf-8", timeout=60, cwd=ROOT, **kwargs)
    if result.returncode:
        raise RuntimeError((result.stderr or result.stdout).strip()[:300])
    return result.stdout


def game_sha(path):
    return run("gh", "api", f"repos/{GAME_REPO}/contents/Interface/AddOns/{path}?ref={GAME_BRANCH}", "--jq", ".sha").strip()


def check_repo():
    run("git", "fetch", "--quiet")
    dirty = run("git", "status", "--porcelain").strip()
    behind, ahead = run("git", "rev-list", "--left-right", "--count", "@{u}...HEAD").split()
    if dirty or behind != "0" or ahead != "0":
        return f"{len(dirty.splitlines())} uncommitted file(s), {ahead} unpushed, {behind} behind", "review, then commit, push or pull"
    return "clean and pushed", None


def check_interface():
    rows = [line.split("|") for line in (WOW / ".build.info").read_text(encoding="utf-8").splitlines()]
    names = [column.split("!")[0] for column in rows[0]]
    builds = [dict(zip(names, row))["Version"] for row in rows[1:] if dict(zip(names, row))["Product"] == PRODUCT]
    if not builds:
        return f"product {PRODUCT} isn't installed", "find the client's new folder and product, and update CLIENT and PRODUCT here"
    major, minor, patch, _ = builds[0].split(".")
    wanted = f"{int(major)}{int(minor):02}{int(patch):02}"
    found = re.search(r"## Interface: (\d+)", (ADDON / "TerrainZoom.toc").read_text(encoding="utf-8"))[1]
    if wanted != found:
        return f"the game is {builds[0]}, the .toc says {found}", f"test in game, then set ## Interface: {wanted}"
    return f"{found} matches the game ({builds[0]})", None


def check_installed():
    names = sorted(p.name for p in ADDON.iterdir())
    there = sorted(p.name for p in INSTALLED.iterdir()) if INSTALLED.is_dir() else []
    changed = sorted(set(names) ^ set(there)) + [n for n in names if n in there and not filecmp.cmp(ADDON / n, INSTALLED / n, False)]
    if changed:
        return "the installed copy differs: " + ", ".join(changed), f"close the game, then copy TerrainZoom\\ to {INSTALLED}"
    return "the installed copy matches the source", None


def check_game_code():
    with ThreadPoolExecutor(len(GAME_FILES)) as pool:
        now = dict(zip(GAME_FILES, pool.map(game_sha, GAME_FILES)))
    reviewed = json.loads(REVIEWED.read_text(encoding="utf-8")) if REVIEWED.exists() else {}
    changed = [f for f in GAME_FILES if now[f] != reviewed.get(f)]
    if changed:
        return "the game's map code changed: " + ", ".join(changed), "review the changes against the addon, then run this with --accept"
    return "the map code this relies on hasn't changed", None


def check_tiles():
    repo, path = TILES
    text = run("gh", "api", f"repos/{repo}/contents/{path}", "-H", "Accept: application/vnd.github.raw")
    maps = build_tiles.parse(text)
    if not maps or not all(maps.values()):
        raise RuntimeError("the source data's format changed")
    if build_tiles.render(maps) != (ADDON / "Tiles.lua").read_text(encoding="utf-8"):
        return "TerrainWorldMap has different terrain images", f"download {path} from {repo}, then run tools/build_tiles.py on it"
    return "the terrain image list is up to date", None


def check_tests():
    luajit = shutil.which("luajit") or os.path.expandvars(r"%LOCALAPPDATA%\Programs\LuaJIT\bin\luajit.exe")
    return run(luajit, "tests/run.lua").strip().splitlines()[-1], None


CHECKS = {"repo": check_repo, "interface number": check_interface, "addon": check_installed, "game code": check_game_code,
          "terrain images": check_tiles, "tests": check_tests}


def accept():
    text = run("gh", "api", f"repos/{GAME_REPO}/contents/Interface/AddOns/{FIXTURE}?ref={GAME_BRANCH}", "-H", "Accept: application/vnd.github.raw")
    fixture = ROOT / "tests" / "blizzard" / Path(FIXTURE).name
    fixture.parent.mkdir(exist_ok=True)
    fixture.write_text(text, encoding="utf-8", newline="\n")
    REVIEWED.write_text(json.dumps({f: game_sha(f) for f in GAME_FILES}, indent=1) + "\n", encoding="utf-8", newline="\n")
    print("Remembered the current game code and refreshed the test copy. Run this again without --accept.")


def attempt(check):
    try:
        return check()
    except Exception as error:  # one failed check must not hide the others, or pass as OK
        return f"couldn't check: {error}", "fix this and run again"


def main():
    if "--accept" in sys.argv:
        return accept()
    with ThreadPoolExecutor(len(CHECKS)) as pool:
        results = dict(zip(CHECKS, pool.map(attempt, CHECKS.values())))
    todo = 0
    for name, (text, action) in results.items():
        print(f"{'ACTION' if action else 'OK':<7} {name}: {text}")
        if action:
            todo += 1
            print(f"        -> {action}")
    print(f"{todo} thing(s) to do." if todo else "Everything is up to date.")
    return 1 if todo else 0


if __name__ == "__main__":
    sys.exit(main())
