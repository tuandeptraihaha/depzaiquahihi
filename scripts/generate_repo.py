#!/usr/bin/env python3
"""Build a Sileo/APT repository directory from compiled .deb packages."""

import argparse
import email.utils
import gzip
import hashlib
import os
import shutil
import subprocess
from typing import Dict, List, Tuple


def compute_hashes(data: bytes) -> Dict[str, str]:
    return {
        "MD5sum": hashlib.md5(data).hexdigest(),
        "SHA1": hashlib.sha1(data).hexdigest(),
        "SHA256": hashlib.sha256(data).hexdigest(),
        "SHA512": hashlib.sha512(data).hexdigest(),
    }


def extract_deb_control(deb_path: str) -> str:
    res = subprocess.run(["dpkg-deb", "-f", deb_path], capture_output=True, text=True, check=True)
    return res.stdout.strip()


def build_packages_index(debs_dir: str, out_debs_dir: str, base_url: str) -> str:
    os.makedirs(out_debs_dir, exist_ok=True)
    deb_files = sorted(f for f in os.listdir(debs_dir) if f.endswith(".deb"))
    if not deb_files:
        raise RuntimeError(f"No .deb files found in {debs_dir}")

    stanzas: List[str] = []
    for fname in deb_files:
        src = os.path.join(debs_dir, fname)
        dst = os.path.join(out_debs_dir, fname)
        shutil.copy2(src, dst)

        with open(dst, "rb") as f:
            raw = f.read()
        hashes = compute_hashes(raw)
        control_text = extract_deb_control(dst)

        lines = [line for line in control_text.splitlines() if line.strip()]
        has_depiction = any(l.lower().startswith("sileodepiction:") for l in lines)
        has_icon = any(l.lower().startswith("icon:") for l in lines)

        if base_url and not has_depiction:
            lines.append(f"SileoDepiction: {base_url.rstrip('/')}/depictions/com.tikvault.app.json")
        if base_url and not has_icon:
            lines.append(f"Icon: {base_url.rstrip('/')}/CydiaIcon.png")

        lines.append(f"Filename: debs/{fname}")
        lines.append(f"Size: {len(raw)}")
        lines.append(f"MD5sum: {hashes['MD5sum']}")
        lines.append(f"SHA1: {hashes['SHA1']}")
        lines.append(f"SHA256: {hashes['SHA256']}")
        lines.append(f"SHA512: {hashes['SHA512']}")

        stanzas.append("\n".join(lines))

    return "\n\n".join(stanzas) + "\n"


def write_release(out_dir: str, index_files: List[Tuple[str, bytes]]) -> None:
    now_rfc = email.utils.formatdate(usegmt=True)
    lines = [
        "Origin: AT - TEAM MASTER CHANGER IOS",
        "Label: AT - TEAM MASTER CHANGER IOS",
        "Suite: stable",
        "Version: 1.0",
        "Codename: ios",
        "Architectures: iphoneos-arm iphoneos-arm64 iphoneos-arm64e",
        "Components: main",
        "Description: Kho cài đặt AT - TEAM MASTER CHANGER IOS (Rootful, Rootless & RootHide).",
        f"Date: {now_rfc}",
    ]

    lines.append("MD5Sum:")
    for rel_name, data in index_files:
        lines.append(f" {hashlib.md5(data).hexdigest()} {len(data):16d} {rel_name}")

    lines.append("SHA1:")
    for rel_name, data in index_files:
        lines.append(f" {hashlib.sha1(data).hexdigest()} {len(data):16d} {rel_name}")

    lines.append("SHA256:")
    for rel_name, data in index_files:
        lines.append(f" {hashlib.sha256(data).hexdigest()} {len(data):16d} {rel_name}")

    with open(os.path.join(out_dir, "Release"), "wb") as f:
        f.write(("\n".join(lines) + "\n").encode("utf-8"))


def copy_templates(template_dir: str, out_dir: str, base_url: str, deb_names: List[str]) -> None:
    if not os.path.isdir(template_dir):
        return
    clean_base = base_url.rstrip("/") if base_url else ""
    rootful_deb = next((n for n in deb_names if n.endswith("_iphoneos-arm.deb")), "")
    rootless_deb = next((n for n in deb_names if n.endswith("_iphoneos-arm64.deb")), "")
    roothide_deb = next((n for n in deb_names if n.endswith("_iphoneos-arm64e.deb")), "")

    for root, _, files in os.walk(template_dir):
        rel_root = os.path.relpath(root, template_dir)
        target_root = out_dir if rel_root == "." else os.path.join(out_dir, rel_root)
        os.makedirs(target_root, exist_ok=True)
        for fname in files:
            src = os.path.join(root, fname)
            dst = os.path.join(target_root, fname)
            if fname.endswith((".html", ".json")):
                with open(src, "r", encoding="utf-8") as f:
                    text = f.read()
                text = text.replace("{{BASE_URL}}", clean_base)
                text = text.replace("{{ROOTFUL_DEB}}", rootful_deb)
                text = text.replace("{{ROOTLESS_DEB}}", rootless_deb)
                text = text.replace("{{ROOTHIDE_DEB}}", roothide_deb)
                with open(dst, "w", encoding="utf-8", newline="\n") as f:
                    f.write(text)
            else:
                shutil.copy2(src, dst)


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate Sileo APT repository")
    parser.add_argument("--debs-dir", required=True, help="Directory containing .deb packages")
    parser.add_argument("--out-dir", required=True, help="Output directory for Sileo repo")
    parser.add_argument("--template-dir", default="repo-template", help="Repo HTML/depiction template dir")
    parser.add_argument("--base-url", default="", help="Public HTTPS base URL of the Sileo repo")
    args = parser.parse_args()

    os.makedirs(args.out_dir, exist_ok=True)
    out_debs = os.path.join(args.out_dir, "debs")

    packages_text = build_packages_index(args.debs_dir, out_debs, args.base_url)
    packages_bytes = packages_text.encode("utf-8")

    packages_path = os.path.join(args.out_dir, "Packages")
    with open(packages_path, "wb") as f:
        f.write(packages_bytes)

    gz_bytes = gzip.compress(packages_bytes, mtime=0)
    with open(os.path.join(args.out_dir, "Packages.gz"), "wb") as f:
        f.write(gz_bytes)

    index_files: List[Tuple[str, bytes]] = [
        ("Packages", packages_bytes),
        ("Packages.gz", gz_bytes),
    ]

    zst_bin = shutil.which("zstd")
    if zst_bin:
        zst_path = os.path.join(args.out_dir, "Packages.zst")
        subprocess.run([zst_bin, "-q", "-f", "-19", packages_path, "-o", zst_path], check=True)
        with open(zst_path, "rb") as f:
            index_files.append(("Packages.zst", f.read()))

    write_release(args.out_dir, index_files)

    deb_names = sorted(f for f in os.listdir(out_debs) if f.endswith(".deb"))
    copy_templates(args.template_dir, args.out_dir, args.base_url, deb_names)
    print(f"Built Sileo repo in {args.out_dir} with {len(deb_names)} package(s).")


if __name__ == "__main__":
    main()
