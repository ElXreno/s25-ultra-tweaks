#!/usr/bin/env python3
import ast
import json
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP_DIRS = {".git", "out", "__pycache__", "node_modules"}
PHONE_SH = re.compile(r"^(device/.*|module/(?!build\.sh$)[^/]*)\.sh$")
LF_SUFFIXES = (".sh", ".patch", ".prop", ".py")
HEX32 = re.compile(r"^[0-9a-f]{32}$")


def read(rel_path):
    with open(os.path.join(ROOT, rel_path), "rb") as f:
        return f.read().decode("utf-8")


def exists(rel_path):
    return os.path.isfile(os.path.join(ROOT, rel_path))


def files(suffixes):
    found = []
    for base, dirs, names in os.walk(ROOT):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        for n in sorted(names):
            if n.endswith(suffixes):
                found.append(os.path.relpath(os.path.join(base, n), ROOT).replace(os.sep, "/"))
    return found


def version_tuple(v):
    return tuple(int(x) for x in v[1:].split("."))


def version_code(v):
    x, y, z = version_tuple(v)
    return x * 1000 + y * 100 + z


def check_line_endings():
    bad = []
    for rel in files(LF_SUFFIXES):
        with open(os.path.join(ROOT, rel), "rb") as f:
            if b"\r" in f.read():
                bad.append(rel)
    assert not bad, f"CR line endings in: {', '.join(bad)}"
    want = [f"*{s} text eol=lf" for s in LF_SUFFIXES]
    have = read(".gitattributes").splitlines() if exists(".gitattributes") else []
    missing = [w for w in want if w not in have]
    assert not missing, f".gitattributes missing: {'; '.join(missing)}"
    print(f"OK: LF endings verified across {', '.join('*' + s for s in LF_SUFFIXES)}")


def check_shell_syntax():
    scripts = files((".sh",))
    posix = []
    for rel in scripts:
        first = read(rel).split("\n", 1)[0]
        if PHONE_SH.match(rel) or re.match(r"#!\s*(/system)?/bin/sh\b", first):
            posix.append(rel)
    ran = []
    for tool, which in (("bash", scripts), ("sh", posix), ("dash", posix)):
        if not shutil.which(tool):
            continue
        for rel in which:
            r = subprocess.run([tool, "-n", os.path.join(ROOT, rel)], capture_output=True)
            assert r.returncode == 0, f"{tool} -n failed for {rel}: {r.stderr.decode('utf-8', 'replace').strip()}"
        ran.append(f"{tool} -n ({len(which)})")
    assert ran, "no shell available for syntax check"
    print(f"OK: shell syntax: {', '.join(ran)}")


def check_python_syntax():
    py_files = files((".py",))
    for rel in py_files:
        try:
            ast.parse(read(rel), filename=rel)
        except SyntaxError as e:
            raise AssertionError(f"Python syntax error in {rel}:{e.lineno}: {e.msg}")
    print(f"OK: Python AST parse passed for {len(py_files)} files")


def case_labels(src, func):
    m = re.search(r"^%s\(\) \{\n(.*?)^\}" % re.escape(func), src, re.M | re.S)
    assert m, f"no {func}() in device/tweaks.sh"
    lines = m.group(1).split("\n")
    start = next((i for i, l in enumerate(lines) if re.match(r'\s*case "?\$1"? in\s*$', l)), None)
    assert start is not None, f"no `case $1 in` in {func}()"
    depth = len(lines[start]) - len(lines[start].lstrip())
    labels, indent = [], None
    for l in lines[start + 1:]:
        if re.match(r"\s{%d}esac\b" % depth, l):
            break
        m = re.match(r"^(\s+)([A-Za-z0-9_|*]+)\)", l)
        if m and (indent is None or m.group(1) == indent):
            indent = m.group(1)
            labels += m.group(2).split("|")
    return labels


