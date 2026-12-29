#!/bin/sh
# Runs integration_test/app_test.dart in the real macOS app and collects
# its measurements and screenshots in build/app_run/.
#
#   tool/run_app_test.sh            # debug build
#   tool/run_app_test.sh --profile  # optimised build, for timings
#
# The macOS app is sandboxed, so the fixture photos are copied into its
# container first and the results are copied out afterwards.
set -eu
cd "$(dirname "$0")/.."
tmp="$HOME/Library/Containers/com.ishaangupta.sudoku_ar/Data/tmp"
mkdir -p "$tmp"
rm -rf "$tmp/sudoku_ar_fixtures" "$tmp/sudoku_ar_run"
cp -R ../fixtures/images "$tmp/sudoku_ar_fixtures"
flutter drive -d macos "$@" \
  --driver test_driver/integration_test.dart \
  --target integration_test/app_test.dart
rm -rf build/app_run
cp -R "$tmp/sudoku_ar_run" build/app_run
rm -rf "$tmp/sudoku_ar_fixtures"
cat build/app_run/results.json
