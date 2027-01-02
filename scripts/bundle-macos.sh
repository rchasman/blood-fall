#!/usr/bin/env bash
set -euo pipefail
umask 022

cd "$(dirname "$0")/.."
VERSION=${BLOODFALL_VERSION:-1.0.0}
VERSION=${VERSION#v}
BUILD_NUMBER=${BLOODFALL_BUILD_NUMBER:-1}
release=${BLOODFALL_RELEASE:-0}
SIGN_ID=${BLOODFALL_CODESIGN_ID:-${CODESIGN_IDENTITY:-}}
if [[ ! $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.]+)?$ ]]; then
    echo 'Invalid BLOODFALL_VERSION. Expected a version such as 1.0.0.' >&2
    exit 2
fi
if [[ ! $BUILD_NUMBER =~ ^[0-9]+$ || ! $release =~ ^[01]$ ]]; then
    echo 'BLOODFALL_BUILD_NUMBER must contain only digits and BLOODFALL_RELEASE must be 0 or 1.' >&2
    exit 2
fi
if [[ $release == 1 && $SIGN_ID != 'Developer ID Application: '?* ]]; then
    echo 'Release builds require BLOODFALL_CODESIGN_ID or CODESIGN_IDENTITY with a full Developer ID Application: name.' >&2
    exit 2
fi

mkdir -p dist
blood build --opt 3 --lto thin fall.app.main -o dist/blood-fall

stage=$(mktemp -d dist/.bundle.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/BloodFall.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"

plist="$contents/Info.plist"
cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.bloodfall.agent</string>
    <key>CFBundleName</key><string>BloodFall</string>
    <key>CFBundleDisplayName</key><string>BloodFall</string>
    <key>CFBundleExecutable</key><string>BloodFall</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>BloodFall listens to your voice so you can control your Mac by speaking.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>BloodFall transcribes your voice on-device to execute desktop commands.</string>
    <key>NSAppleEventsUsageDescription</key><string>BloodFall uses Automation to query and control scriptable Mac apps faster on your behalf.</string>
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
            if (( size == 512 )); then continue; fi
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
if [[ -f assets/logo-menubar.png ]]; then
    cp assets/logo-menubar.png "$contents/Resources/Emblem.png"
fi
cp LICENSE THIRD_PARTY_NOTICES.md "$contents/Resources/"
plutil -lint "$plist"
plutil -lint scripts/BloodFall.entitlements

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
sign_args=(--force --entitlements scripts/BloodFall.entitlements --sign "$SIGN_ID")
if [[ $release == 1 ]]; then
    sign_args+=(--options runtime --timestamp)
fi
sign() {
    local key signed="$stage/signed.plist"
    codesign "${sign_args[@]}" "$1"
    codesign -d --entitlements - --xml "$1" > "$signed"
    for key in com.apple.security.device.audio-input com.apple.security.automation.apple-events; do
        if [[ $(/usr/libexec/PlistBuddy -c "Print :$key" "$signed") != true ]]; then
            echo "Missing signed entitlement $key in $1" >&2
            exit 1
        fi
    done
}
sign dist/blood-fall
cp dist/blood-fall "$contents/MacOS/BloodFall"

sign "$app"
codesign --verify --deep --strict "$app"

dylibs=$(find "$app" -name '*.dylib')
if [[ -n $dylibs ]]; then
    printf 'Unexpected bundled dylibs:\n%s\n' "$dylibs" >&2
    exit 1
fi
links=$(otool -L "$contents/MacOS/BloodFall")
if grep -E 'libtranscribe|libggml' <<<"$links" >&2; then
    echo 'Unexpected speech library dependency in BloodFall' >&2
    exit 1
fi

if [[ -e dist/BloodFall.app ]]; then
    # mv nests a directory inside an existing bundle. Swap both paths in one rename instead.
    cat > "$stage/swap.blood" <<'BLOOD'
namespace swap
pub fn main() fails { std.sys.IoError } {
    provide { std.sys.Host } { std.sys.Fs.exchange("BloodFall.app", "../BloodFall.app")? }
}
BLOOD
    (cd "$stage" && blood run swap.blood)
else
    mv "$app" dist/BloodFall.app
fi
echo 'Built dist/BloodFall.app and dist/blood-fall.'
