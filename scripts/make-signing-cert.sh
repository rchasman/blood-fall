#!/usr/bin/env bash
set -euo pipefail

name='BloodFall Local Dev'
keychain=$(security login-keychain -d user | cut -d '"' -f 2)
if [[ ! -f $keychain ]]; then
    echo 'Cannot locate the login keychain.' >&2
    exit 1
fi

if security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    echo "Found $name in your login keychain. Keeping the existing certificate."
else
    umask 077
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
        -config "$stage/openssl.cnf" -keyout "$stage/key.pem" -out "$stage/cert.pem"
    password=$(openssl rand -hex 32)
    openssl pkcs12 -export -name "$name" -inkey "$stage/key.pem" -in "$stage/cert.pem" \
        -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
        -out "$stage/identity.p12" -passout stdin <<< "$password"
    security import "$stage/identity.p12" -k "$keychain" -f pkcs12 -P "$password" -T /usr/bin/codesign
    unset password
fi

cat <<'NEXT'
Trust this signing identity once:
1. Open Keychain Access and select login > My Certificates.
2. Double-click BloodFall Local Dev. Expand Trust and set Code Signing to Always Trust.
3. Close the window and approve the change. Run scripts/install.sh.
Keep this identity for future builds so macOS can retain Accessibility and Screen Recording access.
NEXT
