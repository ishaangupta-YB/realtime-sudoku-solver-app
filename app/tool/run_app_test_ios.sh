#!/bin/sh
# Runs integration_test/app_test.dart in the real app on an iOS simulator
# and collects its measurements and screenshots in build/app_run_ios/.
#
#   tool/run_app_test_ios.sh <simulator-udid>   # xcrun simctl list devices
#
# Simulators have no camera and only run debug builds, so the timings are
# not those of an iPhone.
set -eu
cd "$(dirname "$0")/.."
root="$PWD/build/ios_test"
rm -rf "$root" build/app_run_ios
mkdir -p "$root"
cp -R ../fixtures/images "$root/sudoku_ar_fixtures"
flutter drive -d "$1" \
  --dart-define "RUN_ROOT=$root" \
  --driver test_driver/integration_test.dart \
  --target integration_test/app_test.dart
mv "$root/sudoku_ar_run" build/app_run_ios
rm -rf "$root"
cat build/app_run_ios/results.json
