#!/usr/bin/env bash
set -euo pipefail

series=${1:?Ubuntu series}
kernel_abi=${2:?kernel ABI}
build_dir=/tmp/cks-template
gpu_dir="$build_dir/gpu-assets"
readarray -t lock < <(python3 - "$gpu_dir/nvidia.json" "$series" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as f:
    lock = json.load(f)
driver = lock["driver"][sys.argv[2]]
print(driver["version"])
print(driver["modules"])
print(lock["toolkit"]["version"])
print(lock["toolkit"]["fingerprint"])
print(driver.get("snapshot", ""))
PY
)
test "${#lock[@]}" -eq 5
driver_version=${lock[0]}
modules_version=${lock[1]}
toolkit_version=${lock[2]}
fingerprint=${lock[3]}
driver_snapshot=${lock[4]}

key_dir=$(mktemp -d)
trap 'rm -rf -- "$key_dir"' EXIT
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey > "$key_dir/downloaded.asc"
gpg --batch --homedir "$key_dir" --quiet --import "$key_dir/downloaded.asc"
gpg --batch --homedir "$key_dir" --export "$fingerprint" > "$key_dir/apt.gpg"
test -s "$key_dir/apt.gpg"
install -m 0644 "$key_dir/apt.gpg" /usr/share/keyrings/ablestack-nvidia-toolkit.gpg

combined="$build_dir/gpu-snapshot.sources"
cp "$build_dir/ubuntu-snapshot.sources" "$combined"
cat >> "$combined" <<'SOURCES'

Types: deb
URIs: https://nvidia.github.io/libnvidia-container/stable/deb/amd64/
Suites: /
Signed-By: /usr/share/keyrings/ablestack-nvidia-toolkit.gpg
SOURCES
if [[ -n "$driver_snapshot" ]]; then
    cat >> "$combined" <<SOURCES

Types: deb
URIs: https://snapshot.ubuntu.com/ubuntu/$driver_snapshot/
Suites: $series-updates $series-security
Components: restricted
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
Check-Valid-Until: no
SOURCES
fi
apt_options=(-o "Dir::Etc::sourcelist=$combined" -o Dir::Etc::sourceparts=- -o DPkg::Lock::Timeout=120)
if [[ -n "$driver_snapshot" ]]; then
    preferences="$build_dir/nvidia-apt.preferences"
    cat > "$preferences" <<PREFERENCES
Package: nvidia-*-580-server* libnvidia-*-580-server*
Pin: version $driver_version
Pin-Priority: 1001
PREFERENCES
    apt_options+=(-o "Dir::Etc::preferences=$preferences")
fi
apt-get "${apt_options[@]}" update
apt-get "${apt_options[@]}" install -y --no-install-recommends \
    "linux-modules-nvidia-580-server-open-$kernel_abi=$modules_version" \
    "nvidia-headless-no-dkms-580-server-open=$driver_version" \
    "nvidia-utils-580-server=$driver_version" "nvidia-kernel-common-580-server=$driver_version" \
    "libnvidia-container1=$toolkit_version" "libnvidia-container-tools=$toolkit_version" \
    "nvidia-container-toolkit-base=$toolkit_version" "nvidia-container-toolkit=$toolkit_version"
test -n "$(modinfo -k "$kernel_abi" -F signer nvidia)"
nvidia-ctk runtime configure --runtime=containerd
systemctl enable nvidia-cdi-refresh.path

if [[ -s "$gpu_dir/images.tsv" ]]; then
    install -d /usr/local/share/ablestack/cks-gpu
    install -m 0644 "$gpu_dir/images.tsv" "$gpu_dir/"*.oci.tar /usr/local/share/ablestack/cks-gpu/
    install -m 0755 "$build_dir/import-gpu-images.sh" /usr/local/sbin/cks-import-gpu-images
    install -m 0644 "$build_dir/cks-gpu-images.service" /etc/systemd/system/cks-gpu-images.service
    systemctl enable cks-gpu-images.service
fi
