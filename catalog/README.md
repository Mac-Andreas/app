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
  "added": "2026-12-05",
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
| `added` | The day it was added to the list (2026-12-05): the Mods tab's Oldest and Newest sorts. |
| `link`, `link2` | Its download pages (Get on …, then Visit on … once downloaded). |
| `status` | An orange line under the mod, for example "Being tested in the game." |
| `missing` | Why it can't be used yet: its switch stays off. |
| `download.match` | A regular expression (case ignored) for the downloaded file's name: MacAndreas finds it in Downloads. |
| `download.cache` | The name MacAndreas keeps the download under. |
| `needs` | The mods it needs, by their `pack` names (`["rosa", "skygfx"]`): its row says "Needs …", and its switch stays off until they are on. CLEO and CLEO+ (`cleo`, `cleoplus`) come with the mods that need them. SkyGfx Extended (`skygfxext`) is SkyGfx (`skygfx`) to them. |
| `without` | The mods it can't be used with, by their `pack` names: its row says "Not with …", and it is left out while one of them is on. Two each without the other are one or the other: switching one on switches the other off. |
| `downloads` | The mods whose downloads it goes over, by their `pack` names (`["truemenu"]`: True Classic is laid over TrueMenu's files): its switch stays off until they are downloaded too. |
| `covers` | What it covers: a few short lines, in its row's dropdown (the chevron before its name). |
| `fps` | Its frame rate measured alone over the essentials: `{"avg", "low", "base", "chip", "date"}` (frames a second: average, 1% low, the essentials alone in the same run; the Mac; the day). The Log tab shows the average beside the mod. |
| `duplicates` | What of it a big pack has too, each `{"pack": "rosa", "text": "…"}`: the dropdown shows it left out (grey) while that pack is on, and back in (green) while it's off. |
| `kept` | What it keeps of its own with the big packs on: lines in green in the dropdown. |
| `multiplayer` | `false` for a mod that changes how the game plays: it is left out of multiplayer unless the player allows it with its Multiplayer button. Left out of the file for every other mod. |
| `pack`, `key`, `default`, `env`, `parent`, `follow` | How MacAndreas installs it. Only for mods it has an install recipe for: leave them as they are. |
