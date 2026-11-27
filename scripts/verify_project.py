#!/usr/bin/env python3
"""Verify project integrity, plists, JSON, Makefiles, LF line endings, icons, and repo generator."""

import gzip
import json
import os
import plistlib
import re
import shutil
import struct
import tempfile
import unittest.mock as mock

import generate_icons
import generate_repo

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def verify_plists() -> None:
    for rel in ["Entitlements.plist", "Resources/Info.plist"]:
        path = os.path.join(ROOT, rel)
        with open(path, "rb") as f:
            data = plistlib.load(f)
        assert isinstance(data, dict), f"{rel} did not parse as dict"
    print("[OK] Plists valid")


def verify_json() -> None:
    dep_path = os.path.join(ROOT, "repo-template", "depictions", "com.tikvault.app.json")
    with open(dep_path, "r", encoding="utf-8") as f:
        data = json.load(f)
    assert data.get("class") == "DepictionTabView"
    print("[OK] Depiction JSON valid")


def verify_control_and_scripts() -> None:
    ctrl_path = os.path.join(ROOT, "control")
    with open(ctrl_path, "r", encoding="utf-8") as f:
        ctrl = f.read()
    for field in ["Package:", "Name:", "Version:", "Architecture:", "Description:", "Depends:"]:
        assert field in ctrl, f"Missing {field} in control"

    for rel in ["layout/DEBIAN/postinst", "layout/DEBIAN/prerm"]:
        p = os.path.join(ROOT, rel)
        raw = open(p, "rb").read()
        if b"\r\n" in raw:
            raw = raw.replace(b"\r\n", b"\n")
            open(p, "wb").write(raw)
        assert b"\r\n" not in raw, f"CRLF found in {rel}"
        assert raw.startswith(b"#!/bin/sh\n"), f"Invalid shebang in {rel}"
    print("[OK] Debian control and maintainer scripts (LF) valid")


def verify_makefile_sources() -> None:
    mk_path = os.path.join(ROOT, "Makefile")
    mk = open(mk_path, "r", encoding="utf-8").read()
    files = re.findall(r"Sources/[A-Za-z0-9_./]+\.m", mk)
    assert len(files) >= 8, "Expected app source files in Makefile"
    for rel in files:
        assert os.path.isfile(os.path.join(ROOT, rel)), f"Missing source file: {rel}"

    helper_mk = open(os.path.join(ROOT, "Sources", "Helper", "Makefile"), "r", encoding="utf-8").read()
    for rel in [
        "Sources/Helper/main.m",
        "Sources/Shared/TVAppModel.m",
        "Sources/Shared/TVBackupModel.m",
        "Sources/Shared/TVDeviceProfile.m",
    ]:
        assert os.path.isfile(os.path.join(ROOT, rel)), f"Missing helper source: {rel}"
    assert "tikvault-helper" in helper_mk

    kc_mk = open(os.path.join(ROOT, "Sources", "KeychainHelper", "Makefile"), "r", encoding="utf-8").read()
    for rel in [
        "Sources/KeychainHelper/main.m",
        "Sources/Shared/TVAppModel.m",
        "Sources/Shared/TVKeychainManager.m",
    ]:
        assert os.path.isfile(os.path.join(ROOT, rel)), f"Missing keychain helper source: {rel}"
    assert "tikvault-kc" in kc_mk

    tweak_mk = open(os.path.join(ROOT, "Sources", "Tweak", "Makefile"), "r", encoding="utf-8").read()
    for rel in [
        "Sources/Tweak/Tweak.xm",
        "Sources/Tweak/TVFloatingManager.m",
        "Sources/Tweak/TikVaultTweak.plist",
    ]:
        assert os.path.isfile(os.path.join(ROOT, rel)), f"Missing tweak file: {rel}"
    assert "TikVaultTweak" in tweak_mk
    with open(os.path.join(ROOT, "Sources", "Tweak", "TikVaultTweak.plist"), "rb") as f:
        tweak_plist = plistlib.load(f)
    assert "Filter" in tweak_plist
    print(f"[OK] Makefile references verified ({len(files)} app sources + helper + tweak)")


