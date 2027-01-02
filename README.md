<div align="center">

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/rabbit-dark.svg">
  <img src="docs/rabbit-light.svg" width="260" alt="The Leveret rabbit, drawn with characters">
</picture>

# Leveret

A leveret is a young hare. This one edits code.<br>
Editor, terminal, git, build errors and a map of your code, in one small window.

[Install](#install) &nbsp; [Features](docs/features.md) &nbsp; [Shortcuts](docs/shortcuts.md) &nbsp; [Configuration](docs/configuration.md)

<br>

</div>

Leveret is a small native editor written in [Hare](https://harelang.org), with no Electron, JVM or web
view. It edits code the way you expect from a fast editor, and has a second view where folders, files
and functions become cards on an endless canvas, joined by arrows. You can edit inside a card and the
change lands in the real file.

## Install

Arch Linux, CachyOS, EndeavourOS, Manjaro:

```sh
sudo pacman -S --needed hare sdl3 sdl3_ttf sdl3_image git
git clone https://github.com/wwwthresis/Leveret
cd Leveret
./install.sh              # builds and installs to ~/.local, no root
```

Then `leveret`, `leveret file.ha` or `leveret path/to/project`.
Other distributions and the `PKGBUILD` are covered in [docs/install.md](docs/install.md).

## What is inside

**Editing.** Tabs and split panes, quick open, search and replace across the project, highlighting for
about twenty languages, minimap, preview for Markdown, CSV, JSON and SVG. UTF-8, UTF-16,
Windows-1251 and 1252.

**Code graph.** `Ctrl+Shift+G` maps the project. Focus on one function and its neighbours, filter,
edit in place.

**Tools.** A real terminal, a build panel that underlines compiler errors, git with staging, blame and
commits, language servers for whatever you have installed.

**Memory.** Roll code back, note why in one line, and meet that note again the next time you open the
function.

**Looks.** Follows the Caelestia color scheme, translucent on compositors with blur, themes in plain files.

Everything in detail: [docs/features.md](docs/features.md).

## The rabbit

It lives in the corner of the editor, turns after your cursor and glances at whatever you just opened.
Click to pet it, `pet = off` if you would rather work alone.

| face | when |
|:---:|---|
| ૮꒰ ˶• ༝ •˶ ꒱ა | nothing much is going on |
| ૮꒰ ˶• ˕ •˶ ꒱ა | you are typing |
| ૮꒰ ˶> ˕ <˶ ꒱ა | you have not stopped for a while |
| ૮꒰ ˶• ༝ •˶ ꒱ა ･･･ | the build is running |
| ૮꒰ ˶ᵔ ᗜ ᵔ˶ ꒱ა ♪ | it passed |
| ૮꒰ ˶╥ ﹏ ╥˶ ꒱ა | it did not |
| ૮꒰ ˶ˆ ᗜ ˆ˶ ꒱ა ✧ | commit or push |
| ૮꒰ ˶- ˕ -˶ ꒱ა zZ | you went for a walk |
| ૮꒰ ˶• ༝ •˶ ꒱ა ❄ | December |
| ૮꒰ྀི∩´ ᵕ \`∩꒱ྀིა ♡ | you petted it |

It only redraws when something changes, so an idle editor stays idle.

## Trust and network

A folder you have not trusted runs no git, no language server and no build command, because their
config files can run programs.

Leveret itself makes one request: [`news.json`](news.json) from this repository, at start and every
30 minutes, to show announcements. `news = off` stops it.

## Status

Linux on x86_64 and aarch64, needs Hare 0.26.3, SDL3, SDL3_ttf and SDL3_image. Arch is the main
target, other distributions are tested less, macOS and Windows are not tried.

Not there yet: a command palette, LSP rename and references, git push, pull and branches.

## Contributing

Issues and pull requests are welcome. Keep the core free of GUI code, keep commits small, run the
tests. Layout and test commands are in [docs/development.md](docs/development.md).

## License and credits

Code is [MIT](LICENSE).

The rabbit drawing used as the app icon is Harriet, the [Hare](https://harelang.org) mascot. It belongs
to the Hare project and is not covered by this license.
File icons: [Material Icon Theme](https://github.com/material-extensions/vscode-material-icon-theme), MIT ([license](assets/ICONS-LICENSE.txt)).
Fonts under the OFL: [Playfair Display](assets/GREETING-FONT-LICENSE.txt), [Noto Emoji](assets/EMOJI-FONT-LICENSE.txt),
[Noto](assets/KAOMOJI-FONT-LICENSE.txt) for the character rabbit.
Inspired by Zed, Helix and Lapce.
