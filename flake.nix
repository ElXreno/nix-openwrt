{
  description = "Reproducible OpenWrt firmware builds for Keenetic Giga (KN-1012)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nix-openwrt = {
      url = "github:ayles/nix-openwrt";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      nix-openwrt,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      kn1012 = import ./openwrt/kn-1012.nix { inherit pkgs nix-openwrt; };

      flashKn1012 = pkgs.writeShellApplication {
        name = "flash-kn-1012";
        runtimeInputs = [ pkgs.dnsmasq ];
        text = ''
          mode="openwrt"
          if [ "''${1:-}" = "--stock" ]; then
            mode="stock"
            shift
          fi
          iface="''${1:-}"
          if [ -z "$iface" ]; then
            echo "usage: flash-kn-1012 [--stock] <eth-interface>" >&2
            exit 1
          fi
          tmp=$(mktemp -d)
          trap 'rm -rf "$tmp"' EXIT
          if [ "$mode" = "stock" ]; then
            ln -s "${kn1012.tftp}/KN-1012_stock_5.02.C.1.0-1.bin" "$tmp/KN-1012_recovery.bin"
          else
            ln -s "${kn1012.tftp}/KN-1012_recovery.bin" "$tmp/KN-1012_recovery.bin"
          fi
          echo "Serving $mode recovery image on $iface (set host IP to 192.168.1.2/24, hold Reset ~10s)"
          exec dnsmasq --no-daemon --port=0 --enable-tftp --tftp-root="$tmp" --interface="$iface" --bind-interfaces --log-facility=-
        '';
      };
    in
    {
      lib.kn-1012 = {
        inherit (kn1012) openwrt imagePackages sources;
      };

      packages.${system} = {
        default = kn1012.image;
        kn-1012 = kn1012.image;
        kn-1012-tftp = kn1012.tftp;
        kn-1012-stock = kn1012.sources.stockRecovery;
        kn-1012-flash = flashKn1012;
        kn-1012-regdb-pkgs = kn1012.regdbPkgs;
        kn-1012-miniupnpd-pkgs = kn1012.miniupnpdPkgs;
        kn-1012-wifi-pkgs = kn1012.wifiPkgs;
        kn-1012-core-pkgs = kn1012.corePkgs;
        kn-1012-metrics-pkgs = kn1012.metricsPkgs;
        kn-1012-go-pkgs = kn1012.goPkgs;
      };

      apps.${system} = {
        flash-kn-1012 = {
          type = "app";
          program = "${flashKn1012}/bin/flash-kn-1012";
          meta.description = "Serve KN-1012 OpenWrt or stock KeeneticOS recovery image over TFTP";
        };
      };

      checks.${system} = {
        kn-1012 = kn1012.image;
      };

      formatter.${system} = pkgs.nixfmt;

      devShells.${system}.default = pkgs.mkShell {
        packages = [
          pkgs.dnsmasq
          pkgs.nixfmt
          pkgs.quilt
          pkgs.git
        ];
      };
    };
}
