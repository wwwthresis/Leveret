# Configuration

Settings live in `~/.config/leveret/config` (or `$XDG_CONFIG_HOME/leveret/config`), one `key = value` per line:

```ini
# ~/.config/leveret/config
font = /usr/share/fonts/TTF/MyMono.ttf
font_size = 22
# fallback_font = /usr/share/fonts/TTF/Other.ttf   # tried first for characters the main font lacks
tab_width = 4        # columns per tab stop
indent = auto        # auto, tab, or a number of spaces; used when the file shows no style
opacity = 92
restore_session = true
theme = auto         # auto (Hearth in winter, else the system scheme), default, or a theme name
lsp = on             # language servers; lsp.<language> = command overrides one
git = on             # git marks, peek and status; git.blame = off hides the blame text
pet = on             # the rabbit in the corner; click it to pet it
minimap = on         # code overview next to the scrollbar (panes under 560 px have none)
wrap = auto          # soft wrap: auto (text and Markdown only), on, off; Alt+Z flips it for one file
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

## Trusted folders

A build script, `make`, `cargo` or `go` runs code that came with the project, so Leveret asks before it
starts one: **Trust this folder and run**, **Run once** or **Don't run**. Only its own `hare build`
runs without a question. The background check after a save never asks: in a folder you have not trusted
it is skipped, and the bell says so once.

Git has the same gate. A repository's `.git/config` can name programs for git to run (filters, hooks,
`core.fsmonitor`), so in a folder you have not trusted Leveret does not call git at all: no branch, no
change marks, no Git tab. A notification and the Git tab both offer **Trust folder…**. A clone never
brings someone else's config with it; an archive or a copied folder does.

Language servers wait for the same trust: their config files can load plugins and run programs. A file
opened from outside the project needs its own folder trusted too.

Trusted folders are listed one per line in `~/.local/state/leveret/trusted`. Delete a line to take the
trust back.

## Themes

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
