#!/usr/bin/env bash
set -euo pipefail

name='BloodFall Local Dev'
dir="$HOME/.config/blood-fall"
kc="$dir/signing.keychain-db"
pass_file="$dir/signing.pass"

mkdir -p "$dir"
chmod 700 "$dir"

if [[ -f $kc && -f $pass_file ]]; then
    pass=$(cat "$pass_file")
    security unlock-keychain -p "$pass" "$kc" >/dev/null 2>&1 || true
    if /usr/bin/grep -qF "\"$name\"" <<< "$(security find-identity -p codesigning "$kc" 2>/dev/null || true)"; then
        echo "Using existing $name signing keychain at $kc."
        exit 0
    fi
fi

rm -f "$kc" "$pass_file"
umask 077
pass=$(openssl rand -hex 24)
printf '%s' "$pass" > "$pass_file"
chmod 600 "$pass_file"

security create-keychain -p "$pass" "$kc"
security set-keychain-settings "$kc"
security unlock-keychain -p "$pass" "$kc"

stage=$(mktemp -d "${TMPDIR:-/tmp}/bloodfall-cert.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
cat > "$stage/openssl.cnf" <<'CONFIG'
[req]
prompt = no
distinguished_name = subject
x509_extensions = signing
[subject]
CN = BloodFall Local Dev
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG

openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
    -config "$stage/openssl.cnf" -keyout "$stage/key.pem" -out "$stage/cert.pem" 2>/dev/null
p12pass=$(openssl rand -hex 24)
openssl pkcs12 -export -name "$name" -inkey "$stage/key.pem" -in "$stage/cert.pem" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -out "$stage/identity.p12" -passout stdin <<< "$p12pass" 2>/dev/null

security import "$stage/identity.p12" -k "$kc" -f pkcs12 -P "$p12pass" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$kc" >/dev/null
echo "Created zero-prompt local signing identity '$name' in $kc."
