#!/bin/sh
set -eu
umask 077
install -d /etc/iscsi /etc/nvme
if [ ! -s /etc/iscsi/initiatorname.iscsi ]; then
    name="$(iscsi-iname)"
    printf 'InitiatorName=%s\n' "$name" > /etc/iscsi/initiatorname.iscsi
fi
if [ ! -s /etc/nvme/hostid ]; then
    cat /proc/sys/kernel/random/uuid > /etc/nvme/hostid
fi
if [ ! -s /etc/nvme/hostnqn ]; then
    printf 'nqn.2014-08.org.nvmexpress:uuid:%s\n' "$(cat /etc/nvme/hostid)" > /etc/nvme/hostnqn
fi
