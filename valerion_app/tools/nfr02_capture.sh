#!/usr/bin/env bash
# NFR-02 capture (K-09): records the logcat of the Heart Warrior phone and the
# Guardian phone while you run the SOS trials by hand, plus the clock offset
# of each phone against this PC.
#
# Usage (Git Bash, both phones connected and authorised for adb):
#   tools/nfr02_capture.sh <hw-serial> <guardian-serial> [out-dir]
#   adb devices            # lists the serials
#
# Then:  dart run tools/nfr02_latency.dart <out-dir>
#
# Protocol (docs/to-do/kritis/K-09 §3): HW phone with FallGuard active and the
# app open; Guardian phone with the app in the background. Run 20 trials: on
# the fall countdown press "KIRIM SOS SEKARANG" and wait for the Guardian
# notification before starting the next one.
#
# The backend MUST run with real Firebase credentials (FIREBASE_CREDENTIALS_PATH).
# In dev mode it only logs "would send" and no push is ever delivered.
#
# NOT RUN ON A DEVICE YET — written from the adb documentation. Check the
# first session's raw files by eye before trusting the analysis.
set -u

if [ "$#" -lt 2 ]; then
  echo "usage: $0 <hw-serial> <guardian-serial> [out-dir]" >&2
  exit 2
fi
HW="$1"
GUARDIAN="$2"
OUT="${3:-nfr02_$(date +%Y%m%d_%H%M%S)}"
mkdir -p "$OUT" || exit 1

command -v adb >/dev/null 2>&1 || { echo "adb tidak ada di PATH" >&2; exit 1; }
for s in "$HW" "$GUARDIAN"; do
  adb -s "$s" get-state >/dev/null 2>&1 || { echo "perangkat $s tidak terhubung" >&2; exit 1; }
done

pc_ms() { date +%s%3N; }

# Offset = device clock - PC clock, in ms. The device time is read between
# two PC readings and compared with their midpoint; half the round trip is
# the uncertainty of the result. $EPOCHREALTIME is the device shell's own
# clock (seconds.microseconds).
measure_offset() {
  local serial="$1" before after device mid
  before=$(pc_ms)
  device=$(adb -s "$serial" shell 'echo $EPOCHREALTIME' | tr -d '\r')
  after=$(pc_ms)
  if ! printf '%s' "$device" | grep -Eq '^[0-9]+\.[0-9]+$'; then
    echo "tidak bisa membaca jam perangkat $serial (hasil: '$device')" >&2
    return 1
  fi
  device=$(awk -v t="$device" 'BEGIN { printf "%.0f", t * 1000 }')
  mid=$(( (before + after) / 2 ))
  echo "$(( device - mid )) $(( (after - before) / 2 ))"
}

read -r HW_OFF HW_UNC <<<"$(measure_offset "$HW")" || exit 1
read -r G_OFF G_UNC <<<"$(measure_offset "$GUARDIAN")" || exit 1

{
  echo "hw_offset_ms=$HW_OFF"
  echo "hw_offset_uncertainty_ms=$HW_UNC"
  echo "guardian_offset_ms=$G_OFF"
  echo "guardian_offset_uncertainty_ms=$G_UNC"
  echo "measured_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$OUT/clock_offsets.txt"

{
  echo "session=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for s in "$HW" "$GUARDIAN"; do
    echo "device=$s model=$(adb -s "$s" shell getprop ro.product.model | tr -d '\r') android=$(adb -s "$s" shell getprop ro.build.version.release | tr -d '\r') sdk=$(adb -s "$s" shell getprop ro.build.version.sdk | tr -d '\r')"
  done
} > "$OUT/devices.txt"

adb -s "$HW" logcat -c
adb -s "$GUARDIAN" logcat -c
# flutter:V carries debugPrint (Dart markers); FallGuard:I carries the native
# t0 marker used when the app process is dead.
adb -s "$HW" logcat -v threadtime flutter:V FallGuard:I '*:S' > "$OUT/hw_logcat.txt" &
HW_PID=$!
adb -s "$GUARDIAN" logcat -v threadtime flutter:V '*:S' > "$OUT/guardian_logcat.txt" &
G_PID=$!
trap 'kill "$HW_PID" "$G_PID" 2>/dev/null' EXIT

echo "Offset jam: HW ${HW_OFF} ms (+-${HW_UNC}), Guardian ${G_OFF} ms (+-${G_UNC})"
echo "Merekam ke $OUT/ ..."
echo "Jalankan 20 percobaan sekarang. Tekan ENTER di sini setelah selesai."
read -r _

sleep 2
kill "$HW_PID" "$G_PID" 2>/dev/null
trap - EXIT

echo "t0 tercatat : $(grep -c '\[NFR02\] t0_sos_confirmed' "$OUT/hw_logcat.txt")"
echo "t1 tercatat : $(grep -c '\[NFR02\] t1_fcm_received' "$OUT/guardian_logcat.txt")"
echo "Selesai. Analisis: dart run tools/nfr02_latency.dart $OUT"
