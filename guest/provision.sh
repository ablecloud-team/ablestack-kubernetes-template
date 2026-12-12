#!/usr/bin/env bash
set -euo pipefail

series=${1:?Ubuntu series}
snapshot=${2:?Ubuntu APT snapshot}
kernel_abi=${3:?Kernel ABI}
containerd_version=${4:-}
runc_version=${5:-}
profile=${6:-base}
build_dir=/tmp/cks-template

# shellcheck source=/dev/null
. /etc/os-release
test "$VERSION_CODENAME" = "$series"
test "$(uname -r)" = "$kernel_abi"
cloud-init --version
cat > "$build_dir/ubuntu-snapshot.sources" <<SOURCES
Types: deb
URIs: https://snapshot.ubuntu.com/ubuntu/$snapshot/
Suites: $series $series-updates $series-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
Check-Valid-Until: no
SOURCES

apt_options=(
    -o "Dir::Etc::sourcelist=$build_dir/ubuntu-snapshot.sources"
    -o Dir::Etc::sourceparts=-
    -o DPkg::Lock::Timeout=120
)
packages=(
    ca-certificates curl wget eject procps openssh-server
    cloud-init cloud-guest-utils qemu-guest-agent
    conntrack ethtool iproute2 iptables nftables socat
    "containerd${containerd_version:+=$containerd_version}"
    "runc${runc_version:+=$runc_version}"
    e2fsprogs xfsprogs gfs2-utils ceph-common
    nfs-common cifs-utils open-iscsi nvme-cli
    "linux-modules-$kernel_abi"
)
if [[ "$series" == noble ]]; then
    packages+=("linux-modules-extra-$kernel_abi")
fi
export DEBIAN_FRONTEND=noninteractive
systemctl stop apt-daily.timer apt-daily-upgrade.timer
apt-get "${apt_options[@]}" update
apt-get "${apt_options[@]}" install -y --no-install-recommends "${packages[@]}"

install -d /opt/bin /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i -E 's/^([[:space:]]*SystemdCgroup[[:space:]]*=[[:space:]]*)false/\1true/' /etc/containerd/config.toml
touch /etc/sysctl.conf
install -m 0644 "$build_dir/cloud.cfg" /etc/cloud/cloud.cfg.d/99-cks-template.cfg
# Mold exposes an ABLESTACK DMI product name. Discover the configured datasources at boot.
printf '%s\n' 'policy: enabled' > /etc/cloud/ds-identify.cfg
install -m 0644 "$build_dir/cks-cloudstack-datasource.service" /etc/systemd/system/cks-cloudstack-datasource.service
install -m 0644 "$build_dir/cks.sysctl" /etc/sysctl.d/90-cks.conf
install -m 0644 "$build_dir/cks.modules" /etc/modules-load.d/90-cks.conf
install -m 0755 "$build_dir/storage-identity.sh" /usr/local/sbin/cks-storage-identity
install -m 0644 "$build_dir/cks-storage-identity.service" /etc/systemd/system/cks-storage-identity.service
for unit in iscsid.service open-iscsi.service; do
    install -d "/etc/systemd/system/$unit.d"
    install -m 0644 "$build_dir/storage-identity.conf" "/etc/systemd/system/$unit.d/10-cks-storage-identity.conf"
done

# The image update cadence is controlled by its locked inputs and rebuilds.
cat > /etc/apt/apt.conf.d/99-cks-image <<'APT'
APT::Periodic::Enable "0";
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Unattended-Upgrade "0";
APT
systemctl disable apt-daily.timer apt-daily-upgrade.timer
systemctl daemon-reload
systemctl enable containerd.service cks-storage-identity.service cks-cloudstack-datasource.service
if [[ "$profile" == nvidia ]]; then
    "$build_dir/install-nvidia.sh" "$series" "$kernel_abi"
fi
systemctl restart containerd.service

while read -r module; do modprobe "$module"; done < "$build_dir/cks.modules"
sysctl -p /etc/sysctl.d/90-cks.conf

{
    printf 'OS=%s\n' "$PRETTY_NAME"
    uname -r
    containerd --version
    runc --version
    if [[ "$profile" == nvidia ]]; then
        nvidia-ctk --version
        modinfo -k "$kernel_abi" -F version nvidia
        modinfo -k "$kernel_abi" -F signer nvidia
    fi
    grep -E '^[[:space:]]*SystemdCgroup = true$' /etc/containerd/config.toml
    ctr plugins ls | awk '$2 == "cri" && $NF == "ok" { print; found=1 } END { exit !found }'
    lsmod
} > "$build_dir/guest-report.txt"
LC_ALL=C dpkg-query -W -f='${Package}\t${Version}\t${Architecture}\t${db:Status-Status}\n' |
    awk -F '\t' '$4=="installed" { print $1 "\t" $2 "\t" $3 }' |
    LC_ALL=C sort > "$build_dir/packages.tsv"
