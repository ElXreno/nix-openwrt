{
  pkgs,
  stdenv ? pkgs.gcc14Stdenv,
  src,
  version ? src.rev,
  feeds,
  customFeeds ? { },
  toolchainConfig,
  baseConfig,
  target,
  subtarget,
  profile,
  patches ? { },
  sdkPatches ? [ ],
  extraBuildInputs ? [ ],
  extraBaseTargets ? [ ],
  excludePackages ? [ ],
  packages ? [ ],
  sdkExtraConfig ? "",
  lockFile,
  overrides ? { },
}:
let
  inherit (pkgs)
    lib
    buildFHSEnv
    runCommand
    writeScript
    writeText
    writeShellApplication
    ;

  nixPatches = {
    "package/system/apk/patches/0020-apk-use-fat-lto-objects.patch" =
      ./patches/apk-fat-lto-objects.patch;
    "tools/fakeroot/patches/900-einval.patch" = ./patches/fakeroot-einval.patch;
  };
  allPatches = nixPatches // patches;
  sdkExtraConfigFile = writeText "openwrt-sdk-extra-config" sdkExtraConfig;

  # workaround for https://github.com/NixOS/nixpkgs/issues/21751
  gccFixWrapper = stdenv.mkDerivation {
    name = "gcc-fix-wrapper";
    dontUnpack = true;
    installPhase = ''
      mkdir -p "$out/bin"
      for i in ${stdenv.cc.cc}/bin/*-gnu-gcc*; do
        ln -s ${stdenv.cc}/bin/gcc "$out/bin/$(basename "$i")"
      done
      for i in ${stdenv.cc.cc}/bin/*-gnu-{g++,c++}*; do
        ln -s ${stdenv.cc}/bin/g++ "$out/bin/$(basename "$i")"
      done
      ln -sf ${stdenv.cc.cc}/bin/{,*-gnu-}gcc-{ar,nm,ranlib} "$out/bin"
    '';
  };

  baseBuildDeps = [
    gccFixWrapper
    stdenv.cc
    pkgs.bash
    pkgs.bison
    pkgs.cacert
    pkgs.cdrtools
    pkgs.curl
    pkgs.file
    pkgs.flex
    pkgs.gawk
    pkgs.gettext
    pkgs.git
    pkgs.ncurses
    pkgs.openssl
    pkgs.perl
    pkgs.pkg-config
    pkgs.swig
    pkgs.unzip
    pkgs.util-linux
    pkgs.wget
    pkgs.which
    pkgs.rsync
    pkgs.zlib
    (pkgs.python3.withPackages (ps: [ ps.setuptools ]))
  ];

  mkFhsWrapper =
    name: deps:
    buildFHSEnv {
      inherit name;
      targetPkgs = _: deps;
      extraOutputsToInstall = [ "dev" ];
      runScript = writeScript "exec-args" ''
        #!${pkgs.bash}/bin/bash
        exec "$@"
      '';
    };

  wrapInFHS =
    wrapper: drv:
    lib.overrideDerivation drv (old: {
      builder = "${wrapper}/bin/${wrapper.name}";
      args = [ old.builder ] ++ old.args;
    });

  toolchainFhsWrapper = mkFhsWrapper "openwrt-tc-fhs-${target}-${subtarget}" baseBuildDeps;
  baseDeps = baseBuildDeps ++ extraBuildInputs;
  baseFhsWrapper = mkFhsWrapper "openwrt-fhs-${target}-${subtarget}" baseDeps;
  bpfDeps = baseBuildDeps ++ [
    pkgs.llvmPackages.clang-unwrapped
    pkgs.llvmPackages.llvm
  ];
  bpfFhsWrapper = mkFhsWrapper "openwrt-bpf-fhs-${target}-${subtarget}" bpfDeps;
  goDeps = baseBuildDeps ++ [ pkgs.go ];
  goFhsWrapper = mkFhsWrapper "openwrt-go-fhs-${target}-${subtarget}" goDeps;

  unsetToolVars = ''
    unset AS AR LD NM OBJCOPY OBJDUMP RANLIB READELF SIZE STRIP STRINGS
  '';

  copyExtraFiles =
    files:
    lib.concatStringsSep "\n" (
      lib.mapAttrsToList (dest: fileSrc: "install -Dm644 ${fileSrc} ${dest}") files
    );

  fetchDownload =
    entry:
    pkgs.fetchurl {
      name = lib.strings.sanitizeDerivationName entry.file;
      inherit (entry) urls sha256;
    };

  mkDlDir =
    name: entries:
    runCommand name { } (
      ''
        mkdir -p "$out"
      ''
      + lib.concatMapStringsSep "\n" (
        e: "ln -s ${lib.escapeShellArg (fetchDownload e)} \"$out\"/${lib.escapeShellArg e.file}"
      ) entries
    );

  linkDlFrom = dirs: ''
    mkdir -p dl
    ${lib.concatMapStringsSep "\n" (d: ''
      for f in "${d}"/*; do
        [ -e "$f" ] && ln -sf "$f" "dl/$(basename "$f")"
      done
    '') dirs}
  '';

  setupFeedLinks = feedMap: ''
    mkdir -p feeds
    : > feeds.conf
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (name: feedSrc: ''
        ln -sfn "${feedSrc}" "feeds/${name}"
        printf 'src-link %s %s/feeds/%s\n' '${name}' "$PWD" '${name}' >> feeds.conf
      '') feedMap
    )}
  '';

  hasLock = builtins.pathExists lockFile;
  lock =
    if hasLock then
      builtins.fromJSON (builtins.readFile lockFile)
    else
      {
        toolchainDownloads = [ ];
        baseDownloads = [ ];
        baseBuiltDirs = [ ];
        packages = { };
      };

  genLock = writeShellApplication {
    name = "openwrt-gen-lock";
    text = ''
      out="''${1:-openwrt/lock.json}"
      mkdir -p "$(dirname "$out")"
      out=$(realpath -m "$out")
      exec "${baseFhsWrapper}/bin/${baseFhsWrapper.name}" python3 "${./gen_lock.py}" \
        --src "${src}" \
        --feeds-json '${builtins.toJSON feeds}' \
        --custom-feeds-json '${builtins.toJSON customFeeds}' \
        --patches-json '${builtins.toJSON allPatches}' \
        --dump-deps-mk "${./dump-deps.mk}" \
        --toolchain-config "${toolchainConfig}" \
        --base-config "${baseConfig}" \
        --extra-base-targets-json '${builtins.toJSON extraBaseTargets}' \
        --exclude-packages-json '${builtins.toJSON excludePackages}' \
        --packages-json '${builtins.toJSON packages}' \
        --sdk-extra-config "${sdkExtraConfigFile}" \
        --out "$out"
    '';
  };

  toolchainDl = mkDlDir "openwrt-tc-dl-${target}-${subtarget}" lock.toolchainDownloads;
  baseDl = mkDlDir "openwrt-base-dl-${target}-${subtarget}" lock.baseDownloads;

  toolchain = wrapInFHS toolchainFhsWrapper (
    stdenv.mkDerivation {
      pname = "openwrt-toolchain-${target}-${subtarget}";
      inherit version src;
      nativeBuildInputs = baseBuildDeps;
      dontConfigure = true;
      dontFixup = true;
      hardeningDisable = [ "all" ];

      postPatch = ''
        ${copyExtraFiles allPatches}
        ${lib.concatMapStringsSep "\n" (p: "rm -rf package/${lib.escapeShellArg p}") excludePackages}
        ${linkDlFrom [ toolchainDl ]}
      '';

      buildPhase = ''
        ${unsetToolVars}
        cp "${toolchainConfig}" .config
        chmod u+w .config
        make defconfig
        make -j''${NIX_BUILD_CORES:-1} V=s toolchain/install
        for tc in staging_dir/toolchain-*; do
          mkdir -p "$tc/stamp"
          touch "$tc/stamp/.toolchain_compile"
        done
      '';

      installPhase = ''
        ls staging_dir/host/stamp/.tools_compile_* >/dev/null
        ls staging_dir/toolchain-*/stamp/.gcc_final_installed >/dev/null
        ls staging_dir/toolchain-*/stamp/.toolchain_compile >/dev/null
        mkdir -p "$out/staging_dir"
        cp -a staging_dir/host "$out/staging_dir/host"
        cp -a staging_dir/toolchain-* "$out/staging_dir/"
      '';
    }
  );

  base = wrapInFHS baseFhsWrapper (
    stdenv.mkDerivation {
      pname = "openwrt-base-${target}-${subtarget}-${profile}";
      inherit version src;
      nativeBuildInputs = baseDeps;
      dontConfigure = true;
      dontFixup = true;
      hardeningDisable = [ "all" ];

      postPatch = ''
        ${copyExtraFiles allPatches}
        ${lib.concatMapStringsSep "\n" (p: "rm -rf package/${lib.escapeShellArg p}") excludePackages}
        ${linkDlFrom [
          toolchainDl
          baseDl
        ]}
        ${setupFeedLinks feeds}
        mkdir -p staging_dir
        cp -a "${toolchain}/staging_dir/host" staging_dir/host
        cp -a "${toolchain}/staging_dir"/toolchain-* staging_dir/
        chmod -R u+w staging_dir
      '';

      buildPhase = ''
        ${unsetToolVars}
        ./scripts/feeds update -a -i
        ./scripts/feeds install -a
        cp "${baseConfig}" .config
        chmod u+w .config
        make defconfig
        touch -d "-2 seconds" staging_dir/toolchain-*/stamp/.gcc_final_installed
        touch staging_dir/host/.prereq-build staging_dir/host/.prepared staging_dir/host/stamp/.tools_compile_*
        touch staging_dir/toolchain-*/info.mk staging_dir/toolchain-*/stamp/.toolchain_compile
        make -j''${NIX_BUILD_CORES:-1} V=s TARGET_DEVICES=${lib.escapeShellArg profile}
        ${lib.concatMapStringsSep "\n" (
          t: "make -j\${NIX_BUILD_CORES:-1} V=s ${lib.escapeShellArg t}"
        ) extraBaseTargets}
      '';

      installPhase = ''
        mkdir -p "$out/packages"
        sdk_dir=$(echo build_dir/target-*/openwrt-sdk-*)
        ib_dir=$(echo build_dir/target-*/openwrt-imagebuilder-*)
        cp -a "$sdk_dir" "$out/sdk"
        cp -a "$ib_dir" "$out/imagebuilder"

        for ts in staging_dir/target-*; do
          tname=$(basename "$ts")
          mkdir -p "$out/sdk/staging_dir/$tname"
          rsync -a --exclude='root-*' --exclude='image' "$ts/" "$out/sdk/staging_dir/$tname/"
        done
        if [ -d staging_dir/hostpkg ]; then
          cp -a staging_dir/hostpkg "$out/sdk/staging_dir/hostpkg"
        fi
        for key in key-build key-build.pub key-build.ucert private-key.pem public-key.pem; do
          [ -f "$key" ] && cp -a "$key" "$out/sdk/$key"
        done

        find "bin/targets/${target}/${subtarget}/packages" bin/packages -name '*.apk' -exec cp -t "$out/packages/" {} +
      '';
    }
  );

  sdkDisabledOpts = lib.concatMapStringsSep "\n" (k: "# CONFIG_${k} is not set") [
    "ALL"
    "ALL_KMODS"
    "ALL_NONSHARED"
    "AUTOREBUILD"
    "AUTOREMOVE"
  ];

  sdkRequestedConfig = lib.concatMapStringsSep "\n" (pkg: "CONFIG_PACKAGE_${pkg}=m") (
    builtins.filter (p: !(lib.hasPrefix "-" p)) packages
  );

  sdkBaseConfig = writeText "openwrt-sdk-base.config" ''
    ${sdkDisabledOpts}
    ${sdkRequestedConfig}
    ${sdkExtraConfig}
  '';

  sdkMetadata = wrapInFHS toolchainFhsWrapper (
    stdenv.mkDerivation {
      pname = "openwrt-sdk-metadata-${target}-${subtarget}";
      inherit version;
      nativeBuildInputs = baseBuildDeps;
      dontUnpack = true;
      dontConfigure = true;
      dontFixup = true;
      hardeningDisable = [ "all" ];

      buildPhase = ''
        ${unsetToolVars}
        mkdir -p work && cd work
        for item in Config.in Config-build.in COPYING LICENSES Makefile rules.mk include scripts target; do
          [ -e "${base}/sdk/$item" ] && cp -a "${base}/sdk/$item" "$item"
        done
        chmod -R u+w .
        ${lib.concatMapStringsSep "\n" (
          p: "patch -p1 --batch --fuzz=0 --no-backup-if-mismatch -i ${lib.escapeShellArg "${p}"}"
        ) sdkPatches}

        mkdir -p package feeds/base staging_dir/host
        for item in "${base}/sdk/package"/*; do
          [ -e "$item" ] && cp -a "$item" "package/$(basename "$item")"
        done
        for item in "${base}/sdk/staging_dir/host"/*; do
          ln -s "$item" "staging_dir/host/$(basename "$item")"
        done
        touch staging_dir/host/.prereq-build
        for tc in "${base}/sdk/staging_dir"/toolchain-*; do
          ln -s "$tc" "staging_dir/$(basename "$tc")"
        done

        for d in "${src}"/package/*/; do
          case "$(basename "$d")" in
            kernel|boot) ;;
            *) cp -r "$d" feeds/base/ ;;
          esac
        done
        chmod -R u+w feeds/base

        printf 'src-link base %s/feeds/base\n' "$PWD" > feeds.conf
        ${lib.concatStringsSep "\n" (
          lib.mapAttrsToList (name: feedSrc: ''
            ln -sfn "${feedSrc}" "feeds/${name}"
            printf 'src-link %s %s/feeds/%s\n' '${name}' "$PWD" '${name}' >> feeds.conf
          '') (feeds // customFeeds)
        )}

        ./scripts/feeds update -a -i
        ${lib.concatMapStringsSep "\n" (
          name: "./scripts/feeds install -a -f -p ${lib.escapeShellArg name}"
        ) (builtins.attrNames customFeeds)}
        ./scripts/feeds install -a

        cp "${sdkBaseConfig}" .config
        chmod u+w .config
        make defconfig
      '';

      installPhase = ''
        mkdir -p "$out/scripts/config"
        cp -a include feeds package tmp .config "$out/"
        sed "s|$PWD|@TOPDIR@|g" feeds.conf > "$out/feeds.conf"
        cp -a scripts/config/conf "$out/scripts/config/conf"
      '';
    }
  );

  goModVendorFor =
    node: meta: goModHash:
    let
      dlDir = mkDlDir "openwrt-go-src-${lib.strings.sanitizeDerivationName node}" meta.downloads;
    in
    stdenv.mkDerivation {
      pname = "openwrt-go-mod-${lib.strings.sanitizeDerivationName node}";
      inherit version;
      dontUnpack = true;
      dontConfigure = true;
      dontFixup = true;
      dontInstall = true;

      outputHash = goModHash;
      outputHashMode = "recursive";
      outputHashAlgo = "sha256";
      impureEnvVars = lib.fetchers.proxyImpureEnvVars;

      nativeBuildInputs = [
        pkgs.go
        pkgs.gnutar
        pkgs.zstd
        pkgs.xz
        pkgs.gzip
        pkgs.bzip2
        pkgs.cacert
      ];

      buildPhase = ''
        export HOME="$TMPDIR"
        export GOTOOLCHAIN=local
        mkdir -p "$out"
        for arc in "${dlDir}"/*; do
          [ -e "$arc" ] || continue
          d=$(mktemp -d)
          tar -xf "$arc" -C "$d"
          gomod=$(find "$d" -maxdepth 3 -name go.mod | sort | head -n1 || true)
          if [ -n "$gomod" ]; then
            (cd "$(dirname "$gomod")" && GOMODCACHE="$out" GOFLAGS=-modcacherw go mod download)
          fi
          rm -rf "$d"
        done
      '';
    };

  transitiveDepsOf =
    node:
    let
      visit =
        seen: n:
        let
          deps = lock.packages.${n}.deps;
          step =
            acc: d:
            if builtins.elem d acc.seen then
              acc
            else
              let
                sub = visit acc.seen d;
              in
              {
                seen = sub.seen ++ [ d ];
                order = acc.order ++ sub.order ++ [ d ];
              };
        in
        builtins.foldl' step {
          inherit seen;
          order = [ ];
        } deps;
    in
    (visit [ ] node).order;

  packageDrvs = builtins.mapAttrs (
    node: meta:
    let
      ovr = overrides.${node} or { };
      safeName = lib.strings.sanitizeDerivationName node;
      dlDir = mkDlDir "openwrt-dl-${safeName}" meta.downloads;
      goVendor =
        if meta.isGo then
          assert lib.assertMsg (ovr ? goModHash) "Missing overrides.\"${node}\".goModHash for Go package";
          goModVendorFor node meta ovr.goModHash
        else
          null;
      transDeps = map (d: packageDrvs.${d}) (transitiveDepsOf node);
      extraInputs = ovr.extraBuildInputs or [ ];
      pkgFhs =
        if extraInputs != [ ] then
          mkFhsWrapper "openwrt-pkg-fhs-${safeName}" (
            baseBuildDeps
            ++ lib.optionals meta.needsBpf [
              pkgs.llvmPackages.clang-unwrapped
              pkgs.llvmPackages.llvm
            ]
            ++ lib.optionals meta.needsGoBootstrap [ pkgs.go ]
            ++ extraInputs
          )
        else if meta.needsGoBootstrap then
          goFhsWrapper
        else if meta.needsBpf then
          bpfFhsWrapper
        else
          toolchainFhsWrapper;
      pkgDeps =
        baseBuildDeps
        ++ lib.optionals meta.needsBpf [
          pkgs.llvmPackages.clang-unwrapped
          pkgs.llvmPackages.llvm
        ]
        ++ lib.optionals meta.needsGoBootstrap [ pkgs.go ]
        ++ extraInputs;
      pkgExtraCfg = ovr.extraConfig or "";
      pkgPatches = ovr.patches or [ ];
      pkgDirPatches = ovr.dirPatches or [ ];
      pkgPatchSnippet =
        lib.optionalString (pkgPatches != [ ]) (
          "\nmkdir -p \"$dst_cur/$leaf/patches\"\n"
          + lib.concatMapStringsSep "\n" (
            p:
            let
              patchName = if lib.isDerivation p then p.name else builtins.baseNameOf (toString p);
            in
            "cp ${lib.escapeShellArg "${p}"} \"$dst_cur/$leaf/patches/\"${lib.escapeShellArg patchName}"
          ) pkgPatches
        )
        + lib.optionalString (pkgDirPatches != [ ]) (
          "\n"
          + lib.concatMapStringsSep "\n" (
            p:
            "patch -p1 --batch --fuzz=0 --no-backup-if-mismatch -d \"$dst_cur/$leaf\" -i ${lib.escapeShellArg "${p}"}"
          ) pkgDirPatches
        );
      pkgDir = lib.removeSuffix "/compile" (lib.removeSuffix "/host/compile" meta.makeTarget);
    in
    wrapInFHS pkgFhs (
      stdenv.mkDerivation {
        pname = "openwrt-pkg-${safeName}";
        inherit version;
        nativeBuildInputs = pkgDeps;
        dontUnpack = true;
        dontConfigure = true;
        dontFixup = true;
        hardeningDisable = [ "all" ];

        passthru = {
          inherit goVendor meta;
        };

        buildPhase = ''
          ${unsetToolVars}
          mkdir -p work && cd work

          for item in Config.in Config-build.in COPYING LICENSES Makefile rules.mk target; do
            [ -e "${base}/sdk/$item" ] && ln -s "${base}/sdk/$item" "$item"
          done
          for key in key-build key-build.pub key-build.ucert private-key.pem public-key.pem; do
            [ -e "${base}/sdk/$key" ] && ln -s "${base}/sdk/$key" "$key"
          done

          ln -s "${sdkMetadata}/include" include
          cp -a "${sdkMetadata}/package" package
          chmod -R u+w package
          sed "s|@TOPDIR@|$PWD|g" "${sdkMetadata}/feeds.conf" > feeds.conf

          pkg_rel=$(readlink "${sdkMetadata}/${pkgDir}")
          pkg_rel="''${pkg_rel#../../../}"
          IFS='/' read -r -a parts <<< "$pkg_rel"
          src_cur="${sdkMetadata}"
          dst_cur="."
          last=$(( ''${#parts[@]} - 1 ))
          for (( i = 0; i < last; i++ )); do
            part="''${parts[$i]}"
            next="''${parts[$((i + 1))]}"
            src_cur="$src_cur/$part"
            dst_cur="$dst_cur/$part"
            mkdir -p "$dst_cur"
            for entry in "$src_cur"/* "$src_cur"/.[!.]*; do
              [ -e "$entry" ] || [ -L "$entry" ] || continue
              b=$(basename "$entry")
              [ "$b" = "$next" ] && continue
              ln -s "$entry" "$dst_cur/$b"
            done
          done
          leaf="''${parts[$last]}"
          cp -rL "$src_cur/$leaf" "$dst_cur/$leaf"
          chmod -R u+w "$dst_cur/$leaf"${pkgPatchSnippet}

          mkdir -p scripts
          for item in "${base}/sdk/scripts"/*; do
            b=$(basename "$item")
            [ "$b" = "config" ] || ln -s "$item" "scripts/$b"
          done
          cp -r "${base}/sdk/scripts/config" scripts/config
          chmod -R u+w scripts/config
          cp "${sdkMetadata}/scripts/config/conf" scripts/config/conf
          chmod u+x scripts/config/conf

          mkdir -p staging_dir/host
          for item in "${base}/sdk/staging_dir/host"/*; do
            ln -s "$item" "staging_dir/host/$(basename "$item")"
          done
          touch staging_dir/host/.prereq-build

          for tc in "${base}/sdk/staging_dir"/toolchain-*; do
            ln -s "$tc" "staging_dir/$(basename "$tc")"
          done

          target_staging=""
          for ts in "${base}/sdk/staging_dir"/target-*; do
            tname=$(basename "$ts")
            cp -a "$ts" "staging_dir/$tname"
            chmod -R u+w "staging_dir/$tname"
            target_staging="staging_dir/$tname"
          done

          mkdir -p staging_dir/hostpkg
          if [ -d "${base}/sdk/staging_dir/hostpkg" ]; then
            cp -aT "${base}/sdk/staging_dir/hostpkg" staging_dir/hostpkg
            chmod -R u+w staging_dir/hostpkg
          fi

          mkdir -p build_dir bin/packages bin/targets
          for bt in "${base}/sdk/build_dir"/target-*; do
            bname=$(basename "$bt")
            mkdir -p "build_dir/$bname"
            for sub in "$bt"/*; do
              sname=$(basename "$sub")
              if [ -d "$sub" ]; then
                mkdir -p "build_dir/$bname/$sname"
                for child in "$sub"/*; do
                  [ -e "$child" ] && ln -s "$child" "build_dir/$bname/$sname/$(basename "$child")"
                done
              elif [ -e "$sub" ]; then
                ln -s "$sub" "build_dir/$bname/$sname"
              fi
            done
          done

          cp -a "${sdkMetadata}/tmp" tmp
          chmod -R u+w tmp
          cp "${sdkMetadata}/.config" .config
          chmod u+w .config
          ${lib.optionalString (pkgExtraCfg != "") ''
            cat ${writeText "pkg-extra-config-${safeName}" pkgExtraCfg} >> .config
          ''}

          touch tmp/.packageinfo tmp/.targetinfo
          touch tmp/.config-package.in tmp/.config-target.in tmp/.config-feeds.in
          touch tmp/.packagedeps tmp/.packageauxvars tmp/.packageusergroup
          touch tmp/info/.scan-packageinfo.stamp tmp/info/.scan-targetinfo.stamp tmp/.build
          touch scripts/config/conf

          ${lib.concatMapStringsSep "\n" (dep: ''
            if [ -d "${dep}/staging/target" ]; then
              cp -aT --remove-destination "${dep}/staging/target" "$target_staging"
              chmod -R u+w "$target_staging"
            fi
            if [ -d "${dep}/staging/hostpkg" ]; then
              cp -aT --remove-destination "${dep}/staging/hostpkg" staging_dir/hostpkg
              chmod -R u+w staging_dir/hostpkg
            fi
          '') transDeps}

          ${linkDlFrom [ dlDir ]}
          ${lib.optionalString (goVendor != null) ''
            cp -r "${goVendor}" dl/go-mod-cache
            chmod -R u+w dl/go-mod-cache
          ''}

          python3 "${./snapshot_staging.py}" before /tmp/snap.json \
            "target=$target_staging" "hostpkg=staging_dir/hostpkg"

          make -j''${NIX_BUILD_CORES:-1} V=s NO_DEPS=1 ${lib.escapeShellArg meta.makeTarget}

          mkdir -p "$out/apk" "$out/staging"
          python3 "${./snapshot_staging.py}" after /tmp/snap.json "$out/staging" \
            "target=$target_staging" "hostpkg=staging_dir/hostpkg"
          find bin/packages bin/targets -name '*.apk' -exec cp -t "$out/apk/" {} +
        '';

        dontInstall = true;
      }
    )
  ) lock.packages;

  allPackages = builtins.attrValues packageDrvs;

  allPackagesBundle = runCommand "openwrt-pkgs-${target}-${subtarget}" { } ''
    mkdir -p "$out"
    ${lib.concatMapStringsSep "\n" (p: ''
      find "${p}/apk" -name '*.apk' -exec cp -nt "$out/" {} +
    '') allPackages}
  '';

  mkImage =
    {
      files ? null,
      imagePackages ? packages,
      extraPackages ? [ ],
      extraMakeFlags ? [ ],
    }:
    wrapInFHS toolchainFhsWrapper (
      stdenv.mkDerivation {
        pname = "openwrt-image-${profile}";
        inherit version;
        nativeBuildInputs = baseBuildDeps;
        dontUnpack = true;
        dontConfigure = true;
        dontFixup = true;
        dontInstall = true;

        buildPhase = ''
          set -euo pipefail
          cp -a "${base}/imagebuilder" ib
          chmod -R u+w ib
          cd ib

          ${lib.concatMapStringsSep "\n" (dir: ''
            find "${dir}" -name '*.apk' -exec cp -nt packages/ {} +
          '') ([ allPackagesBundle ] ++ extraPackages)}

          find "${base}/packages" -name '*.apk' -exec cp -nt packages/ {} +

          ${lib.optionalString (files != null) ''
            mkdir -p files
            cp -rv ${files}/* files/
          ''}

          make image PROFILE=${lib.escapeShellArg profile} \
            PACKAGES=${lib.escapeShellArg (lib.concatStringsSep " " imagePackages)} \
            ${lib.optionalString (files != null) "FILES=files/"} \
            ${lib.concatStringsSep " " extraMakeFlags} V=s

          mkdir -p "$out"
          find "bin/targets/${target}/${subtarget}" -maxdepth 1 \
            \( -name '*.itb' -o -name '*.bin' -o -name '*.fip' \
               -o -name '*.img.gz' -o -name 'sha256sums' \) \
            -exec cp -vt "$out/" {} +

          cd "$out"
          for f in *-squashfs-sysupgrade.itb; do
            [ -f "$f" ] && ln -sf "$f" sysupgrade.itb
          done
          for f in *-sdcard.img.gz; do
            [ -f "$f" ] && ln -sf "$f" sdcard.img.gz
          done
        '';
      }
    );
in
{
  inherit
    toolchain
    base
    sdkMetadata
    packageDrvs
    allPackagesBundle
    genLock
    mkImage
    version
    target
    subtarget
    profile
    lock
    ;
}
