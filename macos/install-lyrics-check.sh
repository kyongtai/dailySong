#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$HOME/Applications/MORO Lyrics Check.app"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS/MacOS" "$HOME/Applications"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "macOS 전용 설치 스크립트입니다." >&2
  exit 1
fi

swiftc -parse-as-library "$ROOT/macos/lyrics-check-client.swift" \
  -o "$CONTENTS/MacOS/MOROLyricsCheck" -framework SwiftUI -framework AppKit

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>MOROLyricsCheck</string>
  <key>CFBundleIdentifier</key><string>com.moro.lyrics-check</string>
  <key>CFBundleName</key><string>MORO Lyrics Check</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict>
</plist>
PLIST

chmod +x "$ROOT/macos/lyrics-check.sh"
printf '%s' "$ROOT" > "$HOME/.config/dailysong/repo_path"
echo "설치 완료: $APP"
open "$APP"
