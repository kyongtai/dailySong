#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PIDFILE="$ROOT/.daily-song-popup.pid"
mkdir -p "$ROOT/logs"
if [[ -f "$PIDFILE" ]]; then
  old_pid="$(cat "$PIDFILE" 2>/dev/null || true)"
  [[ -n "$old_pid" ]] && kill "$old_pid" >/dev/null 2>&1 || true
fi
JOB_DATE="${1:-$(TZ=Asia/Seoul date '+%Y-%m-%d')}"
osascript - "$JOB_DATE" >/dev/null 2>&1 <<'APPLESCRIPT' &
on run argv
  set jobDate to item 1 of argv
  display dialog "MORO 음악 생성 작업이 시작되었습니다.\n작업 날짜: " & jobDate buttons {"확인"} default button "확인" with title "dailySong 작업 시작" giving up after 86400
end run
APPLESCRIPT
POPUP_PID=$!
echo "$POPUP_PID" > "$PIDFILE"
wait "$POPUP_PID" || true
if [[ "$(cat "$PIDFILE" 2>/dev/null || true)" == "$POPUP_PID" ]]; then
  rm -f "$PIDFILE"
fi
