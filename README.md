# nix-openwrt

Reproducible from-source OpenWrt firmware builds for Keenetic Giga (KN-1012) built with a staged Nix pipeline (`lib/openwrt.nix`).

## Layout

- `lib/openwrt.nix`: staged OpenWrt builder (individual `fetchurl` tarball FODs from `lock.json`, Stage 1 `toolchain`, Stage 2 `base` kernel/kmods/SDK/IB, Stage 3 per-package Nix DAG, Stage 4 ImageBuilder assembly).
- `lib/gen_lock.py`: offline lock generator that hooks OpenWrt's `include/download.mk` and `tmp/.packagedeps` to emit `openwrt/lock.json` with `mirror://` URLs and package dependency edges.
- `openwrt/sources.nix`: pinned OpenWrt commit, `fetchFromGitHub` feeds (`packages`, `luci`, `routing`, `telephony`), upstream `fetchpatch` series (`openwrt/openwrt#26930` EN8811H 2.5G copper chainloader), and stock KeeneticOS recovery image for TFTP rollback.
- `openwrt/kn-1012.nix`: KN-1012 target config, package set, kernel/SDK/regdb/miniupnpd overrides, and TFTP bundle.
- `openwrt/lock.json`: generated per-tarball download manifest and Stage 3 package DAG.
- `patches/`: local kernel, SDK, and wireless-regdb patches.

## Commands

```bash
# Build OpenWrt factory + sysupgrade images
nix build .#kn-1012

# Build individual pipeline stages
nix build .#kn-1012-toolchain
nix build .#kn-1012-base
nix build .#kn-1012-pkgs

# Regenerate openwrt/lock.json offline after changing packages or OpenWrt/feed pins
nix run .#gen-lock

# Build TFTP bundle (OpenWrt factory + sysupgrade + stock KeeneticOS rollback)
nix build .#kn-1012-tftp

# Serve OpenWrt recovery over TFTP (host IP 192.168.1.2/24, hold Reset ~10s)
nix run .#flash-kn-1012 -- <eth-iface>

# Serve stock KeeneticOS 5.02.C.1.0-1 recovery for rollback
nix run .#flash-kn-1012 -- --stock <eth-iface>
```

## Patching workflow

- **New kernel patch:** drop the git-generated patch under `patches/kernel/` and wire it in `openwrt/kn-1012.nix` (`patches`). Stage 1 `toolchain` stays cached; only Stage 2 `base` and downstream stages rebuild.
- **Upstream PR / commit:** add `pkgs.fetchpatch` with the immutable `https://github.com/openwrt/openwrt/commit/<sha>.patch` URL to `openwrt/sources.nix`.
- **Adding a userspace package:** add it to `imagePackages` in `openwrt/kn-1012.nix` and run `nix run .#gen-lock`. `toolchain` and `base` stay cached; only the new package derivation (and any missing deps) and `mkImage` build.
- **Bumping OpenWrt / feeds:** Renovate opens a grouped weekly PR for `openwrt/sources.nix` (`openwrt/openwrt` and the 4 feeds), `flake.lock`, and GitHub Actions. `.github/workflows/update-hashes.yml` runs `.github/scripts/update-hashes.sh` on `renovate/**` (and `workflow_dispatch`) to refresh `src.hash`, feed hashes, `openwrt/lock.json`, and Go module hashes, then runs `check.yml`.

## CI and caching

- `.github/workflows/check.yml` builds in stages (`lint` -> `toolchain` -> `base` -> `packages` -> `image`) and uploads `factory.bin`, `sysupgrade.bin`, and `sha256sums` as a workflow artifact.
- `Mic92/hestia` caches intermediate derivations and per-tarball FODs in GitHub Actions cache (`upstream-cache-filter: true`); `.github/workflows/cache-gc.yml` trims it daily.
- Built outputs (`kn-1012-toolchain`, `kn-1012-base`, `kn-1012-sdk-metadata`, individual Stage 3 packages, `kn-1012-pkgs`, and `kn-1012`) are pushed to Cachix `elxreno` when `CACHIX_AUTH_TOKEN` is set.

## Customizing from another flake

Import this flake and use `lib.kn-1012.openwrt.mkImage { imagePackages = ...; files = ...; }` to assemble custom images from the cached ImageBuilder without rebuilding the toolchain or kernel.
