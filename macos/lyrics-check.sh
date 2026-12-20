#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [[ ! -f "$ROOT/.env" ]]; then
  echo "오류: .env 파일을 찾을 수 없습니다." >&2
  exit 1
fi
set -a
source "$ROOT/.env"
set +a
if [[ -x "$ROOT/.venv/bin/python" ]]; then
  PYTHON="$ROOT/.venv/bin/python"
else
  echo "오류: .venv가 없습니다. dailySong 가상환경을 먼저 설치하세요." >&2
  exit 1
fi
exec "$PYTHON" "$ROOT/macos/lyrics_check.py"