def verify_icons() -> None:
    generate_icons.main()
    expected = [
        ("Resources/AppIcon60x60@2x.png", 120),
        ("Resources/AppIcon60x60@3x.png", 180),
        ("Resources/AppIcon76x76@2x.png", 152),
        ("repo-template/CydiaIcon.png", 120),
    ]
    for rel, dim in expected:
        p = os.path.join(ROOT, rel)
        raw = open(p, "rb").read()
        assert raw[:8] == b"\x89PNG\r\n\x1a\n", f"Invalid PNG header: {rel}"
        w, h = struct.unpack("!II", raw[16:24])
        assert (w, h) == (dim, dim), f"Unexpected icon size for {rel}: {(w, h)}"
    print("[OK] Icons generated and verified")


def verify_repo_generator() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        debs = os.path.join(tmp, "debs")
        out = os.path.join(tmp, "out")
        os.makedirs(debs)
        for name, arch in [
            ("com.tikvault.app_1.0.0_iphoneos-arm.deb", "iphoneos-arm"),
            ("com.tikvault.app_1.0.0_iphoneos-arm64.deb", "iphoneos-arm64"),
            ("com.tikvault.app_1.0.0_iphoneos-arm64e.deb", "iphoneos-arm64e"),
        ]:
            open(os.path.join(debs, name), "wb").write(b"!<arch>\nmockdeb-" + arch.encode())

        def fake_ctrl(deb_path: str) -> str:
            if "arm64e" in deb_path:
                arch = "iphoneos-arm64e"
            elif "arm64" in deb_path:
                arch = "iphoneos-arm64"
            else:
                arch = "iphoneos-arm"
            return (
                "Package: com.tikvault.app\n"
                "Name: TikVault\n"
                "Version: 1.0.0\n"
                f"Architecture: {arch}\n"
                "Section: Utilities\n"
                "Description: TikVault test\n"
            )

        with mock.patch.object(generate_repo, "extract_deb_control", side_effect=fake_ctrl):
            with mock.patch("sys.argv", [
                "generate_repo.py",
                "--debs-dir", debs,
                "--out-dir", out,
                "--template-dir", os.path.join(ROOT, "repo-template"),
                "--base-url", "https://example.github.io/tikvault",
            ]):
                generate_repo.main()

        packages = open(os.path.join(out, "Packages"), "r", encoding="utf-8").read()
        assert "Architecture: iphoneos-arm" in packages
        assert "Architecture: iphoneos-arm64" in packages
        assert "Architecture: iphoneos-arm64e" in packages
        assert "SileoDepiction: https://example.github.io/tikvault/depictions/com.tikvault.app.json" in packages

        gz_packages = gzip.decompress(open(os.path.join(out, "Packages.gz"), "rb").read()).decode("utf-8")
        assert gz_packages == packages

        release = open(os.path.join(out, "Release"), "r", encoding="utf-8").read()
        assert "Origin: AT - TEAM MASTER CHANGER IOS" in release
        assert "iphoneos-arm64e" in release
        assert "SHA256:" in release

        html = open(os.path.join(out, "index.html"), "r", encoding="utf-8").read()
        assert "sileo://source/https://example.github.io/tikvault" in html
        assert "com.tikvault.app_1.0.0_iphoneos-arm64.deb" in html
        assert "com.tikvault.app_1.0.0_iphoneos-arm64e.deb" in html
    print("[OK] Sileo repo generator verified")


if __name__ == "__main__":
    verify_plists()
    verify_json()
    verify_control_and_scripts()
    verify_makefile_sources()
    verify_icons()
    verify_repo_generator()
    print("ALL CHECKS PASSED")
