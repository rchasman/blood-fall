#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
models=${BLOOD_FALL_MODELS:-"$HOME/Library/Application Support/blood-fall/models"}
lock="$root/scripts/local-models.lock"

usage() {
    echo "Usage: $0 {vad|asr|speaker|whisper-lite|tinyasr|all} ..." >&2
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
        tinyasr) bytes=36923569 ;;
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
    if [[ $url == *.gz ]]; then part="$target.gz.part"; fi
    if [[ -L $part ]]; then
        echo "Refusing to resume through a symlink: $part" >&2
        exit 1
    fi
    if [[ $url == *.gz ]]; then
        if [[ -f $part ]] && gunzip -c < "$part" > "$stage/output" 2>/dev/null && verified "$stage/output" "$sha"; then
            rm -f "$part"
            return
        fi
    elif verified "$part" "$sha"; then
        mv "$part" "$stage/output"
        return
    fi
    curl --proto '=https' -fSL -C - --retry 3 --output "$part" "$url"
    candidate=$part
    if [[ $url == *.gz ]]; then
        candidate="$stage/output"
        if ! gunzip -c < "$part" > "$candidate"; then
            echo "Corrupt gzip archive: $part. Move it aside before retrying." >&2
            exit 1
        fi
    fi
    if ! verified "$candidate" "$sha"; then
        echo "Model SHA-256 mismatch: $part. Move it aside before retrying." >&2
        exit 1
    fi
    if [[ $candidate == "$part" ]]; then
        mv "$part" "$stage/output"
    else
        rm -f "$part"
    fi
}

fetch_group() {
    local wanted=$1 group output_sha url dest target
    case $wanted in
        vad|asr|speaker|whisper-lite|tinyasr) ;;
        all) fetch_group vad; fetch_group asr; fetch_group speaker; return ;;
        *) usage ;;
    esac
    mkdir -p "$models"
    stage=$(mktemp -d "$models/.fetch.XXXXXXXX")
    while IFS=$'\t' read -r group output_sha url dest; do
        [[ $group == "$wanted" ]] || continue
        target="$models/$dest"
        if verified "$target" "$output_sha"; then
            echo "Verified $dest"
            continue
        fi
        fetch_model "$target" "$output_sha" "$url" "$group"
        if [[ -d $target ]]; then
            echo "Refusing to install over a directory: $target" >&2
            exit 1
        fi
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
