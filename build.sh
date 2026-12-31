#!/bin/zsh
# Builds "ChessAic Reader.app" next to this script. Needs Xcode 26 or later.
set -euo pipefail
cd "${0:A:h}"
swift build -c release --product RIA 2>&1 | grep -E "error:|Build complete"
stage=.build/stage/"ChessAic Reader.app"
rm -rf "$stage"; mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
if [[ ! -f Resources/Assets.car || -n "$(find Icon -newer Resources/Assets.car)" ]]; then
  xcrun actool Icon/AppIcon.icon --compile Resources --platform macosx --minimum-deployment-target 26.0 \
    --app-icon AppIcon --output-partial-info-plist .build/icon.plist >/dev/null
fi
cp .build/release/RIA "$stage/Contents/MacOS/"
cp Resources/Assets.car Resources/AppIcon.icns Resources/openings.tsv Resources/book.bin Resources/repertoires.pgn Resources/syzygy.tsv THIRD_PARTY_NOTICES.md "$stage/Contents/Resources/"
cp Info.plist.in "$stage/Contents/Info.plist"
xattr -cr "$stage"; codesign --force --sign - "$stage"
rm -rf "ChessAic Reader.app"; ditto "$stage" "ChessAic Reader.app"
echo "Built ChessAic Reader.app"
if [[ "${1:-}" == dmg ]]; then  # ./build.sh dmg
  rm -rf .build/dmg; mkdir -p .build/dmg
  ditto "$stage" ".build/dmg/ChessAic Reader.app"; ln -s /Applications .build/dmg/Applications
  hdiutil create -quiet -ov -fs HFS+ -format UDZO -volname "ChessAic Reader" -srcfolder .build/dmg ChessAic-Reader.dmg
  echo "Built ChessAic-Reader.dmg"
fi
