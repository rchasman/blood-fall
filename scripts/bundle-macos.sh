#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p dist
blood build --opt 3 --lto thin fall.app.main -o dist/blood-fall

stage=$(mktemp -d dist/.bundle.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/BloodFall.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/scripts"
cp scripts/local-stt.sh scripts/qwen-asr-server.py "$contents/Resources/scripts/"
chmod +x "$contents/Resources/scripts/local-stt.sh"

plist="$contents/Info.plist"
cat > "$plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.bloodfall.agent</string>
    <key>CFBundleName</key><string>BloodFall</string>
    <key>CFBundleDisplayName</key><string>BloodFall</string>
    <key>CFBundleExecutable</key><string>BloodFall</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>BloodFall listens to your voice so you can control your Mac by speaking.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>BloodFall transcribes your voice on-device to execute desktop commands.</string>
    <key>NSAppleEventsUsageDescription</key><string>BloodFall controls apps on your Mac when you ask it to perform a task.</string>
</dict>
</plist>
PLIST

make_icon() {
    local icons="$stage/AppIcon.iconset"
    local cropped="$stage/icon-fullbleed.png"
    command -v iconutil >/dev/null || return 1
    mkdir "$icons" || return 1
    if [[ -f assets/logo-mark.png ]] && command -v sips >/dev/null; then
        # Crop inside the pre-drawn squircle rim so macOS Tahoe's native squircle frames edge-to-edge.
        sips -c 740 740 assets/logo-mark.png --out "$cropped" >/dev/null || return 1
        for size in 16 32 128 256 512; do
            sips -z "$size" "$size" "$cropped" --out "$icons/icon_${size}x${size}.png" >/dev/null || return 1
            local twice=$((size * 2))
            sips -z "$twice" "$twice" "$cropped" --out "$icons/icon_${size}x${size}@2x.png" >/dev/null || return 1
        done
        iconutil -c icns "$icons" -o "$stage/AppIcon.icns"
        return $?
    fi
    return 1
}

if make_icon; then
    mv "$stage/AppIcon.icns" "$contents/Resources/"
    plutil -insert CFBundleIconFile -string AppIcon.icns "$plist"
else
    echo 'Could not generate the icon. Using the default app icon.' >&2
fi
if [[ -f assets/logo-menubar.png ]] && command -v sips >/dev/null; then
    cp assets/logo-menubar.png "$contents/Resources/Emblem.png"
elif [[ -f assets/emblem-floating.png ]] && command -v sips >/dev/null; then
    sips -Z 256 assets/emblem-floating.png --out "$contents/Resources/Emblem.png" >/dev/null
fi
plutil -lint "$plist"

identity=${BLOODFALL_SIGN_IDENTITY:-}
sign_keychain=''
if [[ -z $identity ]]; then
    local_kc="$HOME/.config/blood-fall/signing.keychain-db"
    local_pass="$HOME/.config/blood-fall/signing.pass"
    if [[ -f $local_kc && -f $local_pass ]]; then
        security unlock-keychain -p "$(cat "$local_pass")" "$local_kc" >/dev/null 2>&1 || true
        if security find-identity -p codesigning "$local_kc" 2>/dev/null | /usr/bin/grep -F '"BloodFall Local Dev"' >/dev/null; then
            identity='BloodFall Local Dev'
            sign_keychain="$local_kc"
        fi
    fi
fi
if [[ -z $identity ]]; then
    identity=-
    echo 'Using an ad-hoc signature. Run scripts/make-signing-cert.sh for a stable identity.' >&2
fi
sign_args=(--force --sign "$identity")
if [[ -n $sign_keychain ]]; then
    sign_args+=(--keychain "$sign_keychain")
fi
codesign "${sign_args[@]}" dist/blood-fall
cp dist/blood-fall "$contents/MacOS/BloodFall"

frameworks="$contents/Frameworks"
for name in libsherpa-onnx-c-api.dylib libonnxruntime.dylib liblitert-lm.dylib libLiteRtDispatch_AppleCoreAI.dylib; do
    [[ -f build/vendor/$name ]] || continue
    mkdir -p "$frameworks"
    lib="$frameworks/$name"
    cp "build/vendor/$name" "$lib"
    install_name_tool -id "@rpath/$name" "$lib"
    if [[ $name == libsherpa-onnx-c-api.dylib || $name == liblitert-lm.dylib ]]; then
        if ! otool -l "$lib" | awk '$1 == "path" && $2 == "@loader_path" { found=1 } END { exit !found }'; then
            install_name_tool -add_rpath @loader_path "$lib"
        fi
    fi
    codesign "${sign_args[@]}" "$lib"
done
codesign "${sign_args[@]}" "$app"
codesign --verify --deep --strict "$app"

if [[ -e dist/BloodFall.app ]]; then
    # mv nests a directory inside an existing bundle. Swap both paths in one rename instead.
    swift - "$app" dist/BloodFall.app <<'SWIFT'
import Darwin
if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) != 0 {
    perror("Cannot replace BloodFall.app")
    exit(1)
}
SWIFT
else
    mv "$app" dist/BloodFall.app
fi
echo 'Built dist/BloodFall.app and dist/blood-fall.'
