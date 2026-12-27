#!/usr/bin/env bash
set -euo pipefail

name='BloodFall Local Dev'
keychain="$HOME/Library/Keychains/login.keychain-db"
identities=$(security find-identity -v -p codesigning)
if [[ $identities == *"\"$name\""* ]]; then
    echo "$name is already available for code signing."
    exit 0
fi

umask 077
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/openssl.cnf" <<CONFIG
[req]
prompt = no
distinguished_name = subject
x509_extensions = signing
[subject]
CN = $name
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG

openssl req -new -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -config "$TMP/openssl.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem"
password=$(openssl rand -hex 24)
# Use PKCS#12 settings compatible with macOS Keychain import.
openssl pkcs12 -export -name "$name" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -out "$TMP/identity.p12" -passout stdin <<< "$password"
security import "$TMP/identity.p12" -k "$keychain" -f pkcs12 -P "$password" -T /usr/bin/codesign
security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$TMP/cert.pem"
echo "Installed $name. Run ./scripts/install.sh to rebuild and sign BloodFall."
