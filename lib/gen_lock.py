#!/usr/bin/env python3
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

OPENWRT_MIRRORS = [
    "https://sources.cdn.openwrt.org",
    "https://sources.openwrt.org",
    "https://mirror2.openwrt.org/sources",
]

SHA256_RE = re.compile(r"^[0-9a-fA-F]{64}$")

DUMP_HOOK = """
ifdef DUMP_DOWNLOADS
download:
define Download
  $(eval $(Download/Defaults))
  $(eval $(Download/$(1)))
  $(if $(FILE),$(info DUMP_DL|$(if $(BUILD_SUBDIR),$(BUILD_SUBDIR),$(patsubst $(TOPDIR)/%,%,$(CURDIR)))|$(1)|$(FILE)|$(PROTO)|$(HASH)|$(MIRROR_HASH)|$(URL)|$(URL_FILE)|$(SOURCE_VERSION)))
  $(if $(FILE),download: $(DL_DIR)/$(FILE))
  $(if $(FILE),$(DL_DIR)/$(FILE): ;@true)
endef
endif
"""


def run(cmd, cwd, env=None, capture=True):
    res = subprocess.run(
        cmd,
        cwd=cwd,
        env=env,
        text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
    )
    if res.returncode != 0:
        if capture:
            sys.stderr.write(res.stdout or "")
            sys.stderr.write(res.stderr or "")
        raise RuntimeError(f"Command failed ({res.returncode}): {' '.join(cmd)}")
    return res.stdout if capture else ""


def expand_urls(filename, proto, raw_urls, url_file):
    dl_file = url_file.strip() or filename
    mirror_urls = []
    direct_urls = []
    snapshot_urls = []
    tokens = raw_urls.split()
    is_vcs = proto in ("git", "svn", "hg", "bzr", "darcs") or any(
        u.startswith("git://") or u.endswith(".git") for u in tokens
    )

    if not is_vcs:
        for u in tokens:
            if u.startswith("@GNU/"):
                mirror_urls.append(f"mirror://gnu/{u[5:].rstrip('/')}/{dl_file}")
            elif u.startswith("@KERNEL/"):
                sub = u[8:].rstrip("/")
                mirror_urls.append(f"mirror://kernel/{sub}/{dl_file}")
                m_rc = re.match(r"^linux-\d+\.\d+(?:\.\d+)?-rc", filename)
                m_ver = re.match(r"^linux-(\d+\.\d+)", filename)
                if m_rc:
                    mirror_urls.append(f"mirror://kernel/{sub}/testing/{dl_file}")
                elif m_ver:
                    mirror_urls.append(f"mirror://kernel/{sub}/longterm/v{m_ver.group(1)}/{dl_file}")
            elif u.startswith("@SF/"):
                mirror_urls.append(f"mirror://sourceforge/{u[4:].rstrip('/')}/{dl_file}")
            elif u.startswith("@APACHE/"):
                mirror_urls.append(f"mirror://apache/{u[8:].rstrip('/')}/{dl_file}")
            elif u.startswith("@GNOME/"):
                mirror_urls.append(f"mirror://gnome/sources/{u[7:].rstrip('/')}/{dl_file}")
            elif u.startswith("@SAVANNAH/"):
                mirror_urls.append(f"mirror://savannah/{u[10:].rstrip('/')}/{dl_file}")
            elif u.startswith("@DEBIAN/"):
                mirror_urls.append(f"mirror://debian/{u[8:].rstrip('/')}/{dl_file}")
            elif u.startswith("@GITHUB/"):
                direct_urls.append(f"https://raw.githubusercontent.com/{u[8:].rstrip('/')}/{dl_file}")
            elif u == "@OPENWRT":
                continue
            elif u.startswith("http://") or u.startswith("https://"):
                if "a=snapshot" in u:
                    snapshot_urls.append(u)
                else:
                    direct_urls.append(f"{u.rstrip('/')}/{dl_file}")

    urls = (
        mirror_urls
        + direct_urls
        + [f"{m}/{filename}" for m in OPENWRT_MIRRORS]
        + snapshot_urls
    )

    dedup = []
    seen = set()
    for u in urls:
        if u not in seen:
            seen.add(u)
            dedup.append(u)
    return dedup, is_vcs


