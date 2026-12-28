#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ACE_DIR="$HOME/.dailySong/ACE-Step-1.5"
LOG_DIR="$ROOT/logs"
mkdir -p "$LOG_DIR"

# Keep the Mac awake only while this job is running.
if [[ "${DAILYSONG_CAFFEINATED:-0}" != "1" ]] && command -v caffeinate >/dev/null 2>&1; then
  export DAILYSONG_CAFFEINATED=1
  exec caffeinate -imsu /bin/bash "$0" "$@"
fi

LOCK_DIR="$ROOT/.daily-song.lock"
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  echo "$(date) Another dailySong job is already running; skipping."
  exit 0
fi

SERVER_STARTED=0
RUN_RESULT="실행 중"
RUN_SOURCE="${DAILYSONG_RUN_SOURCE:-}"
if [[ -z "$RUN_SOURCE" ]]; then
  RUN_SOURCE="$(cat "$HOME/.config/dailysong/schedule-source" 2>/dev/null || echo "DailySong")"
fi
RUN_TRIGGER="${DAILYSONG_RUN_TRIGGER:-예약}"
RUN_ID="$(TZ=Asia/Seoul date '+%Y%m%d-%H%M%S')"
cleanup() {
  if [[ "$RUN_RESULT" != "완료" ]]; then RUN_RESULT="실패 또는 중단"; fi
  if [[ -n "${STARTED_AT:-}" ]]; then
    FINISHED_AT="$(TZ=Asia/Seoul date '+%Y-%m-%d %H:%M:%S')"
    printf '{"run_id":"%s","started_at":"%s","finished_at":"%s","source":"%s","trigger":"%s","result":"%s"}\n' \
      "$RUN_ID" "$STARTED_AT" "$FINISHED_AT" "$RUN_SOURCE" "$RUN_TRIGGER" "$RUN_RESULT" >> "$LOG_DIR/generation-history.jsonl"
  fi
  if [[ "$RUN_RESULT" != "완료" && -n "${STARTED_AT:-}" ]]; then
    printf '{"last_started":"%s","last_result":"실패 또는 중단","last_source":"%s","last_trigger":"%s"}\n' "$STARTED_AT" "$RUN_SOURCE" "$RUN_TRIGGER" > "$ROOT/logs/client-state.json"
  fi
  if [[ "$SERVER_STARTED" == "1" && -f "$ROOT/.acestep-api.pid" ]]; then
    PID="$(cat "$ROOT/.acestep-api.pid")"
    kill "$PID" >/dev/null 2>&1 || true
    rm -f "$ROOT/.acestep-api.pid"
  fi
  rmdir "$LOCK_DIR" >/dev/null 2>&1 || true
}
trap cleanup EXIT

STARTED_AT="$(TZ=Asia/Seoul date '+%Y-%m-%d %H:%M:%S')"
printf '{"last_started":"%s","last_result":"실행 중","last_source":"%s","last_trigger":"%s"}\n' "$STARTED_AT" "$RUN_SOURCE" "$RUN_TRIGGER" > "$ROOT/logs/client-state.json"
echo "생성 출처: $RUN_SOURCE / 실행 방식: $RUN_TRIGGER / 실행 ID: $RUN_ID"
if [[ -x "$ROOT/macos/show-popup.sh" ]]; then
  "$ROOT/macos/show-popup.sh" "$(TZ=Asia/Seoul date '+%Y-%m-%d')" >/dev/null 2>&1 &
fi

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
export TZ=Asia/Seoul
export SONG_PLACE="${SONG_PLACE:-부산}"
export SONG_OUT_DIR="$ROOT/songs"
export ACESTEP_URL=http://127.0.0.1:8001
export ACESTEP_MODEL=acestep-v15-turbo
export ACESTEP_LM_BACKEND=mlx
export TOKENIZERS_PARALLELISM=false

if [[ ! -f "$ROOT/.env" ]]; then
  echo "Missing $ROOT/.env; run macos/install.sh and set GEMINI_API_KEY." >&2
  exit 1
fi
set -a
# shellcheck disable=SC1091
source "$ROOT/.env"
set +a

if [[ -z "${GEMINI_API_KEY:-}" ]]; then
  echo "GEMINI_API_KEY is empty in $ROOT/.env" >&2
  exit 1
