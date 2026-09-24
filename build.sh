#!/bin/sh
# Build Leveret, a code editor written in Hare.
set -e
cd "$(dirname "$0")"
hare build -lc -lSDL3 -lSDL3_ttf -o leveret .
echo "done: ./leveret <font.ttf> [file]"
