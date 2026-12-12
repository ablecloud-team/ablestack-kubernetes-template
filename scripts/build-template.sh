#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 || ! "$1" =~ ^(24\.04|26\.04)$ ]]; then
    printf 'Usage: %s <24.04|26.04> <new-output-directory> [base|nvidia]\n' "$0" >&2
    exit 2
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
release=$1
profile=${3:-base}
case "$profile" in
    base) suffix= ;;
    nvidia) suffix=-nvidia ;;
    *) printf 'Unsupported template profile: %s\n' "$profile" >&2; exit 2 ;;
esac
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
mkdir "$stage/keyring" "$stage/artifacts" "$stage/gpu-assets"
printf '%s\n' "$profile" > "$stage/gpu-assets/profile"
if [[ "$profile" == nvidia ]]; then
    nvidia_lock="$repo/locks/nvidia.json"
    cp "$nvidia_lock" "$stage/gpu-assets/nvidia.json"
    if [[ -n "${CKS_GPU_OCI_DIR:-}" ]]; then
        test -f "$CKS_GPU_OCI_DIR/device-plugin-v0.20.2.oci.tar"
        for archive in device-plugin-v0.20.2.oci.tar cuda-vectoradd-12.5.0.oci.tar; do
            source="$CKS_GPU_OCI_DIR/$archive"
            if [[ ! -f "$source" ]]; then
                continue
            fi
            expected=$(jq -er --arg name "$archive" '.images[$name].manifest' "$nvidia_lock")
            actual=$(tar -xOf "$source" index.json | jq -er '.manifests | if length == 1 then .[0].digest else error("single-architecture archive required") end')
            test "$actual" = "$expected"
            blob_sha=$(tar -xOf "$source" "blobs/sha256/${expected#sha256:}" | sha256sum)
            test "${blob_sha%% *}" = "${expected#sha256:}"
            cp "$source" "$stage/gpu-assets/$archive"
            jq -er --arg name "$archive" '[ $name, .images[$name].repository, .images[$name].tag, .images[$name].manifest ] | @tsv' "$nvidia_lock" >> "$stage/gpu-assets/images.tsv"
        done
    fi
fi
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
    -var "profile=$profile" \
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

image="ablestack-cks-ubuntu-$release-amd64$suffix.qcow2"
qemu-img check "$stage/image/template.qcow2"
mv "$stage/image/template.qcow2" "$stage/artifacts/$image"
mv "$stage/packages.tsv" "$stage/guest-report.txt" "$stage/artifacts/"
python3 "$repo/scripts/write-metadata.py" "$lock" "$base_url/$base_name" "$stage/artifacts/$image" "$profile" "$stage/gpu-assets"
(
    cd "$stage/artifacts"
    sha256sum "$image" manifest.json sbom.cdx.json packages.tsv guest-report.txt \
        canonical.SHA256SUMS canonical.SHA256SUMS.gpg > SHA256SUMS
)
mv -T --no-clobber "$stage/artifacts" "$output"
test ! -e "$stage/artifacts"
printf 'Build artifacts: %s\n' "$output"
