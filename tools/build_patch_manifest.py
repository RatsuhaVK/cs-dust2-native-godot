#!/usr/bin/env python3
"""Generates SHA-256 verified OTA manifest.json for AssetPatchManager."""
import argparse
import hashlib
import json
from pathlib import Path


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", required=True, help="App semantic version, e.g. 1.0.0")
    parser.add_argument("--base-url", required=True, help="Base download URL for release assets")
    parser.add_argument("--pck", default="", help="Optional path to content_patch.pck")
    parser.add_argument("--out", required=True, help="Output path for manifest.json")
    args = parser.parse_args()

    base = args.base_url.rstrip("/")
    packs = []
    if args.pck:
        p = Path(args.pck)
        if p.is_file():
            packs.append({
                "id": p.stem,
                "size_bytes": p.stat().st_size,
                "sha256": sha256_file(p),
                "url": f"{base}/{p.name}",
            })

    manifest = {
        "app_version": args.version.lstrip("v"),
        "release_url": base,
        "windows_url": f"{base}/CS_Dust2_Native_Windows_x64.zip",
        "android_url": f"{base}/CS_Dust2_Native_Android.apk",
        "packs": packs,
    }
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote OTA manifest -> {out_path} ({len(packs)} packs)")


if __name__ == "__main__":
    main()
