#!/usr/bin/env python3
import hashlib
import os
import struct
import subprocess
import sys
import tempfile

CALL_SITE = 0x1448D8
CALL_ORIG = 0x94003934
ACS_BRANCH = 0x12FEF0
ACS_ORIG = 0x370802E8

LOAD0_FILESZ = 0x5FD04
LOAD0_NEW = 0x5FE00
LOAD1_OFF = 0x60000
LOAD1_FILESZ = 0x0F3240
LOAD1_NEW = 0x0F3400

STR_PROP = 0x5FD10
STR_ACS_FMT = 0x5FD30
STR_EMPTY = 0x5FD90

TRAMP_FMT = 0x153240
TRAMP_ACS = 0x153340

PLT_STRINGPRINTF = 0x152DA8
PLT_PROPERTY_GET = 0x150FA8
PLT_ATOI = 0x150EA0
FN_GET_OP_CLASS = 0x146D94


def enc_b(pc, target, link=False):
    diff = target - pc
    assert diff % 4 == 0
    return (0x94000000 if link else 0x14000000) | ((diff >> 2) & 0x03FFFFFF)


def enc_bcond(pc, target, cond):
    diff = target - pc
    assert diff % 4 == 0
    return 0x54000000 | (((diff >> 2) & 0x7FFFF) << 5) | cond


def enc_cbz(pc, target, rt, nz=False, is64=False):
    diff = target - pc
    assert diff % 4 == 0
    op = (0x35000000 if nz else 0x34000000) | (0x80000000 if is64 else 0)
    return op | (((diff >> 2) & 0x7FFFF) << 5) | rt


def enc_adrp(pc, target, rd):
    page_diff = (target >> 12) - (pc >> 12)
    return 0x90000000 | ((page_diff & 3) << 29) | (((page_diff >> 2) & 0x7FFFF) << 5) | rd


def enc_add_imm(rd, rn, imm12, is64=True):
    return (0x91000000 if is64 else 0x11000000) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd


def enc_sub_imm(rd, rn, imm12, is64=True):
    return (0xD1000000 if is64 else 0x51000000) | ((imm12 & 0xFFF) << 10) | (rn << 5) | rd


def enc_cmp_imm(rn, imm12, is64=False):
    return (0xF100001F if is64 else 0x7100001F) | ((imm12 & 0xFFF) << 10) | (rn << 5)


def enc_mov_reg(rd, rm, is64=True):
    return (0xAA0003E0 if is64 else 0x2A0003E0) | (rm << 16) | rd


def enc_movz(rd, imm16, is64=False):
    return (0xD2800000 if is64 else 0x52800000) | ((imm16 & 0xFFFF) << 5) | rd


