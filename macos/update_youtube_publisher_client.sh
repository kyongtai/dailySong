#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$HOME/dailySong"
LOG_DIR="$ROOT/logs"
LOG_FILE="$LOG_DIR/youtube-publisher-update.log"
mkdir -p "$LOG_DIR"
exec >>"$LOG_FILE" 2>&1

echo
echo "===== YouTube Publisher update: $(date '+%Y-%m-%d %H:%M:%S') ====="
trap 'code=$?; echo "UPDATE FAILED (exit $code) at line $LINENO"; exit "$code"' ERR

if [[ ! -d "$ROOT/.git" ]]; then
  echo "저장소를 찾을 수 없습니다: $ROOT"
  exit 1
fi

cd "$ROOT"
echo "현재 커밋: $(git rev-parse --short HEAD)"
git pull --ff-only origin main
echo "업데이트된 커밋: $(git rev-parse --short HEAD)"

bash "$ROOT/macos/install_youtube_publisher.sh"
echo "업데이트 및 앱 재설치 완료"
