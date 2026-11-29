#!/bin/zsh
# Builds the app into ./build
#   ./build.sh              this Mac's architecture (fast, for development)
#   ./build.sh --universal  Apple Silicon + Intel in one app
#   add --public to leave out the developer test tools (make-installer.sh does this)
set -e
# Use Command Line Tools unless Xcode is set up and licensed
xcrun --find swift >/dev/null 2>&1 || export DEVELOPER_DIR=/Library/Developer/CommandLineTools
cd "$(dirname "$0")"
source scripts/config.sh
FLAGS=(-c release)
[[ " $* " == *" --public "* ]] || FLAGS+=(-Xswiftc -DDEV_TOOLS)     # developer test tools
[[ " $* " == *" --universal "* ]] && FLAGS+=(--arch arm64 --arch x86_64)
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/$TARGET"
APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp LICENSE "$APP/Contents/Resources/Licence.txt"              # About → "Read the licence"
# Drop local symbols (only used by debuggers and crash symbolication): ~60% smaller binary,
# same code. Must happen before signing, since it changes the file.
strip -x "$APP/Contents/MacOS/$APP_NAME"
sed -e "s/__APP_NAME__/$APP_NAME/g" -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" Resources/Info.plist > "$APP/Contents/Info.plist"

# Signing. A stable identity means macOS remembers the app's permissions (Spotify, audio)
# across rebuilds; ad-hoc signatures change every build, so macOS would ask again each time.
# Set SIGN_IDENTITY, or put the name of a local code-signing certificate in the git-ignored
# file .signing-identity. Without either, the build is ad-hoc signed.
[[ -z "$SIGN_IDENTITY" && -f .signing-identity ]] && SIGN_IDENTITY="$(head -1 .signing-identity)"
if [[ -n "$SIGN_IDENTITY" ]] && security find-identity -p codesigning 2>/dev/null | grep -qF "\"$SIGN_IDENTITY\""; then
    codesign --force --sign "$SIGN_IDENTITY" "$APP"
else
    codesign --force --sign - "$APP"
fi
echo "Built $APP"
