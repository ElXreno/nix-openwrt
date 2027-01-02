{ pkgs }:
let
  inherit (pkgs) lib;
  sources = import ./sources.nix { inherit pkgs; };

  commonToolchainLines = ''
    CONFIG_TARGET_mediatek=y
    CONFIG_TARGET_mediatek_filogic=y
    CONFIG_DEVEL=y
    CONFIG_IB=y
    CONFIG_SDK=y
    CONFIG_BPF_TOOLCHAIN_HOST=y
    CONFIG_BPF_TOOLCHAIN_HOST_PATH=""
    CONFIG_TOOLCHAINOPTS=y
    CONFIG_RUST_TOOLCHAINOPTS=y
    CONFIG_RUST_TOOLCHAIN_NONE=y
    # CONFIG_GDB is not set
    # CONFIG_AUTOREBUILD is not set
  '';

  toolchainConfig = pkgs.writeText "kn-1012-toolchain.config" commonToolchainLines;

  baseConfig = pkgs.writeText "kn-1012-base.config" ''
    ${commonToolchainLines}
    CONFIG_TARGET_mediatek_filogic_DEVICE_keenetic_kn-1012=y
    CONFIG_DROPBEAR_ECC_521=y
    CONFIG_DROPBEAR_MLKEM768=y
    # CONFIG_DROPBEAR_SMALL_CODE is not set
    CONFIG_PACKAGE_kmod-pppoe=m
    CONFIG_PACKAGE_kmod-wireguard=m
    CONFIG_PACKAGE_kmod-sched-core=m
    CONFIG_PACKAGE_kmod-sched-cake=m
    CONFIG_PACKAGE_kmod-sched-flower=m
    CONFIG_PACKAGE_kmod-sched-bpf=m
    CONFIG_PACKAGE_kmod-sched-act-vlan=m
    CONFIG_PACKAGE_kmod-ifb=m
    CONFIG_PACKAGE_kmod-tun=m
    CONFIG_PACKAGE_kmod-nf-conntrack-netlink=m
    CONFIG_PACKAGE_kmod-i2c-dev=m
    CONFIG_PACKAGE_libatomic=m
    CONFIG_PACKAGE_libpthread=m
    CONFIG_PACKAGE_librt=m
  '';

  regdbFeed = pkgs.runCommand "wireless-regdb-by-feed" { } ''
    mkdir -p "$out/firmware"
    cp -r "${sources.src}/package/firmware/wireless-regdb" "$out/firmware/wireless-regdb"
    chmod -R u+w "$out/firmware/wireless-regdb"
    sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=99/' "$out/firmware/wireless-regdb/Makefile"
    cp "${../patches/wireless-regdb/900-by-23dbm.patch}" "$out/firmware/wireless-regdb/patches/900-by-23dbm.patch"
  '';

  miniupnpdFeed = pkgs.runCommand "miniupnpd-2.3.14-feed" { } ''
    mkdir -p "$out/net"
    cp -r "${sources.feeds.packages}/net/miniupnpd" "$out/net/miniupnpd"
    chmod -R u+w "$out/net/miniupnpd"
    sed -i \
      -e 's/^PKG_VERSION:=.*/PKG_VERSION:=2.3.14/' \
      -e 's/^PKG_RELEASE:=.*/PKG_RELEASE:=99/' \
      -e 's/^PKG_HASH:=.*/PKG_HASH:=8f17c6a4ac9044dd50c7e37b402d8bcebeba00e6097bfa7912de0148b2f2d7de/' \
      "$out/net/miniupnpd/Makefile"
  '';

  imagePackages = [
    "-dnsmasq"
    "-wpad-basic-mbedtls"
    "wireless-regdb"
    "bridger"
    "wpad-mbedtls"
    "hostapd-utils"
    "usteer"
    "luci-app-usteer"
    "dnsmasq-full"
    "luci"
    "luci-ssl"
    "luci-proto-wireguard"
    "luci-app-firewall"
    "ppp-mod-pppoe"
    "wireguard-tools"
    "ip-full"
    "https-dns-proxy"
    "luci-app-https-dns-proxy"
    "pbr"
    "luci-app-pbr"
    "sqm-scripts"
    "luci-app-sqm"
    "adblock-fast"
    "luci-app-adblock-fast"
    "gawk"
    "grep"
    "sed"
    "coreutils-sort"
    "ethtool-full"
    "i2c-tools"
    "tcpdump-mini"
    "iperf3"
    "htop"
    "irqbalance"
    "miniupnpd-nftables"
    "luci-app-upnp"
    "nlbwmon"
    "luci-app-nlbwmon"
    "watchcat"
    "luci-app-watchcat"
    "etherwake"
    "luci-app-wol"
    "curl"
    "prometheus-node-exporter-ucode"
    "prometheus-node-exporter-ucode-dnsmasq"
    "prometheus-node-exporter-ucode-hwmon"
    "prometheus-node-exporter-ucode-nat_traffic"
    "prometheus-node-exporter-ucode-netstat"
    "prometheus-node-exporter-ucode-openwrt"
    "prometheus-node-exporter-ucode-thermal"
    "prometheus-node-exporter-ucode-uci_dhcp_host"
    "prometheus-node-exporter-ucode-watchdog"
    "prometheus-node-exporter-ucode-wifi"
    "prometheus-node-exporter-ucode-wireguard"
    "tailscale"
    "luci-app-tailscale-community"
  ];

  openwrt = import ../lib/openwrt.nix {
    inherit pkgs toolchainConfig baseConfig;
    inherit (sources) src version feeds;
    target = "mediatek";
    subtarget = "filogic";
    profile = "keenetic_kn-1012";
    customFeeds = {
      regdb = regdbFeed;
      miniupnpd = miniupnpdFeed;
    };
    extraBuildInputs = [
      pkgs.llvmPackages.clang-unwrapped
      pkgs.llvmPackages.llvm
      pkgs.bc
    ];
    extraBaseTargets = [
      "package/kernel/bpf-headers/compile"
    ];
    excludePackages = [
      "boot/arm-trusted-firmware-mediatek"
    ];
    patches = {
      "target/linux/generic/pending-6.18/758-net-sfp-add-quirk-for-ODI-DFP-34X.patch" =
        ../patches/kernel/758-net-sfp-add-quirk-for-ODI-DFP-34X.patch;
      "target/linux/mediatek/patches-6.18/999-net-ethernet-mtk_ppe_offload-keep-pppoe-push-in-software.patch" =
        ../patches/kernel/999-net-ethernet-mtk_ppe_offload-keep-pppoe-push-in-software.patch;
    };
    sdkPatches = [
      ../patches/sdk/gettext-full-incjson-c.patch
    ];
    packages = imagePackages;
    sdkExtraConfig = ''
      CONFIG_PACKAGE_dnsmasq=m
      CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="/usr/share/go"
      # CONFIG_GOLANG_BUILD_BOOTSTRAP is not set
    '';
    lockFile = ./lock.json;
    overrides = {
      "feeds/packages/tailscale" = {
        goModHash = "sha256-xwSF8/l5/lLR1BESuAcLSOcpsVgzHWegn30o8Q3FzLQ=";
      };
      "feeds/packages/usteer" = {
        patches = [
          # https://github.com/openwrt/usteer/pull/28
          (pkgs.fetchpatch {
            name = "010-ubus-accept-band-steering-signal-threshold.patch";
            url = "https://github.com/openwrt/usteer/commit/ae3ccc7c51ed6d54ab50f9bde38d53b3931e896a.patch";
            hash = "sha256-nmsrw8JFyqZcHj37ItOSPAtDcfG06trvYKMXM/YGMgs=";
          })
        ];
      };
      "feeds/regdb/wireless-regdb" = {
        patches = [
          ../patches/wireless-regdb/901-by-no-dfs-unii2a.patch
        ];
      };
      "feeds/packages/adblock-fast" = {
        dirPatches = [
          ../patches/adblock-fast/010-keep-compressed-cache.patch
        ];
      };
    };
  };

  image = openwrt.mkImage { };

  tftp = pkgs.runCommand "kn-1012-tftp" { } ''
    mkdir -p "$out"
    cp "${image}"/openwrt-mediatek-filogic-keenetic_kn-1012-squashfs-factory.bin "$out/KN-1012_recovery.bin"
    cp "${image}"/openwrt-mediatek-filogic-keenetic_kn-1012-squashfs-sysupgrade.bin "$out/KN-1012_openwrt_sysupgrade.bin"
    cp "${sources.stockRecovery}" "$out/KN-1012_stock_5.02.C.1.0-1.bin"
    cp "${image}/sha256sums" "$out/sha256sums"
  '';
in
{
  inherit
    openwrt
    image
    tftp
    imagePackages
    sources
    ;
}
