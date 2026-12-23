#!/usr/bin/env bash
# Android process-death recovery test.
#
# Simulates the state left behind when Android kills the app process while the
# system picker was open: PickerCoordinator persists a "pending_result" entry in
# SharedPreferences. This script seeds that entry (as a finished pick would),
# launches a fresh app process, and asserts the example recovers the asset via
# getPendingResult() on startup.
#
# Usage: tool/android_process_death_test.sh [adb-serial]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE="${1:-${ANDROID_SERIAL:-emulator-5554}}"
PKG="dev.shreeman.nitro_media_picker_example"
ACTIVITY="$PKG/.MainActivity"
ADB=(adb -s "$DEVICE")

cd "$ROOT/example"
echo "Building debug APK..."
flutter build apk --debug >/dev/null
APK="build/app/outputs/flutter-apk/app-debug.apk"

"${ADB[@]}" install -r "$APK" >/dev/null
"${ADB[@]}" shell am force-stop "$PKG" || true
"${ADB[@]}" logcat -c

RESULT_JSON='[{"path":"/data/user/0/'"$PKG"'/cache/nitro_media_picker/recovered.jpg","uri":"file:///data/user/0/'"$PKG"'/cache/nitro_media_picker/recovered.jpg","kind":"IMAGE","mimeType":"image/jpeg","width":64,"height":48,"fileSize":1234,"fileName":"recovered.jpg","durationMs":0,"assetId":"","exifJson":""}]'

# Android SharedPreferences XML for the plugin's prefs file.
XML="<?xml version='1.0' encoding='utf-8' standalone='yes' ?>
<map>
    <string name=\"pending_result\">$RESULT_JSON</string>
</map>
"

printf '%s' "$XML" | "${ADB[@]}" shell \
  "run-as $PKG sh -c 'mkdir -p shared_prefs && cat > shared_prefs/nitro_media_picker_state.xml'"

"${ADB[@]}" shell am start -n "$ACTIVITY" >/dev/null

for _ in $(seq 1 60); do
  if "${ADB[@]}" logcat -d -s flutter:V | grep -q 'nitro_media_picker recovered: count=1 files=recovered.jpg'; then
    echo "PASS: fresh process recovered 1 pending asset (recovered.jpg)"
    "${ADB[@]}" shell am force-stop "$PKG" || true
    exit 0
  fi
  sleep 0.5
done

echo "FAIL: recovery marker not found in logcat" >&2
"${ADB[@]}" logcat -d -s flutter:V | tail -n 30 >&2
exit 1
