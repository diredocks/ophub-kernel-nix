#!/usr/bin/env bash
set -euo pipefail

sources_dir="${1:-_sources}"
configs_dir="${2:-_configs}"
gen_json="$sources_dir/generated.json"

if [ ! -f "$gen_json" ]; then
  echo "No $gen_json found; skipping config extraction."
  exit 0
fi

hashes_file="$configs_dir/hashes.json"
mkdir -p "$configs_dir"

if [ -f "$hashes_file" ]; then
  hashes_json="$(cat "$hashes_file")"
else
  hashes_json='{}'
fi

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

while IFS= read -r key; do
  [ -n "$key" ] || continue
  url="$(jq -r --arg k "$key" '.[$k].src.url // empty' "$gen_json")"
  expected_hash="$(jq -r --arg k "$key" '.[$k].src.sha256 // empty' "$gen_json")"
  sha256sums_rel="$(jq -r --arg k "$key" '.[$k].extract.sha256sums // empty' "$gen_json")"

  if [ -z "$url" ] || [ -z "$expected_hash" ] || [ -z "$sha256sums_rel" ]; then
    echo "[error]  missing url/sha256/sha256sums for $key" >&2
    exit 1
  fi

  current_hash="$(jq -r --arg k "$key" '.[$k] // empty' <<<"$hashes_json")"
  if [ -f "$configs_dir/$key" ] && [ "$current_hash" = "$expected_hash" ]; then
    echo "[skip]   config $key"
    continue
  fi

  sha256sums_path="$sources_dir/$sha256sums_rel"
  mod_dir="$(grep -oE 'boot-[^[:space:]]+\.tar\.gz' "$sha256sums_path" | awk 'NR == 1 { sub(/^boot-/, ""); sub(/\.tar\.gz$/, ""); print }')"
  if [ -z "$mod_dir" ]; then
    echo "[error]  failed to parse modDirVersion from $sha256sums_path" >&2
    exit 1
  fi

  echo "[extract] config $key ($mod_dir)..."
  prefetch_out="$(nix-prefetch-url --print-path --type sha256 "$url" "$expected_hash")"
  tarball="$(awk 'NR == 2 { print }' <<<"$prefetch_out")"

  tmp_boot="$tmp_dir/$key.boot.tar.gz"
  tmp_cfg="$tmp_dir/$key.config"
  tar -xOzf "$tarball" --wildcards --occurrence=1 "*boot-${mod_dir}.tar.gz" >"$tmp_boot"
  tar -xOzf "$tmp_boot" --wildcards --occurrence=1 "*config-${mod_dir}" >"$tmp_cfg"
  rm -f "$tmp_boot"

  if [ ! -s "$tmp_cfg" ] || ! grep -q '^CONFIG_' "$tmp_cfg"; then
    echo "[error]  extracted config for $key is empty or invalid" >&2
    exit 1
  fi

  install -m 0644 "$tmp_cfg" "$configs_dir/$key"
  rm -f "$tmp_cfg"
  hashes_json="$(jq -S --arg k "$key" --arg h "$expected_hash" '.[$k] = $h' <<<"$hashes_json")"
done < <(jq -r 'keys[] | select(startswith("prebuilt-"))' "$gen_json")

valid_keys="$(jq -c 'keys | map(select(startswith("prebuilt-")))' "$gen_json")"
for path in "$configs_dir"/prebuilt-*; do
  [ -e "$path" ] || continue
  base="$(basename "$path")"
  if ! jq -e --arg k "$base" 'index($k) != null' <<<"$valid_keys" >/dev/null; then
    echo "[prune]  config $base"
    rm -f "$path"
  fi
done

hashes_json="$(jq -S --argjson valid "$valid_keys" 'with_entries(select(.key as $k | $valid | index($k) != null))' <<<"$hashes_json")"
printf '%s\n' "$hashes_json" >"$tmp_dir/hashes.json"
mv "$tmp_dir/hashes.json" "$hashes_file"
