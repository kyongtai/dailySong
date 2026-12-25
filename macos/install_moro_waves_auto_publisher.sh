#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$HOME/Applications/MORO WAVES Auto Publisher.app"
BUILT="$ROOT/moro-waves-auto-publisher/build/MORO WAVES Auto Publisher.app"
PLIST="$HOME/Library/LaunchAgents/com.moro.waves-auto-publisher.plist"
[[ "$(uname -s)" == "Darwin" ]] || { echo "macOS 전용입니다."; exit 1; }
command -v swiftc >/dev/null || { echo "Xcode Command Line Tools가 필요합니다."; exit 1; }
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents" "$HOME/dailySong/AutomationData"
if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  echo "Auto Publisher 빌드 중..."
  bash "$ROOT/moro-waves-auto-publisher/build.sh"
fi
[[ -x "$BUILT/Contents/MacOS/MoroWavesAutoPublisher" ]] || { echo "빌드 결과를 찾을 수 없습니다."; exit 1; }
if [[ "${SKIP_QUIT:-0}" != "1" ]]; then
  osascript -e 'tell application id "com.moro.waves-auto-publisher" to quit' >/dev/null 2>&1 || true
  sleep 1
fi
rm -rf "$APP"
ditto "$BUILT" "$APP"
xattr -cr "$APP" 2>/dev/null || true
/usr/bin/codesign --force --deep --sign - "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"
cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.moro.waves-auto-publisher</string>
<key>ProgramArguments</key><array><string>$APP/Contents/MacOS/MoroWavesAutoPublisher</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><false/>
<key>StandardOutPath</key><string>$HOME/dailySong/AutomationData/launchd.out.log</string>
<key>StandardErrorPath</key><string>$HOME/dailySong/AutomationData/launchd.err.log</string>
</dict></plist>
PLIST_EOF
/usr/bin/plutil -lint "$PLIST"
launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "설치 완료: $APP"
echo "로그인 시 자동 실행되며 3일 주기 자동 업로드를 처리합니다."