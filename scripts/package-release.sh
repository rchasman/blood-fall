#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
die() { echo "$*" >&2; exit 2; }
VERSION=${BLOODFALL_VERSION:-1.0.0}
BUILD_NUMBER=1
if [[ ${GITHUB_RUN_NUMBER:-} =~ ^[0-9]+$ ]]; then BUILD_NUMBER=$GITHUB_RUN_NUMBER; fi
mode=''
notarize=0
release=1
while (($#)); do
    case $1 in
        --version) VERSION=${2:?Expected a version}; shift ;;
        --build-number) BUILD_NUMBER=${2:?Expected a build number}; shift ;;
        --notarize|--skip-notarize)
            [[ ${mode:-$1} == "$1" ]] || die 'Choose either --notarize or --skip-notarize.'
            mode=$1
            if [[ $mode == --notarize ]]; then notarize=1; fi ;;
        --allow-dev-sign) release=0 ;;
        *) die "Unknown option: $1" ;;
    esac
    shift
done
if ((notarize)); then
    ((release)) || die '--notarize cannot be used with --allow-dev-sign.'
    [[ -f ${APPLE_NOTARY_KEY_PATH:-} && -r ${APPLE_NOTARY_KEY_PATH:-} ]] || die 'Set APPLE_NOTARY_KEY_PATH to a readable API key file.'
    : "${APPLE_NOTARY_KEY_ID:?Missing Apple key ID}" "${APPLE_NOTARY_ISSUER_ID:?Missing Apple issuer ID}"
fi

# The bundler validates the version, build number and signing identity before building.
BLOODFALL_VERSION=$VERSION BLOODFALL_BUILD_NUMBER=$BUILD_NUMBER BLOODFALL_RELEASE=$release scripts/bundle-macos.sh
VERSION=${VERSION#v}
SIGN_ID=${BLOODFALL_CODESIGN_ID:-${CODESIGN_IDENTITY:-}}
lipo dist/blood-fall -verify_arch arm64
codesign --verify --strict dist/blood-fall

out=dist/release
rm -rf "$out"
mkdir "$out"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodfall-release.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
submit() {
    local auth=(--key "$APPLE_NOTARY_KEY_PATH" --key-id "$APPLE_NOTARY_KEY_ID" --issuer "$APPLE_NOTARY_ISSUER_ID")
    local result="$tmp/result.json" id status rc=0
    # A failed wait can still return a submission ID and a useful log.
    xcrun notarytool submit "$1" "${auth[@]}" --wait --timeout 30m --output-format json | tee "$result" || rc=$?
    id=$(plutil -extract id raw "$result" 2>/dev/null) || die "No Apple submission ID for $1."
    status=$(plutil -extract status raw "$result" 2>/dev/null) || status=unknown
    if [[ $status != Accepted || $rc != 0 ]]; then
        xcrun notarytool log "$id" "${auth[@]}" >&2 || echo "No log available for $id." >&2
        die "Notarization failed for $1 (submission $id, status $status, exit $rc)."
    fi
}

if ((notarize)); then
    ditto -c -k --keepParent dist/BloodFall.app "$tmp/BloodFall-notary.zip"
    submit "$tmp/BloodFall-notary.zip"
    xcrun stapler staple dist/BloodFall.app
    xcrun stapler validate dist/BloodFall.app
    spctl --assess --type execute --verbose=4 dist/BloodFall.app

    # Standalone executables use Apple's online ticket. They cannot be stapled.
    ditto -c -k --keepParent dist/blood-fall "$tmp/cli-notary.zip"
    submit "$tmp/cli-notary.zip"
fi

base="BloodFall-${VERSION}-macos-arm64"
ditto -c -k --keepParent dist/BloodFall.app "$out/$base.zip"
dmg_stage="$tmp/dmg"
dmg_path="$out/$base.dmg"
mkdir "$dmg_stage"
ditto dist/BloodFall.app "$dmg_stage/BloodFall.app"
ln -s /Applications "$dmg_stage/Applications"
hdiutil create -volname BloodFall -srcfolder "$dmg_stage" -ov -format UDZO -imagekey zlib-level=9 "$dmg_path"
if ((release)); then
    codesign --force --timestamp --sign "$SIGN_ID" "$dmg_path"
fi
if ((notarize)); then
    submit "$dmg_path"
    xcrun stapler staple "$dmg_path"
    xcrun stapler validate "$dmg_path"
    spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg_path"
fi
cp -p "$dmg_path" "$out/BloodFall-arm64.dmg"
COPYFILE_DISABLE=1 tar -czf "$out/blood-fall-${VERSION}-macos-arm64.tar.gz" LICENSE THIRD_PARTY_NOTICES.md -C dist blood-fall
(
    cd "$out"
    printf '%s\n' *.dmg *.zip *.tar.gz | LC_ALL=C sort | xargs shasum -a 256 > SHA256SUMS.txt
)
echo "Built release artifacts in $out/"
