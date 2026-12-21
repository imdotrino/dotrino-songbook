#!/bin/bash
# Xcode Cloud, después de archivar y ANTES de subir: lo mismo que ios-build.sh de la Mac
# (CONVENCIONES §16.6). Si algo falla, la acción falla y no se sube nada.
#   1. las pruebas del esquema en el simulador (unitarias y de interfaz);
#   2. ios-store-check.sh del dotrino-native al día: nada de pagos ni donaciones (§16.5).
set -euo pipefail
[ "${CI_XCODEBUILD_ACTION:-}" = archive ] || exit 0
[ -n "${CI_ARCHIVE_PATH:-}" ] && [ -d "$CI_ARCHIVE_PATH" ] || { echo "ci_post_xcodebuild: no archive (CI_ARCHIVE_PATH='${CI_ARCHIVE_PATH:-}')"; exit 1; }
cd "$CI_PRIMARY_REPOSITORY_PATH/ios"

sim=$(xcrun simctl list devices available | grep -E '^ +iPhone' | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
[ -n "$sim" ] || { echo "ci_post_xcodebuild: no iPhone simulator"; xcrun simctl list devices available; exit 1; }
echo "pruebas en el simulador $sim…"
xcodebuild -project Songbook.xcodeproj -scheme Songbook -destination "id=$sim" \
  -derivedDataPath "$CI_DERIVED_DATA_PATH/test" test > /tmp/Songbook-test.log 2>&1 \
  || { grep -E ": error|failed \(" /tmp/Songbook-test.log | head -40; tail -30 /tmp/Songbook-test.log; echo "TESTS FAILED"; exit 1; }
grep -E "Executed [0-9]+ tests" /tmp/Songbook-test.log | tail -1

rm -rf /tmp/native-main
git clone -q --depth 1 https://github.com/imdotrino/dotrino-native.git /tmp/native-main
bash /tmp/native-main/scripts/ios-store-check.sh "$CI_ARCHIVE_PATH"
