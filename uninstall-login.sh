#!/bin/zsh
# Developer helper: stops the app starting at login and quits it.
cd "$(dirname "$0")"
source scripts/config.sh
PLIST="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
rm -f "$PLIST"
pkill -x "$APP_NAME" 2>/dev/null
echo "$APP_NAME removed from login."
