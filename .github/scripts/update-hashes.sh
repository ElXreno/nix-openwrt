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

replace_feed_hash() {
  local file=$1 feed=$2 new_hash=$3
  awk -v feed="$feed" -v new_hash="$new_hash" '
    $0 ~ "^    " feed " = \\{" { in_block = 1 }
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

replace_override_field() {
  local file=$1 node=$2 field=$3 new_val=$4
  awk -v node="$node" -v field="$field" -v new_val="$new_val" '
    index($0, "\"" node "\" = {") { in_block = 1 }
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
  local rev cur_short rcount ts day prefetch src_hash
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
  replace_github_src_hash openwrt/sources.nix "$src_hash"
  echo "sources.nix: r${rcount}-${rev:0:10} (${day}, ${ts}) ${src_hash}"
}

update_feed_hashes() {
  local feed rev cur_hash prefetch new_hash
  for feed in packages luci routing telephony; do
    rev=$(awk -v f="$feed" '
      $0 ~ "^    " f " = \\{" { in_b = 1 }
      in_b && /rev = "/ { gsub(/^.*rev = "|";.*$/, ""); print; exit }
    ' openwrt/sources.nix)
    cur_hash=$(awk -v f="$feed" '
      $0 ~ "^    " f " = \\{" { in_b = 1 }
      in_b && /hash = "/ { gsub(/^.*hash = "|";.*$/, ""); print; exit }
    ' openwrt/sources.nix)
    if [ -z "$rev" ]; then
      echo "Could not read rev for feed ${feed}" >&2
      exit 1
    fi
    prefetch=$(nix store prefetch-file --unpack --json \
      "https://github.com/openwrt/${feed}/archive/${rev}.tar.gz")
    new_hash=$(jq -er '.hash' <<< "$prefetch")
    if [ "$new_hash" != "$cur_hash" ]; then
      replace_feed_hash openwrt/sources.nix "$feed" "$new_hash"
      echo "feed ${feed}: ${new_hash}"
    else
      echo "feed ${feed}: unchanged"
    fi
  done
}

sync_go_mod_hashes() {
  local node drv out_log got
  mapfile -t go_nodes < <(jq -r '.packages | to_entries[] | select(.value.isGo) | .key' openwrt/lock.json)
  for node in "${go_nodes[@]}"; do
    drv=$(nix eval --no-write-lock-file --raw ".#lib.kn-1012.openwrt.packageDrvs.\"${node}\".goVendor.drvPath")
    out_log=$(mktemp "$tmp/gomod.XXXXXX")
    if nix build --no-link "${drv}^out" > "$out_log" 2>&1; then
      echo "goModHash ${node}: unchanged"
      continue
    fi
    got=$(sed -n 's/^[[:space:]]*got:[[:space:]]*\(sha256-[A-Za-z0-9+/=]*\).*/\1/p' "$out_log" | head -n1)
    if [ -z "$got" ]; then
      cat "$out_log" >&2
      return 1
    fi
    replace_override_field openwrt/kn-1012.nix "$node" goModHash "$got"
    echo "goModHash ${node}: ${got}"
  done
}

update_sources_metadata
update_feed_hashes
nix run --no-write-lock-file .#gen-lock -- openwrt/lock.json
sync_go_mod_hashes
