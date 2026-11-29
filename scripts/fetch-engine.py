#!/usr/bin/env python3
"""Download and verify a pinned engine bundle from the kotobashu-engines-v1 release.

Usage: fetch-engine.py <platform> <output-archive-path>
  platform: linux | windows | macos | macos-arm64
"""
import hashlib, json, os, sys, urllib.request

PLATFORM_ASSETS = {
    "linux": ("kotobashu-engines-linux-x64.tar.gz", "1109bfe50e548bb3a67c633e50cc48b40a578c0561fbdf69600187e756612f9f"),
    "windows": ("kotobashu-engines-windows-x64.zip", "e80e613a3fc804595a4af1f1454938498d3c75ce1f39ff773da4c27d1ee2c48e"),
    "macos": ("kotobashu-engines-macos-x64.zip", "309bd61978815c5a40923cc2b02ed12483f5cb91028bc1c9e9db1521c05f5f06"),
    "macos-arm64": ("kotobashu-engines-macos-arm64.zip", "936774f01e9f3b27a3c94b09bb3eb2f4937c396bbc75eab27d9ef1354e5dc717"),
}

def main():
    if len(sys.argv) != 3:
        raise SystemExit("Usage: fetch-engine.py <linux|windows|macos|macos-arm64> <output-archive-path>")
    platform, out = sys.argv[1], sys.argv[2]
    if platform not in PLATFORM_ASSETS:
        raise SystemExit(f"Unknown platform: {platform}")
    asset_name, expected_sha = PLATFORM_ASSETS[platform]

    token = os.environ.get("GITHUB_TOKEN", "")
    print(f"Token present: {bool(token)} (len={len(token)})", flush=True)
    print(f"GITHUB_TOKEN env: {os.environ.get('GITHUB_TOKEN', 'NOT SET')[:10]}...", flush=True)

    headers = {"User-Agent": "kotobashu-build", "Accept": "application/vnd.github+json"}
    if token:
        headers["Authorization"] = "Bearer " + token

    # Try the release metadata endpoint.
    url = "https://api.github.com/repos/finestcrtn/kotobashu/releases/tags/kotobashu-engines-v1"
    print(f"Fetching release metadata from {url}", flush=True)
    try:
        req = urllib.request.Request(url, headers=headers)
        with urllib.request.urlopen(req) as r:
            release = json.load(r)
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code}: {e.reason}", flush=True)
        # Fallback: list all releases and find by tag name.
        print("Trying releases list endpoint...", flush=True)
        req = urllib.request.Request("https://api.github.com/repos/finestcrtn/kotobashu/releases", headers=headers)
        with urllib.request.urlopen(req) as r:
            releases = json.load(r)
        release = next((r for r in releases if r.get("tag_name") == "kotobashu-engines-v1"), None)
        if release is None:
            raise SystemExit("Release kotobashu-engines-v1 not found in releases list.")
    print(f"Found release: {release.get('tag_name')}", flush=True)

    asset = next((a for a in release["assets"] if a["name"] == asset_name), None)
    if asset is None:
        raise SystemExit(f"Engine asset {asset_name} was not found in release {release.get('tag_name')}.")

    # Download via the API URL.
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
    print(f"Downloaded and verified {asset_name} ({os.path.getsize(out)} bytes)", flush=True)

if __name__ == "__main__":
    main()
