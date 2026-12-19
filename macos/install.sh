#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ACE_HOME="$HOME/.dailySong"
ACE_DIR="$ACE_HOME/ACE-Step-1.5"
LABEL="com.moro.daily-song"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
  echo "이 설치 스크립트는 Apple Silicon 맥(M1/M2/M3/M4) 전용입니다." >&2
  exit 1
fi

if ! command -v git >/dev/null 2>&1; then
  echo "Git이 없습니다. 먼저 xcode-select --install 을 실행하세요." >&2
  exit 1
fi

if ! command -v uv >/dev/null 2>&1; then
  echo "uv 설치 중..."
  curl -LsSf https://astral.sh/uv/install.sh | sh
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
fi

mkdir -p "$ACE_HOME" "$ROOT/logs" "$HOME/Library/LaunchAgents" "$HOME/.config/dailysong" "$HOME/Applications"

if [[ ! -d "$ACE_DIR/.git" ]]; then
  echo "ACE-Step 저장소 내려받는 중..."
  git clone https://github.com/ACE-Music/ACE-Step-1.5.git "$ACE_DIR"
fi

echo "ACE-Step 최신 안정 버전 확인 중..."
git -C "$ACE_DIR" fetch --tags --quiet
TAG="$(git -C "$ACE_DIR" tag --list | grep -E '^v?[0-9]+([.][0-9]+)*$' | sort -V | tail -n 1)"
if [[ -z "$TAG" ]]; then
  echo "ACE-Step 안정 버전 태그를 찾지 못했습니다." >&2
  exit 1
fi
git -C "$ACE_DIR" checkout "$TAG"

echo "ACE-Step 의존성 설치 중..."
(
  cd "$ACE_DIR"
  export ACESTEP_LM_BACKEND=mlx
  export TOKENIZERS_PARALLELISM=false
  uv sync --no-dev
  uv run acestep-download
)

echo "dailySong Python 의존성 설치 중..."
uv venv "$ROOT/.venv"
uv pip install --python "$ROOT/.venv/bin/python" requests

if [[ ! -f "$ROOT/.env" ]]; then
  cp "$ROOT/macos/.env.example" "$ROOT/.env"
  chmod 600 "$ROOT/.env"
  echo
  echo "중요: $ROOT/.env 파일을 열어 GEMINI_API_KEY를 입력하세요."
fi

cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$ROOT/macos/run_daily.sh</string>
  </array>
  <key>WorkingDirectory</key>
  <string>$ROOT</string>
  <key>RunAtLoad</key>
  <true/>
  <key>StartCalendarInterval</key>
  <dict>
    <key>Hour</key>
    <integer>9</integer>
    <key>Minute</key>
    <integer>0</integer>
  </dict>
  <key>EnvironmentVariables</key>
  <dict>
    <key>TZ</key>
    <string>Asia/Seoul</string>
    <key>PATH</key>
    <string>$HOME/.local/bin:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
  </dict>
  <key>StandardOutPath</key>
  <string>$ROOT/logs/launchd.log</string>
  <key>StandardErrorPath</key>
  <string>$ROOT/logs/launchd-error.log</string>
</dict>
</plist>
PLIST_EOF

# Build and install the native SwiftUI client.
echo "MORO dailySong 클라이언트 앱 빌드 중..."
APP="$HOME/Applications/MORO dailySong.app"
mkdir -p "$APP/Contents/MacOS"
swiftc "$ROOT/macos/client/DailySongClient.swift" -o "$APP/Contents/MacOS/DailySongClient" -framework SwiftUI -framework AppKit
cp "$ROOT/macos/client/Info.plist" "$APP/Contents/Info.plist"
printf '%s' "$ROOT" > "$HOME/.config/dailysong/repo_path"
chmod +x "$ROOT/macos/run_daily.sh" "$ROOT/macos/show-popup.sh" "$ROOT/macos/client-control.sh"

plutil -lint "$PLIST"
UID_NOW="$(id -u)"
rm -f "$HOME/.config/dailysong/disabled"
launchctl enable "gui/$UID_NOW/$LABEL"
launchctl bootout "gui/$UID_NOW" "$PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$UID_NOW" "$PLIST"

echo
echo "설치 완료: 로그인 시 1회 실행 + 매일 한국시간 09:00 실행"
echo "로그: $ROOT/logs/"
echo "다음 단계: .env에 GEMINI_API_KEY 입력 후 GitHub CLI 로그인(gh auth login)"
echo "현재 로그인 세션에서 즉시 실행되도록 LaunchAgent를 등록했습니다."
