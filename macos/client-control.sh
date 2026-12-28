#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST="$HOME/Library/LaunchAgents/com.moro.daily-song.plist"
LABEL="com.moro.daily-song"
STATE="$ROOT/logs/client-state.json"
DISABLED="$HOME/.config/dailysong/disabled"
SOURCE_FILE="$HOME/.config/dailysong/schedule-source"
mkdir -p "$HOME/.config/dailysong"
[[ -f "$SOURCE_FILE" ]] || printf 'DailySong\n' > "$SOURCE_FILE"
set_schedule_source() { printf '%s\n' "$1" > "$SOURCE_FILE"; }
enable_schedule() {
  rm -f "$DISABLED"
  launchctl enable "gui/$(id -u)/$LABEL"
  launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || launchctl kickstart -k "gui/$(id -u)/$LABEL"
}
disable_schedule() {
  touch "$DISABLED"
  launchctl disable "gui/$(id -u)/$LABEL"
  launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
}
set_schedule_time() {
  [[ "${2:-}" =~ ^([01][0-9]|2[0-3]):([0-5][0-9])$ ]] || { echo "시간 형식은 HH:MM" >&2; exit 2; }
  was_enabled=false
  launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 && was_enabled=true
  launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Set :StartCalendarInterval:Hour ${BASH_REMATCH[1]}" "$PLIST"
  /usr/libexec/PlistBuddy -c "Set :StartCalendarInterval:Minute ${BASH_REMATCH[2]}" "$PLIST"
  if [[ "$was_enabled" == true ]]; then launchctl bootstrap "gui/$(id -u)" "$PLIST"; fi
}
ACTION="${1:-status}"
write_state() {
  mkdir -p "$ROOT/logs"
  printf '{"last_started":"%s","last_result":"%s"}\n' "$1" "$2" > "$STATE"
}
case "$ACTION" in
  status)
    enabled=true
    [[ -f "$DISABLED" ]] && enabled=false
    hour=$(/usr/libexec/PlistBuddy -c 'Print :StartCalendarInterval:Hour' "$PLIST" 2>/dev/null || echo 9)
    minute=$(/usr/libexec/PlistBuddy -c 'Print :StartCalendarInterval:Minute' "$PLIST" 2>/dev/null || echo 0)
    daily_count="$(cat "$HOME/.config/dailysong/daily-count" 2>/dev/null || echo 5)"
    now_count="$(cat "$HOME/.config/dailysong/now-count" 2>/dev/null || echo 1)"
    [[ "$daily_count" =~ ^[1-5]$ ]] || daily_count=5
    [[ "$now_count" =~ ^[1-5]$ ]] || now_count=1
    source="$(cat "$SOURCE_FILE" 2>/dev/null || echo "DailySong")"
    printf '{"enabled":%s,"schedule":"%02d:%02d","dailyCount":%s,"nowCount":%s,"scheduleSource":"%s"}\n' "$enabled" "$hour" "$minute" "$daily_count" "$now_count" "$source"
    ;;
  enable)
    set_schedule_source "DailySong"
    enable_schedule
    ;;
  studio-claim-schedule)
    set_schedule_source "MORO WAVES STUDIO"
    ;;
  studio-enable)
    set_schedule_source "MORO WAVES STUDIO"
    enable_schedule
    ;;
  disable)
    set_schedule_source "DailySong"
    disable_schedule
    ;;
  studio-disable)
    set_schedule_source "MORO WAVES STUDIO"
    disable_schedule
    ;;
  set-time)
    set_schedule_source "DailySong"
    set_schedule_time "$@"
    ;;
  studio-set-time)
    set_schedule_source "MORO WAVES STUDIO"
    set_schedule_time "$@"
    ;;
  set-count)
    [[ "${2:-}" =~ ^[1-5]$ ]] || { echo "생성 개수는 1~5 사이 정수" >&2; exit 2; }
    set_schedule_source "DailySong"
    printf '%s\n' "$2" > "$HOME/.config/dailysong/daily-count"
    ;;
  studio-set-count)
    [[ "${2:-}" =~ ^[1-5]$ ]] || { echo "생성 개수는 1~5 사이 정수" >&2; exit 2; }
    set_schedule_source "MORO WAVES STUDIO"
    printf '%s\n' "$2" > "$HOME/.config/dailysong/daily-count"
    ;;
  set-now-count)
    [[ "${2:-}" =~ ^[1-5]$ ]] || { echo "생성 개수는 1~5 사이 정수" >&2; exit 2; }
    printf '%s\n' "$2" > "$HOME/.config/dailysong/now-count"
    ;;
  run|studio-run)
    NOW_COUNT="$(cat "$HOME/.config/dailysong/now-count" 2>/dev/null || echo 1)"
    [[ "$NOW_COUNT" =~ ^[1-5]$ ]] || NOW_COUNT=1
    if [[ "$ACTION" == "studio-run" ]]; then
      SOURCE="MORO WAVES STUDIO"
    else
      SOURCE="DailySong"
    fi
    nohup env DAILYSONG_RUN_COUNT="$NOW_COUNT" DAILYSONG_RUN_SOURCE="$SOURCE" DAILYSONG_RUN_TRIGGER="수동" /bin/bash "$ROOT/macos/run_daily.sh" --force >> "$ROOT/logs/manual-run.log" 2>&1 </dev/null &
    ;;
  *)
    echo "Usage: $0 {status|enable|disable|studio-claim-schedule|studio-enable|studio-disable|set-time HH:MM|studio-set-time HH:MM|set-count 1-5|studio-set-count 1-5|set-now-count 1-5|run|studio-run}" >&2; exit 2
    ;;
esac
