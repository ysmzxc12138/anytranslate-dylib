#!/usr/bin/env python3
"""
把 libAnyTranslate.dylib 注入 IPA 并（可选）用你的证书重签名。
仅用于你拥有或已获得授权的 App IPA。

依赖: pip3 install lief
用法:
  python3 inject.py --ipa input.ipa --dylib libAnyTranslate.dylib --out injected.ipa
  python3 inject.py --ipa input.ipa --dylib libAnyTranslate.dylib --out signed.ipa \
      --sign "iPhone Developer: Your Name (TEAMID)"
"""

import argparse
import os
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

LOAD_PATH = "@executable_path/Frameworks/libAnyTranslate.dylib"
RPATH = "@executable_path/Frameworks"
DYLIB_NAME = "libAnyTranslate.dylib"


def add_to_zip(zf: zipfile.ZipFile, src: Path, arcname: str):
    info = zipfile.ZipInfo(arcname)
    st = src.stat()
    info.date_time = (1980, 1, 1, 0, 0, 0)
    info.external_attr = (st.st_mode & 0xFFFF) << 16
    info.compress_type = zipfile.ZIP_DEFLATED
    zf.writestr(info, src.read_bytes())


def codesign(path: Path, identity: str, entitlements: Path | None):
    cmd = ["codesign", "--force", "--sign", identity, "--timestamp=none"]
    if entitlements is not None:
        cmd += ["--entitlements", str(entitlements)]
    cmd.append(str(path))
    subprocess.run(cmd, check=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ipa", required=True, help="输入 IPA 路径")
    ap.add_argument("--dylib", required=True, help="编译好的 libAnyTranslate.dylib")
    ap.add_argument("--out", required=True, help="输出 IPA 路径")
    ap.add_argument("--sign", default="", help="签名证书 Common Name，留空则仅注入不签名")
    args = ap.parse_args()

    try:
        import lief
    except ImportError:
        sys.exit("缺少依赖: pip3 install lief")

    ipa = Path(args.ipa).resolve()
    dylib = Path(args.dylib).resolve()
    out = Path(args.out).resolve()
    if not ipa.is_file() or not dylib.is_file():
        sys.exit("输入 IPA 或 dylib 不存在")

    with tempfile.TemporaryDirectory(prefix="at_inject_") as td:
        work = Path(td)
        with zipfile.ZipFile(ipa) as zf:
            zf.extractall(work)

        apps = list((work / "Payload").glob("*.app"))
        if len(apps) != 1:
            sys.exit(f"Payload 下预期 1 个 .app，实际找到 {len(apps)} 个")
        app = apps[0]

        info_plist = app / "Info.plist"
        with open(info_plist, "rb") as f:
            info = plistlib.load(f)
        exe_name = info.get("CFBundleExecutable")
        if not exe_name:
            sys.exit("Info.plist 缺少 CFBundleExecutable")
        exe = app / exe_name
        if not exe.is_file():
            sys.exit(f"找不到主程序 {exe}")

        parsed = lief.MachO.parse(str(exe))
        if parsed is None:
            sys.exit("无法解析主程序 Mach-O")
        try:
            count = parsed.size if hasattr(parsed, "size") else len(parsed)
        except TypeError:
            count = 1
        if count > 1:
            sys.exit("主程序是 Fat 二进制，请先瘦身/arm64 后再注入")
        binary = parsed.at(0) if hasattr(parsed, "at") else parsed

        # 检查 FairPlay 加密
        for cmd in binary.commands:
            if isinstance(cmd, lief.MachO.EncryptionInfo64) and getattr(cmd, "cryptid", 0) > 0:
                sys.exit("目标 App 仍被 FairPlay 加密，需先获取已解密的 IPA 才能注入")

        has_load = any(isinstance(c, lief.MachO.LoadDylib) and LOAD_PATH in c.name
                       for c in binary.commands)
        has_rpath = any(isinstance(c, lief.MachO.RPath) and RPATH in c.path
                        for c in binary.commands)

        if not has_rpath:
            if hasattr(binary, "add_rpath"):
                binary.add_rpath(RPATH)
            else:
                binary.append_command(lief.MachO.RPath(RPATH), offset=0)
        if not has_load:
            if hasattr(binary, "add_library"):
                binary.add_library(LOAD_PATH)
            else:
                binary.add_load_dylib(LOAD_PATH)
        binary.write(str(exe))

        # 保留原 entitlements，重签时必须带上
        ent_file = None
        if args.sign:
            res = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(app)],
                                 capture_output=True, text=True)
            if res.returncode == 0 and res.stdout.strip():
                ent_file = work / "entitlements.plist"
                ent_file.write_text(res.stdout, encoding="utf-8")

        frameworks = app / "Frameworks"
        frameworks.mkdir(exist_ok=True)
        dest = frameworks / DYLIB_NAME
        shutil.copy2(dylib, dest)
        os.chmod(dest, 0o755)

        if args.sign:
            codesign(dest, args.sign, None)
            codesign(app, args.sign, ent_file)

        out.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(out, "w") as zf:
            for path in sorted(work.rglob("*")):
                if path.is_file():
                    add_to_zip(zf, path, str(path.relative_to(work)))

        print(f"完成: {out}")
        if args.sign:
            print(f"已用证书重签: {args.sign}")
        else:
            print("未签名，请用 Sideloadly / AltStore / iOS App Signer 等工具重签后安装")


if __name__ == "__main__":
    main()
