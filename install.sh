#!/bin/sh
# Install Leveret into ~/.local (no root needed).
set -e
cd "$(dirname "$0")"
./build.sh
install -Dm755 leveret "$HOME/.local/bin/leveret"
mkdir -p "$HOME/.local/share/leveret/assets"
cp assets/*.bmp assets/*.ttf "$HOME/.local/share/leveret/assets/"
install -Dm644 assets/leveret.png "$HOME/.local/share/icons/hicolor/256x256/apps/leveret.png"
install -Dm644 packaging/leveret.desktop "$HOME/.local/share/applications/leveret.desktop"
echo "Done: run 'leveret file' or start it from the application menu."
