#!/usr/bin/env python3
"""Install an owner-supplied Art Brut artwork ZIP pack into the repository.

Usage:
    python3 tools/install_art_brut_pack.py ~/Downloads/art_brut_assets.zip
"""
from __future__ import annotations

import hashlib
import re
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PORTRAIT_NAMES = ("protagonist", "q", "n", "b", "roof_collector", "student")


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print("Usage: python3 tools/install_art_brut_pack.py <path/to/art_brut_assets.zip>")
        return 2
    zip_path = Path(argv[1]).expanduser().resolve()
    if not zip_path.is_file():
        print(f"ZIP not found: {zip_path}", file=sys.stderr)
        return 1

    hashes: dict[str, str] = {}
    with zipfile.ZipFile(zip_path, "r") as zf:
        for name in PORTRAIT_NAMES:
            src_member = f"art/portraits/{name}.webp"
            if src_member in zf.namelist():
                data = zf.read(src_member)
                dst = ROOT / "art" / "portraits" / f"{name}_art_brut.webp"
                dst.write_bytes(data)
                hashes[name] = hashlib.sha256(data).hexdigest()
                print(f"Installed {dst.relative_to(ROOT)} ({len(data) // 1024} KiB)")
        if "assets/ui/title_art_brut.webp" in zf.namelist():
            dst = ROOT / "assets" / "ui" / "title_art_brut.webp"
            data = zf.read("assets/ui/title_art_brut.webp")
            dst.write_bytes(data)
            print(f"Installed {dst.relative_to(ROOT)} ({len(data) // 1024} KiB)")

    if hashes:
        pp_path = ROOT / "tools" / "prepare_portraits.py"
        pp_txt = pp_path.read_text(encoding="utf-8")
        for name, sha in hashes.items():
            pattern = rf'(Portrait\(\s*"{name}",\s*"{name}_art_brut\.webp",\s*\([^)]+\),\s*")[0-9a-f]{{64}}(")'
            pp_txt, count = re.subn(pattern, rf"\g<1>{sha}\g<2>", pp_txt, count=1)
            if count != 1:
                print(f"Warning: could not update hash for {name} in prepare_portraits.py")
        pp_path.write_text(pp_txt, encoding="utf-8")
        subprocess.run([sys.executable, str(pp_path)], check=True)
        subprocess.run([sys.executable, str(pp_path), "--check"], check=True)

    print("Art Brut pack installed successfully. Run Godot --import to refresh sidecars.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
