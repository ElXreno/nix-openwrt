{
  description = "Reproducible OpenWrt firmware builds for Keenetic Giga (KN-1012)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      kn1012 = import ./openwrt/kn-1012.nix { inherit pkgs; };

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
        kn-1012-toolchain = kn1012.openwrt.toolchain;
        kn-1012-base = kn1012.openwrt.base;
        kn-1012-sdk-metadata = kn1012.openwrt.sdkMetadata;
        kn-1012-pkgs = kn1012.openwrt.allPackagesBundle;
        kn-1012-gen-lock = kn1012.openwrt.genLock;
      };

      apps.${system} = {
        flash-kn-1012 = {
          type = "app";
          program = "${flashKn1012}/bin/flash-kn-1012";
          meta.description = "Serve KN-1012 OpenWrt or stock KeeneticOS recovery image over TFTP";
        };
        gen-lock = {
          type = "app";
          program = "${kn1012.openwrt.genLock}/bin/openwrt-gen-lock";
          meta.description = "Generate openwrt/lock.json from OpenWrt Makefiles";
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