def patch_hostapd(raw):
    data = bytearray(raw)
    assert data[:4] == b"\x7fELF" and data[4] == 2 and struct.unpack_from("<H", data, 18)[0] == 183, (
        "expected ELF64 AArch64 hostapd binary"
    )
    assert struct.unpack_from("<I", data, CALL_SITE)[0] == CALL_ORIG, "unexpected insn at CreateHostapdConfig call site"
    assert struct.unpack_from("<I", data, ACS_BRANCH)[0] == ACS_ORIG, "unexpected insn at acs_init offload branch"
    assert all(b == 0 for b in data[LOAD0_FILESZ:LOAD0_NEW]), "R-segment padding not zero"
    assert all(b == 0 for b in data[TRAMP_FMT:LOAD1_OFF + LOAD1_NEW]), "RX-segment padding not zero"

    e_phoff = struct.unpack_from("<Q", data, 32)[0]
    e_phentsize = struct.unpack_from("<H", data, 54)[0]
    e_phnum = struct.unpack_from("<H", data, 56)[0]
    loads = []
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        p_type, _, p_offset, p_vaddr, _, p_filesz, p_memsz, _ = struct.unpack_from("<IIQQQQQQ", data, off)
        if p_type == 1:
            loads.append((off, p_offset, p_vaddr, p_filesz, p_memsz))

    off0, po0, pv0, pf0, pm0 = loads[0]
    assert (po0, pv0, pf0, pm0) == (0, 0, LOAD0_FILESZ, LOAD0_FILESZ), "unexpected PT_LOAD[0]"
    struct.pack_into("<QQ", data, off0 + 32, LOAD0_NEW, LOAD0_NEW)

    off1, po1, pv1, pf1, pm1 = loads[1]
    assert (po1, pv1, pf1, pm1) == (LOAD1_OFF, LOAD1_OFF, LOAD1_FILESZ, LOAD1_FILESZ), "unexpected PT_LOAD[1]"
    struct.pack_into("<QQ", data, off1 + 32, LOAD1_NEW, LOAD1_NEW)

    for addr, text in (
        (STR_PROP, "vendor.wifiap.5g_freqlist"),
        (STR_ACS_FMT, "channel=0\nop_class=128\nacs_num_scans=2\nacs_exclude_dfs=1\nfreqlist=%s"),
        (STR_EMPTY, ""),
    ):
        b = text.encode("ascii") + b"\x00"
        data[addr : addr + len(b)] = b

    insns = []
    labels = {}
    fixups = []

    def pc():
        return TRAMP_FMT + len(insns) * 4

    def emit(w):
        insns.append(w)

    def label(name):
        labels[name] = pc()

    def br(name, link=False):
        fixups.append((len(insns), "b", name, link))
        emit(0)

    def bcond(cond, name):
        fixups.append((len(insns), "bcond", name, cond))
        emit(0)

    def cbz(rt, name, nz=False, is64=False):
        fixups.append((len(insns), "cbz", name, (rt, nz, is64)))
        emit(0)

    emit(0xD503245F)
    emit(enc_cmp_imm(23, 2))
    bcond(1, "orig_tail")

    emit(enc_sub_imm(31, 31, 0xA0))
    emit(0xA9007BFD)
    emit(0xA90107E0)
    emit(0xA90223E2)

    emit(enc_adrp(pc(), STR_PROP, 0))
    emit(enc_add_imm(0, 0, STR_PROP & 0xFFF))
    emit(enc_add_imm(1, 31, 0x30))
    emit(enc_adrp(pc(), STR_EMPTY, 2))
    emit(enc_add_imm(2, 2, STR_EMPTY & 0xFFF))
    emit(enc_b(pc(), PLT_PROPERTY_GET, link=True))

    emit(enc_cmp_imm(0, 0))
    bcond(13, "fallback")

    emit(enc_add_imm(9, 31, 0x30))
    label("scan_loop")
    emit(0x3840152A)
    cbz(10, "maybe_chan")
    emit(enc_cmp_imm(10, 0x2D))
    bcond(0, "do_acs")
    emit(enc_cmp_imm(10, 0x20))
    bcond(0, "do_acs")
    br("scan_loop")

    label("maybe_chan")
    emit(enc_add_imm(0, 31, 0x30))
    emit(enc_b(pc(), PLT_ATOI, link=True))
    emit(enc_cmp_imm(0, 36))
    bcond(11, "do_acs")
    emit(enc_cmp_imm(0, 177))
    bcond(12, "do_acs")

    emit(0xB9009BE0)
    emit(enc_movz(1, 2))
    emit(0x394062A2)
    emit(0x394066A3)
    emit(enc_b(pc(), FN_GET_OP_CLASS, link=True))
    emit(enc_mov_reg(2, 0, is64=False))
    emit(0xB9409BE1)
    emit(0xF9400BE0)
    emit(0xF94017E8)
    emit(enc_b(pc(), PLT_STRINGPRINTF, link=True))
    br("ret_done")

    label("do_acs")
    emit(enc_adrp(pc(), STR_ACS_FMT, 0))
    emit(enc_add_imm(0, 0, STR_ACS_FMT & 0xFFF))
    emit(enc_add_imm(1, 31, 0x30))
    emit(0xF94017E8)
    emit(enc_b(pc(), PLT_STRINGPRINTF, link=True))

    label("ret_done")
    emit(0xA9407BFD)
    emit(enc_add_imm(31, 31, 0xA0))
    emit(0xD65F03C0)

    label("fallback")
    emit(0xA94107E0)
    emit(0xA94223E2)
    emit(0xA9407BFD)
    emit(enc_add_imm(31, 31, 0xA0))

    label("orig_tail")
    emit(enc_b(pc(), PLT_STRINGPRINTF, link=False))

    for idx, kind, name, extra in fixups:
        addr = TRAMP_FMT + idx * 4
        target = labels[name]
        if kind == "b":
            insns[idx] = enc_b(addr, target, link=extra)
        elif kind == "bcond":
            insns[idx] = enc_bcond(addr, target, extra)
        elif kind == "cbz":
            rt, nz, is64 = extra
            insns[idx] = enc_cbz(addr, target, rt, nz=nz, is64=is64)

    code = b"".join(struct.pack("<I", w) for w in insns)
    assert TRAMP_FMT + len(code) <= TRAMP_ACS
    data[TRAMP_FMT : TRAMP_FMT + len(code)] = code
    struct.pack_into("<I", data, CALL_SITE, enc_b(CALL_SITE, TRAMP_FMT, link=True))

    sw = [
        0xD503245F,
        0x721F011F,
        enc_bcond(TRAMP_ACS + 8, ACS_BRANCH + 4, 0),
        0xF9400E69,
        0x39409129,
        enc_cmp_imm(9, 128),
        enc_bcond(TRAMP_ACS + 24, ACS_BRANCH + 4, 0),
        enc_b(TRAMP_ACS + 28, 0x12FF4C, link=False),
    ]
    sw_bytes = b"".join(struct.pack("<I", w) for w in sw)
    assert TRAMP_ACS + len(sw_bytes) <= LOAD1_OFF + LOAD1_NEW
    data[TRAMP_ACS : TRAMP_ACS + len(sw_bytes)] = sw_bytes
    struct.pack_into("<I", data, ACS_BRANCH, enc_b(ACS_BRANCH, TRAMP_ACS, link=False))

    return bytes(data)


