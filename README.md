<div align="center">

<img src="docs/logo.png" width="128" alt="Leveret mascot">

# Leveret

**A cozy, native code editor that can show your project as a living graph.**

Written in [Hare](https://harelang.org) with SDL3. No Electron, no JVM, no web view.

[![License: MIT](https://img.shields.io/badge/license-MIT-8b9bf0?style=flat-square)](LICENSE)
[![Written in Hare](https://img.shields.io/badge/written%20in-Hare-b99cf0?style=flat-square)](https://harelang.org)
[![SDL3](https://img.shields.io/badge/UI-SDL3-6cc4a1?style=flat-square)](https://libsdl.org)
[![Platform: Linux](https://img.shields.io/badge/platform-Linux-e0b36a?style=flat-square)](#install)

<br>

<img src="docs/screenshots/editor.jpg" alt="Leveret editing a Hare file" width="900">

</div>

---

## Why Leveret

Folders and files are a poor map of how code really fits together. Leveret keeps
everything you expect from a small, fast editor, and adds a second view where
functions and types become cards on an infinite canvas, connected by arrows.
You can edit code right inside those cards, and the change lands in the real file.

- **Fast and light.** Native binary, software-friendly rendering, smooth at hundreds of symbols.
- **Pretty by default.** Translucent window, animated caret, soft scrolling, colors that follow your desktop theme.
- **Open.** Fully open source, small codebase, easy to read and hack on.

## Features

### Editor
- Tabs, project tree with per-language icons, find and replace (smart case), go to line.
- Syntax highlighting for Hare, Rust, C, C++, Go, Python, JavaScript, TypeScript, Java,
  JSON, TOML/INI, YAML, Shell, Lua, SQL, HTML/XML, CSS and Markdown.
- Auto-indent, auto-closing brackets and quotes, matching-bracket highlight,
  language-aware comment toggle, duplicate line, move lines, block indent.
- Quick open (`Ctrl+P`): fuzzy search over every file of the project. Search in project (`Ctrl+Shift+F`)
  lists the matching lines, and a result opens at its line. Smart case, 500 results at most, files over 1 MB are skipped.
- Split editor (`Ctrl+\`): two panes side by side, each with its own file, scroll and cursor; click a pane or press `F6`
- Scrollbar and minimap: drag the thumb, or click or drag the minimap (git changes show along its edge); the wheel and jumps ease in and out. `minimap = off` hides the map
- Build (`Ctrl+Shift+B`): runs the project's build in a panel above the terminal; compiler errors are underlined in the code, marked in the gutter and listed in the panel, click one to jump to it. `F8` / `Shift+F8` step through the problems. After every save a quiet check runs in the background (`hare build -t o` for Hare, `cargo check`, `go vet`)
- Notifications: the bell at the top right keeps a log of saves, git commits and builds; errors also slide in as a card in the corner. After an update a "what's new" card shows once
- Announcements: at start Leveret fetches `news.json` from this repo with `curl` (at start and every 30 minutes, 8 s at most, silent on any failure) and shows entries it has not shown before. `news = off` turns it off
  to move the focus, and the tabs change what the focused pane shows.
- Themes: built-in ones and your own theme files, see [Themes](#themes).
- Text zoom (`Ctrl` `+` / `-` / `0` or `Ctrl` + wheel), mouse selection with double and triple click.
- Unsaved-change protection for tabs and for quitting.
- Big files: the line index is updated per edit, so typing stays instant in files of 100 MB and more;
  very long lines (minified code) are shown cut at 4000 bytes. Above 8 MB the language server, git
  marks and crash backups are switched off for that file, because each of them copies the whole text.
- Pictures (PNG, JPEG, GIF, BMP, WebP, QOI, TGA, ICO) open as an image tab, not as text: wheel to zoom,
  drag to move, `0` fit, `1` 100%, double click toggles.

### Code graph
Press **Ctrl+Shift+G** (or the **Graph** button) to turn the project into a map.

<div align="center">
<img src="docs/screenshots/graph-overview.jpg" alt="Project overview: folders, files and arrows between them" width="820">
</div>

- **Structure first.** Folders contain files, files contain cards (functions and types). Nothing jitters while you drag or zoom.
- **Levels of detail.** Zoomed out: folders, files and the strongest links between them. Zoom in: names, then code previews, then links between individual cards.
- **Neighbourhood focus.** Select a symbol and press `Space` to see only what it uses and what uses it, 1 to 3 steps deep.

<div align="center">
<img src="docs/screenshots/graph-neighbourhood.jpg" alt="Neighbourhood of a selected function" width="820">
</div>

- **Filters.** Hide tests, show only functions or only types, color by kind or by file, switch between folder layout and link-based layout.
- **Edit inside the graph.** Double-click a card and it grows into a real editor with highlighting. `Esc` writes the change back to the file's tab as one undo step.

<div align="center">
<img src="docs/screenshots/graph-edit.jpg" alt="Editing a function inside a graph node" width="820">
</div>

### Terminal
<div align="center">
<img src="docs/screenshots/terminal.jpg" alt="The built-in terminal under the editor" width="820">
</div>

`Ctrl+\`` (or the **Terminal** button) slides up a real shell on a pseudo-terminal. It runs your `$SHELL`
as an interactive shell, so your rc files apply and `fastfetch`, prompts and aliases look like they do
in your own terminal. 256 colors and truecolor, scrollback (wheel or `Shift+PgUp/PgDn`), selection with
`Ctrl+Shift+C` / `Ctrl+Shift+V`, bracketed paste, alternate screen (vim, htop work). Drag the top edge to
resize. Prefer your own emulator? **Project > Open in external terminal** starts `$TERMINAL`, or the
first of kitty, foot, alacritty, wezterm, ghostty, gnome-terminal, konsole and friends found on `PATH`.

### Git
Open a folder that is a repository and git shows up everywhere without a plugin:

<div align="center">
<img src="docs/screenshots/git.jpg" alt="The Git tab: commit message, staged files, blame on the current line" width="820">
</div>

- **Tree.** Names are colored by state (modified, staged, new, deleted, conflict) with a letter on the right; a folder takes the strongest state of what is inside and shows a dot. Ignored files fade out.
- **Gutter.** Green, amber and red bars mark added, changed and removed lines against `HEAD`, and they follow the buffer as you type, saved or not. A block that is already staged is drawn as an outline.
- **Peek.** Click a bar (or press `F7` / `Shift+F7` to walk through the changes) to see the old text. **Stage** puts just that block into the index, **Revert** puts the old text back as one undo step.
- **Blame.** The line under the cursor shows who changed it, when, and the commit subject, faded after the end of the line. It reads the unsaved buffer, so lines you just typed say so.
- **Status bar.** Branch, ahead/behind, conflicts, and counts of staged and changed files. **Edit > Stage file / Unstage file** do the whole file.
- **Git tab.** The Git toggle (top right) or the Files | Git switch in the sidebar shows the branch, a commit message field and the staged and changed files. `+` / `-` stage or unstage one file or a whole section, a click opens the file. `Enter` commits, `Shift+Enter` adds a line, `Esc` leaves the field. Commits run `git commit` without a terminal, if the signing key is locked Leveret asks for its passphrase (shown as dots, kept in memory only until you quit).

It talks to the `git` binary, never holds a lock, and rereads status when `HEAD` or the index moves.
`git = off` and `git.blame = off` in the config switch it off.

### Language servers
Leveret speaks LSP to whatever server is installed; nothing is bundled.

- Diagnostics: wavy underlines, a dot in the gutter, error and warning counts in the status bar.
- Hover: rest the pointer on a symbol for its type and docs, or on a squiggle for the message.
- Completion: `Ctrl+Space`, and automatically after `.` and `::`. `Up`/`Down`, `Enter` or `Tab` to accept.
- Go to definition: `F12` or `Ctrl+click`.

Servers are looked up on `PATH`: rust-analyzer, pyright-langserver (or pylsp), gopls, clangd,
typescript-language-server, lua-language-server, zls. Hare files get hover, go to definition and completion from a built-in analyzer, no server needed. Override or disable one in the config:

```ini
lsp = on
lsp.python = pylsp
lsp.c = off
```

### Desktop integration
- Colors follow the [Caelestia](https://github.com/caelestia-dots) scheme live, with built-in dark and light fallbacks.
- Adjustable window opacity, made for compositors with blur such as Hyprland.
- Ships a `.desktop` entry and a Hyprland window-rule example in [`packaging/`](packaging).

## Install

Requirements: [Hare](https://harelang.org/installation/) 0.26.3, SDL3, SDL3_ttf and SDL3_image.
Arch Linux is the main target:

```sh
sudo pacman -S --needed hare sdl3 sdl3_ttf sdl3_image
git clone https://github.com/wwwthresis/Leveret
cd Leveret
./install.sh        # builds and installs to ~/.local (no root needed)
```

`./build.sh` alone just builds `./leveret`. There is a `PKGBUILD` in [`packaging/arch`](packaging/arch),
and [`docs/install.md`](docs/install.md) lists the package names for Fedora, Debian/Ubuntu and openSUSE,
plus `PREFIX`, `DESTDIR` and `--uninstall` for the installer.

Run it:

```sh
leveret                 # empty window
leveret file.ha         # open a file
leveret path/to/project # open a folder as a project
```

## Configuration

Settings live in `~/.config/leveret/config` (or `$XDG_CONFIG_HOME/leveret/config`), one `key = value` per line:

```ini
# ~/.config/leveret/config
font = /usr/share/fonts/TTF/MyMono.ttf
font_size = 22
tab_width = 4        # columns per tab stop
indent = auto        # auto, tab, or a number of spaces; used when the file shows no style
opacity = 92
restore_session = true
theme = auto         # auto (Hearth in winter, else the system scheme), default, or a theme name
lsp = on             # language servers; lsp.<language> = command overrides one
git = on             # git marks, peek and status; git.blame = off hides the blame text
minimap = on         # code overview next to the scrollbar (panes under 560 px have none)
news = on            # fetch announcements from news_url at start
news_url = https://raw.githubusercontent.com/wwwthresis/Leveret/main/news.json
build = ./build.sh    # command for Ctrl+Shift+B; found from the project when empty
check = off          # background check after a save: off, or your own command
```

The indent style of an opened file wins over `indent`; without a clear style, Hare, Go and C
default to tabs. Environment variables override the file:

| Variable | Meaning | Default |
| --- | --- | --- |
| `LEVERET_FONT` | Path to a `.ttf` font | auto-detected |
| `LEVERET_OPACITY` | Background opacity, `0` to `100` | `92` |
| `LEVERET_PERF` | Print graph frame times to the terminal | off |

Open tabs, the project and the recent list are kept in `~/.local/state/leveret`. Unsaved edits are
backed up there while you work and offered back after a crash.

### Themes

Pick one from **Project → Choose theme…** (it previews as you move, and the choice is written to
the config), or set `theme = <name>`. Built in: `default` (follows the Caelestia scheme live),
`hearth`, `light`, `nord`, `gruvbox`, `solarized`, `dracula`, and the pair `retro` (light) and
`retro-dark`, a nod to old VK and Windows 7: pale blue-grey, link blue, Visual Studio 2010 code colors.

Your own themes are files named `~/.config/leveret/themes/<name>.theme`. They reload as soon
as you save them. `base` starts from another theme, so a file only lists what it changes:

```ini
# ~/.config/leveret/themes/mine.theme
base = nord
accent = ff9e64
selection = 3b4261
syntax.keyword = bb9af7
syntax.comment = 565f89
```

`retro` and `retro-dark` change more than colors: a theme with `style = retro` redraws the interface
the way old desktop programs looked, with a blue gradient toolbar, beveled buttons, folder-style tabs,
square corners, a classic menu with an icon gutter, dialogs with a title bar and a red close box,
a yellow tooltip for messages, a sans UI font (DejaVu Sans when installed), and no animations:
the caret and scrolling move instantly and the seasonal greeting is off. Add `style = retro` to
your own theme file, or use `base = retro`, to get the same look with your colors.

Colors are six hex digits (a leading `#` is fine). Keys: `bg`, `fg`, `accent`, `selection`, and
`syntax.<kind>` for `plain`, `keyword`, `type`, `function`, `string`, `escape`, `number`,
`comment`, `constant`, `operator`, `attribute` and `key`. Anything left out comes from the base,
or from the stock dark/light palette picked by the brightness of `bg`. A built-in name wins
over a file with the same name.

Hearth is a warm dark theme (amber, pine and cranberry), picked automatically from December to
February. In the code graph it turns the links into a string of lights and frosts the cards that
are out of focus. On start Leveret greets you by name with a scene for the season and the hour;
`LEVERET_NOW=12-24-19` pretends it is Dec 24th, 19:00 to preview them.

## Keyboard shortcuts

| Action | Keys |
| --- | --- |
| New file / open / save / save as | `Ctrl+N` / `Ctrl+O` / `Ctrl+S` / `Ctrl+Shift+S` |
| Open project folder | `Ctrl+Shift+O` |
| Toggle project panel | `Ctrl+B` |
| New / close / switch tab | `Ctrl+T` / `Ctrl+W` / `Ctrl+Tab` |
| Find / replace | `Ctrl+F` / `Ctrl+H` |
| Go to line | `Ctrl+G` |
| Quick open file | `Ctrl+P` |
| Search in project | `Ctrl+Shift+F` |
| Split editor / switch pane | `Ctrl+\` / `F6` |
| Next / previous git change | `F7` / `Shift+F7` |
| Comment line or selection | `Ctrl+/` |
| Duplicate line | `Ctrl+D` |
| Move lines | `Alt+Up` / `Alt+Down` |
| Indent / dedent | `Tab` / `Shift+Tab` |
| Text zoom | `Ctrl+=` / `Ctrl+-` / `Ctrl+0` |
| Rename file | `F2` |
| Reload from disk | `Ctrl+Shift+R` |
| **Code graph** | `Ctrl+Shift+G` |

Inside the graph: `Space` focus, `1` `2` `3` depth, `D` direction, `T` tests, `K` kinds,
`C` color, `L` layout, `F` fit, `R` re-layout, `Enter` edit, `Ctrl+Enter` open in tab, `Esc` back.

## Limits of the graph

Up to 4000 files, 20000 symbols, files up to 400 KB. Past a few hundred files the folder layout is the
one to use: the force layout of thousands of frames is slow and only runs for a short time slice per frame. Links are found by name (a symbol mentioned in code,
not in comments or strings), so same-named symbols in different files may be linked together.
Web endpoints and routes are not detected yet.

## Project layout

```
main.ha, ui.ha, view.ha   window, input, rendering of the editor
graphview.ha              the graph canvas (GUI)
gitui.ha                  git marks, peek and blame in the editor (GUI)
picview.ha                image tabs (GUI)
graph/                    graph model, layout, focus and filters (no GUI)
editor/, buffer/          text editing core
syntax/                   table-driven lexer
search/, fuzzy/           find in text, fuzzy matching for pick lists
paths/, tree/, project/   path helpers, project tree, file list and project search
config/, session/         config file, saved session, recent files, backups
term/, json/, lsp/        pty and terminal emulator, JSON, language server client
intel/, git/              Hare analyzer; git status, diff, blame and staging (no GUI)
theme/, anim/             colors and animation
packaging/, tools/        desktop file, PKGBUILD, icon generator
```

The editing core and the graph model do not depend on SDL, so they can be tested on their own:

```sh
hare test ./buffer ./editor ./graph ./syntax ./search ./config ./session ./json ./intel ./theme ./fuzzy ./project
hare test ./git
hare test -lc ./term ./lsp   # libc for the pty and pipes
```

## Roadmap

- [ ] Command palette
- [ ] Project-wide replace, resizable split panes
- [ ] Build and run panel with clickable errors
- [ ] LSP: rename, references, code actions, signature help
- [ ] Git status

Ideas and pull requests are welcome.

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

## Announcements

`news.json` in the repo root is what running editors pick up. Add an entry on top and push, no release needed:

```json
{"items": [
  {"id": "2027-01-05-hello", "title": "Short title", "body": "A few lines of text.", "level": 0, "sticky": true}
]}
```

`id` must be unique and is how Leveret remembers an entry was shown. `level` is 0 info, 1 warning, 2 error; `sticky` keeps the card until it is closed. `"pinned": true` keeps the entry at the top of the bell list: it survives Clear and restarts (the last file is cached) until you delete it from `news.json`. At most three new entries appear per start.