fi
if ! command -v gh >/dev/null 2>&1; then
  echo "GitHub CLI(gh)가 없습니다. brew install gh 로 설치하세요." >&2
  exit 1
fi
gh auth status >/dev/null

if [[ ! -x "$ROOT/.venv/bin/python" ]]; then
  echo "dailySong Python 가상환경이 없습니다. macos/install.sh를 다시 실행하세요." >&2
  exit 1
fi
if [[ ! -x "$ACE_DIR/.venv/bin/python" ]]; then
  echo "ACE-Step 설치가 없습니다. macos/install.sh를 다시 실행하세요." >&2
  exit 1
fi

if ! curl -fsS "$ACESTEP_URL/health" >/dev/null 2>&1; then
  echo "$(date) Starting ACE-Step MLX API..."
  (
    cd "$ACE_DIR"
    export ACESTEP_LM_BACKEND=mlx
    export ACESTEP_INIT_LLM=auto
    export TOKENIZERS_PARALLELISM=false
    nohup uv run --no-sync acestep-api --host 127.0.0.1 --port 8001 \
      >> "$LOG_DIR/acestep-api.log" 2>&1 &
    echo $! > "$ROOT/.acestep-api.pid"
  )
  SERVER_STARTED=1
fi

READY=0
for _ in $(seq 1 180); do
  if curl -fsS "$ACESTEP_URL/health" >/dev/null 2>&1; then
    READY=1
    break
  fi
  sleep 10
done
if [[ "$READY" != "1" ]]; then
  echo "ACE-Step API did not become ready. Check $LOG_DIR/acestep-api.log" >&2
  exit 1
fi

cd "$ROOT"
if [[ -n "${DAILYSONG_RUN_COUNT:-}" ]]; then
  DAILY_COUNT="$DAILYSONG_RUN_COUNT"
else
  DAILY_COUNT_FILE="$HOME/.config/dailysong/daily-count"
  DAILY_COUNT="$(cat "$DAILY_COUNT_FILE" 2>/dev/null || echo 5)"
fi
if ! [[ "$DAILY_COUNT" =~ ^[1-5]$ ]]; then DAILY_COUNT=5; fi
TODAY="$(date +%F)"
ORIGIN_LOG="$LOG_DIR/song-origin-history.jsonl"
for ((SONG_INDEX=1; SONG_INDEX<=DAILY_COUNT; SONG_INDEX++)); do
  echo "$(date) Generating song $SONG_INDEX/$DAILY_COUNT"
  "$ROOT/.venv/bin/python" daily_song.py --force
  NEWEST_FILE="$(find "$ROOT/songs" -maxdepth 1 -type f -name "${TODAY}_*.mp3" -print0 | xargs -0 ls -t 2>/dev/null | head -n 1 || true)"
  if [[ -n "$NEWEST_FILE" ]]; then
    printf '{"run_id":"%s","generated_at":"%s","source":"%s","trigger":"%s","file":"%s"}\n' \
      "$RUN_ID" "$(TZ=Asia/Seoul date '+%Y-%m-%d %H:%M:%S')" "$RUN_SOURCE" "$RUN_TRIGGER" "$(basename "$NEWEST_FILE")" >> "$ORIGIN_LOG"
  fi
  if (( SONG_INDEX < DAILY_COUNT )); then
    echo "$(date) Waiting 10 minutes before next song..."
    sleep 600
  fi
done

shopt -s nullglob
FILES=("$ROOT"/songs/"$TODAY"_*.mp3)
if [[ "${#FILES[@]}" -eq 0 ]]; then
  echo "오늘 생성된 MP3가 없습니다." >&2
  exit 1
fi

TAG="song-$TODAY"
if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" "${FILES[@]}" --clobber
else
  gh release create "$TAG" "${FILES[@]}" \
    --title "$TODAY MORO Daily Song" \
    --notes "Generated locally on Apple Silicon with ACE-Step MLX. MP3 only."
fi

echo "$(date) Daily song completed and published: $TAG"
RUN_RESULT="완료"
printf '{"last_started":"%s","last_result":"완료","last_source":"%s","last_trigger":"%s"}\n' "$STARTED_AT" "$RUN_SOURCE" "$RUN_TRIGGER" > "$ROOT/logs/client-state.json"