def main():
    if len(sys.argv) < 3 or len(sys.argv) > 4:
        raise SystemExit("Usage: hostapdpatch.py <stock-hostapd> <build-label> [outdir]")
    stock_path, label = sys.argv[1], sys.argv[2]
    outdir = sys.argv[3] if len(sys.argv) == 4 else "."
    raw = open(stock_path, "rb").read()
    stock_md5 = hashlib.md5(raw).hexdigest()
    patched = patch_hostapd(raw)
    patched_md5 = hashlib.md5(patched).hexdigest()

    os.makedirs(outdir, exist_ok=True)
    pname = f"hostapd-{stock_md5}.zstp"
    pout = os.path.join(outdir, pname)

    with tempfile.TemporaryDirectory() as td:
        tmp_p = os.path.join(td, "hostapd.patched")
        tmp_v = os.path.join(td, "hostapd.verify")
        open(tmp_p, "wb").write(patched)
        subprocess.run(
            ["zstd", "-q", "-f", "-19", "--long=28", f"--patch-from={stock_path}", tmp_p, "-o", pout],
            check=True,
        )
        subprocess.run(
            ["zstd", "-q", "-f", "-d", "--long=28", f"--patch-from={stock_path}", pout, "-o", tmp_v],
            check=True,
        )
        got_md5 = hashlib.md5(open(tmp_v, "rb").read()).hexdigest()
        assert got_md5 == patched_md5, f"zstd round-trip mismatch: {got_md5} != {patched_md5}"

    row = f"hostapd {stock_md5} {patched_md5} {pname} {label}\n"
    open(os.path.join(outdir, f"hostapd-{stock_md5}.row"), "w", newline="\n").write(row)
    print(f"Built {pout} ({os.path.getsize(pout)} bytes)")
    print("row:", row.strip())


if __name__ == "__main__":
    main()
