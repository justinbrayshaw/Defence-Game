#!/usr/bin/env python3
"""One-command release builder for S.A.W.P. (itch.io HTML5, Windows x64, Android APK, PWA Web).

Examples:
  python tools/build_releases.py
  python tools/build_releases.py --targets itch-web,windows
  python tools/build_releases.py --version 1.1.0 --version-code 2
  python tools/build_releases.py --version 1.1.0 --push-itch yourname/sawp
"""
from __future__ import annotations

import argparse
import hashlib
import pathlib
import re
import shutil
import subprocess
import sys
import zipfile


ROOT = pathlib.Path(__file__).resolve().parent.parent
PRESETS_PATH = ROOT / "export_presets.cfg"
BUILDS_DIR = ROOT / "builds"
ALL_TARGETS = ("itch-web", "windows", "android", "web")
DEFAULT_TARGETS = ("itch-web", "windows", "android")


def find_godot(explicit: str | None) -> str:
    if explicit:
        return explicit
    for cand in ("godot_console", "godot_console.exe", "godot", "godot.exe"):
        found = shutil.which(cand)
        if found:
            return found
    raise FileNotFoundError(
        "Could not find Godot in PATH. Pass --godot <path-to-godot_console.exe>."
    )


def run_cmd(cmd: list[str], cwd: pathlib.Path = ROOT) -> None:
    print(f"\n>>> {' '.join(cmd)}")
    proc = subprocess.run(cmd, cwd=str(cwd))
    if proc.returncode != 0:
        raise RuntimeError(f"Command failed with exit code {proc.returncode}: {' '.join(cmd)}")


def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def zip_dir(src_dir: pathlib.Path, zip_path: pathlib.Path) -> pathlib.Path:
    if zip_path.exists():
        zip_path.unlink()
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for p in sorted(src_dir.rglob("*")):
            if p.is_file():
                zf.write(p, p.relative_to(src_dir).as_posix())
    return zip_path


def update_preset_versions(version: str | None, version_code: int | None) -> None:
    if not version and version_code is None:
        return
    if not PRESETS_PATH.is_file():
        raise FileNotFoundError(f"Missing {PRESETS_PATH}")
    txt = PRESETS_PATH.read_text(encoding="utf-8")
    if version:
        parts = [p for p in version.split(".") if p.isdigit()]
        win_ver = ".".join((parts + ["0", "0", "0", "0"])[:4])
        txt = re.sub(r'(version/name=")[^"]*(")', rf'\g<1>{version}\g<2>', txt)
        txt = re.sub(r'(application/file_version=")[^"]*(")', rf'\g<1>{win_ver}\g<2>', txt)
        txt = re.sub(r'(application/product_version=")[^"]*(")', rf'\g<1>{win_ver}\g<2>', txt)
        print(f"Updated export_presets.cfg version/name={version}, windows_version={win_ver}")
    if version_code is not None:
        txt = re.sub(r"(version/code=)\d+", rf"\g<1>{version_code}", txt)
        print(f"Updated export_presets.cfg Android version/code={version_code}")
    PRESETS_PATH.write_text(txt, encoding="utf-8")


def read_current_version() -> str:
    if PRESETS_PATH.is_file():
        m = re.search(r'version/name="([^"]+)"', PRESETS_PATH.read_text(encoding="utf-8"))
        if m:
            return m.group(1)
    return "1.0.0"


def check_android_keystore(require_release: bool) -> None:
    if not PRESETS_PATH.is_file():
        return
    txt = PRESETS_PATH.read_text(encoding="utf-8")
    m = re.search(r'keystore/release="([^"]*)"', txt)
    ks = m.group(1) if m else ""
    if not ks or "debug.keystore" in ks.lower():
        msg = (
            "WARNING: Android preset is still signed with debug.keystore!\n"
            "         Generate & configure a permanent sawp-release.jks before sharing APKs widely\n"
            "         so future updates install in-place without wiping players' saves."
        )
        if require_release:
            raise RuntimeError(msg)
        print(f"\n{msg}")


def clean_dir(path: pathlib.Path) -> None:
    if path.exists():
        shutil.rmtree(path)
    path.mkdir(parents=True, exist_ok=True)


def build_itch_web(godot: str) -> pathlib.Path:
    out_dir = BUILDS_DIR / "itch-web"
    clean_dir(out_dir)
    run_cmd([godot, "--headless", "--export-release", "Web (itch.io)", str(out_dir / "index.html")])

    # Ensure the custom loading emblem exists even with PWA disabled
    emblem = out_dir / "index.apple-touch-icon.png"
    src_icon = ROOT / "web" / "icons" / "icon-180.png"
    if not emblem.is_file() and src_icon.is_file():
        shutil.copy2(src_icon, emblem)

    for imp in out_dir.glob("*.import"):
        imp.unlink(missing_ok=True)

    return zip_dir(out_dir, BUILDS_DIR / "SAWP-Web-itch.zip")


