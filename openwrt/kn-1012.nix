{
  pkgs,
  nix-openwrt,
}:
let
  sources = import ./sources.nix { inherit pkgs; };

  imagePackages = [
    "-dnsmasq"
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
    "ethtool-full"
    "i2c-tools"
    "tcpdump-mini"
    "irqbalance"
    "miniupnpd-nftables"
    "luci-app-upnp"
    "tailscale"
    "ddns-scripts-cloudflare"
    "luci-app-ddns"
  ];

  baseConfig = pkgs.writeText "kn-1012.config" ''
    CONFIG_TARGET_mediatek=y
    CONFIG_TARGET_mediatek_filogic=y
    CONFIG_TARGET_mediatek_filogic_DEVICE_keenetic_kn-1012=y
    CONFIG_IB=y
    CONFIG_SDK=y
    CONFIG_PACKAGE_luci=m
    CONFIG_PACKAGE_luci-ssl=m
    CONFIG_PACKAGE_luci-proto-wireguard=m
    CONFIG_PACKAGE_luci-app-firewall=m
    CONFIG_PACKAGE_ppp-mod-pppoe=m
    CONFIG_PACKAGE_wireguard-tools=m
    CONFIG_PACKAGE_ip-full=m
    # CONFIG_PACKAGE_dnsmasq is not set
    CONFIG_PACKAGE_dnsmasq-full=m
    CONFIG_PACKAGE_https-dns-proxy=m
    CONFIG_PACKAGE_luci-app-https-dns-proxy=m
    CONFIG_PACKAGE_pbr=m
    CONFIG_PACKAGE_luci-app-pbr=m
    CONFIG_PACKAGE_sqm-scripts=m
    CONFIG_PACKAGE_luci-app-sqm=m
    CONFIG_PACKAGE_ethtool-full=m
    CONFIG_PACKAGE_i2c-tools=m
    CONFIG_PACKAGE_tcpdump-mini=m
    CONFIG_PACKAGE_irqbalance=m
    CONFIG_PACKAGE_miniupnpd-nftables=m
    CONFIG_PACKAGE_luci-app-upnp=m
    CONFIG_PACKAGE_tailscale=m
    CONFIG_PACKAGE_ddns-scripts-cloudflare=m
    CONFIG_PACKAGE_luci-app-ddns=m
  '';

  openwrt = nix-openwrt.lib.build {
    inherit pkgs;
    stdenv = pkgs.gcc14Stdenv;
    inherit (sources) src version;
    config = baseConfig;
    target = "mediatek";
    subtarget = "filogic";
    profile = "keenetic_kn-1012";
    downloadsHash = "sha256-L8lSi7hEx+6Y0vyUUCD1fyr/wR/xtptgr2SXOqFyff0=";
    patches = {
      "target/linux/generic/pending-6.18/758-net-sfp-add-quirk-for-ODI-DFP-34X.patch" =
        ../patches/kernel/758-net-sfp-add-quirk-for-ODI-DFP-34X.patch;
    };
    extraConfig = ''
      CONFIG_LOCALMIRROR="https://sources.cdn.openwrt.org"
      CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="${pkgs.go}/share/go"
    '';
    extraBuildInputs = [ pkgs.go ];
  };

  image = openwrt.mkImage {
    packages = imagePackages;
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
    image
    tftp
    imagePackages
    sources
    ;
}
