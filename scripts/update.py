#!/usr/bin/env python3
"""Update ophub-kernel-nix pins and kernel configs from series.nix."""

from __future__ import annotations

import argparse
import base64
from concurrent.futures import ThreadPoolExecutor, as_completed
from functools import partial
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import sys
import threading
import time
import urllib.error
import urllib.request
import zlib

USER_AGENT = "ophub-kernel-nix-updater"
OUT_DIR = Path("_sources")
PREBUILT_JOBS = 6
SOURCE_JOBS = 2
TIMEOUT = 30
MAX_RETRIES = 4
RANGE_BYTES = 16384
CHUNK_SIZE = 256 * 1024
TRANSIENT_CODES = {429, 500, 502, 503, 504}
MEMBER_MODDIR_RE = re.compile(
    r"^(?:boot|header|modules|dtb-[a-zA-Z0-9_]+)-([^\s/]+)\.tar\.gz$"
)
SHA256SUMS_BOOT_RE = re.compile(r"boot-([^\s]+)\.tar\.gz")

_print_lock = threading.Lock()


def log(msg: str, *, err: bool = False) -> None:
  with _print_lock:
    print(msg, file=sys.stderr if err else sys.stdout, flush=True)


def hex_to_sri(digest: str) -> str:
  raw = bytes.fromhex(digest.removeprefix("sha256:").strip())
  return "sha256-" + base64.b64encode(raw).decode("ascii")


def make_request(
    url: str, headers: dict[str, str] | None = None
) -> urllib.request.Request:
  hdrs = {"User-Agent": USER_AGENT}
  if url.startswith("https://api.github.com/"):
    hdrs["Accept"] = "application/vnd.github+json"
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
      hdrs["Authorization"] = f"Bearer {token}"
  if headers:
    hdrs.update(headers)
  return urllib.request.Request(url, headers=hdrs)


def with_retry(fn):
  for attempt in range(MAX_RETRIES + 1):
    try:
      return fn()
    except urllib.error.HTTPError as exc:
      if exc.code not in TRANSIENT_CODES or attempt == MAX_RETRIES:
        raise
    except (
        urllib.error.URLError,
        http.client.IncompleteRead,
        TimeoutError,
        OSError,
    ):
      if attempt == MAX_RETRIES:
        raise
    time.sleep(2**attempt)


def fetch_bytes(
    url: str,
    headers: dict[str, str] | None = None,
    max_bytes: int | None = None,
) -> bytes:
  def run() -> bytes:
    with urllib.request.urlopen(
        make_request(url, headers), timeout=TIMEOUT
    ) as resp:
      return resp.read() if max_bytes is None else resp.read(max_bytes)

  return with_retry(run)


def fetch_json(url: str) -> dict:
  return json.loads(fetch_bytes(url).decode("utf-8"))


def stream_sha256_sri(url: str) -> tuple[str, int, float]:
  def run() -> tuple[str, int, float]:
    hasher = hashlib.sha256()
    total = 0
    started = time.monotonic()
    with urllib.request.urlopen(make_request(url), timeout=TIMEOUT) as resp:
      while chunk := resp.read(CHUNK_SIZE):
        hasher.update(chunk)
        total += len(chunk)
    sri = "sha256-" + base64.b64encode(hasher.digest()).decode("ascii")
    return sri, total, time.monotonic() - started

  return with_retry(run)


