{ pkgs }:
let
  rev = "d42f826bd1ce7fe40fb350dc3fd5610ac3031da6";

  # https://github.com/openwrt/openwrt/pull/26930
  pr26930 =
    map
      (
        { sha, hash }:
        pkgs.fetchpatch {
          name = "pr26930-${builtins.substring 0 12 sha}.patch";
          url = "https://github.com/openwrt/openwrt/commit/${sha}.patch";
          inherit hash;
        }
      )
      [
        {
          sha = "ad1549b5cf3291377b53a5ef9d3e27843617dd84";
          hash = "sha256-FEPDJzdCnrd5Qi5lwDl4XNjiR5CpQvu5OolGeTQ7Wt0=";
        }
        {
          sha = "f6db012339e4d697d3e38c4937a1fe799fbabb97";
          hash = "sha256-CW2jFtOwEBphHKYJhR0+/IWCCJYM/amX0B22hy+x4AU=";
        }
        {
          sha = "c8ce535997801b622daf86ebf16f739793225cc2";
          hash = "sha256-9oU7xT+hyoOlzYTlXdayOFXqHDK3FEGdZVHlHodbbG4=";
        }
        {
          sha = "26d6c9447fc28e0ba4eb7de92d17e5e42e29780e";
          hash = "sha256-CP7odpqu8wyIqBgqWyUzibXkWT4GveeyCunOFv4eVTY=";
        }
        {
          sha = "dd33d1fca1a04d1c5dd5a58b783bccc2a2b60b25";
          hash = "sha256-yn5yyKf3Ci1G+F9MG4kTC8wTm6r7RMdh26lLBE9fBtw=";
        }
        {
          sha = "0c77d833baa426cd4e685618e0b96d3bbd8316ba";
          hash = "sha256-PVzr/vfLYg3C/5nw9Ug2h2Fmxe5tn0EEBQzbLhOAIeQ=";
        }
        {
          sha = "57c811405829d78208f96ccd8a97b5674346dd86";
          hash = "sha256-WMGuvd5Y3ZSrxWeObEptMlghDvOdA/jPhjpKOK/mErQ=";
        }
      ];

  feedSpecs = {
    packages = {
      url = "https://git.openwrt.org/feed/packages.git";
      rev = "7a1dc99a2ab61bd29b9f9e9a9204f923d619d23e";
      hash = "sha256-+8LIoz8jPBaWNLj5sWpw9S1L1QYaZODKa0uNBEem7tU=";
    };
    luci = {
      url = "https://git.openwrt.org/project/luci.git";
      rev = "a8a8666e904e112cb9300e825948ad9010a4c04b";
      hash = "sha256-l/chzoKC58mo2nXu2uscAqvb3HOefS3x/3Y7w6SCqaU=";
    };
    routing = {
      url = "https://git.openwrt.org/feed/routing.git";
      rev = "519acc39b13a55272937b13dee6c837c9dba1a8d";
      hash = "sha256-e8Jp3/cLZ+aviyFkne5278s9RxFCkrBItbgof859RKo=";
    };
    telephony = {
      url = "https://git.openwrt.org/feed/telephony.git";
      rev = "06feffc2c154993f555b43756ef7db6dd7e58225";
      hash = "sha256-xWI2W51JbXZme3np5AEPAHwJofXiF1blpvxJHjPCVlw=";
    };
  };

  feeds = builtins.mapAttrs (
    repo: spec:
    pkgs.fetchFromGitHub {
      owner = "openwrt";
      inherit repo;
      inherit (spec) rev hash;
    }
  ) feedSpecs;

  pinnedFeeds = pkgs.writeText "feeds.conf.default" (
    pkgs.lib.concatStringsSep "\n" (
      pkgs.lib.mapAttrsToList (name: spec: "src-git ${name} ${spec.url}^${spec.rev}") feedSpecs
    )
    + "\n"
  );
in
{
  inherit rev feeds;
  version = "snapshot-2026-12-27";

  src = pkgs.applyPatches {
    name = "openwrt-${builtins.substring 0 10 rev}-patched";
    src = pkgs.fetchFromGitHub {
      owner = "openwrt";
      repo = "openwrt";
      inherit rev;
      hash = "sha256-cAJV7/Jhyc4MFDrjjCTeBP+p+hTYBuZWJ6i79YxBWKs=";
    };
    patches = pr26930;
    postPatch = ''
      cp ${pinnedFeeds} feeds.conf.default
      printf '%s\n' 'r39824-d42f826bd1' > version
      printf '%s\n' '1798403491' > version.date
    '';
  };

  stockRecovery = pkgs.fetchurl {
    url = "https://osvault.keenetic.net/KN-1012/5.02/KN-1012_draft_5.02.C.1.0-1.bin";
    hash = "sha256-9Szc8k4kjC1Rm0ON/tvS82feOoUZlgUo5vXnSjW10GA=";
  };
}
