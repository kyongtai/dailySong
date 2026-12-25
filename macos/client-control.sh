#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST="$HOME/Library/LaunchAgents/com.moro.daily-song.plist"
LABEL="com.moro.daily-song"
STATE="$ROOT/logs/client-state.json"
DISABLED="$HOME/.config/dailysong/disabled"
mkdir -p "$HOME/.config/dailysong"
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
    printf '{"enabled":%s,"schedule":"%02d:%02d","dailyCount":%s,"nowCount":%s}\n' "$enabled" "$hour" "$minute" "$daily_count" "$now_count"
    ;;
  enable)
    rm -f "$DISABLED"
    launchctl enable "gui/$(id -u)/$LABEL"
    launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || launchctl kickstart -k "gui/$(id -u)/$LABEL"
    ;;
  disable)
    touch "$DISABLED"
    launchctl disable "gui/$(id -u)/$LABEL"
    launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
    ;;
  set-time)
    [[ "${2:-}" =~ ^([01][0-9]|2[0-3]):([0-5][0-9])$ ]] || { echo "시간 형식은 HH:MM" >&2; exit 2; }
    was_enabled=false
    launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 && was_enabled=true
    launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Set :StartCalendarInterval:Hour ${BASH_REMATCH[1]}" "$PLIST"
    /usr/libexec/PlistBuddy -c "Set :StartCalendarInterval:Minute ${BASH_REMATCH[2]}" "$PLIST"
    if [[ "$was_enabled" == true ]]; then launchctl bootstrap "gui/$(id -u)" "$PLIST"; fi
    ;;
  set-count)
    [[ "${2:-}" =~ ^[1-5]$ ]] || { echo "생성 개수는 1~5 사이 정수" >&2; exit 2; }
    printf '%s\n' "$2" > "$HOME/.config/dailysong/daily-count"
    ;;
  set-now-count)
    [[ "${2:-}" =~ ^[1-5]$ ]] || { echo "생성 개수는 1~5 사이 정수" >&2; exit 2; }
    printf '%s\n' "$2" > "$HOME/.config/dailysong/now-count"
    ;;
  run)
    NOW_COUNT="$(cat "$HOME/.config/dailysong/now-count" 2>/dev/null || echo 1)"
    [[ "$NOW_COUNT" =~ ^[1-5]$ ]] || NOW_COUNT=1
    nohup env DAILYSONG_RUN_COUNT="$NOW_COUNT" /bin/bash "$ROOT/macos/run_daily.sh" --force >> "$ROOT/logs/manual-run.log" 2>&1 </dev/null &
    ;;
  *)
    echo "Usage: $0 {status|enable|disable|set-time HH:MM|set-count 1-5|set-now-count 1-5|run}" >&2; exit 2
    ;;
esac
