<div align="center">

<img src="docs/logo.png" width="128" alt="Leveret mascot">

# Leveret

### A cozy, native code editor that can show your project as a living graph.

[![License: MIT](https://img.shields.io/badge/license-MIT-8b9bf0?style=flat-square)](LICENSE)
[![Written in Hare](https://img.shields.io/badge/written%20in-Hare-b99cf0?style=flat-square)](https://harelang.org)
[![SDL3](https://img.shields.io/badge/UI-SDL3-6cc4a1?style=flat-square)](https://libsdl.org)
[![Platform: Linux](https://img.shields.io/badge/platform-Linux-e0b36a?style=flat-square)](#supported-platforms)

</div>

---

**No Electron, no JVM, no web view.** Leveret is a small native editor written in [Hare](https://harelang.org) with SDL3.
It keeps what you expect from a fast editor, and adds a second view where functions and types become
cards on an infinite canvas, connected by arrows. You can edit code right inside those cards, and the
change lands in the real file.

- [Install](#install)
- [Run](#run)
- [Build](#build)
- [Why Leveret](#why-leveret)
- [Features](#features)
- [More info](#more-info)
- [Network](#network)
- [Supported platforms](#supported-platforms)
- [Roadmap](#roadmap)
- [Contributing](#contributing)
- [Credits](#credits)
- [License](#license)

## Install

Leveret needs [Hare](https://harelang.org/installation/) 0.26.3, SDL3, SDL3_ttf and SDL3_image.

#### Arch Linux and derivatives (CachyOS, EndeavourOS, Manjaro)

```sh
sudo pacman -S --needed hare sdl3 sdl3_ttf sdl3_image git
git clone https://github.com/wwwthresis/Leveret
cd Leveret
./install.sh        # builds and installs to ~/.local, no root needed
```

There is also a `PKGBUILD` in [`packaging/arch`](packaging/arch):

```sh
cd packaging/arch && makepkg -si
```

#### Other distributions

Package names for Fedora, Debian/Ubuntu and openSUSE, and the `PREFIX`, `DESTDIR` and `--uninstall`
options of the installer are in [`docs/install.md`](docs/install.md).

## Run

```sh
leveret                 # empty window
leveret file.ha         # open a file
leveret path/to/project # open a folder as a project
```

## Build

```sh
./build.sh              # builds ./leveret
```

The editing core and the graph model do not depend on SDL, so they are tested on their own,
see [`docs/development.md`](docs/development.md).

## Why Leveret

Folders and files are a poor map of how code really fits together.

- **Fast and light.** Native binary, software-friendly rendering, smooth at hundreds of symbols.
- **Pretty by default.** Translucent window, animated caret, soft scrolling, colors that follow your desktop theme.
- **Open.** Fully open source, small codebase, easy to read and hack on.

## Features

- **Editor.** Tabs, split panes, fuzzy quick open, search in project, syntax highlighting for about twenty languages, scrollbar and minimap.
- **Preview.** Markdown, CSV, JSON and SVG shown as they are meant to be read, beside the text if you like.
- **Code graph.** `Ctrl+Shift+G` turns the project into a map of folders, files and cards, with neighbourhood focus, filters and editing right inside a card.
- **Build panel.** `Ctrl+Shift+B` runs your build; compiler errors are underlined in the code, marked in the gutter and one click away.
- **Terminal.** A real shell on a pseudo-terminal under the editor.
- **Git.** Gutter marks, peek, blame, a Git tab with staging and commits, no plugin.
- **Language servers.** Diagnostics, hover, completion and go to definition for whatever server is installed; Hare has a built-in analyzer. A menu shows which servers are installed and types the install command for you to run.
- **Attempt graveyard.** Roll code back, note why in one line, and see it (with the old code) the next time you open that function.
- **Notifications.** A bell with a log of saves, commits and builds, and an optional news feed.
- **Themes.** Built-in themes and your own theme files, including an old-desktop `retro` look.

Screenshots and the full list are in [`docs/features.md`](docs/features.md).

## More info

- [Features](docs/features.md): everything above in detail
- [Configuration](docs/configuration.md): the config file, environment variables and themes
- [Keyboard shortcuts](docs/shortcuts.md)
- [Installing](docs/install.md): package names per distribution
- [Development](docs/development.md): project layout, tests, limits of the graph
- [Announcements](docs/announcements.md): how `news.json` works

## Network

Leveret talks to the network in one place only: at start and every 30 minutes it fetches
[`news.json`](news.json) from this repository with `curl`, to show announcements. Nothing is sent
besides the request itself, and a failure is silent. Put `news = off` in the config to disable it.
Language servers and `git` are local programs and do whatever they do on their own.

## Supported platforms

- [x] Linux, x86_64 and aarch64, Arch Linux is the main target
- [ ] Other Linux distributions: expected to work if Hare 0.26.3 and SDL3 are available, tested less
- [ ] macOS, Windows: not tried

## Roadmap

- [ ] Command palette
- [ ] Project-wide replace, resizable split panes
- [ ] LSP: rename, references, code actions, signature help
- [ ] Git: push, pull and switching branches

## Contributing

Leveret is fully open source. Issues and pull requests are welcome.
Keep the core free of GUI code, keep commits small, and run the tests before sending a change.

## License

Leveret's source code is released under the [MIT License](LICENSE).

## Credits

- **Mascot.** The rabbit is Harriet, the mascot of the [Hare](https://harelang.org) language. It is artwork of the Hare project
  and is *not* covered by Leveret's license; follow the Hare project's terms if you reuse it.
- **File icons.** [Material Icon Theme](https://github.com/material-extensions/vscode-material-icon-theme), MIT, see [`assets/ICONS-LICENSE.txt`](assets/ICONS-LICENSE.txt).
- Built with [Hare](https://harelang.org) and [SDL3](https://libsdl.org). Inspired by Zed, Helix and Lapce.

The greeting uses Playfair Display Italic under the SIL Open Font License (`assets/GREETING-FONT-LICENSE.txt`).
Emoji are drawn with Noto Emoji, also under the OFL (`assets/EMOJI-FONT-LICENSE.txt`).
