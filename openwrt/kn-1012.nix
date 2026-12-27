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
    CONFIG_PACKAGE_kmod-sched-cake=m
    CONFIG_PACKAGE_kmod-ifb=m
    CONFIG_PACKAGE_kmod-tun=m
    CONFIG_PACKAGE_kmod-nf-conntrack-netlink=m
    CONFIG_PACKAGE_kmod-i2c-dev=m
  '';

  openwrt = nix-openwrt.lib.build {
    inherit pkgs;
    stdenv = pkgs.gcc14Stdenv;
    inherit (sources) src version;
    config = baseConfig;
    target = "mediatek";
    subtarget = "filogic";
    profile = "keenetic_kn-1012";
    downloadsHash = "sha256-N0d2NYO2yTr+GIP4LzVyGjai9VGPI7FaBB2rjySr6sc=";
    patches = {
      "target/linux/generic/pending-6.18/758-net-sfp-add-quirk-for-ODI-DFP-34X.patch" =
        ../patches/kernel/758-net-sfp-add-quirk-for-ODI-DFP-34X.patch;
    };
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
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
    "crowdsec-firewall-bouncer"
    "luci-app-crowdsec-firewall-bouncer"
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
    downloadsHash = "sha256-ohSAPyS9bgdWoD0tCw8xiGTfmLAT8xPvpSi9KENrVT8=";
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
    downloadsHash = "sha256-n+R2IGeQvTfNrWtNYRbXCl4uX8TGsPke4w4LNUCdIb0=";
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
    downloadsHash = "sha256-xxv24mqeHIQ3PzlIe6nfs/ijMDwN/KrIdPgglqpakdE=";
    extraConfig = ''
      CONFIG_DEVEL=y
      # CONFIG_AUTOREBUILD is not set
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
      CONFIG_PACKAGE_dnsmasq=m
    '';
  };

  goPkgs = openwrt.mkPackages {
    packages = goPackages;
    downloadsHash = "sha256-sNt+XwtV8/PlQPV6BNVIYWVuNlgVsjI9ChyZO9vAKWA=";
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
    downloadsHash = "sha256-8LRv00v7VYWPpSZMLyGpcozi7FueC29lZ3Mv3v7yhuI=";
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

  imagePackages = [
    "-dnsmasq"
    "-wpad-basic-mbedtls"
    "wireless-regdb"
  ]
  ++ wifiPackages
  ++ corePackages
  ++ metricsPackages
  ++ goPackages;

  image = openwrt.mkImage {
    packages = imagePackages;
    extraPackages = [
      regdbPkgs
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
