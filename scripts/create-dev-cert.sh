#!/bin/sh
# Creates a self-signed code signing certificate named "Quickie Dev" in the login
# keychain, used by scripts/build.sh. Run once. macOS asks for your password to
# trust the certificate for code signing.
set -eu

name="Quickie Dev"
keychain="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning | grep -q "\"$name\""; then
    echo "certificate \"$name\" already exists"
    exit 0
fi

dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

# The system LibreSSL writes a PKCS#12 file that `security import` can read.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -subj "/CN=$name" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:false" \
    -keyout "$dir/key.pem" -out "$dir/cert.pem"
/usr/bin/openssl pkcs12 -export -inkey "$dir/key.pem" -in "$dir/cert.pem" \
    -name "$name" -passout pass:quickie -out "$dir/cert.p12"

security import "$dir/cert.p12" -k "$keychain" -P quickie -T /usr/bin/codesign
security add-trusted-cert -p codeSign -k "$keychain" "$dir/cert.pem"

echo "created certificate \"$name\""
