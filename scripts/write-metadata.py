#!/usr/bin/env python3
"""Describe the verified QCOW2 and installed Debian packages."""

import csv
import json
from pathlib import Path
import subprocess
import sys
from urllib.parse import quote


def command(*args):
    return subprocess.check_output(args, text=True).strip()


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def main():
    lock_path, base_url, image_path = sys.argv[1:]
    image = Path(image_path)
    artifacts = image.parent
    lock = json.loads(Path(lock_path).read_text(encoding="utf-8"))
    info = json.loads(command("qemu-img", "info", "--output=json", str(image)))
    if info["format"] != "qcow2" or "backing-filename" in info:
        raise ValueError("Expected a standalone QCOW2")

    components = []
    installed = {}
    with (artifacts / "packages.tsv").open(encoding="utf-8", newline="") as listing:
        for name, version, architecture in csv.reader(listing, delimiter="\t"):
            installed[name] = version
            purl = f"pkg:deb/ubuntu/{name}@{quote(version, safe='')}?arch={architecture}&distro={lock['series']}"
            components.append({
                "type": "library",
                "name": name,
                "version": version,
                "bom-ref": purl,
                "purl": purl,
            })

    for name in ("containerd", "runc"):
        expected = lock.get(f"{name}_version")
        if expected and installed[name] != expected:
            raise ValueError(f"{name} version drifted from lock: {installed[name]} != {expected}")
    image_sha256 = command("sha256sum", str(image)).split()[0]
    expected_kernel = f"linux-image-{lock['kernel_abi']}"
    if expected_kernel not in installed:
        raise ValueError(f"Kernel package not found: {expected_kernel}")

    manifest = {
        **lock,
        "base_image_url": base_url,
        "source_commit": command("git", "rev-parse", "HEAD"),
        "worktree_dirty": bool(command("git", "status", "--porcelain")),
        "image": image.name,
        "sha256": image_sha256,
        "virtual_size_bytes": info["virtual-size"],
        "installed_kernel_package": installed[expected_kernel],
        "containerd_version": installed["containerd"],
        "runc_version": installed["runc"],
        "mold": {
            "guest_os": f"Ubuntu {lock['release']} LTS",
            "hypervisor": "KVM",
            "format": "QCOW2",
            "forcks": True,
        },
    }
    write_json(artifacts / "manifest.json", manifest)
    write_json(artifacts / "sbom.cdx.json", {
        "bomFormat": "CycloneDX",
        "specVersion": "1.6",
        "version": 1,
        "metadata": {
            "component": {
                "type": "operating-system",
                "name": f"ABLESTACK CKS Ubuntu {lock['release']}",
                "version": lock["cloud_image_revision"],
                "hashes": [{"alg": "SHA-256", "content": image_sha256}],
            }
        },
        "components": components,
    })


if __name__ == "__main__":
    main()
