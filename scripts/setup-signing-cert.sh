#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${CERT_NAME:-TranslatorType Local Dev}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if [[ ! -f "$KEYCHAIN" ]]; then
    echo "Error: Login keychain not found at $KEYCHAIN" >&2
    exit 1
fi

if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
    echo "==> Code signing identity \"$CERT_NAME\" is already installed and trusted."
    security find-identity -v -p codesigning | grep -F "\"$CERT_NAME\""
    echo "==> Next step: run ./scripts/build-app.sh"
    exit 0
fi

if [[ -x "/usr/bin/openssl" ]]; then
    OPENSSL_BIN="/usr/bin/openssl"
elif command -v openssl >/dev/null 2>&1; then
    OPENSSL_BIN="$(command -v openssl)"
else
    echo "Error: openssl not found." >&2
    exit 1
fi

umask 077
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/openssl.cnf" <<EOF
[ req ]
default_bits       = 2048
default_md         = sha256
distinguished_name = req_dn
x509_extensions    = v3_codesign
prompt             = no

[ req_dn ]
CN = ${CERT_NAME}

[ v3_codesign ]
basicConstraints     = critical, CA:FALSE
keyUsage             = critical, digitalSignature
extendedKeyUsage     = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "==> Generating 2048-bit RSA key and self-signed code signing certificate (\"$CERT_NAME\")..."
"$OPENSSL_BIN" req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -config "$TMP_DIR/openssl.cnf" \
    -keyout "$TMP_DIR/key.pem" \
    -out "$TMP_DIR/cert.crt"

echo "==> Exporting PKCS#12 archive..."
P12_PASS="$("$OPENSSL_BIN" rand -hex 16)"
if "$OPENSSL_BIN" version | grep -Eq '^OpenSSL [3-9]\.'; then
    "$OPENSSL_BIN" pkcs12 -export -legacy \
        -inkey "$TMP_DIR/key.pem" \
        -in "$TMP_DIR/cert.crt" \
        -out "$TMP_DIR/cert.p12" \
        -passout "pass:$P12_PASS"
else
    "$OPENSSL_BIN" pkcs12 -export \
        -inkey "$TMP_DIR/key.pem" \
        -in "$TMP_DIR/cert.crt" \
        -out "$TMP_DIR/cert.p12" \
        -passout "pass:$P12_PASS"
fi

echo "==> Importing identity into $KEYCHAIN..."
security import "$TMP_DIR/cert.p12" \
    -k "$KEYCHAIN" \
    -f pkcs12 \
    -P "$P12_PASS" \
    -T /usr/bin/codesign \
    -T /usr/bin/security

echo "==> Trusting certificate for code signing (macOS may prompt for your password or Touch ID)..."
security add-trusted-cert -r trustRoot -p codeSign \
    -k "$KEYCHAIN" \
    "$TMP_DIR/cert.crt"

echo "==> Verifying code signing identity..."
if ! security find-identity -v -p codesigning | grep -F "$CERT_NAME"; then
    echo "Error: Identity \"$CERT_NAME\" was not found as a valid codesigning identity." >&2
    exit 1
fi

echo "==> Success! \"$CERT_NAME\" is ready in $KEYCHAIN."
echo "==> Next step: run ./scripts/build-app.sh"
