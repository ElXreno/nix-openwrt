# nix-openwrt

Reproducible from-source OpenWrt firmware builds for Keenetic Giga (KN-1012) built with Nix (`ayles/nix-openwrt`).

## Layout

- `openwrt/sources.nix`: pinned OpenWrt commit, pinned feed commits (`feeds.conf.default`), upstream `fetchpatch` series (`openwrt/openwrt#26930` EN8811H 2.5G copper chainloader), and stock KeeneticOS recovery image for TFTP rollback.
- `openwrt/kn-1012.nix`: KN-1012 target config, package set, kernel patch injection, ImageBuilder assembly (`mkImage`), and TFTP bundle.
- `patches/kernel/`: local git-generated kernel patches (`758-net-sfp-add-quirk-for-ODI-DFP-34X.patch` for 2.5G SFP ODI DFP-34X-2C2/2C3 GPON sticks).

## Commands

```bash
# Build OpenWrt factory + sysupgrade images
nix build .#kn-1012

# Build TFTP bundle (OpenWrt factory + sysupgrade + stock KeeneticOS rollback)
nix build .#kn-1012-tftp

# Serve OpenWrt recovery over TFTP (host IP 192.168.1.2/24, hold Reset ~10s)
nix run .#flash-kn-1012 -- <eth-iface>

# Serve stock KeeneticOS 5.02.C.1.0-1 recovery for rollback
nix run .#flash-kn-1012 -- --stock <eth-iface>
```

## Patching workflow

- **New kernel/OpenWrt patch (file in tree):** drop the git-generated patch under `patches/` and wire it in `openwrt/kn-1012.nix` (`patches = { "target/linux/generic/pending-6.18/..." = ../patches/...; }`). Because `downloads` is a FOD, adding a kernel patch does not re-download sources; `fullBuild` compiles offline and caches the new ImageBuilder + SDK.
- **Upstream PR / commit:** add `pkgs.fetchpatch` with the immutable `https://github.com/openwrt/openwrt/commit/<sha>.patch` URL to `openwrt/sources.nix`.
- **Adding a package from already-compiled feeds:** add it to `imagePackages` in `openwrt/kn-1012.nix` (if already `=m` in `baseConfig`, only `mkImage` runs in seconds; otherwise enable `=m`, set `downloadsHash = pkgs.lib.fakeHash`, get the new hash, and rebuild).
- **Bumping OpenWrt / feeds:** Renovate opens a grouped weekly PR for `openwrt/sources.nix` (`openwrt/openwrt` and the 4 feeds), `flake.lock`, and GitHub Actions. `.github/workflows/update-hashes.yml` runs `.github/scripts/update-hashes.sh` on `renovate/**` (and `workflow_dispatch`) to refresh `src.hash`, `version`/`version.date`, `backports`, and the six `downloadsHash` values, then runs `check.yml`.

## CI and caching

- `.github/workflows/check.yml` builds in stages (`lint` -> `base` -> parallel `packages` matrix -> `image`) and uploads `factory.bin`, `sysupgrade.bin`, and `sha256sums` as a workflow artifact.
- `Mic92/hestia` caches intermediate builds and `openwrt-(sdk-)?downloads-*` in GitHub Actions cache with content-defined chunk deduplication (`upstream-cache-filter: true`); `.github/workflows/cache-gc.yml` trims it daily.
- Built outputs (`openwrt-build`, the five package buckets, and `kn-1012`) are pushed to Cachix `elxreno` when `CACHIX_AUTH_TOKEN` is set; download FODs stay out of Cachix.

## Customizing from another flake

Import this flake and use `lib.kn-1012.openwrt.mkImage { packages = ...; files = ...; }` to assemble custom images from the cached ImageBuilder without rebuilding the toolchain or kernel.
