#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO WAVES Playlist Studio.app"
BUILT_APP="$ROOT/moro-waves/build/MORO WAVES Playlist Studio.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "macOS 전용 설치 스크립트입니다." >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Xcode Command Line Tools가 필요합니다. 터미널에서 xcode-select --install 을 실행하세요." >&2
  exit 1
fi

mkdir -p "$HOME/Applications"
echo "MORO WAVES 앱을 빌드합니다..."
bash "$ROOT/moro-waves/build.sh"

if [[ ! -x "$BUILT_APP/Contents/MacOS/MoroWavesPlaylistStudio" || ! -f "$BUILT_APP/Contents/Info.plist" ]]; then
  echo "빌드 결과가 불완전합니다. 기존 설치 앱은 유지합니다." >&2
  exit 1
fi

echo "기존 앱을 교체합니다..."
rm -rf "$APP"
ditto "$BUILT_APP" "$APP"
chmod 755 "$APP/Contents/MacOS/MoroWavesPlaylistStudio"

# 다운로드/복사 과정에서 붙을 수 있는 Gatekeeper 격리 속성을 제거하고 로컬 서명을 재생성합니다.
xattr -cr "$APP" 2>/dev/null || true
/usr/bin/codesign --force --deep --sign - "$APP"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"

echo "설치 및 검증 완료: $APP"
echo "실행: open \"$APP\""

# Auto Publisher가 이미 설치되어 있으면 함께 최신 코드로 갱신합니다.
AUTO_PUBLISHER_APP="$HOME/Applications/MORO WAVES Auto Publisher.app"
if [[ -d "$AUTO_PUBLISHER_APP" ]]; then
  echo "설치된 MORO WAVES Auto Publisher도 업데이트합니다..."
  bash "$ROOT/macos/install_moro_waves_auto_publisher.sh"
fi
