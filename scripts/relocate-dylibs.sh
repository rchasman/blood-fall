#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
vendor="$root/build/vendor"
src=${1:-"$vendor/upstream"}
dest=${2:-"$vendor"}
mkdir -p "$dest"
stage=$(mktemp -d "$dest/.relocate.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

for name in libggml-base.dylib libggml-cpu.dylib libggml-metal.dylib libggml.dylib libtranscribe.dylib; do
    lib="$stage/$name"
    cp "$src/$name" "$lib"
    chmod u+w "$lib"
    args=(-id "@rpath/$name")
    deps=$(otool -L "$lib" | awk 'NR > 2 && $1 ~ /^@rpath\// {print $1}')
    while IFS= read -r dep; do
        [[ -n $dep ]] || continue
        args+=(-change "$dep" "@loader_path/${dep##*/}")
    done <<< "$deps"
    rpaths=$(otool -l "$lib" | awk '$1 == "path" {sub(/^[[:space:]]*path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print}')
    loader_path=false
    while IFS= read -r path; do
        case $path in
            '') ;;
            @loader_path) loader_path=true ;;
            *) args+=(-delete_rpath "$path") ;;
        esac
    done <<< "$rpaths"
    if ! "$loader_path"; then
        args+=(-add_rpath @loader_path)
    fi
    install_name_tool "${args[@]}" "$lib"
    codesign --force --sign - "$lib"
done
mv -f "$stage"/*.dylib "$dest/"
