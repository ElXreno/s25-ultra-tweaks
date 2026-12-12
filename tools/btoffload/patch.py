import os
import re
import sys


def die(msg):
    sys.stderr.write(f"Error: {msg}\n")
    sys.exit(1)


def replace_once(text, target, replacement, label):
    n = text.count(target)
    if n != 1:
        die(f"{label}: expected 1 match, found {n}")
    return text.replace(target, replacement, 1)


def patch_method(src, sig_re, fn, label):
    m = re.search(rf"(^\.method[^\n]*\b{sig_re}[^\n]*\n.*?^\.end method)", src, re.M | re.S)
    if not m:
        die(f"{label}: method not found")
    patched = fn(m.group(1))
    if patched == m.group(1):
        die(f"{label}: no change applied")
    return src[:m.start()] + patched + src[m.end():]


def patch_check_hq(body):
    m = re.search(
        r"(\s+const/4 v1, 0x4\s+(?:\.line \d+\s+)?invoke-virtual \{p0, p1, v1\}, Lcom/android/bluetooth/a2dp/A2dpService;->getCodecEnabled\(Landroid/bluetooth/BluetoothDevice;I\)I\s+move-result v1\s+const/16 v2, 0x8\s+(?:\.line \d+\s+)?invoke-virtual \{p0, p1, v2\}, Lcom/android/bluetooth/a2dp/A2dpService;->getCodecEnabled\(Landroid/bluetooth/BluetoothDevice;I\)I\s+move-result p0\s+const/4 p1, 0x1\s+)if-eq v1, p1, :cond_\w+\s+(if-ne p0, p1, :cond_\w+)",
        body,
    )
    if not m:
        die("checkHqCodecState: pattern not found")
    return body[:m.start()] + m.group(1) + m.group(2) + body[m.end():]


def patch_is_offload_codec(body):
    m = re.search(
        r"(:cond_\w+\s+)(const/16 v0, 0x100\s+if-ne p1, v0, (:cond_\w+)\s+const-string p1, \"hifi\")",
        body,
    )
    if not m:
        die("isOffloadSupportedCodec: hifi branch not found")
    ok_m = re.search(r"const-string v0, \"ssc\"\s+(?:\.line \d+\s+)?invoke-virtual \{p0, v0\}, Ljava/lang/String;->contains\(Ljava/lang/CharSequence;\)Z\s+move-result v0\s+if-nez v0, (:cond_\w+)", body)
    if not ok_m:
        die("isOffloadSupportedCodec: ok label not found")
    ok_lbl = ok_m.group(1)
    extra = (
        "const/16 v0, 0x40\n\n"
        "    if-ne p1, v0, :cond_ldac_skip\n\n"
        "    const-string v0, \"ldac\"\n\n"
        "    invoke-virtual {p0, v0}, Ljava/lang/String;->contains(Ljava/lang/CharSequence;)Z\n\n"
        "    move-result v0\n\n"
        f"    if-nez v0, {ok_lbl}\n\n"
        "    :cond_ldac_skip\n"
        "    const/4 v0, 0x2\n\n"
        "    if-ne p1, v0, :cond_aac_skip\n\n"
        "    const-string v0, \"aac\"\n\n"
        "    invoke-virtual {p0, v0}, Ljava/lang/String;->contains(Ljava/lang/CharSequence;)Z\n\n"
        "    move-result v0\n\n"
        f"    if-nez v0, {ok_lbl}\n\n"
        "    :cond_aac_skip\n    "
    )
    return body[:m.start()] + m.group(1) + extra + m.group(2) + body[m.end():]


def patch_is_offload_next(body):
    body = replace_once(
        body,
        'const-string p1, "isOffloadSupportedNextCodec LDAC will be used"\n\n    invoke-static {p0, p1}, Landroid/util/Log;->d(Ljava/lang/String;Ljava/lang/String;)I\n\n    return v1',
        'const-string p1, "isOffloadSupportedNextCodec LDAC will be used"\n\n    invoke-static {p0, p1}, Landroid/util/Log;->d(Ljava/lang/String;Ljava/lang/String;)I\n\n    return v2',
        "isOffloadSupportedNextCodec(LDAC)",
    )
    body = replace_once(
        body,
        'const-string p1, "isOffloadSupportedNextCodec AAC will be used"\n\n    invoke-static {p0, p1}, Landroid/util/Log;->d(Ljava/lang/String;Ljava/lang/String;)I\n\n    return v1',
        'const-string p1, "isOffloadSupportedNextCodec AAC will be used"\n\n    invoke-static {p0, p1}, Landroid/util/Log;->d(Ljava/lang/String;Ljava/lang/String;)I\n\n    return v2',
        "isOffloadSupportedNextCodec(AAC)",
    )
    return body


def patch_set_audio_state(body):
    m = re.search(
        r"(iget p1, p0, Lcom/android/bluetooth/a2dp/A2dpServiceHelper;->mCurCodecId:I\s+if-eqz p1, (:cond_\w+)\s+)(const/16 v0, 0x80)",
        body,
    )
    if not m:
        die("setA2dpAudioState: mCurCodecId check not found")
    ok_lbl = m.group(2)
    extra = (
        "const/16 v0, 0x40\n\n"
        f"    if-eq p1, v0, {ok_lbl}\n\n"
        "    const/4 v0, 0x2\n\n"
        f"    if-eq p1, v0, {ok_lbl}\n\n"
        "    const/16 v0, 0x8\n\n"
        f"    if-eq p1, v0, {ok_lbl}\n\n    "
    )
    return body[:m.start()] + m.group(1) + extra + m.group(3) + body[m.end():]


def main():
    if len(sys.argv) != 2:
        die("usage: patch.py <apktool_decoded_dir>")
    root = sys.argv[1]
    svc = None
    hlp = None
    for base, _, names in os.walk(root):
        if "A2dpService.smali" in names:
            p = os.path.join(base, "A2dpService.smali")
            if p.endswith("com/android/bluetooth/a2dp/A2dpService.smali"):
                svc = p
        if "A2dpServiceHelper.smali" in names:
            p = os.path.join(base, "A2dpServiceHelper.smali")
            if p.endswith("com/android/bluetooth/a2dp/A2dpServiceHelper.smali"):
                hlp = p
    if not svc or not hlp:
        die(f"missing target smali files (svc={svc}, hlp={hlp})")

    s_src = open(svc, "r", encoding="utf-8").read()
    s_src = patch_method(s_src, r"checkHqCodecState\(Landroid/bluetooth/BluetoothDevice;\)Z", patch_check_hq, "checkHqCodecState")
    s_src = patch_method(s_src, r"isOffloadSupportedCodec\(I\)Z", patch_is_offload_codec, "isOffloadSupportedCodec")
    s_src = patch_method(s_src, r"isOffloadSupportedNextCodec\(Landroid/bluetooth/BluetoothDevice;I\)Z", patch_is_offload_next, "isOffloadSupportedNextCodec")
    open(svc, "w", encoding="utf-8").write(s_src)

    h_src = open(hlp, "r", encoding="utf-8").read()
    h_src = patch_method(h_src, r"setA2dpAudioState\(I\)V", patch_set_audio_state, "setA2dpAudioState")
    open(hlp, "w", encoding="utf-8").write(h_src)

    print(svc)
    print(hlp)


if __name__ == "__main__":
    main()
