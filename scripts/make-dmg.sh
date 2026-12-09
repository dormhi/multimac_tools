#!/bin/bash
# Kurulum DMG'si: uygulamayı derler, yanına /Applications kısayolu koyar ve sıkıştırılmış bir disk görüntüsü üretir.
#   ./scripts/make-dmg.sh   → build/Tidymac-<sürüm>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
STAGE="build/dmg.noindex"
OUT="build/Tidymac-$VERSION.dmg"

rm -rf "$STAGE" "$OUT"
mkdir -p "$STAGE"
ditto build/app.noindex/Tidymac.app "$STAGE/Tidymac.app"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "Tidymac $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
codesign --force --sign "${SIGN_IDENTITY:--}" "$OUT"
rm -rf "$STAGE"

echo "✓ $OUT"
shasum -a 256 "$OUT"
