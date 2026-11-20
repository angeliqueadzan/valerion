#!/usr/bin/env bash
# NFR-03 capture (K-09): polls the Heart Warrior phone for the FallGuard
# foreground service, its persistent notification and the battery level, and
# appends one CSV row per poll.
#
# Usage (Git Bash):
#   tools/nfr03_uptime.sh <serial> [out.csv] [interval-seconds] [duration-hours]
#   defaults: nfr03_<timestamp>.csv, 30 s, 8 h
#
# Then:  dart run tools/nfr03_uptime.dart <out.csv>
#
# Why 30 s and not the 10 minutes written in K-09 §4: the pass criterion is
# "no gap longer than 1 minute", and polling can only see a gap at least as
# long as its own interval. 10-minute polling cannot check a 1-minute rule.
#
# Battery: a phone on a USB cable is charging, so its battery numbers are
# void for NFR-10 and its Doze behaviour is not representative. For a valid
# run use wireless adb and unplug the cable:
#   adb -s <serial> tcpip 5555 ; adb connect <phone-ip>:5555 ; (unplug)
# The `plugged` column records what actually happened; the analysis refuses
# to use battery numbers from a run that was ever powered.
#
# NOT RUN ON A DEVICE YET — written from the adb/dumpsys documentation.
# dumpsys output differs between Android versions: check the first rows by
# eye (service_running must be 1 while the FallGuard notification is shown).
set -u

if [ "$#" -lt 1 ]; then
  echo "usage: $0 <serial> [out.csv] [interval-seconds] [duration-hours]" >&2
  exit 2
fi
SERIAL="$1"
OUT="${2:-nfr03_$(date +%Y%m%d_%H%M%S).csv}"
INTERVAL="${3:-30}"
HOURS="${4:-8}"
PKG="id.valerion.app"
SERVICE="FallGuardService"
CHANNEL="valerion_fall_guard_channel"

command -v adb >/dev/null 2>&1 || { echo "adb tidak ada di PATH" >&2; exit 1; }
adb -s "$SERIAL" get-state >/dev/null 2>&1 || { echo "perangkat $SERIAL tidak terhubung" >&2; exit 1; }

END=$(( $(date +%s) + $(awk -v h="$HOURS" 'BEGIN { printf "%.0f", h * 3600 }') ))
echo "epoch_ms,iso_time,service_running,notification_present,battery_level,plugged" > "$OUT"
echo "Merekam $SERIAL ke $OUT tiap ${INTERVAL}s selama ${HOURS} jam. Ctrl+C untuk berhenti lebih awal."

while [ "$(date +%s)" -lt "$END" ]; do
  NOW_MS=$(date +%s%3N)
  ISO=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  if ! adb -s "$SERIAL" get-state >/dev/null 2>&1; then
    # Lost the adb link: this is NOT evidence the service died. Leave a
    # visible hole in the data rather than writing a false 0.
    echo "$(date +%H:%M:%S) adb terputus — baris dilewati" >&2
    sleep "$INTERVAL"
    continue
  fi

  SERVICES=$(adb -s "$SERIAL" shell dumpsys activity services "$PKG" 2>/dev/null | tr -d '\r')
  if printf '%s' "$SERVICES" | grep -q "$SERVICE"; then RUNNING=1; else RUNNING=0; fi

  if adb -s "$SERIAL" shell dumpsys notification --noredact 2>/dev/null | tr -d '\r' | grep -q "$CHANNEL"; then
    NOTIF=1
  else
    NOTIF=0
  fi

  BATTERY=$(adb -s "$SERIAL" shell dumpsys battery 2>/dev/null | tr -d '\r')
  LEVEL=$(printf '%s\n' "$BATTERY" | awk -F': ' '/^ *level:/ { print $2; exit }')
  # "AC/USB/Wireless powered: true" -> the phone is drawing external power.
  if printf '%s\n' "$BATTERY" | grep -Eq 'powered: true'; then PLUGGED=1; else PLUGGED=0; fi

  echo "${NOW_MS},${ISO},${RUNNING},${NOTIF},${LEVEL:-},${PLUGGED}" >> "$OUT"
  sleep "$INTERVAL"
done

echo "Selesai. Analisis: dart run tools/nfr03_uptime.dart $OUT"