def build_pwa_web(godot: str) -> pathlib.Path:
    out_dir = BUILDS_DIR / "web"
    clean_dir(out_dir)
    run_cmd([godot, "--headless", "--export-release", "Web", str(out_dir / "index.html")])
    run_cmd([sys.executable, str(ROOT / "tools" / "post_export_web.py"), str(out_dir)])
    return out_dir / "index.html"


def build_windows(godot: str) -> pathlib.Path:
    out_dir = BUILDS_DIR / "windows"
    clean_dir(out_dir)
    exe_path = out_dir / "SAWP.exe"
    run_cmd([godot, "--headless", "--export-release", "Windows Desktop", str(exe_path)])
    if not exe_path.is_file():
        raise RuntimeError(f"Expected Windows binary not found: {exe_path}")
    return zip_dir(out_dir, BUILDS_DIR / "SAWP-Windows-x64.zip")


def build_android(godot: str, require_release_ks: bool) -> pathlib.Path:
    check_android_keystore(require_release_ks)
    out_dir = BUILDS_DIR / "android"
    out_dir.mkdir(parents=True, exist_ok=True)
    apk_path = out_dir / "SAWP-arm64.apk"
    if apk_path.exists():
        apk_path.unlink()
    run_cmd([godot, "--headless", "--export-release", "Android", str(apk_path)])
    if not apk_path.is_file():
        raise RuntimeError(f"Expected Android APK not found: {apk_path}")
    return apk_path


def push_to_itch(itch_target: str, targets: list[str], version: str) -> None:
    butler = shutil.which("butler") or shutil.which("butler.exe")
    if not butler:
        raise FileNotFoundError(
            "butler CLI not found in PATH. Install itch.io butler and run 'butler login' first."
        )
    channel_map = {
        "itch-web": (BUILDS_DIR / "itch-web", "html5"),
        "windows": (BUILDS_DIR / "windows", "windows"),
        "android": (BUILDS_DIR / "android" / "SAWP-arm64.apk", "android"),
    }
    for t in targets:
        if t not in channel_map:
            continue
        src, channel = channel_map[t]
        if not src.exists():
            raise FileNotFoundError(f"Cannot push {t}; missing artifact: {src}")
        run_cmd([butler, "push", str(src), f"{itch_target}:{channel}", "--userversion", version])


def parse_targets(raw: str) -> list[str]:
    items = [s.strip().lower() for s in raw.split(",") if s.strip()]
    if "all" in items:
        return list(ALL_TARGETS)
    out: list[str] = []
    for item in items:
        if item not in ALL_TARGETS:
            raise ValueError(f"Unknown target '{item}'. Valid targets: {', '.join(ALL_TARGETS)}, all")
        if item not in out:
            out.append(item)
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description="Build S.A.W.P. release artifacts.")
    parser.add_argument(
        "--targets",
        default=",".join(DEFAULT_TARGETS),
        help="Comma-separated targets: itch-web,windows,android,web,all (default: itch-web,windows,android)",
    )
    parser.add_argument("--version", default=None, help="Set release version string (e.g. 1.1.0)")
    parser.add_argument("--version-code", type=int, default=None, help="Set Android integer version/code")
    parser.add_argument("--godot", default=None, help="Explicit path to Godot console executable")
    parser.add_argument(
        "--require-release-keystore",
        action="store_true",
        help="Fail Android build if export_presets.cfg still uses debug.keystore",
    )
    parser.add_argument(
        "--push-itch",
        default=None,
        metavar="USER/GAME",
        help="Push built channels to itch.io via butler (e.g. yourname/sawp)",
    )
    args = parser.parse_args()

    targets = parse_targets(args.targets)
    godot = find_godot(args.godot)
    update_preset_versions(args.version, args.version_code)
    ver = args.version or read_current_version()

    print(f"Building S.A.W.P. v{ver} | Targets: {', '.join(targets)} | Godot: {godot}")
    artifacts: list[tuple[str, pathlib.Path]] = []

    for t in targets:
        if t == "itch-web":
            artifacts.append(("Web (itch.io)", build_itch_web(godot)))
        elif t == "web":
            artifacts.append(("Web (PWA)", build_pwa_web(godot)))
        elif t == "windows":
            artifacts.append(("Windows x64", build_windows(godot)))
        elif t == "android":
            artifacts.append(("Android ARM64", build_android(godot, args.require_release_keystore)))

    print("\n" + "=" * 78)
    print(f"S.A.W.P. v{ver} — BUILD SUMMARY")
    print("=" * 78)
    for label, path in artifacts:
        sz_mb = path.stat().st_size / (1024.0 * 1024.0)
        digest = sha256_file(path)[:16]
        print(f"  {label:15s}  {str(path.relative_to(ROOT)):34s}  {sz_mb:6.2f} MB  sha256:{digest}...")
    print("=" * 78)

    if args.push_itch:
        push_to_itch(args.push_itch, targets, ver)
        print(f"\nSuccessfully pushed {', '.join(targets)} to itch.io ({args.push_itch})!")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
