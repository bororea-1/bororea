#!/bin/zsh
# Makes dist/<App Name>-<version>.dmg to share: the universal app (Apple Silicon + Intel), an
# Applications shortcut to drag it onto, the install guide, privacy note and licence.
set -e
cd "$(dirname "$0")"
source scripts/config.sh
./build.sh --universal --public
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
DMG="dist/${APP_NAME// /-}-$VERSION.dmg"

STAGE=$(mktemp -d)/"$APP_NAME"
mkdir -p "$STAGE" dist
cp -R "build/$APP_NAME.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "Installer/How to install $APP_NAME.txt" "$STAGE/"
cp PRIVACY.md "$STAGE/Privacy.md"
cp LICENSE "$STAGE/Licence.txt"

rm -f "$DMG"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -format UDZO -quiet "$DMG"
rm -rf "$(dirname "$STAGE")"
echo "Made $DMG ($(du -h "$DMG" | cut -f1))"
