# Installing Leveret

Leveret needs [Hare](https://harelang.org) 0.26.3 (the version it is developed against), SDL3,
SDL3_ttf and SDL3_image. Arch Linux is the main target; the other distributions below are
supported on a best-effort basis, so check the package names against your release.

## Arch Linux and derivatives (CachyOS, EndeavourOS, Manjaro)

```sh
sudo pacman -S --needed hare sdl3 sdl3_ttf sdl3_image git
git clone https://github.com/wwwthresis/Leveret && cd Leveret
./install.sh                     # into ~/.local
```

A package build is in [`packaging/arch`](../packaging/arch):

```sh
cd packaging/arch && makepkg -si
```

Optional packages worth having: `ttf-jetbrains-mono` (the default font), and the language servers
you use (`clang`, `rust-analyzer`, `gopls`, `pyright`, `typescript-language-server`).

## Fedora

```sh
sudo dnf install SDL3-devel SDL3_ttf-devel SDL3_image-devel git gcc
```

## Debian and Ubuntu

```sh
sudo apt install libsdl3-dev libsdl3-ttf-dev libsdl3-image-dev git build-essential
```

SDL3 only exists in recent releases (Debian testing/unstable, Ubuntu 25.04 and newer). On older
ones, build SDL3 and its two satellite libraries from source.

## openSUSE

```sh
sudo zypper install SDL3-devel SDL3_ttf-devel SDL3_image-devel git gcc
```

## Hare

Arch has `hare` in its repositories, and Debian unstable ships one as well. Elsewhere, build
it from source as described on [harelang.org](https://harelang.org/installation/); it needs
`qbe` and `harec`. Check `hare version`: Leveret wants 0.26.3 or newer.

## Where things go

| Command | Result |
| --- | --- |
| `./install.sh` | `~/.local/bin/leveret` and data in `~/.local/share` |
| `PREFIX=/usr ./install.sh` | system-wide, run as root |
| `DESTDIR=pkg PREFIX=/usr ./install.sh` | into a staging folder, for packagers |
| `./install.sh --uninstall` | removes what the same `PREFIX` installed |

The installer checks for Hare and the libraries first and prints the command for your
distribution when something is missing. The binary finds its fonts and images next to itself,
under `<prefix>/share/leveret`, in `~/.local/share/leveret` or in `/usr/share/leveret`.
