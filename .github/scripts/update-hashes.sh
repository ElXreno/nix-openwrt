#!/usr/bin/env bash
set -euo pipefail

REBOOT_COMMIT="ee53a240ac902dc83209008a2671e7fdcf55957a"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

replace_github_src_hash() {
  local file=$1 new_hash=$2
  awk -v new_hash="$new_hash" '
    /src = pkgs\.fetchFromGitHub/ { in_block = 1 }
    in_block && !done && /hash = "sha256-/ {
      sub(/hash = "sha256-[^"]*";/, "hash = \"" new_hash "\";")
      done = 1
      in_block = 0
    }
    { print }
    END { if (!done) exit 1 }
  ' "$file" > "$tmp/out.nix"
  mv "$tmp/out.nix" "$file"
}

replace_block_field() {
  local file=$1 block=$2 field=$3 new_val=$4
  awk -v block="$block" -v field="$field" -v new_val="$new_val" '
    $0 ~ "^  " block " =" { in_block = 1 }
    in_block && !done && index($0, field " = \"") {
      sub(field " = \"[^\"]*\";", field " = \"" new_val "\";")
      done = 1
      in_block = 0
    }
    { print }
    END { if (!done) exit 1 }
  ' "$file" > "$tmp/out.nix"
  mv "$tmp/out.nix" "$file"
}

update_sources_metadata() {
  local rev cur_short rcount ts day prefetch src_hash src_path bp_ver bp_hex bp_sri cur_bp_ver
  rev=$(sed -n 's/^  rev = "\([0-9a-f]\{40\}\)";/\1/p' openwrt/sources.nix)
  if [ -z "$rev" ]; then
    echo "Could not read rev from openwrt/sources.nix" >&2
    exit 1
  fi

  cur_short=$(sed -n "s/.*'r[0-9]\+-\([0-9a-f]\+\)' > version/\1/p" openwrt/sources.nix)
  if [ "$cur_short" = "${rev:0:10}" ]; then
    echo "sources.nix metadata: unchanged (${cur_short})"
    return 0
  fi

  git clone --quiet --bare --filter=tree:0 --branch main --single-branch \
    https://github.com/openwrt/openwrt.git "$tmp/openwrt.git"
  rcount=$(git -C "$tmp/openwrt.git" rev-list --count "${REBOOT_COMMIT}..${rev}")
  ts=$(git -C "$tmp/openwrt.git" show -s --format='%ct' "$rev")
  day=$(TZ=UTC git -C "$tmp/openwrt.git" show -s --format='%cd' --date=format-local:'%Y-%m-%d' "$rev")

  sed -i \
    -e "s|^  version = \"snapshot-[0-9-]*\";|  version = \"snapshot-${day}\";|" \
    -e "s|'r[0-9]\+-[0-9a-f]\+' > version|'r${rcount}-${rev:0:10}' > version|" \
    -e "s|'[0-9]\+' > version\.date|'${ts}' > version.date|" \
    openwrt/sources.nix

  prefetch=$(nix store prefetch-file --unpack --json \
    "https://github.com/openwrt/openwrt/archive/${rev}.tar.gz")
  src_hash=$(jq -er '.hash' <<< "$prefetch")
  src_path=$(jq -er '.storePath' <<< "$prefetch")
  replace_github_src_hash openwrt/sources.nix "$src_hash"
  echo "sources.nix: r${rcount}-${rev:0:10} (${day}, ${ts}) ${src_hash}"

  if [ -f "$src_path/package/kernel/mac80211/Makefile" ]; then
    bp_ver=$(sed -n 's/^PKG_SOURCE_VERSION:=\(.*\)/\1/p' "$src_path/package/kernel/mac80211/Makefile" | head -n1)
    bp_hex=$(sed -n 's/^PKG_HASH:=\(.*\)/\1/p' "$src_path/package/kernel/mac80211/Makefile" | head -n1)
    cur_bp_ver=$(sed -n 's|.*backports-\([^/]*\)\.tar\.zst.*|\1|p' openwrt/sources.nix | head -n1)
    if [ -n "$bp_ver" ] && [ -n "$bp_hex" ] && [ "$bp_ver" != "$cur_bp_ver" ]; then
      bp_sri=$(nix hash convert --hash-algo sha256 --to sri "$bp_hex")
      replace_block_field openwrt/sources.nix backports url \
        "https://github.com/openwrt/backports/releases/download/backports-v${bp_ver}/backports-${bp_ver}.tar.zst"
      replace_block_field openwrt/sources.nix backports hash "$bp_sri"
      sed -i "s|backports-${cur_bp_ver}|backports-${bp_ver}|g" openwrt/kn-1012.nix
      echo "backports: ${cur_bp_ver} -> ${bp_ver} (${bp_sri})"
    fi
  fi
}

sync_fod_hash() {
  local block=$1 fod_drv=$2 out_log got
  out_log=$(mktemp "$tmp/fod.XXXXXX")
  if nix build --no-link "${fod_drv}^out" > "$out_log" 2>&1; then
    echo "${block}: unchanged"
    return 0
  fi
  got=$(sed -n 's/^[[:space:]]*got:[[:space:]]*\(sha256-[A-Za-z0-9+/=]*\).*/\1/p' "$out_log" | head -n1)
  if [ -z "$got" ]; then
    cat "$out_log" >&2
    return 1
  fi
  replace_block_field openwrt/kn-1012.nix "$block" downloadsHash "$got"
  echo "${block}: ${got}"
}

base_build_drv() {
  local img_drv
  img_drv=$(nix eval --no-write-lock-file --raw '.#packages.x86_64-linux.kn-1012.drvPath')
  nix-store -q --references "$img_drv" | grep 'openwrt-build-' | head -n1
}

update_sources_metadata

bdrv=$(base_build_drv)
if ! nix build --no-link --max-jobs 0 "${bdrv}^out" > /dev/null 2>&1; then
  base_dl_drv=$(nix-store -q --references "$bdrv" | grep 'openwrt-downloads-' | head -n1)
  sync_fod_hash openwrt "$base_dl_drv"
  bdrv=$(base_build_drv)
  base_out=$(nix build -L --no-link --print-out-paths "${bdrv}^out")
  if [ -n "${CACHIX_AUTH_TOKEN:-}" ]; then
    cachix push elxreno "$base_out"
  fi
else
  echo "openwrt: cached"
fi

for entry in regdb:regdbPkgs wifi:wifiPkgs core:corePkgs metrics:metricsPkgs go:goPkgs; do
  bucket=${entry%%:*}
  block=${entry##*:}
  attr=".#packages.x86_64-linux.kn-1012-${bucket}-pkgs"
  if nix build --no-link --max-jobs 0 "${attr}^out" > /dev/null 2>&1; then
    echo "${block}: cached"
    continue
  fi
  pkg_drv=$(nix eval --no-write-lock-file --raw "${attr}.drvPath")
  sdk_dl_drv=$(nix-store -q --references "$pkg_drv" | grep 'openwrt-sdk-downloads-' | head -n1)
  sync_fod_hash "$block" "$sdk_dl_drv"
done
