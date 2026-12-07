#!/bin/bash
# Stops Ensemble from opening on its own when a song lands in the Bounce folder.
# (Ensemble still imports bounces while it is open.)
PLIST="$HOME/Library/LaunchAgents/com.ensemble.bounce.plist"
launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
rm -f "$PLIST"
echo "Ensemble will no longer open by itself for new bounces."
