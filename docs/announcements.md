# Announcements

`news.json` in the repo root is what running editors pick up. Add an entry on top and push, no release needed:

```json
{"items": [
  {"id": "2027-01-05-hello", "title": "Short title", "body": "A few lines of text.", "level": 0, "sticky": true}
]}
```

`id` must be unique and is how Leveret remembers an entry was shown. `level` is 0 info, 1 warning, 2 error; `sticky` keeps the card until it is closed. `"pinned": true` keeps the entry at the top of the bell list: it survives Clear and restarts (the last file is cached) until you delete it from `news.json`. At most three new entries appear per start.
