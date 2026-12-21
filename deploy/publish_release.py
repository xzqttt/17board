#!/usr/bin/env python3
"""Publish 17board release packages and official website to Volcengine TOS and GitHub Pages.

Reads TOS credentials from environment (or local gitignored .env.tos / ~/Projects/Github/xdf-tpa-ime/.env.tos):
  TOS_ACCESS_KEY, TOS_SECRET_KEY, TOS_ENDPOINT, TOS_REGION, TOS_BUCKET
Optional:
  TOS_PUBLIC_BASE_URL  custom CNAME (defaults to https://<bucket>.<endpoint>)
  BOARD17_PREFIX       object prefix (default: 17board)
  BOARD17_SITE_REPO    GitHub repo for gh-pages (default: xzqttt/17board)
"""

import argparse
import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import quote

PREFIX = os.environ.get("BOARD17_PREFIX", "17board").strip("/")
SITE_REPO = os.environ.get("BOARD17_SITE_REPO", "xzqttt/17board").strip("/")
SITE_URL = f"https://{SITE_REPO.split('/')[0]}.github.io/{SITE_REPO.split('/')[1]}/"
CHUNK_SIZE = 8 * 1024 * 1024  # 8 MiB

SITE_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".svg": "image/svg+xml",
    ".woff2": "font/woff2",
    ".txt": "text/plain; charset=utf-8",
    ".json": "application/json; charset=utf-8",
}

SITE_FILES = (
    "assets/geist.woff2",
    "assets/geist-license.txt",
    "assets/icon.svg",
    "site.css",
    "language.js",
    "site.js",
    "privacy.html",
    "index.html",
)


def load_dotenv(path: Path) -> None:
    if not path.is_file():
        return
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        v = v.strip().strip('"').strip("'")
        if k and k not in os.environ:
            os.environ[k] = v


def parse_pubspec_version(pubspec_path: Path) -> tuple[str, int]:
    text = pubspec_path.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?\s*$", text, re.MULTILINE)
    if not m:
        raise RuntimeError(f"Could not parse version from {pubspec_path}")
    return m.group(1), int(m.group(2) or 1)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def git_blob_sha(data: bytes) -> str:
    return hashlib.sha1(f"blob {len(data)}\0".encode("ascii") + data).hexdigest()


def split_chunks(path: Path, chunk_size: int = CHUNK_SIZE) -> list[tuple[str, bytes]]:
    parts: list[tuple[str, bytes]] = []
    with path.open("rb") as f:
        idx = 0
        while True:
            raw = f.read(chunk_size)
            if not raw:
                break
            parts.append((f"part-{idx:02d}.bin", raw))
            idx += 1
    return parts


def github_token() -> str:
    token = os.environ.get("GITHUB_TOKEN", "").strip()
    if token:
        return token
    return subprocess.check_output(["gh", "auth", "token"], text=True).strip()


