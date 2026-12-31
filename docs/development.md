# Development

## Project layout

```
main.ha, ui.ha, view.ha   window, input, rendering of the editor
graphview.ha              the graph canvas (GUI)
graphindex.ha             background indexing for the graph (GUI)
graphlsp.ha               link checking with a language server (GUI)
petui.ha                  the rabbit in the corner (GUI)
activityui.ha             the activity window (GUI)
pet/                      what the rabbit feels (no GUI)
activity/                 a year of commits as a grid (no GUI)
gitui.ha                  git marks, peek and blame in the editor (GUI)
buildpanel.ha             build panel and problem marks (GUI)
minimap.ha                scrollbar and minimap (GUI)
notify.ha, feed.ha        the bell, cards and the news feed (GUI)
picview.ha                image tabs (GUI)
graph/                    graph model, layout, focus and filters (no GUI)
indexer/                  reads a project into a graph piece by piece (no GUI)
editor/, buffer/          text editing core
syntax/                   table-driven lexer
search/, fuzzy/           find in text, fuzzy matching for pick lists
paths/, tree/, project/   path helpers, project tree, file list and project search
config/, session/         config file, saved session, recent files, backups
term/, json/, lsp/        pty and terminal emulator, JSON, language server client
builder/, news/           running a build and reading its messages; news.json parsing (no GUI)
intel/, git/              Hare analyzer; git status, diff, blame and staging (no GUI)
theme/, anim/             colors and animation
packaging/, tools/        desktop file, PKGBUILD, icon generator
```

The editing core and the graph model do not depend on SDL, so they can be tested on their own:

```sh
for m in buffer editor graph syntax search config session json intel theme fuzzy project anim news git wrap trust atomic graveyard preview indexer pet activity; do hare test ./$m; done
for m in term lsp builder; do hare test -lc ./$m; done   # libc for the pty and pipes
```

## Limits of the graph

Up to 4000 files, 20000 symbols, files up to 400 KB. Past a few hundred files the folder layout is the
one to use: the force layout of thousands of frames is slow and only runs for a short time slice per frame. Links are found by name (a symbol mentioned in code,
not in comments or strings), so same-named symbols in different files may be linked together until a
language server confirms them. The graph never starts a server itself, and an edit puts every link back
to a guess. A server that is still indexing may answer with only part of the users; **Refresh** asks again.
Web endpoints and routes are not detected yet.
