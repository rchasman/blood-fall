#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p dist
blood build --opt 3 --lto thin fall.app.main -o dist/blood-fall

stage=$(mktemp -d dist/.bundle.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/BloodFall.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"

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

SIGN_ID=${BLOODFALL_CODESIGN_ID:-${CODESIGN_IDENTITY:-}}
if [[ -z $SIGN_ID ]]; then
    SIGN_ID=$(security find-identity -v -p codesigning | awk '
        /"BloodFall Local Dev"/ && !dev { dev = $2 }
        /"Developer ID Application:/ && !distribution { distribution = $2 }
        /"Apple Development:/ && !apple { apple = $2 }
        END {
            if (dev) print dev
            else if (distribution) print distribution
            else if (apple) print apple
        }')
fi
if [[ -z $SIGN_ID ]]; then
    SIGN_ID=-
    echo 'Note: ad-hoc signing (-). Run ./scripts/setup-dev-cert.sh once for stable macOS TCC permissions across rebuilds.' >&2
fi
sign_args=(--force --sign "$SIGN_ID")
codesign "${sign_args[@]}" dist/blood-fall
cp dist/blood-fall "$contents/MacOS/BloodFall"

frameworks="$contents/Frameworks"
for name in libggml-base.dylib libggml-cpu.dylib libggml-metal.dylib libggml.dylib libtranscribe.dylib; do
    if [[ ! -f build/vendor/$name ]]; then
        echo "Missing build/vendor/$name. Run scripts/fetch-local-models.sh dylib." >&2
        exit 1
    fi
    cp "build/vendor/$name" "$frameworks/$name"
    codesign "${sign_args[@]}" "$frameworks/$name"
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
