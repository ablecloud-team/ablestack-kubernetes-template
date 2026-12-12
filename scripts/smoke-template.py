#!/usr/bin/env python3
"""Boot independent NoCloud guests and verify the sealed CKS image over SSH."""

import argparse
import json
from pathlib import Path
import socket
import subprocess
from tempfile import TemporaryDirectory
import time


def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, **kwargs)


def forwarded_port():
    with socket.socket() as connection:
        connection.bind(("127.0.0.1", 0))
        return connection.getsockname()[1]


def make_seed(work, index):
    run("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(work / "key"))
    (work / "meta-data").write_text(
        f"instance-id: cks-smoke-{index}\nlocal-hostname: cks-smoke-{index}\n",
        encoding="utf-8",
    )
    key = (work / "key.pub").read_text(encoding="utf-8").strip()
    (work / "user-data").write_text(
        f"#cloud-config\nssh_authorized_keys:\n  - {key}\n",
        encoding="utf-8",
    )
    run(
        "xorriso", "-as", "mkisofs", "-quiet", "-V", "cidata", "-joliet", "-rock",
        "-o", str(work / "seed.iso"), str(work / "meta-data"), str(work / "user-data"),
    )


def wait_for_ssh(process, ssh):
    deadline = time.monotonic() + 180
    while time.monotonic() < deadline and process.poll() is None:
        probe = subprocess.run(
            [*ssh, "true"], capture_output=True, text=True, timeout=8, check=False,
        )
        if probe.returncode == 0:
            return
        time.sleep(3)
    raise RuntimeError("Guest SSH is unavailable; see the serial console log")


def guest_ping(socket_path):
    with socket.socket(socket.AF_UNIX) as qga:
        qga.settimeout(12)
        qga.connect(str(socket_path))
        qga.sendall(b'{"execute":"guest-ping"}\n')
        with qga.makefile() as response:
            if json.loads(response.readline()) != {"return": {}}:
                raise RuntimeError("Guest agent did not return a successful ping")


CHECKS = r"""
set -euo pipefail
grep -qx 'policy: enabled' /etc/cloud/ds-identify.cfg
systemctl is-enabled cks-cloudstack-datasource.service
test "$(systemctl is-enabled iscsid.socket)" = masked
cloud-init status --wait --long
test "$(cloud-id)" = nocloud
grep -qx 'datasource_list: \[CloudStack, NoCloud\]' /etc/cloud/cloud.cfg.d/99-cks-template.cfg
getent passwd cloud
if getent passwd imagebuilder; then
    echo 'Image build account persisted' >&2
    exit 1
fi
sudo -n true
test -S /run/containerd/containerd.sock
sudo -n systemctl is-active containerd qemu-guest-agent cks-storage-identity
sudo -n ctr plugins ls | awk '$2 == "cri" && $NF == "ok" { print; found=1 } END { exit !found }'
sudo -n grep -E '^[[:space:]]*SystemdCgroup = true$' /etc/containerd/config.toml
for tool in mkfs.ext4 mkfs.xfs mkfs.gfs2 rbd mount.nfs mount.cifs iscsiadm nvme; do
    command -v "$tool"
done
while read -r module; do
    sudo -n modprobe "$module"
done < /etc/modules-load.d/90-cks.conf
test "$(sysctl -n net.ipv4.ip_forward)" = 1
test "$(sysctl -n net.bridge.bridge-nf-call-iptables)" = 1
test "$(sysctl -n net.bridge.bridge-nf-call-ip6tables)" = 1
root_source="$(findmnt -n -o SOURCE /)"
root_size="$(sudo -n blockdev --getsize64 "$root_source")"
test "$root_size" -gt "$1"
printf 'root_partition_bytes=%s\n' "$root_size"
test -e /sys/class/block/vda/device
test -e /dev/disk/by-label/CDROM
mount_dir="$(mktemp -d)"
sudo -n mount -o ro /dev/disk/by-label/CDROM "$mount_dir"
test "$(cat "$mount_dir/cks-probe")" = 'CKS ISO probe'
sudo -n umount "$mount_dir"
rmdir "$mount_dir"
printf 'kernel=%s\n' "$(uname -r)"
printf 'cpu_avx=%s\n' "$(grep -qw avx /proc/cpuinfo && echo yes || echo no)"
printf 'machine_id=%s\n' "$(cat /etc/machine-id)"
printf 'ssh_host_key=%s\n' "$(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | awk '{print $2}')"
printf 'iscsi_initiator=%s\n' "$(sudo -n cat /etc/iscsi/initiatorname.iscsi)"
printf 'nvme_hostnqn=%s\n' "$(sudo -n cat /etc/nvme/hostnqn)"
"""


def probe(image, output, accelerator, cpu, disk_size, index):
    with TemporaryDirectory(prefix="cks-smoke-") as temp:
        work = Path(temp)
        make_seed(work, index)
        disk = work / "disk.qcow2"
        run("qemu-img", "create", "-q", "-f", "qcow2", "-F", "qcow2", "-b", str(image), str(disk))
        run("qemu-img", "resize", "-q", str(disk), "+2G")
        (work / "cks-probe").write_text("CKS ISO probe\n", encoding="utf-8")
        run(
            "xorriso", "-as", "mkisofs", "-quiet", "-V", "CDROM", "-rock",
            "-o", str(work / "probe.iso"), str(work / "cks-probe"),
        )
        port = forwarded_port()
        qga = work / "qga.sock"
        command = [
            "qemu-system-x86_64", "-machine", f"q35,accel={accelerator}", "-cpu", cpu,
            "-smp", "2", "-m", "3072", "-display", "none", "-monitor", "none",
            "-serial", f"file:{output / f'guest-{index}-serial.log'}",
            "-drive", f"file={disk},if=virtio,format=qcow2", "-boot", "order=c",
            "-drive", f"file={work / 'seed.iso'},media=cdrom,format=raw,readonly=on",
            "-drive", f"file={work / 'probe.iso'},media=cdrom,format=raw,readonly=on",
            "-nic", f"user,model=virtio-net-pci,restrict=on,hostfwd=tcp:127.0.0.1:{port}-:22",
            "-device", "virtio-serial", "-chardev", f"socket,path={qga},server=on,wait=off,id=agent",
            "-device", "virtserialport,chardev=agent,name=org.qemu.guest_agent.0",
        ]
        ssh = [
            "ssh", "-i", str(work / "key"), "-p", str(port), "-o", "BatchMode=yes",
            "-o", "IdentitiesOnly=yes", "-o", "ConnectTimeout=5",
            "-o", "StrictHostKeyChecking=accept-new", "-o", f"UserKnownHostsFile={work / 'known_hosts'}",
            "cloud@127.0.0.1",
        ]
        with (output / f"guest-{index}-qemu.log").open("w", encoding="utf-8") as trace:
            process = subprocess.Popen(command, stdout=trace, stderr=trace)
            try:
                wait_for_ssh(process, ssh)
                result = run(
                    *ssh, "bash", "-s", "--", str(disk_size),
                    input=CHECKS, capture_output=True, timeout=180,
                ).stdout
                (output / f"guest-{index}-checks.txt").write_text(result, encoding="utf-8")
                guest_ping(qga)
                print(f"Guest {index}: boot, SSH, CRI, CD-ROM, root growth and QEMU guest-ping passed")
                return dict(line.split("=", 1) for line in result.splitlines() if "=" in line)
            except subprocess.CalledProcessError as error:
                (output / f"guest-{index}-checks.txt").write_text(
                    (error.stdout or "") + (error.stderr or ""), encoding="utf-8",
                )
                raise
            finally:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("image", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--accelerator", choices=("kvm", "tcg"), default="kvm")
    parser.add_argument("--cpu")
    args = parser.parse_args()
    image = args.image.resolve(strict=True)
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    info = json.loads(run("qemu-img", "info", "--output=json", str(image), capture_output=True).stdout)

    cpu = args.cpu or ("host" if args.accelerator == "kvm" else "max")
    guests = [probe(image, output, args.accelerator, cpu, info["virtual-size"], n) for n in (1, 2)]
    for key in ("machine_id", "ssh_host_key", "iscsi_initiator", "nvme_hostnqn"):
        if not guests[0][key] or guests[0][key] == guests[1][key]:
            raise RuntimeError(f"Guest {key} was duplicated")
    (output / "result.json").write_text(
        json.dumps({"accelerator": args.accelerator, "cpu_model": cpu, "guest_agent_ping": "passed", "guests": guests}, indent=2)
        + "\n",
        encoding="utf-8",
    )
    print(f"Instance identity separation passed. Evidence: {output}")


if __name__ == "__main__":
    main()
