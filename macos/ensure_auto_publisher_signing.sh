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

configure_signing_key_access() {
  local marker="$HOME/Library/Application Support/MORO WAVES Auto Publisher/signing-key-access-configured-v2"
  [[ -f "$marker" ]] && return 0

  echo "코드 서명 키의 자동 접근 권한을 설정합니다. 최초 1회만 키체인 암호가 필요합니다." >&2
  local keychain_password
  if ! keychain_password="$(/usr/bin/osascript <<'APPLESCRIPT'
try
  display dialog "MORO WAVES Auto Publisher의 코드 서명 키가 업데이트 때마다 암호를 묻지 않도록 접근 권한을 설정합니다. Mac 로그인 키체인 암호를 입력하세요. 이 암호는 저장하지 않습니다." default answer "" with hidden answer buttons {"취소", "허용"} default button "허용" with title "키체인 접근 설정"
  text returned of result
on error number -128
  return ""
end try
APPLESCRIPT
)"; then
    echo "오류: 키체인 암호 입력을 취소했습니다." >&2
    return 1
  fi
  [[ -n "$keychain_password" ]] || {
    echo "오류: 키체인 암호가 입력되지 않았습니다." >&2
    return 1
  }

  if ! /usr/bin/security set-key-partition-list \
      -S "apple-tool:,apple:,codesign:" -k "$keychain_password" \
      -l "$IDENTITY_NAME" -s -t private "$KEYCHAIN" >/dev/null; then
    unset keychain_password
    echo "오류: 코드 서명 키 접근 권한 설정에 실패했습니다. 키체인 암호를 확인하세요." >&2
    return 1
  fi
  unset keychain_password
  /bin/mkdir -p "$(dirname "$marker")"
  /usr/bin/touch "$marker"
  echo "코드 서명 키 자동 접근 권한 설정 완료." >&2
}

IDENTITY="$(find_identity)"
if [[ -n "$IDENTITY" ]]; then
  configure_signing_key_access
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
configure_signing_key_access
echo "$IDENTITY"