def parse_dump_dl(output):
    by_dir = {}
    all_files = {}
    for line in output.splitlines():
        if not line.startswith("DUMP_DL|"):
            continue
        parts = line.split("|")
        if len(parts) < 10:
            continue
        _, rel_dir, dl_name, filename, proto, h, mh, raw_urls, url_file, src_ver = parts[:10]
        filename = filename.strip()
        if not filename:
            continue
        urls, is_vcs = expand_urls(filename, proto.strip(), raw_urls.strip(), url_file.strip())
        h = h.strip()
        mh = mh.strip()
        if is_vcs:
            sha = mh if SHA256_RE.match(mh) else (h if SHA256_RE.match(h) else "")
        else:
            sha = h if SHA256_RE.match(h) else (mh if SHA256_RE.match(mh) else "")
        if not sha:
            raise RuntimeError(
                f"Missing valid sha256 for {filename} in {rel_dir} (proto={proto!r}, hash={h!r}, mirror_hash={mh!r})"
            )
        entry = {"file": filename, "sha256": sha.lower(), "urls": urls}
        if filename not in all_files:
            all_files[filename] = entry
        by_dir.setdefault(rel_dir, {})[filename] = entry
    return by_dir, all_files


def parse_deps(output):
    compile_deps = {}
    selected = set()
    for line in output.splitlines():
        line = line.strip()
        if line.startswith("SELECTED:"):
            selected.add(line[9:])
        elif line.startswith("DEPS:"):
            parts = line[5:].split(":", 1)
            if len(parts) == 2:
                compile_deps[parts[0]] = [d for d in parts[1].split() if d]
    return compile_deps, selected


def transitive_closure(roots, compile_deps):
    closure = set()
    queue = list(roots)
    while queue:
        node = queue.pop()
        if node in closure:
            continue
        closure.add(node)
        for dep in compile_deps.get(node, ()):
            if dep not in closure:
                queue.append(dep)
    return closure


def parse_packageinfo(path):
    name_to_dir = {}
    dir_to_pkgs = {}
    go_dirs = set()
    bpf_dirs = set()
    cur = None
    with open(path) as f:
        for line in f:
            line = line.rstrip("\n")
            m = re.match(r"Source-Makefile: package/(.+)/Makefile$", line)
            if m:
                cur = m.group(1)
                dir_to_pkgs.setdefault(cur, [])
                continue
            if not cur:
                continue
            m = re.match(r"Package: (\S+)", line)
            if m:
                pkg = m.group(1)
                name_to_dir[pkg] = cur
                dir_to_pkgs[cur].append(pkg)
                continue
            if re.match(r"Build-Depends:.*\bgolang\b", line):
                go_dirs.add(cur)
            if re.match(r"Build-Depends:.*\bbpf-headers\b", line):
                bpf_dirs.add(cur)
    return name_to_dir, dir_to_pkgs, go_dirs, bpf_dirs


def parse_enabled_pkgs(dot_config):
    enabled = set()
    with open(dot_config) as f:
        for line in f:
            m = re.match(r"^CONFIG_PACKAGE_([^=]+)=[ym]$", line.strip())
            if m:
                enabled.add(m.group(1))
    return enabled


def topo_check(nodes, edges):
    state = {}

    def dfs(n, stack):
        state[n] = 1
        for dep in edges.get(n, ()):
            if dep not in nodes:
                continue
            s = state.get(dep, 0)
            if s == 1:
                raise RuntimeError(f"Dependency cycle detected: {' -> '.join(stack + [dep])}")
            if s == 0:
                dfs(dep, stack + [dep])
        state[n] = 2

    for n in sorted(nodes):
        if state.get(n, 0) == 0:
            dfs(n, [n])


