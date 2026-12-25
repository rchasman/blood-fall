#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
scripts/bundle-macos.sh

apps="$HOME/Applications"
bin="$HOME/.local/bin"
mkdir -p "$apps" "$bin"
stage=$(mktemp -d "$apps/.bloodfall.XXXXXXXX")
cleanup() {
    if [[ -n ${cli:-} ]]; then rm -f "$cli"; fi
    if [[ -e $stage/previous.app && ! -e $apps/BloodFall.app ]]; then
        echo "Restoring the previous app from $stage/previous.app" >&2
        mv "$stage/previous.app" "$apps/BloodFall.app" || return 1
    fi
    rm -rf "$stage"
}
cli=''
trap cleanup EXIT
ditto dist/BloodFall.app "$stage/BloodFall.app"
codesign --verify --deep --strict "$stage/BloodFall.app"
cli=$(mktemp "$bin/.blood-fall.XXXXXXXX")
cp dist/blood-fall "$cli"
chmod +x "$cli"
if [[ -e $apps/BloodFall.app ]]; then
    mv "$apps/BloodFall.app" "$stage/previous.app"
fi
mv "$stage/BloodFall.app" "$apps/BloodFall.app"
mv -f "$cli" "$bin/blood-fall"
cat <<'NEXT'
Installed BloodFall. Next steps:
  open ~/Applications/BloodFall.app
  blood-fall status
  blood-fall bench --live
NEXT
