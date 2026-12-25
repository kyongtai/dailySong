#!/usr/bin/env bash
set -euo pipefail
ROOT="$HOME/dailySong"
if [[ ! -d "$ROOT/.git" ]]; then
  echo "저장소를 찾을 수 없습니다: $ROOT" >&2
  exit 1
fi
cd "$ROOT"
git pull --ff-only origin main
bash "$ROOT/macos/install_youtube_publisher.sh"