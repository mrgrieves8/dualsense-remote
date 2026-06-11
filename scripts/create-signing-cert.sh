#!/usr/bin/env bash
# Creates a local self-signed code-signing certificate so TCC grants
# survive rebuilds.  Run once; after that reinstall.sh uses the cert.
set -e

CERT_NAME="DualSense Remote Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$CERT_NAME" "$KEYCHAIN" &>/dev/null; then
    echo "Certificate '$CERT_NAME' already exists — nothing to do."
    exit 0
fi

echo "==> Creating self-signed code-signing certificate: '$CERT_NAME'"
echo "    macOS will prompt for your login password to store the key."

TMPDIR_CERT=$(mktemp -d)
trap "rm -rf $TMPDIR_CERT" EXIT

# Private key
openssl genrsa -out "$TMPDIR_CERT/key.pem" 2048 2>/dev/null

# Certificate with code-signing EKU
cat > "$TMPDIR_CERT/cert.conf" << 'CONF'
[req]
distinguished_name = req_dn
x509_extensions   = v3_codesign
prompt            = no

[req_dn]
CN = DualSense Remote Dev

[v3_codesign]
keyUsage         = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid:always
CONF

openssl req -new -x509 \
    -key "$TMPDIR_CERT/key.pem" \
    -out "$TMPDIR_CERT/cert.pem" \
    -days 3650 \
    -config "$TMPDIR_CERT/cert.conf" 2>/dev/null

echo "==> Importing private key (you may see a keychain access dialog)..."
security import "$TMPDIR_CERT/key.pem" \
    -k "$KEYCHAIN" \
    -T /usr/bin/codesign \
    -f pemseq

echo "==> Importing certificate..."
security import "$TMPDIR_CERT/cert.pem" \
    -k "$KEYCHAIN" \
    -f pemseq

echo "==> Setting partition access (suppresses per-use codesign prompts)..."
security set-key-partition-list \
    -S "apple-tool:,apple:,codesign:" \
    -s \
    -k "" \
    "$KEYCHAIN" 2>/dev/null || true

echo ""
echo "Done. Certificate '$CERT_NAME' created."
echo "Now run: bash scripts/reinstall.sh"
