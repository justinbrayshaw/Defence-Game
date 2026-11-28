#!/usr/bin/env python3
"""Post-export fixups for the S.A.W.P. Web / PWA build (Windows & Linux CI)."""
import json
import pathlib
import sys


def main() -> int:
    out_dir = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path("builds/web")
    if not out_dir.is_dir():
        print(f"ERROR: Export directory not found: {out_dir}", file=sys.stderr)
        return 1

    # 1. Patch PWA manifest so iPad/iOS Home Screen displays "S.A.W.P." instead of the 145-char full title
    manifest_path = out_dir / "index.manifest.json"
    if manifest_path.is_file():
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest["short_name"] = "S.A.W.P."
        manifest["theme_color"] = "#141a15"
        manifest["background_color"] = "#141a15"
        manifest["display"] = "standalone"
        manifest["orientation"] = "landscape"
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        print(f"Patched {manifest_path} (short_name={manifest['short_name']})")
    else:
        print(f"WARNING: {manifest_path} not found", file=sys.stderr)

    # 2. Remove any stray Godot .import files and create .nojekyll for GitHub Pages
    for imp in out_dir.glob("*.import"):
        imp.unlink(missing_ok=True)
    nojekyll = out_dir / ".nojekyll"
    nojekyll.write_text("", encoding="utf-8")

    # 3. Print exported artifact manifest
    total = 0
    print(f"\nExported Web/PWA build in {out_dir}:")
    for p in sorted(out_dir.iterdir()):
        if p.is_file():
            sz = p.stat().st_size
            total += sz
            print(f"  {p.name:38s} {sz / 1024.0:9.1f} KB")
    print(f"  {'TOTAL':38s} {total / (1024.0 * 1024.0):8.2f} MB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
