# Development

## Project layout

```
src/app/       the window: input, rendering and everything that draws (GUI)
src/text/      editing core: buffer, editor, wrap, grapheme, charset, syntax, search, fuzzy
src/code/      understanding code: graph, indexer, intel, lsp, builder, preview, json
src/system/    the outside world: files, project tree, config, session, trust, git, term
src/extras/    the rabbit, activity, news, graveyard, themes, animation
assets/        fonts and pictures
packaging/     desktop file and PKGBUILD
tools/         icon generator, shared build settings
```

Only `src/app` depends on SDL. Every other folder in `src/` is a Hare module on its own, and
`tools/env.sh` puts the groups on `HAREPATH`, so the code says `use buffer;` wherever the module lives.

Build and test:

```sh
./build.sh              # builds ./leveret
./test.sh               # every module
./test.sh editor git    # only these
```

## Limits of the graph

Up to 4000 files, 20000 symbols, files up to 400 KB. Past a few hundred files the folder layout is the
one to use: the force layout of thousands of frames is slow and only runs for a short time slice per frame. Links are found by name (a symbol mentioned in code,
not in comments or strings), so same-named symbols in different files may be linked together until a
language server confirms them. The graph never starts a server itself, and an edit puts every link back
to a guess. A server that is still indexing may answer with only part of the users; **Refresh** asks again.
Web endpoints and routes are not detected yet.
