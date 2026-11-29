#!/bin/zsh
# Signs the app with a Developer ID, notarizes the DMG and staples the ticket.
# Needs a paid Apple Developer Program membership. Nothing identifying is stored here:
# everything comes from environment variables.
#
#   SIGNING_IDENTITY  e.g. "Developer ID Application: <name> (<TEAMID>)"  (from your keychain)
#   NOTARY_PROFILE    a keychain profile made once with:
#                     xcrun notarytool store-credentials "<profile>" --apple-id … --team-id …
#
# Usage: SIGNING_IDENTITY=… NOTARY_PROFILE=… scripts/sign-and-notarize.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/config.sh
: "${SIGNING_IDENTITY:?Set SIGNING_IDENTITY}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE}"

# 1. Public universal build (ad-hoc signed by build.sh; re-signed below).
SIGN_IDENTITY="" ./build.sh --universal --public
APP="build/$APP_NAME.app"

# 2. Developer ID signature with the hardened runtime and a secure timestamp.
codesign --force --options runtime --timestamp \
    --entitlements Resources/BororeaHalo.entitlements \
    --sign "$SIGNING_IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

# 3. DMG (same layout as make-installer.sh), signed.
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
DMG="dist/${APP_NAME// /-}-$VERSION.dmg"
STAGE=$(mktemp -d)/"$APP_NAME"
mkdir -p "$STAGE" dist
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "Installer/How to install $APP_NAME.txt" "$STAGE/"
cp PRIVACY.md "$STAGE/Privacy.md"
cp LICENSE "$STAGE/Licence.txt"
rm -f "$DMG"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -format UDZO -quiet "$DMG"
rm -rf "$(dirname "$STAGE")"
codesign --force --timestamp --sign "$SIGNING_IDENTITY" "$DMG"

# 4. Notarize and staple.
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
echo "Notarized $DMG"
