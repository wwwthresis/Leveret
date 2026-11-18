# Leveret — a cozy code editor

Build: `./build.sh` (needs Hare 0.26, SDL3, SDL3_ttf). Install: `./install.sh`.
Run: `leveret`, `leveret file` or `leveret folder/`. The font is found automatically;
to pick your own: `LEVERET_FONT=/path/to/font.ttf`.

- Background opacity: `LEVERET_OPACITY=0..100` (default 92); Hyprland does the blur.
- Colors follow the Caelestia scheme (`~/.local/state/caelestia/scheme.json`) live.
- Keys: Ctrl+S/A/C/X/V/Z/Y, arrows, Home/End, PgUp/PgDn, Shift extends the selection, mouse wheel scrolls.
- Animations: smooth trailing caret with glow, typing animation, smooth scrolling with motion blur, the mascot.

## Interface
- Toolbar: File and Project menus, Save, Undo/Redo, "Opacity %" (cycles 100/92/80/65/50), "About Leveret".
- Project panel on the left (Ctrl+B): folder tree; click a folder to expand it, a file to open it; drag the edge to resize.
- File and folder names are typed in a dialog: Ctrl+N new file, Ctrl+O open (a missing file opens empty under that name),
  Ctrl+Shift+S save as, F2 rename, Ctrl+Shift+O open a project folder.

## Mouse and search
- Click places the caret, drag selects, double click selects a word, triple click a line, Shift+click extends.
- Text zoom: Ctrl+= / Ctrl+- change the editor text size, Ctrl+0 resets it, Ctrl+mouse wheel also works. The tree shows folder icons and per-language file icons (real icons from Material Icon Theme, MIT, see assets/ICONS-LICENSE.txt; regenerate with tools/make_icons.py).
- Editing: line numbers, auto-indent on Enter (one level deeper after `{`, `(`, `[`, and after `:` in Python), Tab / Shift+Tab indent and dedent a block, auto-closing brackets and quotes (typing over the closer, wrapping a selection, removing an empty pair with Backspace), highlight of the matching bracket, Ctrl+/ comment toggle (language-aware), Ctrl+D duplicate line or selection, Alt+Up / Alt+Down move lines, Ctrl+G go to line (also by clicking the position in the status bar).
- Replace: Ctrl+H opens the find bar with a replace row; Enter in the replace field replaces one match, Ctrl+Enter or the All button replaces everything (one undo step); Tab switches between the fields.
- Tabs: every opened file gets a tab (Ctrl+T new tab, Ctrl+W close, Ctrl+Tab / Ctrl+Shift+Tab switch, + button, × button). An unsaved tab shows a dot; closing it asks for a second request, and so does quitting with unsaved tabs.
- Ctrl+F opens the find bar (smart case: lowercase query ignores case). Enter / Shift+Enter or F3 move between matches,
  all matches are highlighted, Esc closes. A selected single line becomes the query.

## Code graph (live map)
Toolbar button **Graph** or Ctrl+Shift+G switches the editor area to an infinite canvas with the project drawn as a graph.
- Every function and type (Hare, Rust, Go, Python, JavaScript/TypeScript, C/C++, Java, Lua, Shell) is a card with its first lines of code, file and line.
  Arrows point from the code that uses a symbol to the symbol it uses. Unsaved edits in open tabs are included.
- The layout is a live force simulation: cards avoid each other, files form clusters, busy nodes pull less. Drag a card to pin it where you want it.
- Navigation: drag empty space (or the middle/right button) to pan, wheel to zoom, F fit, R re-layout, Refresh rescans the folder.
- Select a card to light up its links, press **Space** (Focus) to show only it and its neighbours, Space again shows everything.
- **Edit inside the graph**: double click a card (or select it and press Enter) - it grows into a real editor with highlighting and all editing commands.
  Esc or a click outside writes the change into the file's tab (one undo step there, the tab is marked modified); Ctrl+S saves the file.
  Ctrl+Enter or "Open in tab" jumps to the symbol in a normal tab. Esc leaves the graph.
- Limits: 300 files, 700 symbols, files up to 400 KB. Links are found by name (a symbol mentioned in code, not in comments or strings), so
  same-named symbols in different files are linked too. Web endpoints/routes are not detected yet.

## Syntax highlighting
Table-driven lexer (module `syntax`), picked by file extension: Hare, Rust, C, C++, Go, Python,
JavaScript, TypeScript, Java, JSON, TOML/INI, YAML, Shell, Lua, SQL, HTML/XML, CSS, Markdown.
Colors come from the Caelestia scheme (terminal colors term1..term15) and fall back to a built-in
pastel palette (dark or light, chosen by the background).
