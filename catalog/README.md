# MacAndreas mods

The mods MacAndreas lists in its Mods tab, one file per mod in [`mods/`](mods).

MacAndreas downloads this list each time it opens, so a mod added or changed
here shows up without a new version of the app. If the download fails, it
uses the copy it came with. A mod that isn't in the app's own copy yet shows
a **New** pill and comes after the others in its section.

## Adding a mod

Add `mods/<ID>.json`:

```json
{
  "id": "GR-007",
  "title": "The mod's name",
  "author": "Its author",
  "version": "v1.0",
  "about": "One line on what it does.",
  "link": "https://its-download-page",
  "download": { "match": "its.?archive.?name" }
}
```

`check.py` runs on every push and says what is wrong with a file.

## IDs

Two letters for the section, a dash, then the next free three-digit number in
that section. Never renumber or reuse an ID: MacAndreas keeps each mod's
setting under it.

| Prefix | Section |
|---|---|
| VT | Visuals & Textures |
| IC | Interface & Controls |
| AU | Audio |
| CJ | Enhanced CJ |
| VE | Vehicle Enhancements |
| NP | Enhanced NPCs |
| WO | World |
| QL | Quality of Life |
| GR | Gameplay & Rules |
| CE | Combat & Effects |
| AS | Additional Stories |

## Fields

| Field | |
|---|---|
| `id`, `title` | Required. |
| `author`, `version`, `about` | Shown on the mod's row. |
| `link`, `link2` | Its download pages (Get on …, then Visit on … once downloaded). |
| `status` | An orange line under the mod, for example "Being tested in the game." |
| `missing` | Why it can't be used yet: its switch stays off. |
| `download.match` | A regular expression (case ignored) for the downloaded file's name: MacAndreas finds it in Downloads. |
| `download.cache` | The name MacAndreas keeps the download under. |
| `pack`, `key`, `default`, `env`, `parent`, `follow` | How MacAndreas installs it. Only for mods it has an install recipe for: leave them as they are. |
