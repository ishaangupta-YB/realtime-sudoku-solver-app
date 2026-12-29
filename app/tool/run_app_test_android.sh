#!/bin/sh
# Runs the app integration test on an Android device or emulator, then
# copies its results and screenshots to build/app_run_android/.
#
#   tool/run_app_test_android.sh <device-id>
#
# The test reads fixtures from, and writes results to, the app's temporary
# directory, which on Android is its private code_cache. `run-as` reaches it
# in a debug build. Android empties code_cache whenever the app is installed
# or updated, and `flutter drive` always installs, so this script installs
# the test build itself, copies the fixtures in, starts the app and lets
# `flutter drive` attach to it. The test build stays installed afterwards.
set -eu
cd "$(dirname "$0")/.."
device="$1"
app=com.ishaangupta.sudoku_ar
tmp=code_cache
as() { adb -s "$device" shell run-as "$app" "$@"; }

# Only the device's ABI is built: x86_64 does not build on Apple silicon.
case "$(adb -s "$device" shell getprop ro.product.cpu.abi | tr -d '\r')" in
  x86_64) platform=android-x64 ;;
  arm64-v8a) platform=android-arm64 ;;
  *) echo 'Unsupported device ABI' >&2; exit 1 ;;
esac
flutter build apk --debug --target-platform "$platform" \
  --target integration_test/app_test.dart
adb -s "$device" install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s "$device" shell pm grant "$app" android.permission.CAMERA
adb -s "$device" shell am force-stop "$app"
as rm -rf "$tmp/sudoku_ar_fixtures" "$tmp/sudoku_ar_run"
as mkdir -p "$tmp/sudoku_ar_fixtures"
tar -C ../fixtures/images -cf - . |
  adb -s "$device" exec-in run-as "$app" tar -C "$tmp/sudoku_ar_fixtures" -xf -

since=$(adb -s "$device" shell date "'+%m-%d %H:%M:%S.000'" | tr -d '\r')
adb -s "$device" shell am start -n "$app/.MainActivity" >/dev/null
url=
for _ in $(seq 60); do
  url=$(adb -s "$device" logcat -d -T "$since" |
    sed -n 's/.*Dart VM service is listening on \(http[^ ]*\).*/\1/p' |
    tail -1 | tr -d '\r')
  [ -n "$url" ] && break
  sleep 1
done
[ -n "$url" ] || { echo 'The app did not report a VM service' >&2; exit 1; }
port=${url#http://127.0.0.1:}
port=${port%%/*}
adb -s "$device" forward "tcp:$port" "tcp:$port"
flutter drive -d "$device" --use-existing-app="$url" \
  --driver test_driver/integration_test.dart \
  --target integration_test/app_test.dart
adb -s "$device" forward --remove "tcp:$port"

rm -rf build/app_run_android
mkdir -p build/app_run_android
adb -s "$device" exec-out run-as "$app" tar -C "$tmp/sudoku_ar_run" -cf - . |
  tar -C build/app_run_android -xf -
as rm -rf "$tmp/sudoku_ar_fixtures"
cat build/app_run_android/results.json