def extract_moddir_version(url: str) -> str:
  partial = fetch_bytes(url, headers={"Range": f"bytes=0-{RANGE_BYTES - 1}"})
  buf = zlib.decompressobj(16 + zlib.MAX_WBITS).decompress(partial)
  offset = 0
  while offset + 512 <= len(buf):
    hdr = buf[offset : offset + 512]
    if hdr == b"\x00" * 512:
      break
    base = (
        hdr[:100]
        .split(b"\x00", 1)[0]
        .decode("utf-8", "replace")
        .rstrip("/")
        .rsplit("/", 1)[-1]
    )
    size_raw = hdr[124:136].strip(b"\x00 ")
    size = int(size_raw, 8) if size_raw else 0
    data_start = offset + 512
    data_end = data_start + size

    if base == "sha256sums":
      if data_end <= len(buf):
        text = buf[data_start:data_end].decode("utf-8", "replace")
        if match := SHA256SUMS_BOOT_RE.search(text):
          return match.group(1)
    elif match := MEMBER_MODDIR_RE.match(base):
      return match.group(1)

    offset = data_start + ((size + 511) // 512) * 512
  raise RuntimeError(f"Failed to extract modDirVersion from {url}")


def parse_makefile_version(text: str) -> str:
  def field(name: str) -> str:
    match = re.search(rf"^{name}[ \t]*=[ \t]*([^\s]*)", text, re.MULTILINE)
    return match.group(1) if match else ""

  major, patchlevel, sublevel, extra = (
      field("VERSION"),
      field("PATCHLEVEL"),
      field("SUBLEVEL"),
      field("EXTRAVERSION"),
  )
  if not (major and patchlevel and sublevel):
    raise ValueError(
        f"Incomplete Makefile version: VERSION={major!r} PATCHLEVEL={patchlevel!r} SUBLEVEL={sublevel!r}"
    )
  return f"{major}.{patchlevel}.{sublevel}{extra}"


def update_configs(series: dict, existing: dict) -> dict:
  paths = sorted(
      {
          entry["config"]
          for data in series.values()
          for entry in data["versions"].values()
      }
  )
  commit = fetch_json("https://api.github.com/repos/ophub/kernel/commits/main")
  rev, date = commit["sha"], commit["commit"]["committer"]["date"][:10]
  root = OUT_DIR / "configs"

  if existing.get("rev") == rev and all((root / rel).is_file() for rel in paths):
    log(f"[skip]   configs ({rev[:12]}, {len(paths)} files)")
  else:
    log(f"[update] configs -> {rev[:12]} ({len(paths)} files)")
    for rel in paths:
      dest = root / rel
      dest.parent.mkdir(parents=True, exist_ok=True)
      dest.write_bytes(
          fetch_bytes(
              f"https://raw.githubusercontent.com/ophub/kernel/{rev}/{rel}"
          )
      )

  expected = {Path(rel) for rel in paths}
  if root.exists():
    for path in sorted(root.rglob("*"), reverse=True):
      if path.is_file() and path.relative_to(root) not in expected:
        path.unlink()
      elif path.is_dir() and not any(path.iterdir()):
        path.rmdir()

  return {
      "rev": rev,
      "date": date,
      "files": {rel: f"configs/{rel}" for rel in paths},
  }


def update_one_prebuilt(
    key: str,
    series_name: str,
    release_tag: str,
    branch: str,
    release_json: dict,
    existing: dict,
) -> dict:
  pattern = re.compile(rf"^{re.escape(branch)}\.(\d+)\.tar\.gz$")
  candidates = [
      (int(m.group(1)), f"{branch}.{int(m.group(1))}", a)
      for a in release_json.get("assets", [])
      if (m := pattern.match(a.get("name", "")))
  ]
  if not candidates:
    raise RuntimeError(
        f"No release asset matching {branch}.*.tar.gz in tag {release_json.get('tag_name')}"
    )
  _, version, asset = max(candidates, key=lambda item: item[0])
  url = asset["browser_download_url"]
  digest = asset.get("digest")
  if not (digest or "").startswith("sha256:"):
    raise RuntimeError(f"Release asset {asset.get('name')} has no sha256 digest")
  sri_hash = hex_to_sri(digest)

  if existing.get("version") == version and existing.get("hash") == sri_hash:
    mod_dir_version = existing["modDirVersion"]
    log(f"[skip]   {key} ({version}, {mod_dir_version})")
  else:
    mod_dir_version = extract_moddir_version(url)
    log(f"[update] {key} -> {version} ({mod_dir_version})")

  return {
      "series": series_name,
      "branch": branch,
      "releaseTag": release_tag,
      "version": version,
      "modDirVersion": mod_dir_version,
      "url": url,
      "hash": sri_hash,
  }


def update_one_source(key: str, owner: str, repo: str, existing: dict) -> dict:
  commit = fetch_json(
      f"https://api.github.com/repos/{owner}/{repo}/commits/main"
  )
  rev, date = commit["sha"], commit["commit"]["committer"]["date"][:10]
  url = f"https://github.com/{owner}/{repo}/archive/{rev}.tar.gz"

  if existing.get("rev") == rev:
    version, sri_hash = existing["version"], existing["hash"]
    log(f"[skip]   {key} ({version} @ {rev[:12]})")
  else:
    makefile_head = fetch_bytes(
        f"https://raw.githubusercontent.com/{owner}/{repo}/{rev}/Makefile",
        max_bytes=4096,
    ).decode("utf-8", "replace")
    version = parse_makefile_version(makefile_head)
    log(f"[fetch]  {key} ({version} @ {rev[:12]})...")
    sri_hash, nbytes, elapsed = stream_sha256_sri(url)
    log(
        f"[update] {key} -> {version} @ {rev[:12]}"
        f" ({nbytes / 1048576:.1f} MiB, {elapsed:.1f}s)"
    )

  return {
      "owner": owner,
      "repo": repo,
      "rev": rev,
      "date": date,
      "version": version,
      "url": url,
      "hash": sri_hash,
  }


def main() -> int:
  parser = argparse.ArgumentParser(
      description="Update ophub-kernel-nix pins from series.nix"
  )
  parser.add_argument("-f", "--filter", dest="filter_regex", default="")
  args = parser.parse_args()

  series = json.loads(
      Path(os.environ["OPHUB_SERIES_JSON"]).read_text(encoding="utf-8")
  )
  sources_path = OUT_DIR / "sources.json"
  loaded = (
      json.loads(sources_path.read_text(encoding="utf-8"))
      if sources_path.is_file()
      else {}
  )
  state = {
      "configs": loaded.get("configs", {}),
      "prebuilt": dict(loaded.get("prebuilt", {})),
      "source": dict(loaded.get("source", {})),
  }

  filter_re = re.compile(args.filter_regex) if args.filter_regex else None

  def selected(key: str) -> bool:
    return filter_re is None or filter_re.search(key) is not None

  all_prebuilt: dict[str, tuple[str, str, str]] = {}
  all_source: dict[str, tuple[str, str]] = {}
  for series_name, data in series.items():
    for ver, entry in data["versions"].items():
      all_prebuilt[f"prebuilt-{series_name}-{ver.replace('.', '_')}"] = (
          series_name,
          data["releaseTag"],
          ver,
      )
      if src := entry.get("source"):
        all_source[src["key"]] = (src["owner"], src["repo"])

  if filter_re is None:
    state["prebuilt"] = {
        k: v for k, v in state["prebuilt"].items() if k in all_prebuilt
    }
    state["source"] = {
        k: v for k, v in state["source"].items() if k in all_source
    }

  errors: list[str] = []
  save_lock = threading.Lock()

  def save_sources() -> None:
    with save_lock:
      OUT_DIR.mkdir(parents=True, exist_ok=True)
      tmp = OUT_DIR / "sources.json.tmp"
      tmp.write_text(
          json.dumps(state, indent=2, sort_keys=True) + "\n", encoding="utf-8"
      )
      os.replace(tmp, sources_path)

  def handle_error(label: str, exc: Exception) -> None:
    msg = f"[error]  {label}: {exc}"
    log(msg, err=True)
    errors.append(msg)

  def run_pool(tasks: list[tuple[str, object]], workers: int, on_done) -> None:
    with ThreadPoolExecutor(max_workers=workers) as pool:
      futures = {pool.submit(fn): key for key, fn in tasks}
      for fut in as_completed(futures):
        key = futures[fut]
        try:
          on_done(key, fut.result())
        except Exception as exc:
          handle_error(key, exc)

  if selected("configs"):
    try:
      state["configs"] = update_configs(series, state["configs"])
      save_sources()
    except Exception as exc:
      handle_error("configs", exc)

  prebuilt_items = {k: v for k, v in all_prebuilt.items() if selected(k)}
  if prebuilt_items:
    releases: dict[str, dict] = {}
    for tag in sorted({tag for _, tag, _ in prebuilt_items.values()}):
      try:
        releases[tag] = fetch_json(
            f"https://api.github.com/repos/ophub/kernel/releases/tags/{tag}"
        )
      except Exception as exc:
        handle_error(f"release-tag:{tag}", exc)

    tasks = [
        (
            key,
            partial(
                update_one_prebuilt,
                key,
                s,
                t,
                b,
                releases[t],
                state["prebuilt"].get(key, {}),
            ),
        )
        for key, (s, t, b) in sorted(prebuilt_items.items())
        if t in releases
    ]
    run_pool(tasks, PREBUILT_JOBS, lambda k, v: state["prebuilt"].__setitem__(k, v))
    save_sources()

  source_items = {k: v for k, v in all_source.items() if selected(k)}
  if source_items:
    tasks = [
        (
            key,
            partial(
                update_one_source,
                key,
                o,
                r,
                state["source"].get(key, {}),
            ),
        )
        for key, (o, r) in sorted(source_items.items())
    ]

    def save_source(k: str, v: dict) -> None:
      state["source"][k] = v
      save_sources()

    run_pool(tasks, SOURCE_JOBS, save_source)

  save_sources()
  if errors:
    log(f"Completed with {len(errors)} error(s).", err=True)
    return 1
  return 0


if __name__ == "__main__":
  sys.exit(main())
