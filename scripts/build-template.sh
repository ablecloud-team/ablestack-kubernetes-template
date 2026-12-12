#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 || ! "$1" =~ ^(24\.04|26\.04)$ ]]; then
    printf 'Usage: %s <24.04|26.04> <new-output-directory>\n' "$0" >&2
    exit 2
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
release=$1
output="$(realpath -m "$2")"
cd "$repo"
test ! -e "$output"
lock="$repo/locks/$release.json"
cache="$(realpath -m "${CKS_DOWNLOAD_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/ablestack-cks-template}")"
series="$(jq -er .series "$lock")"
revision="$(jq -er .cloud_image_revision "$lock")"
base_sha256="$(jq -er .cloud_image_sha256 "$lock")"
base_dir="$cache/$series"
base_name="ubuntu-$release-server-cloudimg-amd64.img"
base_url="https://cloud-images.ubuntu.com/releases/$series/release-$revision"

mkdir -p "$base_dir" "$(dirname "$output")"
stage="$(mktemp -d "$(dirname "$output")/.cks-image.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/keyring" "$stage/artifacts"
chmod 700 "$stage/keyring"

download() {
    local url=$1 file=$2
    curl -fLsS --retry 3 --output "$file.part" "$url"
    mv -f -- "$file.part" "$file"
}

# Restrict gpgv to the documented Canonical cloud-image key.
fpr=D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81
(
    flock 9
    if [[ ! -s "$cache/canonical-uec.asc" ]]; then
        download "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$fpr" "$cache/canonical-uec.asc"
    fi
) 9>"$cache/key-download.lock"
gpg --batch --homedir "$stage/keyring" --quiet --import "$cache/canonical-uec.asc"
gpg --batch --homedir "$stage/keyring" --export "$fpr" > "$stage/keyring/uec.gpg"
test -s "$stage/keyring/uec.gpg"

(
    flock 9
    for f in SHA256SUMS SHA256SUMS.gpg; do
        if [[ ! -s "$base_dir/$f.$revision" ]]; then
            download "$base_url/$f" "$base_dir/$f.$revision"
        fi
    done
    gpgv --keyring "$stage/keyring/uec.gpg" "$base_dir/SHA256SUMS.gpg.$revision" "$base_dir/SHA256SUMS.$revision"
    signed_sha256="$(awk -v image="$base_name" '$2 == image || $2 == "*"image { print $1 }' "$base_dir/SHA256SUMS.$revision")"
    test "$signed_sha256" = "$base_sha256"
    if [[ ! -s "$base_dir/$base_name.$revision" ]]; then
        download "$base_url/$base_name" "$base_dir/$base_name.$revision"
    fi
    printf '%s  %s\n' "$base_sha256" "$base_dir/$base_name.$revision" | sha256sum --check
    cp "$base_dir/SHA256SUMS.$revision" "$stage/artifacts/canonical.SHA256SUMS"
    cp "$base_dir/SHA256SUMS.gpg.$revision" "$stage/artifacts/canonical.SHA256SUMS.gpg"
) 9>"$base_dir/$revision.download.lock"

accelerator="${CKS_ACCELERATOR:-kvm}"
case "$accelerator" in
    kvm) test -c /dev/kvm ;;
    tcg) ;;
    *) printf 'Unsupported accelerator: %s\n' "$accelerator" >&2; exit 2 ;;
esac
ssh-keygen -q -t ed25519 -N '' -f "$stage/build-key"
packer init builders
packer build -color=false \
    -var "accelerator=$accelerator" \
    -var "base_image=$base_dir/$base_name.$revision" \
    -var "base_sha256=$base_sha256" \
    -var "build_dir=$stage" \
    -var "ssh_key=$stage/build-key" \
    -var "series=$series" \
    -var "apt_snapshot=$(jq -er .apt_snapshot "$lock")" \
    -var "kernel_abi=$(jq -er .kernel_abi "$lock")" \
    -var "containerd_version=$(jq -r '.containerd_version // empty' "$lock")" \
    -var "runc_version=$(jq -r '.runc_version // empty' "$lock")" \
    builders

image="ablestack-cks-ubuntu-$release-amd64.qcow2"
qemu-img check "$stage/image/template.qcow2"
mv "$stage/image/template.qcow2" "$stage/artifacts/$image"
mv "$stage/packages.tsv" "$stage/guest-report.txt" "$stage/artifacts/"
python3 "$repo/scripts/write-metadata.py" "$lock" "$base_url/$base_name" "$stage/artifacts/$image"
(
    cd "$stage/artifacts"
    sha256sum "$image" manifest.json sbom.cdx.json packages.tsv guest-report.txt \
        canonical.SHA256SUMS canonical.SHA256SUMS.gpg > SHA256SUMS
)
mv -T --no-clobber "$stage/artifacts" "$output"
test ! -e "$stage/artifacts"
printf 'Build artifacts: %s\n' "$output"
