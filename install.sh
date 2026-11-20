#!/bin/zsh
# Builds RestStop and puts it in your Applications folder, replacing any older copy. Run: ./install.sh
set -euo pipefail
cd "$(dirname "$0")"
DEST=/Applications/RestStop.app

./build.sh

# Close a running copy so the new one can take its place.
pkill -x RestStop 2>/dev/null || true
rm -rf "$DEST"
ditto build/RestStop.app "$DEST"
open "$DEST"
echo "RestStop is installed and running. Look for the pair of eyes in your menu bar."
