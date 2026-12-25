#!/usr/bin/env bash
set -euo pipefail

IDENTITY_NAME="MORO WAVES Auto Publisher Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

mkdir -p "$HOME/Library/Keychains"
if [[ ! -f "$KEYCHAIN" ]]; then
  KEYCHAIN="$HOME/Library/Keychains/login.keychain"
fi
[[ -f "$KEYCHAIN" ]] || { echo "로그인 키체인을 찾을 수 없습니다."; exit 1; }

find_identity() {
  /usr/bin/security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null \
    | /usr/bin/awk -F '"' -v name="$IDENTITY_NAME" '$2 == name { n=split($1, parts, /[[:space:]]+/); print parts[n]; exit }'
}

IDENTITY="$(find_identity)"
if [[ -n "$IDENTITY" ]]; then
  echo "$IDENTITY"
  exit 0
fi

echo "최초 1회용 로컬 코드 서명 인증서를 생성합니다." >&2
TMP="$(/usr/bin/mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.conf" <<'CONF'
[ req ]
prompt = no
distinguished_name = dn
x509_extensions = codesign
[ dn ]
CN = MORO WAVES Auto Publisher Signing
[ codesign ]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = codeSigning
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer
CONF

/usr/bin/openssl req -new -x509 -nodes -newkey rsa:2048 -sha256 -days 3650 \
  -config "$TMP/cert.conf" -keyout "$TMP/signing.key" -out "$TMP/signing.crt" >/dev/null 2>&1
P12_PASSWORD="$(/usr/bin/openssl rand -hex 24)"
/usr/bin/openssl pkcs12 -export -inkey "$TMP/signing.key" -in "$TMP/signing.crt" \
  -out "$TMP/signing.p12" -passout "pass:$P12_PASSWORD" -name "$IDENTITY_NAME" >/dev/null 2>&1

/usr/bin/security import "$TMP/signing.p12" -k "$KEYCHAIN" -P "$P12_PASSWORD" \
  -T /usr/bin/codesign -T /usr/bin/security >/dev/null
IDENTITY="$(find_identity)"
[[ -n "$IDENTITY" ]] || {
  echo "코드 서명 인증서를 키체인에서 확인하지 못했습니다."
  exit 1
}
echo "$IDENTITY"
