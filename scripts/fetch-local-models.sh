#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
models=${BLOOD_FALL_MODELS:-"$HOME/Library/Application Support/blood-fall/models"}
lock="$root/scripts/local-models.lock"

usage() {
    echo "Usage: $0 {dylib|vad|asr|speaker|whisper-lite|all} ..." >&2
    exit 2
}

verified() {
    [[ -f $1 && ! -L $1 ]] && [[ $(shasum -a 256 < "$1") == "$2  -" ]]
}

stage=''
trap 'if [[ -n $stage ]]; then rm -rf "$stage"; fi' EXIT

fetch_model() {
    local target=$1 sha=$2 url=$3 cache candidate part="$1.part" bytes
    case $4 in
        vad) bytes=1241056 ;;
        asr) bytes=2185030624 ;;
        speaker) bytes=26530309 ;;
        whisper-lite) bytes=147964211 ;;
        *) usage ;;
    esac
    for cache in "$HOME/Library/Application Support/"{com.kitlangton.Hex,Hex}/models; do
        [[ -d $cache ]] || continue
        while IFS= read -r -d '' candidate; do
            if cp -c "$candidate" "$stage/output" && verified "$stage/output" "$sha"; then
                echo "Cloned ${target##*/} from Hex"
                return
            fi
            rm -f "$stage/output"
        done < <(find "$cache" -type f -size "${bytes}c" -print0)
    done
    if [[ -L $part ]]; then
        echo "Refusing to resume through a symlink: $part" >&2
        exit 1
    fi
    if ! verified "$part" "$sha"; then
        curl --proto '=https' -fSL -C - --retry 3 --output "$part" "$url"
        if ! verified "$part" "$sha"; then
            echo "Model SHA-256 mismatch: $part. Move it aside before retrying." >&2
            exit 1
        fi
    fi
    mv "$part" "$stage/output"
}

fetch_group() {
    local wanted=$1 dir=$models group archive_sha output_sha url member dest target archive
    case $wanted in
        dylib) dir="$root/build/vendor" ;;
        vad|asr|speaker|whisper-lite) ;;
        all) fetch_group dylib; fetch_group vad; fetch_group asr; fetch_group speaker; return ;;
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
        if [[ $member == - ]]; then
            if [[ $archive_sha != "$output_sha" ]]; then
                echo "Inconsistent SHA-256 pins: $dest" >&2
                exit 1
            fi
            fetch_model "$target" "$output_sha" "$url" "$group"
        else
            archive="$stage/$archive_sha"
            if [[ ! -f $archive ]]; then
                curl --proto '=https' -fL --retry 3 --output "$archive" "$url"
                if ! verified "$archive" "$archive_sha"; then
                    echo "Archive SHA-256 mismatch: $url" >&2
                    exit 1
                fi
            fi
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
    if [[ $wanted == dylib ]]; then
        "$root/scripts/relocate-dylibs.sh"
    fi
}

(($#)) || usage
for requested in "$@"; do
    fetch_group "$requested"
done
