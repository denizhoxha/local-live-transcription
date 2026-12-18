#!/bin/bash
# Builds the Release version and installs it into /Applications (or the
# folder given as the first argument), replacing an earlier copy.
set -euo pipefail
cd "$(dirname "$0")"

NAME="Local Live Transcription"
DEST="${1:-/Applications}"
BUILT="build/Build/Products/Release/$NAME.app"

echo "Building…"
xcodebuild -project LocalLiveTranscription.xcodeproj -scheme LocalLiveTranscription \
  -configuration Release -derivedDataPath build build 2>&1 | grep -E "\.swift:[0-9]+:[0-9]+: error:|BUILD (SUCCEEDED|FAILED)" || true
[ -d "$BUILT" ] || { echo "The build did not produce $BUILT"; exit 1; }

if pgrep -xq "$NAME"; then
  echo "Quitting the running app…"
  pkill -x "$NAME" || true
  sleep 1
fi

echo "Installing into $DEST…"
mkdir -p "$DEST"
rm -rf "$DEST/$NAME.app"
ditto "$BUILT" "$DEST/$NAME.app"
# One copy on the Mac: a second one confuses login items and permissions.
rm -rf "$BUILT"

# The key helper's broker. A sandboxed app may run outside programs only
# through a script in this folder, and it cannot put one there itself.
SCRIPTS="$HOME/Library/Application Scripts/io.github.denizhoxha.LocalLiveTranscription"
mkdir -p "$SCRIPTS"
cp Scripts/run-from-path.sh "$SCRIPTS/run-from-path.sh"
chmod +x "$SCRIPTS/run-from-path.sh"

open "$DEST/$NAME.app"
echo "Installed: $DEST/$NAME.app"
