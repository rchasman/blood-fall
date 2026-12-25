#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p dist
blood build --opt 3 --lto thin fall.app.main -o dist/blood-fall

stage=$(mktemp -d dist/.bundle.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/BloodFall.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cat > "$contents/MacOS/BloodFall" <<'LAUNCHER'
#!/usr/bin/env bash
set -euo pipefail
if [[ ${1:-} == -psn_* ]]; then shift; fi
exec "$(dirname "$0")/blood-fall" hud "$@"
LAUNCHER
chmod +x "$contents/MacOS/BloodFall"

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
    command -v swift >/dev/null && command -v iconutil >/dev/null || return 1
    mkdir "$icons" || return 1
    swift - "$icons" <<'SWIFT' || return 1
import AppKit
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
        context.scaleBy(x: CGFloat(pixels) / 100, y: CGFloat(pixels) / 100)
        context.setFillColor(CGColor(red: 0.07, green: 0.05, blue: 0.08, alpha: 1))
        context.addPath(CGPath(roundedRect: CGRect(x: 5, y: 5, width: 90, height: 90),
                               cornerWidth: 21, cornerHeight: 21, transform: nil))
        context.fillPath()
        context.setFillColor(CGColor(red: 0.8, green: 0.02, blue: 0.16, alpha: 1))
        context.move(to: CGPoint(x: 50, y: 85))
        context.addCurve(to: CGPoint(x: 50, y: 15), control1: CGPoint(x: 41, y: 69), control2: CGPoint(x: -6, y: 19))
        context.addCurve(to: CGPoint(x: 50, y: 85), control1: CGPoint(x: 106, y: 19), control2: CGPoint(x: 59, y: 69))
        context.fillPath()
        context.setFillColor(CGColor(red: 1, green: 0.93, blue: 0.89, alpha: 1))
        context.addLines(between: [CGPoint(x: 56, y: 70), CGPoint(x: 35, y: 42), CGPoint(x: 48, y: 42),
                                   CGPoint(x: 43, y: 23), CGPoint(x: 66, y: 52), CGPoint(x: 52, y: 52)])
        context.fillPath()
        let suffix = scale == 1 ? "" : "@2x"
        let url = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
}
SWIFT
    iconutil -c icns "$icons" -o "$stage/AppIcon.icns"
}

if make_icon; then
    mv "$stage/AppIcon.icns" "$contents/Resources/"
    plutil -insert CFBundleIconFile -string AppIcon.icns "$plist"
else
    echo 'Could not generate the icon. Using the default app icon.' >&2
fi
plutil -lint "$plist"

identity=${BLOODFALL_SIGN_IDENTITY:-}
if [[ -z $identity ]]; then
    keychain=$(security login-keychain -d user 2>/dev/null | tr -d ' "' || true)
    if [[ -n $keychain ]] && security find-identity -v -p codesigning "$keychain" 2>/dev/null | /usr/bin/grep -qF '"BloodFall Local Dev"'; then
        identity='BloodFall Local Dev'
    else
        identity=-
        echo 'Using an ad-hoc signature. Run scripts/make-signing-cert.sh for a stable identity.' >&2
    fi
fi
codesign --force --sign "$identity" dist/blood-fall
cp dist/blood-fall "$contents/MacOS/blood-fall"
codesign --force --deep --sign "$identity" "$app"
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
