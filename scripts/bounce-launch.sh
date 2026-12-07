#!/bin/bash
# Run by launchd whenever something changes in ~/Music/Ensemble/Bounce.
# If a new song is waiting there and Ensemble is closed, open Ensemble so it imports and plays it.
# (When Ensemble is already open it notices new files by itself.)
BOUNCE="$HOME/Music/Ensemble/Bounce"
pgrep -x Ensemble >/dev/null && exit 0
find "$BOUNCE" -maxdepth 1 -type f ! -name '.*' \
  \( -iname '*.wav' -o -iname '*.aif' -o -iname '*.aiff' -o -iname '*.mp3' -o -iname '*.flac' \
     -o -iname '*.m4a' -o -iname '*.aac' -o -iname '*.caf' -o -iname '*.alac' -o -iname '*.mp4' \) \
  | grep -q . || exit 0
[ -d /Applications/Ensemble.app ] && open /Applications/Ensemble.app
exit 0
