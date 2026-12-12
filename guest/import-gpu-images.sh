#!/usr/bin/env bash
set -euo pipefail

root=/usr/local/share/ablestack/cks-gpu
until ctr --namespace k8s.io version >/dev/null 2>&1; do sleep 2; done
while IFS=$'\t' read -r archive repository tag digest; do
    tag_ref="$repository:$tag"
    digest_ref="$repository@$digest"
    if ! ctr --namespace k8s.io images list --quiet | grep -Fxq "$digest_ref"; then
        ctr --namespace k8s.io images import --local --digests --base-name "$repository" "$root/$archive"
        if [[ "$(ctr --namespace k8s.io images list | awk -v name="$tag_ref" '$1 == name {print $3}')" != "$digest" ]]; then
            echo "Incorrect manifest digest after importing $tag_ref" >&2
            exit 1
        fi
        if ! ctr --namespace k8s.io images list --quiet | grep -Fxq "$digest_ref"; then
            ctr --namespace k8s.io images tag "$tag_ref" "$digest_ref"
        fi
    fi
done < "$root/images.tsv"
