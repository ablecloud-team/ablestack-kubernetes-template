#!/usr/bin/env bash
set -euo pipefail

cloud-init clean --logs --machine-id --seed --configs network
userdel --force --remove imagebuilder
for name in cloud ubuntu; do
    if getent passwd "$name" >/dev/null; then
        home="$(getent passwd "$name" | cut -d: -f6)"
        rm -f "$home/.ssh/authorized_keys" "$home/.ssh/authorized_keys2"
    fi
done
rm -f /etc/ssh/ssh_host_* /etc/sudoers.d/90-cloud-init-users
rm -f /etc/iscsi/initiatorname.iscsi /etc/nvme/hostid /etc/nvme/hostnqn
systemctl stop systemd-random-seed.service
rm -f /var/lib/systemd/random-seed
apt-get clean
rm -rf /var/lib/apt/lists/* /tmp/cks-template
sync
# Some builders expose a disk without discard, even for sparse QCOW2.
if ! fstrim /; then
    printf 'Template filesystem discard unavailable. Continuing with the QCOW2 compaction step.\n' >&2
fi
systemctl poweroff
