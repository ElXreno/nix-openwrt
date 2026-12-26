{ pkgs }:
let
  rev = "1e7005674ee9c266bdf60dc05e3ecbd083845e27";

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

  pinnedFeeds = pkgs.writeText "feeds.conf.default" ''
    src-git packages https://git.openwrt.org/feed/packages.git^5807154b1215d46084f94a30aed4d8453b81112c
    src-git luci https://git.openwrt.org/project/luci.git^28ad5ea43adf49915dfa33cd6c1722421c9addfc
    src-git routing https://git.openwrt.org/feed/routing.git^519acc39b13a55272937b13dee6c837c9dba1a8d
    src-git telephony https://git.openwrt.org/feed/telephony.git^06feffc2c154993f555b43756ef7db6dd7e58225
  '';
in
{
  inherit rev;
  version = "snapshot-2026-12-16";

  src = pkgs.applyPatches {
    name = "openwrt-${builtins.substring 0 10 rev}-patched";
    src = pkgs.fetchFromGitHub {
      owner = "openwrt";
      repo = "openwrt";
      inherit rev;
      hash = "sha256-YFX9UNgeRtAGeB9QA2lzu+BRu7JYw5MtLvw9OgC/yG0=";
    };
    patches = pr26930;
    postPatch = ''
      cp ${pinnedFeeds} feeds.conf.default
      printf '%s\n' 'r39430-627e6a5607' > version
      printf '%s\n' '1797402723' > version.date
    '';
  };

  backports = pkgs.fetchurl {
    url = "https://github.com/openwrt/backports/releases/download/backports-v7.2/backports-7.2.tar.zst";
    hash = "sha256-bsdqTLCYi1OCsvxQU2EKVq2pC472paTygHzUM7rblFQ=";
  };

  stockRecovery = pkgs.fetchurl {
    url = "https://osvault.keenetic.net/KN-1012/5.02/KN-1012_draft_5.02.C.1.0-1.bin";
    hash = "sha256-9Szc8k4kjC1Rm0ON/tvS82feOoUZlgUo5vXnSjW10GA=";
  };
}