def publish_github_pages(files: dict[str, bytes], version: str = "") -> None:
    """Publish allowlisted static files to the gh-pages branch with blob reuse."""
    token = github_token()
    api_base = f"https://api.github.com/repos/{SITE_REPO}"

    def api(method: str, path: str, payload=None):
        data = json.dumps(payload).encode("utf-8") if payload is not None else None
        for attempt in range(4):
            try:
                req = urllib.request.Request(
                    api_base + path,
                    data=data,
                    method=method,
                    headers={
                        "Authorization": f"Bearer {token}",
                        "Accept": "application/vnd.github+json",
                        "Content-Type": "application/json",
                        "User-Agent": "17board-publisher",
                    },
                )
                with urllib.request.urlopen(req, timeout=120) as resp:
                    raw = resp.read().decode("utf-8")
                    return json.loads(raw) if raw else {}
            except urllib.error.HTTPError as exc:
                if exc.code in (404, 422) or attempt == 3:
                    raise
                time.sleep(1.5 * (attempt + 1))
            except Exception:
                if attempt == 3:
                    raise
                time.sleep(1.5 * (attempt + 1))

    existing_shas: set[str] = set()
    parent = None
    try:
        ref = api("GET", "/git/refs/heads/gh-pages")
    except urllib.error.HTTPError as exc:
        if exc.code != 404:
            raise
    else:
        parent = ref["object"]["sha"]
        cur_commit = api("GET", f"/git/commits/{parent}")
        cur_tree = api("GET", f"/git/trees/{cur_commit['tree']['sha']}?recursive=1")
        existing_shas = {
            item["sha"] for item in cur_tree.get("tree", []) if item.get("type") == "blob"
        }

    def upload_blob(item: tuple[str, bytes]) -> dict:
        name, raw = item
        sha = git_blob_sha(raw)
        if sha in existing_shas:
            print(f"  [gh-pages] reused   {name} ({len(raw)} bytes) -> {sha[:8]}", flush=True)
            return {"path": name, "mode": "100644", "type": "blob", "sha": sha}
        res = api("POST", "/git/blobs", {
            "content": base64.b64encode(raw).decode("ascii"),
            "encoding": "base64",
        })
        print(f"  [gh-pages] uploaded {name} ({len(raw)} bytes) -> {res['sha'][:8]}", flush=True)
        return {"path": name, "mode": "100644", "type": "blob", "sha": res["sha"]}

    with ThreadPoolExecutor(max_workers=5) as ex:
        tree_items = list(ex.map(upload_blob, sorted(files.items())))

    tree = api("POST", "/git/trees", {"tree": tree_items})
    ver_label = f" v{version}" if version else ""
    commit = api("POST", "/git/commits", {
        "message": f"Publish 17board{ver_label} site ({time.strftime('%Y-%m-%d %H:%M')})",
        "tree": tree["sha"],
        "parents": [parent] if parent else [],
    })
    if parent:
        api("PATCH", "/git/refs/heads/gh-pages", {"sha": commit["sha"], "force": False})
    else:
        api("POST", "/git/refs", {"ref": "refs/heads/gh-pages", "sha": commit["sha"]})

    # First-time setup requires POST /pages; updates use PUT /pages.
    pages_payload = {"source": {"branch": "gh-pages", "path": "/"}}
    try:
        api("GET", "/pages")
    except urllib.error.HTTPError as exc:
        if exc.code != 404:
            raise
        api("POST", "/pages", pages_payload)
        print(f"  [gh-pages] enabled Pages for {SITE_REPO} (gh-pages /)")
    else:
        api("PUT", "/pages", pages_payload)
        print(f"  [gh-pages] updated Pages config for {SITE_REPO}")
    print(f"  gh-pages:   https://github.com/{SITE_REPO}/tree/gh-pages")


def publish_site(site_dir: Path, manifest_bytes: bytes, put) -> None:
    files = {name: (site_dir / name).read_bytes() for name in SITE_FILES}
    files["manifest.json"] = manifest_bytes
    version = json.loads(manifest_bytes).get("version", "")

    for name, raw in files.items():
        ctype = SITE_TYPES[Path(name).suffix]
        put(f"{PREFIX}/{name}", raw, ctype, "no-cache, must-revalidate")
    print(f"  [TOS] uploaded {len(files)} site files under {PREFIX}/")

    gh_files = dict(files)
    gh_files[".nojekyll"] = b""
    publish_github_pages(gh_files, version=version)


def check_remote_manifest(url: str, local_manifest: dict) -> None:
    try:
        with urllib.request.urlopen(url + f"?t={time.time_ns()}", timeout=30) as resp:
            current = json.load(resp)
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return
        raise
    if current.get("version") != local_manifest.get("version") or current.get("version_code") != local_manifest.get("version_code"):
        raise RuntimeError(
            f"Release changed at {url} ({current.get('version')}+{current.get('version_code')} "
            f"vs local {local_manifest.get('version')}+{local_manifest.get('version_code')}). Sync manifest first."
        )


