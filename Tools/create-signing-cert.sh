#!/bin/bash
#
# Create a stable, self-signed code-signing identity in the login keychain.
# Run once. Signing the app with this (instead of ad-hoc "-") gives it a stable
# code identity so macOS *persists* Screen Recording / Microphone permissions
# across launches and rebuilds.
#
# This does NOT require an Apple Developer account.
#
set -euo pipefail

IDENTITY="Screen Recorder Local"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
    echo "✓ Signing identity '$IDENTITY' already exists."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/openssl.cnf" <<'EOF'
[ req ]
distinguished_name = dn
x509_extensions    = ext
prompt             = no
[ dn ]
CN = Screen Recorder Local
[ ext ]
basicConstraints   = critical, CA:false
keyUsage           = critical, digitalSignature
extendedKeyUsage   = critical, codeSigning
EOF

echo "▸ Generating key + self-signed certificate…"
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/openssl.cnf"

openssl pkcs12 -export -legacy \
    -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$IDENTITY" -out "$TMP/identity.p12" -passout pass:screenrecorder

echo "▸ Importing into login keychain…"
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P screenrecorder \
    -A -T /usr/bin/codesign

echo "✓ Created code-signing identity: $IDENTITY"
security find-identity -v -p codesigning | grep "$IDENTITY" || true