def setup_feeds(work, feeds_map, custom_feeds_map, reset=False):
    if reset:
        for p in (work / "package" / "feeds", work / "tmp"):
            if p.exists():
                shutil.rmtree(p)
    feeds_dir = work / "feeds"
    feeds_dir.mkdir(exist_ok=True)
    conf_lines = []
    for name, src_path in feeds_map.items():
        dst = feeds_dir / name
        if dst.is_symlink() or dst.exists():
            if dst.is_symlink():
                dst.unlink()
            else:
                shutil.rmtree(dst)
        dst.symlink_to(src_path)
        conf_lines.append(f"src-link {name} {dst}")
    for name, src_path in custom_feeds_map.items():
        dst = feeds_dir / name
        if dst.is_symlink() or dst.exists():
            if dst.is_symlink():
                dst.unlink()
            else:
                shutil.rmtree(dst)
        dst.symlink_to(src_path)
        conf_lines.append(f"src-link {name} {dst}")
    (work / "feeds.conf").write_text("\n".join(conf_lines) + "\n")
    run(["./scripts/feeds", "update", "-a", "-i"], cwd=work)
    for name in custom_feeds_map:
        run(["./scripts/feeds", "install", "-a", "-f", "-p", name], cwd=work)
    run(["./scripts/feeds", "install", "-a"], cwd=work)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", required=True)
    ap.add_argument("--feeds-json", required=True)
    ap.add_argument("--custom-feeds-json", default="{}")
    ap.add_argument("--patches-json", default="{}")
    ap.add_argument("--dump-deps-mk", required=True)
    ap.add_argument("--toolchain-config", required=True)
    ap.add_argument("--base-config", required=True)
    ap.add_argument("--extra-base-targets-json", default="[]")
    ap.add_argument("--exclude-packages-json", default="[]")
    ap.add_argument("--packages-json", required=True)
    ap.add_argument("--sdk-extra-config", default="")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    feeds_map = json.loads(args.feeds_json)
    custom_feeds_map = json.loads(args.custom_feeds_json)
    patches_map = json.loads(args.patches_json)
    extra_base_targets = json.loads(args.extra_base_targets_json)
    exclude_packages = json.loads(args.exclude_packages_json)
    requested_packages = json.loads(args.packages_json)
    jobs = str(args.jobs)

    clean_env = dict(os.environ)
    for v in ("AS", "AR", "LD", "NM", "OBJCOPY", "OBJDUMP", "RANLIB", "READELF", "SIZE", "STRIP", "STRINGS"):
        clean_env.pop(v, None)
    clean_env["HOST_OS"] = os.uname().sysname
    clean_env["HOST_ARCH"] = os.uname().machine

    with tempfile.TemporaryDirectory(prefix="openwrt-gen-lock-") as td:
        work = Path(td) / "openwrt"
        shutil.copytree(args.src, work, symlinks=True)
        run(["chmod", "-R", "u+w", str(work)], cwd=td)

        for rel_dst, patch_src in patches_map.items():
            dst = work / rel_dst
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(patch_src, dst)

        for rel in exclude_packages:
            p = work / "package" / rel
            if p.exists():
                shutil.rmtree(p)

        with open(work / "include" / "download.mk", "a") as f:
            f.write(DUMP_HOOK)

        clean_env["GNU_HOST_NAME"] = run(["./scripts/config.guess"], cwd=work, env=clean_env).strip()

        print("==> Stage 1: dumping toolchain downloads", file=sys.stderr)
        shutil.copy2(args.toolchain_config, work / ".config")
        run(["make", "defconfig"], cwd=work, env=clean_env)
        tc_out = run(
            [
                "make",
                "-r",
                f"-j{jobs}",
                "OPENWRT_BUILD=1",
                "V=s",
                "DUMP_DOWNLOADS=1",
                "tools/download",
                "tools/liblzo/download",
                "toolchain/download",
            ],
            cwd=work,
            env=clean_env,
        )
        _, tc_files = parse_dump_dl(tc_out)

        print("==> Stage 2: dumping base downloads and base packages", file=sys.stderr)
        setup_feeds(work, feeds_map, {})
        shutil.copy2(args.base_config, work / ".config")
        run(["make", "defconfig"], cwd=work, env=clean_env)
        base_deps_out = run(["make", "-f", args.dump_deps_mk, "__dump"], cwd=work, env=clean_env)
        base_deps, base_selected = parse_deps(base_deps_out)
        base_closure = transitive_closure(base_selected, base_deps)
        base_enabled = parse_enabled_pkgs(work / ".config")
        base_name_to_dir, base_dir_to_pkgs, _, _ = parse_packageinfo(work / "tmp" / ".packageinfo")

        extra_base_dl_targets = []
        for d in sorted(base_closure - base_selected):
            base_d = d[:-5] if d.endswith("/host") else d
            extra_base_dl_targets.append(f"package/{base_d}/download")
        for t in extra_base_targets:
            if t.startswith("package/") and t.endswith("/compile"):
                d = t[len("package/") : -len("/compile")]
                base_closure.add(d)
                base_d = d[:-5] if d.endswith("/host") else d
                extra_base_dl_targets.append(f"package/{base_d}/download")
        extra_base_dl_targets = sorted(set(extra_base_dl_targets))

        base_dl_cmd = ["make", "-r", f"-j{jobs}", "OPENWRT_BUILD=1", "V=s", "DUMP_DOWNLOADS=1", "target/download", "package/download"]
        base_out = run(base_dl_cmd, cwd=work, env=clean_env)
        if extra_base_dl_targets:
            base_out += "\n" + run(
                ["make", "-r", f"-j{jobs}", "OPENWRT_BUILD=1", "V=s", "DUMP_DOWNLOADS=1"] + extra_base_dl_targets,
                cwd=work,
                env=clean_env,
            )
        _, base_files_all = parse_dump_dl(base_out)
        base_files = {k: v for k, v in base_files_all.items() if k not in tc_files}

        print("==> Stage 3: dumping per-package DAG and downloads", file=sys.stderr)
        if custom_feeds_map:
            setup_feeds(work, feeds_map, custom_feeds_map, reset=True)

        cfg_text = Path(args.base_config).read_text() + "\n"
        for pkg in requested_packages:
            if not pkg.startswith("-"):
                cfg_text += f"CONFIG_PACKAGE_{pkg}=m\n"
        if args.sdk_extra_config:
            cfg_text += Path(args.sdk_extra_config).read_text() + "\n"
        (work / ".config").write_text(cfg_text)
        run(["make", "defconfig"], cwd=work, env=clean_env)

        sdk_deps_out = run(["make", "-f", args.dump_deps_mk, "__dump"], cwd=work, env=clean_env)
        sdk_deps, sdk_selected = parse_deps(sdk_deps_out)
        sdk_enabled = parse_enabled_pkgs(work / ".config")
        name_to_dir, dir_to_pkgs, go_dirs, bpf_dirs = parse_packageinfo(work / "tmp" / ".packageinfo")

        roots = set()
        for pkg in requested_packages:
            if pkg.startswith("-"):
                continue
            d = name_to_dir.get(pkg)
            if not d:
                raise RuntimeError(f"Package '{pkg}' not found in tmp/.packageinfo")
            roots.add(d)

        full_closure = transitive_closure(roots, sdk_deps)

        stage3_nodes = set()
        for node in full_closure:
            raw_dir = node[:-5] if node.endswith("/host") else node
            if raw_dir.startswith("kernel/") or raw_dir.startswith("boot/"):
                continue
            if node not in base_closure:
                stage3_nodes.add(node)
                continue
            if node in roots:
                stage3_nodes.add(node)
                continue
            if not node.endswith("/host"):
                new_pkgs = (set(dir_to_pkgs.get(raw_dir, ())) & sdk_enabled) - base_enabled
                if new_pkgs:
                    stage3_nodes.add(node)

        stage3_dl_dirs = sorted(
            set(n[:-5] if n.endswith("/host") else n for n in stage3_nodes)
        )
        pkg_dl_out = ""
        if stage3_dl_dirs:
            pkg_dl_out = run(
                ["make", "-r", f"-j{jobs}", "OPENWRT_BUILD=1", "V=s", "DUMP_DOWNLOADS=1"]
                + [f"package/{d}/download" for d in stage3_dl_dirs],
                cwd=work,
                env=clean_env,
            )
        pkg_dl_by_dir, _ = parse_dump_dl(pkg_dl_out)

        packages_graph = {}
        edges = {}
        seen_sdk_dirs = {}
        for node in sorted(stage3_nodes):
            is_host = node.endswith("/host")
            raw_dir = node[:-5] if is_host else node
            sdk_dir = raw_dir if raw_dir.startswith("feeds/") else f"feeds/base/{os.path.basename(raw_dir)}"
            if sdk_dir in seen_sdk_dirs and seen_sdk_dirs[sdk_dir] != raw_dir:
                raise RuntimeError(
                    f"SDK dir collision: {sdk_dir} from both {seen_sdk_dirs[sdk_dir]} and {raw_dir}"
                )
            seen_sdk_dirs[sdk_dir] = raw_dir
            make_target = f"package/{sdk_dir}/host/compile" if is_host else f"package/{sdk_dir}/compile"
            node_deps = sorted(set(d for d in sdk_deps.get(node, ()) if d in stage3_nodes and d != node))
            edges[node] = node_deps
            dl_map = pkg_dl_by_dir.get(f"package/{raw_dir}", {})
            cfg_pkgs = [] if is_host else sorted(set(dir_to_pkgs.get(raw_dir, ())) & sdk_enabled)
            needs_go_bootstrap = is_host and any(
                d.endswith("/golang-bootstrap/host") for d in sdk_deps.get(node, ())
            )
            packages_graph[node] = {
                "dir": raw_dir,
                "makeTarget": make_target,
                "isHost": is_host,
                "deps": node_deps,
                "configPackages": cfg_pkgs,
                "downloads": [dl_map[k] for k in sorted(dl_map)],
                "isGo": (not is_host) and (raw_dir in go_dirs),
                "needsGoBootstrap": needs_go_bootstrap,
                "needsBpf": (not is_host) and (raw_dir in bpf_dirs),
            }

        topo_check(stage3_nodes, edges)

        lock = {
            "toolchainDownloads": [tc_files[k] for k in sorted(tc_files)],
            "baseDownloads": [base_files[k] for k in sorted(base_files)],
            "baseBuiltDirs": sorted(base_closure),
            "packages": packages_graph,
        }

        out_path = Path(args.out)
        out_path.write_text(json.dumps(lock, indent=2, sort_keys=False) + "\n")
        print(
            f"Wrote {out_path}: {len(lock['toolchainDownloads'])} toolchain dl, "
            f"{len(lock['baseDownloads'])} base dl, {len(lock['packages'])} stage3 pkg nodes",
            file=sys.stderr,
        )


if __name__ == "__main__":
    main()
