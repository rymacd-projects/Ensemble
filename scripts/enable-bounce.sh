#!/bin/bash
# Sets up the Bounce folder (~/Music/Ensemble/Bounce) for Ableton exports and a small background
# job that opens Ensemble when a new song lands there while Ensemble is closed.
# Safe to run again. Turn the background job off with scripts/disable-bounce.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

BOUNCE="$HOME/Music/Ensemble/Bounce"
STATE="$HOME/Library/Application Support/EnsembleUpdater"
PLIST="$HOME/Library/LaunchAgents/com.ensemble.bounce.plist"
mkdir -p "$BOUNCE/Imported" "$STATE" "$HOME/Library/LaunchAgents"

cp scripts/bounce-launch.sh "$STATE/bounce-launch.sh"
chmod +x "$STATE/bounce-launch.sh"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.ensemble.bounce</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$STATE/bounce-launch.sh</string>
  </array>
  <key>WatchPaths</key>
  <array>
    <string>$BOUNCE</string>
  </array>
  <key>ThrottleInterval</key>
  <integer>3</integer>
  <key>ProcessType</key>
  <string>Interactive</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo "Bounce folder ready: $BOUNCE"
echo "Export from Ableton into that folder and Ensemble opens and plays the song."
