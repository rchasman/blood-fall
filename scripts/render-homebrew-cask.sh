#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

if (($# != 2)); then
    echo "Usage: $0 <version> <dmg_sha256>" >&2
    exit 2
fi
version=${1#v}
sha=$2
number='(0|[1-9][0-9]*)'
prerelease="($number|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
build='[0-9A-Za-z-]+'
semver="^${number}[.]${number}[.]${number}(-$prerelease([.]$prerelease)*)?([+]$build([.]$build)*)?$"
if [[ ! $version =~ $semver ]]; then
    echo 'Expected a semantic version such as 1.0.0 or v1.0.0-rc.1.' >&2
    exit 2
fi
if [[ ! $sha =~ ^[0-9a-f]{64}$ ]]; then
    echo 'Expected a SHA-256 digest of 64 lowercase hexadecimal characters.' >&2
    exit 2
fi

cat <<CASK
cask "bloodfall" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/rchasman/blood-fall/releases/download/v#{version}/BloodFall-#{version}-macos-arm64.dmg",
      verified: "github.com/rchasman/blood-fall/"
  name "BloodFall"
  desc "Voice-first Pure Blood macOS desktop agent"
  homepage "https://blood-fall.vercel.app/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: ">= :sequoia"

  app "BloodFall.app"
  binary "#{appdir}/BloodFall.app/Contents/MacOS/BloodFall", target: "blood-fall"

  zap trash: [
    "~/.config/blood-fall",
    "~/Library/Application Support/blood-fall",
  ]
end
CASK
