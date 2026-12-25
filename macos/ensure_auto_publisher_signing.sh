#!/usr/bin/env bash
set -euo pipefail

IDENTITY_NAME="MORO WAVES Auto Publisher Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

mkdir -p "$HOME/Library/Keychains"
if [[ ! -f "$KEYCHAIN" ]]; then
  KEYCHAIN="$HOME/Library/Keychains/login.keychain"
fi
[[ -f "$KEYCHAIN" ]] || { echo "오류: 로그인 키체인을 찾을 수 없습니다: $KEYCHAIN"; exit 1; }

find_identity() {
  /usr/bin/security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null \
    | /usr/bin/awk -F '"' -v name="$IDENTITY_NAME" '
        $2 == name {
          line = $1
          sub(/^[[:space:]]*/, "", line)
          sub(/^[0-9]+\)[[:space:]]*/, "", line)
          split(line, parts, /[[:space:]]+/)
          if (parts[1] ~ /^[[:xdigit:]]+$/) {
            print parts[1]
            exit
          }
        }
      '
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

echo "[서명 1/4] 인증서와 개인 키를 생성합니다." >&2
if ! /usr/bin/openssl req -new -x509 -nodes -newkey rsa:2048 -sha256 -days 3650 \
  -config "$TMP/cert.conf" -keyout "$TMP/signing.key" -out "$TMP/signing.crt"; then
  echo "오류: OpenSSL 인증서 생성에 실패했습니다." >&2
  exit 1
fi

echo "[서명 2/4] Keychain 등록용 인증서 파일을 만듭니다." >&2
P12_PASSWORD="$(/usr/bin/openssl rand -hex 24)"
if ! /usr/bin/openssl pkcs12 -export -inkey "$TMP/signing.key" -in "$TMP/signing.crt" \
  -out "$TMP/signing.p12" -passout "pass:$P12_PASSWORD" -name "$IDENTITY_NAME"; then
  echo "오류: PKCS#12 인증서 파일 생성에 실패했습니다." >&2
  exit 1
fi

echo "[서명 3/4] 로그인 키체인에 인증서를 등록합니다." >&2
if ! /usr/bin/security import "$TMP/signing.p12" -k "$KEYCHAIN" -P "$P12_PASSWORD" \
  -T /usr/bin/codesign -T /usr/bin/security; then
  echo "오류: 로그인 키체인에 인증서를 가져오지 못했습니다." >&2
  exit 1
fi

echo "[서명 4/4] 코드 서명용 신뢰 인증서로 등록합니다." >&2
if ! /usr/bin/security add-trusted-cert -d -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/signing.crt"; then
  echo "오류: 코드 서명 인증서의 신뢰 설정에 실패했습니다." >&2
  exit 1
fi

IDENTITY="$(find_identity)"
[[ -n "$IDENTITY" ]] || {
  echo "오류: 인증서를 등록했지만 유효한 코드 서명 ID를 찾지 못했습니다." >&2
  /usr/bin/security find-identity -v -p codesigning "$KEYCHAIN" >&2 || true
  exit 1
}
echo "$IDENTITY"
