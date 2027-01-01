{
  pkgs,
  nix-openwrt,
}:
let
  sources = import ./sources.nix { inherit pkgs; };

  baseConfig = pkgs.writeText "kn-1012-base.config" ''
    CONFIG_TARGET_mediatek=y
    CONFIG_TARGET_mediatek_filogic=y
    CONFIG_TARGET_mediatek_filogic_DEVICE_keenetic_kn-1012=y
    CONFIG_IB=y
    CONFIG_SDK=y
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
    CONFIG_PACKAGE_bridger=m
    ${pkgs.lib.concatMapStringsSep "\n" (v: "# CONFIG_PACKAGE_trusted-firmware-a-${v} is not set") [
      "mt7981-ram-ddr3"
      "mt7981-ram-ddr4"
      "mt7986-ram-ddr3"
      "mt7986-ram-ddr4"
      "mt7987-ram-comb"
      "mt7988-ram-comb"
      "mt7988-ram-ddr4"
    ]}
  '';

  openwrt = nix-openwrt.lib.build {
    inherit pkgs;
    stdenv = pkgs.gcc14Stdenv;
    inherit (sources) src version;
    config = baseConfig;
    target = "mediatek";
    subtarget = "filogic";
    profile = "keenetic_kn-1012";
    downloadsHash = "sha256-kvKL+Hc3DiU2C0KhsERNr3c8sV9PN0Tjphr4Vmg5OHc=";
    extraBuildInputs = [
      pkgs.llvmPackages.clang-unwrapped
      pkgs.llvmPackages.llvm
      pkgs.bc
    ];
    patches = {
      "target/linux/generic/pending-6.18/758-net-sfp-add-quirk-for-ODI-DFP-34X.patch" =
        ../patches/kernel/758-net-sfp-add-quirk-for-ODI-DFP-34X.patch;
      "target/linux/mediatek/patches-6.18/999-net-ethernet-mtk_ppe_offload-keep-pppoe-push-in-software.patch" =
        ../patches/kernel/999-net-ethernet-mtk_ppe_offload-keep-pppoe-push-in-software.patch;
    };
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
      CONFIG_BPF_TOOLCHAIN_HOST=y
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
    '';
  };

  wifiPackages = [
    "wpad-mbedtls"
    "hostapd-utils"
    "usteer"
    "luci-app-usteer"
  ];

  corePackages = [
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
  ];

  metricsPackages = [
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
  ];

  goPackages = [
    "tailscale"
    "luci-app-tailscale-community"
  ];

  nl80211Patch =
    pkgs.runCommand "openwrt-sdk-nl80211.patch"
      {
        nativeBuildInputs = [
          pkgs.zstd
          pkgs.patch
          pkgs.diffutils
        ];
      }
      ''
        tar -I zstd -xf "${sources.backports}"
        for d in build subsys ath ath5k ath9k ath10k ath11k ath12k rt2x00 mt7601u mwl brcm rtl; do
          dir="${sources.src}/package/kernel/mac80211/patches/$d"
          [ -d "$dir" ] && sh "${sources.src}/scripts/patch-kernel.sh" backports-7.2 "$dir"
        done
        set +e
        diff -u \
          --label /dev/null \
          --label b/staging_dir/target-aarch64_cortex-a53_musl/usr/include/mac80211/uapi/linux/nl80211.h \
          /dev/null backports-7.2/include/uapi/linux/nl80211.h > "$out"
        rc=$?
        set -e
        [ "$rc" -eq 1 ]
      '';

  wifiPkgs = openwrt.mkPackages {
    packages = wifiPackages;
    downloadsHash = "sha256-bAW2iU+S8M9kkF/OkJmgjMUGkkMRnklDkfK1Fc1XQH8=";
    patches = [
      nl80211Patch
    ];
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
    '';
  };

  corePkgs = openwrt.mkPackages {
    packages = corePackages;
    downloadsHash = "sha256-sWIeRut5+QscWqdyTHlMDTXqsksK20vOK9ikbUf+8hM=";
    patches = [
      ../patches/sdk/gettext-full-incjson-c.patch
    ];
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
    '';
  };

  metricsPkgs = openwrt.mkPackages {
    packages = metricsPackages;
    downloadsHash = "sha256-im3KGAcAhkycMGggXavIgs4l6UAylXR9sxkZkD1mBaY=";
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
      CONFIG_PACKAGE_dnsmasq=m
    '';
  };

  goPkgs = openwrt.mkPackages {
    packages = goPackages;
    downloadsHash = "sha256-XcwKM1D2U9hGByXjSyLt+NHwTxsyPZVr07EtSTl6Ryc=";
    extraBuildInputs = [ pkgs.go ];
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
      CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="${pkgs.go}/share/go"
    '';
  };

  regdbFeed = pkgs.runCommand "wireless-regdb-by-feed" { } ''
    mkdir -p "$out/firmware"
    cp -r "${sources.src}/package/firmware/wireless-regdb" "$out/firmware/wireless-regdb"
    chmod -R u+w "$out/firmware/wireless-regdb"
    sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=99/' "$out/firmware/wireless-regdb/Makefile"
    cp "${../patches/wireless-regdb/900-by-23dbm.patch}" "$out/firmware/wireless-regdb/patches/900-by-23dbm.patch"
  '';

  regdbPkgs = openwrt.mkPackages {
    packages = [ "wireless-regdb" ];
    downloadsHash = "sha256-L/Z7+eYKGKzDYoEeS+rwlm6jS931cmYds3XVgF/DPtA=";
    feed = {
      name = "regdb";
      src = regdbFeed;
    };
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
    '';
  };

  miniupnpdFeed = pkgs.runCommand "miniupnpd-2.3.14-feed" { } ''
    mkdir -p "$out/net"
    cp -r "${sources.miniupnpdPackage}/net/miniupnpd" "$out/net/miniupnpd"
    chmod -R u+w "$out/net/miniupnpd"
    sed -i \
      -e 's/^PKG_VERSION:=.*/PKG_VERSION:=2.3.14/' \
      -e 's/^PKG_RELEASE:=.*/PKG_RELEASE:=99/' \
      -e 's/^PKG_HASH:=.*/PKG_HASH:=8f17c6a4ac9044dd50c7e37b402d8bcebeba00e6097bfa7912de0148b2f2d7de/' \
      "$out/net/miniupnpd/Makefile"
  '';

  miniupnpdPkgs = openwrt.mkPackages {
    packages = [ "miniupnpd-nftables" ];
    downloadsHash = "sha256-4B5gN6aPEWn7Cv4sSfwweudXkzngFKS9meY87Mv8eC0=";
    feed = {
      name = "miniupnpd";
      src = miniupnpdFeed;
    };
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
    '';
  };

  imagePackages = [
    "-dnsmasq"
    "-wpad-basic-mbedtls"
    "wireless-regdb"
    "bridger"
  ]
  ++ wifiPackages
  ++ corePackages
  ++ metricsPackages
  ++ goPackages;

  image = openwrt.mkImage {
    packages = imagePackages;
    extraPackages = [
      regdbPkgs
      miniupnpdPkgs
      wifiPkgs
      corePkgs
      metricsPkgs
      goPkgs
    ];
  };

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
    regdbPkgs
    miniupnpdPkgs
    wifiPkgs
    corePkgs
    metricsPkgs
    goPkgs
    image
    tftp
    imagePackages
    sources
    ;
}
