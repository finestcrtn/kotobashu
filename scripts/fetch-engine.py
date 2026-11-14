#!/usr/bin/env python3
"""Download and verify a pinned engine bundle from the kotobashu-engines-v1 release.

Usage: fetch-engine.py <platform> <output-archive-path>
  platform: linux | windows | macos
"""
import json, os, sys, urllib.request, hashlib, shutil

PLATFORM_ASSETS = {
    "linux": ("kotobashu-engines-linux-x64.tar.gz", "1109bfe50e548bb3a67c633e50cc48b40a578c0561fbdf69600187e756612f9f"),
    "windows": ("kotobashu-engines-windows-x64.zip", "e80e613a3fc804595a4af1f1454938498d3c75ce1f39ff773da4c27d1ee2c48e"),
    "macos": ("kotobashu-engines-macos-x64.zip", "309bd61978815c5a40923cc2b02ed12483f5cb91028bc1c9e9db1521c05f5f06"),
}

def main():
    if len(sys.argv) != 3:
        raise SystemExit("Usage: fetch-engine.py <linux|windows|macos> <output-archive-path>")
    platform, out = sys.argv[1], sys.argv[2]
    if platform not in PLATFORM_ASSETS:
        raise SystemExit(f"Unknown platform: {platform}")
    asset_name, expected_sha = PLATFORM_ASSETS[platform]

    token = os.environ.get("GITHUB_TOKEN", "")
    headers = {"User-Agent": "kotobashu-build", "Accept": "application/vnd.github+json"}
    if token:
        headers["Authorization"] = "Bearer " + token

    # Resolve the asset's API download URL from the release metadata.
    req = urllib.request.Request(
        "https://api.github.com/repos/finestcrtn/kotobashu/releases/tags/kotobashu-engines-v1",
        headers=headers,
    )
    with urllib.request.urlopen(req) as r:
        release = json.load(r)
    asset = next((a for a in release["assets"] if a["name"] == asset_name), None)
    if asset is None:
        raise SystemExit(f"Engine asset {asset_name} was not found in release kotobashu-engines-v1.")

    # Download via the API URL (works for private repos).
    headers["Accept"] = "application/octet-stream"
    req = urllib.request.Request(asset["url"], headers=headers)
    with urllib.request.urlopen(req) as r, open(out, "wb") as f:
        while True:
            chunk = r.read(1024 * 1024)
            if not chunk:
                break
            f.write(chunk)

    # Verify SHA-256.
    h = hashlib.sha256()
    with open(out, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    actual = h.hexdigest().lower()
    if actual != expected_sha.lower():
        raise SystemExit(f"SHA-256 mismatch: expected {expected_sha}, got {actual}")
    print(f"Downloaded and verified {asset_name} ({os.path.getsize(out)} bytes)")

if __name__ == "__main__":
    main()
