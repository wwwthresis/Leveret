# Features

## Editor
- Tabs, project tree with per-language icons, find and replace (smart case), go to line.
- Syntax highlighting for Hare, Rust, C, C++, Go, Python, JavaScript, TypeScript, Java,
  JSON, TOML/INI, YAML, Shell, Lua, SQL, HTML/XML, CSS and Markdown.
- Auto-indent, auto-closing brackets and quotes, matching-bracket highlight,
  language-aware comment toggle, duplicate line, move lines, block indent.
- Quick open (`Ctrl+P`): fuzzy search over every file of the project. Search in project (`Ctrl+Shift+F`)
  lists the matching lines, and a result opens at its line. Smart case, 500 results at most, files over 1 MB are skipped.
- Replace in project (`Ctrl+Shift+H`): asks what to find and what to put instead, says how many matches in how many files, and rewrites them only after you confirm. Open tabs with unsaved changes are skipped.
- Right-click a file or folder in the tree for new file, new folder, rename and delete. Delete asks first and cannot be undone.
- Encodings: UTF-8 (with or without BOM), UTF-16, Windows-1251 and Windows-1252 are detected on open and kept on save. Click the encoding in the status bar to convert the file or reopen it in another one. A save that would lose characters is refused. Staging single changes in git works for UTF-8 files only.
- Characters the editor font lacks come from fallback fonts: emoji from the bundled Noto Emoji (monochrome), CJK and symbols from Noto/DejaVu when installed (`noto-fonts-cjk` on Arch).
- Accented letters, emoji sequences and flags behave as one character: the cursor, selection, Backspace and wrapping never split them.
- Long lines wrap in Markdown and text files (`wrap = on` wraps everything, `Alt+Z` flips it for one file). Up and Down move by screen rows.
- Split editor (`Ctrl+\`): two panes side by side, each with its own file, scroll and cursor; click a pane or press `F6` to move the focus, and the tabs change what the focused pane shows. Drag the divider to change the widths, double-click it to halve them again.
- Scrollbar and minimap: drag the thumb, or click or drag the minimap (git changes show along its edge); the wheel and jumps ease in and out. `minimap = off` hides the map
- Build (`Ctrl+Shift+B`): runs the project's build in a panel above the terminal; compiler errors are underlined in the code, marked in the gutter and listed in the panel, click one to jump to it. `F8` / `Shift+F8` step through the problems. After every save a quiet check runs in the background (`hare build -t o` for Hare, `cargo check`, `go vet`)
- Notifications: the bell at the top right keeps a log of saves, git commits and builds; errors also slide in as a card in the corner. After an update a "what's new" card shows once
- Announcements: at start Leveret fetches `news.json` from this repo with `curl` (at start and every 30 minutes, 8 s at most, silent on any failure) and shows entries it has not shown before. `news = off` turns it off
- Themes: built-in ones and your own theme files, see [Configuration](configuration.md#themes).
- Text zoom (`Ctrl` `+` / `-` / `0` or `Ctrl` + wheel), mouse selection with double and triple click.
- Unsaved-change protection for tabs and for quitting.
- Big files: the line index is updated per edit, so typing stays instant in files of 100 MB and more;
  very long lines (minified code) are shown cut at 4000 bytes. Above 8 MB the language server, git
  marks and crash backups are switched off for that file, because each of them copies the whole text.
- Pictures (PNG, JPEG, GIF, BMP, WebP, QOI, TGA, ICO) open as an image tab, not as text: wheel to zoom,
  drag to move, `0` fit, `1` 100%, double click toggles.

## Preview
`Ctrl+Shift+V`, or the **Preview** button in the corner of the editor, shows the file the way it is meant to be read. **Edit > Preview to the side** keeps the text on the left and the result on the right: it follows what you type and where the cursor is.

- **Markdown**: headings, lists and task boxes, quotes, tables, highlighted code blocks, pictures from the project, and the little HTML that READMEs use.
- **CSV and TSV**: a table with the first row as its header (500 rows at most).
- **JSON**: indented and colored, even when the file is one long line. The file is not changed.
- **SVG**: the picture.

Nothing is downloaded: a remote picture shows as its alt text, and links are not opened. Files over 512 KB are not previewed. Double-click a place in the preview to edit it. The text is set in Noto Sans or DejaVu Sans when installed (`noto-fonts` on Arch).

## Attempt graveyard
Roll a piece of a function back (undo a few lines, or **Revert** a git block) and a card asks why it did not work. One line is enough, it may be left empty, and closing the card skips the whole thing.

- The function is then marked: a "Tried before" chip at the top of the editor, and a dot with "tried" on its card in the graph.
- The chip opens the reason next to the code as it was, with the older attempts, **Copy** and **Forget**.
- **Edit > Record as failed attempt…** records the selection by hand, before you delete it.
- Records live in `~/.local/state/leveret/`, not in the project, so they are never committed. Only functions are tracked, and renaming a function or its file leaves its records behind.

## Code graph
Press **Ctrl+Shift+G** (or the **Graph** button) to turn the project into a map.

<div align="center">
<img src="screenshots/graph-overview.jpg" alt="Project overview: folders, files and arrows between them" width="820">
</div>

- **Indexed in the background.** The project is read in small pieces while you work, so the window keeps answering. Press **Refresh** and the old graph stays on screen until the new one is ready.
- **Confirmed links.** Links are first guessed by name. If a language server is already running (open a file of that language), the graph asks it who really uses each symbol, starting with the selected one, and drops the wrong arrows. The chip shows how far it got. C and C++ need `compile_commands.json` or `compile_flags.txt`.
- **Structure first.** Folders contain files, files contain cards (functions and types). Nothing jitters while you drag or zoom.
- **Levels of detail.** Zoomed out: folders, files and the strongest links between them. Zoom in: names, then code previews, then links between individual cards.
- **Neighbourhood focus.** Select a symbol and press `Space` to see only what it uses and what uses it, 1 to 3 steps deep.

<div align="center">
<img src="screenshots/graph-neighbourhood.jpg" alt="Neighbourhood of a selected function" width="820">
</div>

- **Filters.** Hide tests, show only functions or only types, color by kind or by file, switch between folder layout and link-based layout.
- **Edit inside the graph.** Double-click a card and it grows into a real editor with highlighting. `Esc` writes the change back to the file's tab as one undo step.

<div align="center">
<img src="screenshots/graph-edit.jpg" alt="Editing a function inside a graph node" width="820">
</div>

## Rabbit

A small rabbit made of characters sits in the corner of the editor. It listens while you type, gets excited when you keep going, nods on save, has a word to say when you open a file, the terminal, the build panel, search, git, a preview or a split, waits out a build and then celebrates or cries, jumps after a commit or push, yawns after midnight, falls asleep when you leave, and catches snow in December. It turns after the cursor, eyes first, then muzzle and ears, and gets shy when you come close. Click it to pet it. `pet = off` hides it. It only redraws when its face changes or while it is turning, so an idle window stays idle.

## Activity

**Project → Activity…** shows a year of the project's commits, one square per day. Hover over a day for its date and count; the line below sums the year and the current streak.

## Terminal
<div align="center">
<img src="screenshots/terminal.jpg" alt="The built-in terminal under the editor" width="820">
</div>

`Ctrl+\`` (or the **Terminal** button) slides up a real shell on a pseudo-terminal. It runs your `$SHELL`
as an interactive shell, so your rc files apply and `fastfetch`, prompts and aliases look like they do
in your own terminal. 256 colors and truecolor, scrollback (wheel or `Shift+PgUp/PgDn`), selection with
`Ctrl+Shift+C` / `Ctrl+Shift+V`, bracketed paste, alternate screen (vim, htop work). Drag the top edge to
resize. Prefer your own emulator? **Project > Open in external terminal** starts `$TERMINAL`, or the
first of kitty, foot, alacritty, wezterm, ghostty, gnome-terminal, konsole and friends found on `PATH`.

## Git
Open a folder that is a repository and git shows up everywhere without a plugin:

<div align="center">
<img src="screenshots/git.jpg" alt="The Git tab: commit message, staged files, blame on the current line" width="820">
</div>

- **Tree.** Names are colored by state (modified, staged, new, deleted, conflict) with a letter on the right; a folder takes the strongest state of what is inside and shows a dot. Ignored files fade out.
- **Gutter.** Green, amber and red bars mark added, changed and removed lines against `HEAD`, and they follow the buffer as you type, saved or not. A block that is already staged is drawn as an outline.
- **Peek.** Click a bar (or press `F7` / `Shift+F7` to walk through the changes) to see the old text. **Stage** puts just that block into the index, **Revert** puts the old text back as one undo step.
- **Blame.** The line under the cursor shows who changed it, when, and the commit subject, faded after the end of the line. It reads the unsaved buffer, so lines you just typed say so.
- **Status bar.** Branch, ahead/behind, conflicts, and counts of staged and changed files. **Edit > Stage file / Unstage file** do the whole file.
- **Git tab.** The Git toggle (top right) or the Files | Git switch in the sidebar shows the branch, a commit message field and the staged and changed files. `+` / `-` stage or unstage one file or a whole section, a click opens the file. `Enter` commits, `Shift+Enter` adds a line, `Esc` leaves the field. Commits run `git commit` without a terminal, if the signing key is locked Leveret asks for its passphrase (shown as dots, kept in memory only until you quit).

It talks to the `git` binary, never holds a lock, and rereads status when `HEAD` or the index moves.
`git = off` and `git.blame = off` in the config switch it off.

## Language servers
Leveret speaks LSP to whatever server is installed; nothing is bundled.

- Diagnostics: wavy underlines, a dot in the gutter, error and warning counts in the status bar.
- Hover: rest the pointer on a symbol for its type and docs, or on a squiggle for the message.
- Completion: `Ctrl+Space`, and automatically after `.` and `::`. `Up`/`Down`, `Enter` or `Tab` to accept.
- Go to definition: `F12` or `Ctrl+click`.

Servers are looked up on `PATH`: rust-analyzer, pyright-langserver (or pylsp), gopls, clangd,
typescript-language-server, lua-language-server, zls. Hare files get hover, go to definition and completion from a built-in analyzer, no server needed. Override or disable one in the config:

**Project > Language servers…** lists every language with its server marked installed or not found. `Enter` on a missing one opens the terminal and types the package manager's command (`sudo pacman -S gopls`, `apt` and `dnf` likewise) without running it: you read it and press `Enter` yourself. Leveret downloads nothing and never sees the sudo password. Where a distribution has no package we know of, the row has no command.

```ini
lsp = on
lsp.python = pylsp
lsp.c = off
```

## Desktop integration
- Colors follow the [Caelestia](https://github.com/caelestia-dots) scheme live, with built-in dark and light fallbacks.
- Adjustable window opacity, made for compositors with blur such as Hyprland.
- Ships a `.desktop` entry and a Hyprland window-rule example in [`packaging/`](../packaging).