def resolve_default_path(candidates: list[Path], label: str) -> Path:
    for cand in candidates:
        if cand.is_file():
            return cand
    joined = ", ".join(str(c) for c in candidates)
    raise FileNotFoundError(f"Could not find {label} artifact. Checked: {joined}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Publish 17board packages and site to TOS + GitHub Pages.")
    parser.add_argument("--site-only", action="store_true", help="Refresh static site and current manifest.json only.")
    parser.add_argument("--apk", type=Path, help="Path to Android release APK.")
    parser.add_argument("--macos", type=Path, help="Path to macOS release package (.dmg/.pkg/.zip).")
    parser.add_argument("--windows", type=Path, help="Optional path to Windows release package (.exe/.zip).")
    parser.add_argument("--version", dest="version", help="Release version (defaults to pubspec.yaml).")
    parser.add_argument("--vcode", type=int, help="Release version code (defaults to pubspec.yaml).")
    parser.add_argument("--commit", dest="commit", help="Client build git short SHA.")
    args = parser.parse_args()

    root = Path(__file__).resolve().parent.parent
    site_dir = root / "release"
    manifest_path = site_dir / "manifest.json"
    existing_manifest = json.loads(manifest_path.read_text(encoding="utf-8")) if manifest_path.is_file() else {}

    load_dotenv(root / ".env.tos")
    load_dotenv(Path.home() / "Projects/Github/xdf-tpa-ime/.env.tos")

    ak = os.environ.get("TOS_ACCESS_KEY", "").strip()
    sk = os.environ.get("TOS_SECRET_KEY", "").strip()
    endpoint = os.environ.get("TOS_ENDPOINT", "").strip()
    region = os.environ.get("TOS_REGION", "").strip()
    bucket = os.environ.get("TOS_BUCKET", "").strip()
    if not all([ak, sk, endpoint, region, bucket]):
        print("Missing TOS_* configuration (expected in env or .env.tos).", file=sys.stderr)
        return 2

    public_base = os.environ.get("TOS_PUBLIC_BASE_URL", "").strip().rstrip("/")
    ep_host = endpoint.replace("https://", "").replace("http://", "").strip("/")
    base_url = public_base if public_base else f"https://{bucket}.{ep_host}"

    import tos
    from tos.enum import ACLType
    from tos.models2 import CORSRule

    client = tos.TosClientV2(ak, sk, endpoint, region)

    def url_for(key: str) -> str:
        return f"{base_url}/{quote(key, safe='/')}"

    def put(key: str, data: bytes, content_type: str, cache: str) -> dict:
        client.put_object(
            bucket=bucket,
            key=key,
            content=data,
            acl=ACLType.ACL_Public_Read,
            content_type=content_type,
            cache_control=cache,
        )
        return {"key": key, "url": url_for(key), "bytes": len(data), "sha256": sha256_bytes(data)}

    if args.site_only:
        raw = manifest_path.read_bytes()
        local_manifest = json.loads(raw)
        for url in (SITE_URL + "manifest.json", url_for(f"{PREFIX}/manifest.json")):
            check_remote_manifest(url, local_manifest)
        publish_site(site_dir, raw, put)
        print(f"  site (gh):  {SITE_URL}")
        print(f"  site (tos): {url_for(PREFIX + '/index.html')}")
        return 0

    pub_ver, pub_vcode = parse_pubspec_version(root / "pubspec.yaml")
    version = args.version or pub_ver
    vcode = args.vcode if args.vcode is not None else pub_vcode
    if args.commit:
        git_sha = args.commit
    elif existing_manifest.get("commit"):
        git_sha = existing_manifest["commit"]
    else:
        git_sha = subprocess.check_output(["git", "-C", str(root), "rev-parse", "--short", "HEAD"], text=True).strip()

    apk_path = args.apk.expanduser().resolve() if args.apk else resolve_default_path([
        root / "build/app/outputs/flutter-apk/app-release.apk",
        Path.home() / f"herdr-files/17board-v{version}-android.apk",
    ], "Android APK")
    macos_path = args.macos.expanduser().resolve() if args.macos else resolve_default_path([
        Path.home() / f"herdr-files/17board-v{version}-macos.dmg",
        Path.home() / f"herdr-files/17board-v{version}-macos.pkg",
        Path.home() / f"herdr-files/17board-v{version}-macos.zip",
    ], "macOS package")
    windows_path: Path | None = None
    if args.windows:
        cand = args.windows.expanduser().resolve()
        if not cand.is_file():
            raise FileNotFoundError(f"Windows package not found: {cand}")
        windows_path = cand
    else:
        for cand in (
            Path.home() / f"herdr-files/17board-v{version}-windows-setup.exe",
            Path.home() / f"herdr-files/17board-v{version}-windows.zip",
        ):
            if cand.is_file():
                windows_path = cand
                break
    if not apk_path.is_file():
        raise FileNotFoundError(f"Android APK not found: {apk_path}")
    if not macos_path.is_file():
        raise FileNotFoundError(f"macOS package not found: {macos_path}")

    try:
        rule = CORSRule(
            allowed_origins=["*"],
            allowed_methods=["GET", "HEAD"],
            allowed_headers=["*"],
            expose_headers=["ETag", "Content-Length"],
            max_age_seconds=3600,
        )
        client.put_bucket_cors(bucket, [rule])
        print("  [TOS] CORS configured")
    except Exception as e:
        print(f"  [TOS] CORS warning: {e}", file=sys.stderr)

    def upload_platform(platform: str, src_path: Path, filename: str) -> dict:
        parts = split_chunks(src_path, CHUNK_SIZE)
        chunk_prefix = f"{PREFIX}/releases/v{version}/b{vcode}/{platform}"

        def upload_chunk(item: tuple[str, bytes]) -> dict:
            name, raw = item
            key = f"{chunk_prefix}/{name}"
            put(key, raw, "application/octet-stream", "public, max-age=31536000")
            return {"path": url_for(key), "bytes": len(raw), "sha256": sha256_bytes(raw)}

        with ThreadPoolExecutor(max_workers=8) as ex:
            chunks = list(ex.map(upload_chunk, parts))

        # Store full archives as .bin to avoid TOS blocking public reads of .apk keys.
        archive_bytes = src_path.read_bytes()
        archive_name = f"{filename}.bin"
        versioned_key = f"{PREFIX}/releases/download/v{version}/{archive_name}"
        latest_key = f"{PREFIX}/releases/latest/download/{archive_name}"
        put(versioned_key, archive_bytes, "application/octet-stream", "public, max-age=31536000")
        put(latest_key, archive_bytes, "application/octet-stream", "public, max-age=300")

        total_bytes = len(archive_bytes)
        file_sha = sha256_bytes(archive_bytes)
        print(
            f"  [TOS] {platform}: uploaded {len(chunks)} chunks + full archive "
            f"({total_bytes / 1048576:.2f} MiB, sha256={file_sha[:12]}...)"
        )
        return {
            "filename": filename,
            "bytes": total_bytes,
            "mib": round(total_bytes / 1048576, 2),
            "sha256": file_sha,
            "url": url_for(versioned_key),
            "chunks": chunks,
        }

    macos_ext = macos_path.suffix.lower() or ".dmg"
    macos_filename = f"17board-v{version}-macos{macos_ext}"
    android_entry = upload_platform("android", apk_path, f"17board-v{version}-android.apk")
    macos_entry = upload_platform("macos", macos_path, macos_filename)
    if windows_path is not None:
        win_ext = windows_path.suffix.lower() or ".zip"
        win_filename = (
            f"17board-v{version}-windows-setup.exe"
            if win_ext == ".exe"
            else f"17board-v{version}-windows{win_ext}"
        )
        windows_entry = upload_platform("windows", windows_path, win_filename)
    else:
        windows_entry = None

    notes_zh_path = site_dir / "release-notes.txt"
    notes_en_path = site_dir / "release-notes-en.txt"
    notes_zh = notes_zh_path.read_text(encoding="utf-8").strip() if notes_zh_path.is_file() else existing_manifest.get("release_notes", "")
    notes_en = notes_en_path.read_text(encoding="utf-8").strip() if notes_en_path.is_file() else existing_manifest.get("release_notes_en", "")

    platforms = dict(existing_manifest.get("platforms", {}))
    platforms["android"] = android_entry
    platforms["macos"] = macos_entry
    if windows_entry is not None:
        platforms["windows"] = {
            "status": "ready",
            "min_os": "Windows 10/11 (x64)",
            **windows_entry,
        }

    manifest = {
        "name": "17board",
        "version": version,
        "version_code": vcode,
        "release_title": f"17board v{version}",
        "commit": git_sha,
        "updated_at": time.strftime("%Y-%m-%d %H:%M:%S +0800"),
        "release_notes": notes_zh,
        "release_notes_en": notes_en,
        "platforms": platforms,
    }
    manifest_bytes = (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    manifest_path.write_bytes(manifest_bytes)

    publish_site(site_dir, manifest_bytes, put)

    print("\n=== Publish Summary ===")
    print(f"  site (gh):  {SITE_URL}")
    print(f"  site (tos): {url_for(PREFIX + '/index.html')}")
    print(f"  manifest:   {SITE_URL}manifest.json")
    print(f"  android:    {len(android_entry['chunks'])} chunks · {android_entry['bytes']} B · {android_entry['sha256']}")
    print(f"  macos:      {len(macos_entry['chunks'])} chunks · {macos_entry['bytes']} B · {macos_entry['sha256']}")
    if windows_entry is not None:
        print(f"  windows:    {len(windows_entry['chunks'])} chunks · {windows_entry['bytes']} B · {windows_entry['sha256']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
