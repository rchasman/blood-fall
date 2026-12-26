#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
models=${BLOOD_FALL_MODELS:-"$HOME/Library/Application Support/blood-fall/models"}
lock="$root/scripts/local-models.lock"

usage() {
    echo "Usage: $0 {vad|dylib|ane|parakeet|litert} ..." >&2
    exit 2
}

verified() {
    [[ -f $1 ]] && [[ $(shasum -a 256 < "$1") == "$2  -" ]]
}

stage=''
trap 'if [[ -n $stage ]]; then rm -rf "$stage"; fi' EXIT

fetch_group() {
    local wanted=$1 dir=$models group archive_sha output_sha url member dest target archive
    case $wanted in
        dylib|litert) dir="$root/build/vendor" ;;
        vad|ane|parakeet) ;;
        *) usage ;;
    esac
    mkdir -p "$dir"
    stage=$(mktemp -d "$dir/.fetch.XXXXXXXX")
    while IFS=$'\t' read -r group archive_sha output_sha url member dest; do
        [[ $group == "$wanted" ]] || continue
        target="$dir/$dest"
        if verified "$target" "$output_sha"; then
            echo "Verified $dest"
            continue
        fi
        archive="$stage/$archive_sha"
        if [[ ! -f $archive ]]; then
            curl --proto '=https' --fail --location --retry 3 --output "$archive" "$url"
            if ! verified "$archive" "$archive_sha"; then
                echo "Archive SHA-256 mismatch: $url" >&2
                exit 1
            fi
        fi
        if [[ $member == - ]]; then
            if [[ $archive_sha != "$output_sha" ]]; then
                echo "Inconsistent SHA-256 pins: $dest" >&2
                exit 1
            fi
            mv "$archive" "$stage/output"
        else
            # macOS bsdtar reads tar.bz2, wheel and ZIP archives.
            tar -xOf "$archive" "$member" > "$stage/output"
            if ! verified "$stage/output" "$output_sha"; then
                echo "Member SHA-256 mismatch: $member" >&2
                exit 1
            fi
        fi
        mkdir -p "$(dirname "$target")"
        mv -f "$stage/output" "$target"
        echo "Installed $dest"
    done < "$lock"
    rm -rf "$stage"
    stage=''
}

(($#)) || usage
for requested in "$@"; do
    fetch_group "$requested"
done