def check_tweak_parity():
    tw_src = read("device/tweaks.sh")
    tweak_ids = re.search(r'^TWEAK_IDS="([^"]+)"', tw_src, re.M).group(1).split()
    stays = re.search(r'^STAYS_TILL_REBOOT="([^"]+)"', tw_src, re.M).group(1).split()
    assert len(tweak_ids) == len(set(tweak_ids)), "Duplicate IDs in TWEAK_IDS"
    s_tw = set(tweak_ids)
    assert not (set(stays) - s_tw), f"Unknown IDs in STAYS_TILL_REBOOT: {sorted(set(stays) - s_tw)}"

    on = [l for l in case_labels(tw_src, "is_on") if l != "*"]
    assert len(on) == len(set(on)), f"Duplicate is_on() labels: {sorted(x for x in set(on) if on.count(x) > 1)}"
    assert set(on) == s_tw, f"is_on() mismatch: missing={sorted(s_tw - set(on))}, extra={sorted(set(on) - s_tw)}"

    why = set(case_labels(tw_src, "why_not")) - {"*"}
    assert why <= s_tw, f"Unknown why_not() labels: {sorted(why - s_tw)}"

    html_src = read("module/webroot/index.html")
    t_block = re.search(r"const TWEAKS = \[(.*?)\];", html_src, re.S).group(1)
    web_ids = re.findall(r'\{\s*id:\s*"([^"]+)"', t_block)
    assert len(web_ids) == len(set(web_ids)), "Duplicate IDs in index.html TWEAKS"
    s_wb = set(web_ids)
    assert s_tw == s_wb, f"index.html TWEAKS mismatch: {sorted(s_tw ^ s_wb)}"

    b_block = re.search(r"const BUNDLES = \[(.*?)\];", html_src, re.S).group(1)
    for grp in re.findall(r'ids:\s*\[([^\]]+)\]', b_block):
        for bid in re.findall(r'"([^"]+)"', grp):
            assert bid in s_wb, f"Bundle ID {bid!r} not in TWEAKS"

    p_block = re.search(r"function probeJson\(\) \{(.*?)\n  \}", html_src, re.S).group(1)
    mock_ids = set(re.findall(r'tw\("([^"]+)"', p_block))
    assert mock_ids == s_wb, f"probeJson() mismatch: missing={sorted(s_wb - mock_ids)}, extra={sorted(mock_ids - s_wb)}"

    print(f"OK: {len(tweak_ids)} tweak IDs match across tweaks.sh and index.html")


def check_version():
    assert exists("version.txt"), "version.txt is missing"
    raw = read("version.txt").strip()
    assert re.fullmatch(r"\d+\.\d+\.\d+", raw), f"version.txt={raw!r} is not X.Y.Z"
    if exists(".release-please-manifest.json"):
        manifest = json.loads(read(".release-please-manifest.json"))
        assert manifest.get(".") == raw, f".release-please-manifest.json={manifest.get('.')!r} != version.txt={raw!r}"
    prop = dict(l.split("=", 1) for l in read("module/module.prop").splitlines() if "=" in l)
    for k in ("id", "name", "author", "description"):
        assert prop.get(k), f"module/module.prop missing {k}="
    assert "version" not in prop and "versionCode" not in prop, "module/module.prop must not set version/versionCode (generated from version.txt)"
    v = f"v{raw}"
    print(f"OK: version {v} (versionCode {version_code(v)})")


def check_payloads():
    if exists("payloads.sha256"):
        entries = 0
        for line in read("payloads.sha256").splitlines():
            if not line.strip():
                continue
            parts = line.split()
            assert len(parts) == 2, f"bad payloads.sha256 line: {line!r}"
            assert re.fullmatch(r"[0-9a-f]{64}", parts[0]), f"bad sha256 in payloads.sha256: {parts[0]!r}"
            assert parts[1].endswith((".zstp", ".row")), f"unexpected payload path: {parts[1]!r}"
            entries += 1
        assert entries > 0, "payloads.sha256 is empty"
        print(f"OK: {entries} checksum entries validated in payloads.sha256")
    pdir = os.path.join(ROOT, "out", "payloads")
    if not os.path.isdir(pdir):
        print("OK: no out/payloads directory to validate")
        return
    rows = 0
    for kind_dir in ("hideksu", "chargewatts", "hostapd", "btoffload"):
        d = os.path.join(pdir, kind_dir)
        if not os.path.isdir(d):
            continue
        for name in sorted(os.listdir(d)):
            if not name.endswith(".row"):
                continue
            with open(os.path.join(d, name), "r", encoding="utf-8") as f:
                for line in f:
                    parts = line.split()
                    if not parts:
                        continue
                    assert len(parts) == 5, f"bad row in {kind_dir}/{name}: {line.strip()!r}"
                    kind, sm, pm, fname, _label = parts
                    assert kind in ("hideksu", "systemui", "aod", "hostapd", "btoffload"), f"bad kind {kind!r}"
                    assert HEX32.match(sm) and HEX32.match(pm), f"bad MD5 in {kind_dir}/{name}"
                    assert os.path.isfile(os.path.join(d, fname)), f"missing payload file {kind_dir}/{fname}"
                    rows += 1
    print(f"OK: {rows} built payload row(s) validated in out/payloads")


def main():
    checks = [check_line_endings, check_shell_syntax, check_python_syntax, check_tweak_parity, check_version, check_payloads]
    failed = 0
    for check in checks:
        try:
            check()
        except Exception as e:
            failed += 1
            print(f"FAIL: {check.__name__}: {e}", file=sys.stderr)
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()
