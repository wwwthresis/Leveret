#!/bin/sh
# Builds Leveret and installs it. Without arguments it goes to ~/.local (no root needed).
#
#   ./install.sh                      into ~/.local
#   PREFIX=/usr ./install.sh          system-wide (run as root)
#   DESTDIR=pkg PREFIX=/usr ./install.sh   into a staging directory, for packagers
#   NO_BUILD=1 ./install.sh           skip the build, use the ./leveret that is already there
#   ./install.sh --uninstall          removes what was installed under the same PREFIX
set -e
cd "$(dirname "$0")"

PREFIX=${PREFIX:-$HOME/.local}
bin=$DESTDIR$PREFIX/bin
share=$DESTDIR$PREFIX/share

if [ "$1" = "--uninstall" ]; then
	rm -f "$bin/leveret" "$share/applications/leveret.desktop" \
		"$share/icons/hicolor/256x256/apps/leveret.png"
	rm -rf "$share/leveret"
	echo "Removed Leveret from $PREFIX"
	exit 0
fi

if [ -z "$NO_BUILD" ]; then
	# Package names differ between distributions, so say which ones are missing.
	distro=
	if [ -r /etc/os-release ]; then
		. /etc/os-release
		distro="$ID $ID_LIKE"
	fi
	hint() {
		case " $distro " in
		*" arch "*) echo "  sudo pacman -S --needed hare sdl3 sdl3_ttf sdl3_image" ;;
		*" fedora "*) echo "  sudo dnf install SDL3-devel SDL3_ttf-devel SDL3_image-devel   (Hare: see docs/install.md)" ;;
		*" debian "*|*" ubuntu "*) echo "  sudo apt install libsdl3-dev libsdl3-ttf-dev libsdl3-image-dev   (Hare: see docs/install.md)" ;;
		*" suse "*|*" opensuse "*) echo "  sudo zypper install SDL3-devel SDL3_ttf-devel SDL3_image-devel   (Hare: see docs/install.md)" ;;
		*) echo "  see docs/install.md for the package names" ;;
		esac
	}

	missing=
	command -v hare >/dev/null 2>&1 || missing="$missing hare"
	for lib in SDL3 SDL3_ttf SDL3_image; do
		found=
		if command -v pkg-config >/dev/null 2>&1; then
			pkg-config --exists "$(echo "$lib" | tr 'A-Z_' 'a-z-')" 2>/dev/null && found=1
		fi
		if [ -z "$found" ] && command -v ldconfig >/dev/null 2>&1; then
			ldconfig -p 2>/dev/null | grep -q "lib$lib\.so" && found=1
		fi
		[ -n "$found" ] || missing="$missing $lib"
	done
	if [ -n "$missing" ]; then
		echo "Missing:$missing" >&2
		hint >&2
		exit 1
	fi

	./build.sh
fi
install -Dm755 leveret "$bin/leveret"
mkdir -p "$share/leveret/assets"
cp assets/*.bmp assets/*.ttf "$share/leveret/assets/"
install -Dm644 assets/leveret.png "$share/icons/hicolor/256x256/apps/leveret.png"
install -Dm644 packaging/leveret.desktop "$share/applications/leveret.desktop"
# the launcher entry has to find the binary even when PREFIX is not on PATH
if [ -z "$DESTDIR" ]; then
	sed -i "s|^Exec=leveret|Exec=$PREFIX/bin/leveret|" "$share/applications/leveret.desktop"
fi
echo "Done: run 'leveret file' or start it from the application menu."
case ":$PATH:" in
*":$PREFIX/bin:"*) ;;
*) echo "Note: $PREFIX/bin is not in your PATH." ;;
esac
