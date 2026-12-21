# MacAndreas

**MacAndreas runs your own legally owned copy of SA natively on Apple silicon
Macs, as a Mac app: no Wine, no CrossOver, no emulator.**

*Credit goes to the respective owners ([acknowledgements](ACKNOWLEDGEMENTS.md)).
MacAndreas contains no part of the game: it is built on your Mac from your own
legally owned copy.*

## How it works

The game's own code is translated once, on your Mac, from Intel x86 to C++ and
compiled for Apple silicon with [SwARc / x86recomp](https://github.com/JTM-rootstorm/SwARc).
Windows, Direct3D 9, DirectInput and DirectSound are reimplemented for macOS and
the picture goes to the GPU through Metal, so nothing is translated while you
play. The approach is [Liberty Pro Max](https://github.com/Awis13/liberty-pro-max)'s.

```mermaid
flowchart TB
  subgraph BUILD ["Once, on your Mac"]
    X["Your .exe"] --> GH["Ghidra<br/>finds every function in it"]
    GH --> LF["SwARc's lifter<br/>translates x86 to C++"]
    LF --> CL["clang<br/>compiles it for Apple silicon"]
    RT["SwARc's runtime<br/>Windows, Direct3D 9, input and sound for macOS"] --> CL
  end
  CL --> APP["SA.app<br/>a native Mac program"]
  APP --> DATA["Your game data, read as it is"]
  APP --> GPU["Metal and the GPU"]
  classDef nat fill:#cfe7e2,stroke:#1f7a6e,color:#0c2e29
  class APP,GPU nat
```

ASI plugins and CLEO mods are translated with the game, once: MacAndreas learns
what each plugin changes in the game's code and builds every change in beside
the game's own code, so plugins turn on and off without building it again.

## Performance

Each version that made the game faster has its own page: what was slow, what
changed and the figures before and after.

<a href="docs/performance/README.md">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/performance/charts/gains-dark.svg">
  <img src="docs/performance/charts/gains-light.svg" alt="Frames per second before and after each version, each in its own test" width="840">
</picture>
</a>

| Version | What it did |
|---|---|
| [2.4](docs/performance/v2.4.md) | High frame rates that play right; explosions with the blood mod |
| [2.3](docs/performance/v2.3.md) | Waiting without working: a third of the processor use at 60 frames per second |
| [2.2](docs/performance/v2.2.md) | A third less work for each frame: a second core, a better translation and less memory |
| [2.1](docs/performance/v2.1.md) | Antialiasing that costs next to nothing and a sharp Render Scale |
| [1.21](docs/performance/v1.21.md) | Busy streets and fires |
| [1.20](docs/performance/v1.20.md) | Decimal maths on the Mac's own hardware |

[All versions, how the figures are made and what's next](docs/performance/README.md)

## Mods

Windows mods work on the Mac, most of them as they are. Nothing is emulated
while you play: files are read by the game as on Windows, and plugins (Windows
code) are translated into the game when it's compiled.

### What works, and what needs a recompile

| Kind of mod | Examples | Works | Recompile |
|---|---|---|---|
| Files the game reads: models, textures, maps, collisions, handling, data lines, text, sounds | vehicle and skin packs, HD textures, map mods (Open SA, re:LIT), sound packs | Yes, as they are | No: Install Mods puts them in at once |
| CLEO scripts (`.cs`) | most "CLEO mods" | Yes: CLEO (built in) runs them | No |
| ASI plugins (`.asi`) and CLEO plugins (`.cleo`) | SilentPatch, SkyGfx Extended, VehFuncs, Model Variations | Yes, most | Once: the ones MacAndreas carries are in the game's build, on or off as you choose; one of your own is compiled in once (a few minutes) |
| Plugins that call a hooked function through a copy of its start (safetyhook and similar hook libraries) | Open SA's OSAScripts, Blood Stains | Yes: MacAndreas runs the game's own function for the copy | Yes, as any plugin |
| Plugins that run other code they write while the game runs | SafetyHook's mid-function hooks (the rest of such a plugin works) | No: that code doesn't exist when the game is compiled | |
| Plugins that run part of their work as fibers (Windows coroutines) | Izzy's Lively Vehicle Physics | Yes: MacAndreas runs fibers | Yes, as any plugin |
| Plugins that need Windows features MacAndreas doesn't have | Steam Audio (Rebound) | No | |
| Limit adjusters | Open Limit Adjuster, fastman92's | Not needed: MacAndreas raises the limits map mods reach itself | |
| Mod loaders | Modloader, ASI Loader | Not needed: the Mods folder and MacAndreas do what they do | |
| Mods for another release of the game | Steam-only plugins, Definitive Edition mods | No: MacAndreas runs the 1.0 game | |

**Why a plugin is compiled in once.** A plugin is Windows code that rewrites
the game's code as the game starts. MacAndreas has no Windows to run it in: it
translates the plugin together with the game into one Mac program, and first
runs the game with each plugin to learn every change it makes. The game is
compiled with both: its own code and each plugin's version of it, side by side.
As it runs, it uses whichever one is in memory, the way Windows runs whatever
the plugins wrote. So every plugin MacAndreas carries is already in the build,
and turning one on or off needs no compile; a plugin of your own is compiled in
once, the first time. The same reason is why some can't work: code a plugin
makes while the game runs doesn't exist when the game is compiled, so there's
nothing to translate (a hook library's copy of a game function's first bytes is
the exception: it runs as that function).

**Why one might still stop the game.** A plugin nobody has tried with
MacAndreas can do something the translation doesn't expect yet. The mods in the
Mods tab are tested together before each release; each row says if one can't
work, and why. If a mod of yours stops the game, the game's log (App Settings,
Folders, Open Game Logs) says where.

### Mods from the Mods tab

**Shipped with MacAndreas.** Open-licence mods from GitHub come in the app and
are compiled in when switched on: Project 2DFX, Model Variations, Extended
Gang Wars, and Junior_Djjr's MixSets, PedFuncs, VehFuncs and Real Traffic Fix
(off until you turn them on), and
[Blood Stains](https://github.com/qhmedhazem/BloodStains) (blood where people
are hit; on unless you turn it off). Each row's Visit Repository opens its
page; newer releases show beside it.

**Night Sky.** MacAndreas's own [NightSky](https://github.com/xyranaut/NightSky-SA)
plugin, built from its source and on unless you turn it off: the real sky
over where you are, at the game's time and date. Its stars come from the
Yale Bright Star Catalogue, with the planets where they were, the Milky Way
where the sky is dark (not in the cities) and the moon in its phase. The
date starts on 1 January 1992 and moves on with the game's days.

**RainFX.** MacAndreas's own [RainFX](https://github.com/xyranaut/RainFX-SA)
plugin, built from its source and on unless you turn it off: puddles that
form on roads and pavements as it rains, with a little of the sky in them and
rings where the rain falls, drying after; and drops on the screen when the
rain reaches you, more on a bike or in an open-top car, none in a closed car
or under a roof, moving with you, not the camera. Its switches and amounts
are behind Settings in its row on the Mods tab, like SkyGfx Extended's.

**Enhanced Photo Camera.** MacAndreas's own
[Enhanced Photo Camera](https://github.com/xyranaut/EnhancedPhotoCamera)
plugin, built from its source and on unless you turn it off: the photo camera
as a 1992 professional SLR, its modes, shutter, aperture, film speed and
exposure in an SLR's viewfinder, the zoom stepping through a lens's marks from
26 to 500 mm, and its keys shown while you aim (named for a Mac's keyboard).

**3D Birds.** MacAndreas's own [3D Birds](https://github.com/xyranaut/3DBirds-SA)
plugin, built from its source and on unless you turn it off: the game's birds
(and The Birds Update's flocks) as small 3D birds with beating wings, which
look ahead and turn or climb clear of buildings and objects.

**Recommended mods.** Download one from its page (its row's button opens it):
MacAndreas finds it in your Downloads. Two settings in App Settings, both on
unless you turn them off, decide what happens next:
- **Install and Enable Recompiled Mods**: the mod is switched on (once: if you
  turn it off later, it stays off).
- **Recompile Downloaded Mods**: a mod found and switched on is recompiled into
  the game by itself. With it off, the mod's row has a Recompile button.

**Finding a mod.** The search bar at the top of the Mods tab stays there as
you scroll. It finds mods by name, author or site (LibertyCity, MixMods,
GitHub). **Filter** shows the enabled or disabled ones, and those shipped with
MacAndreas or from third parties. **Sort** orders the results by relevance,
version, the day a mod joined the list (oldest or newest first), or author or
name: A–Z, Z–A, or #–Z (names starting with a number first).

**The game's language.** In the Mods tab, under CLEO: Translations, and the
language in its dropdown. The game's text is translated once on your Mac
(Apple's translator, or MADLAD-400 for the languages it doesn't have); no
recompile.

**Notes on some mods.**
- Open SA is installed with its plugin, which opens its buildings: the old
  yellow door markers go, and the shops', the gym's and CJ's house's scripts
  move into its rooms.
- With Open SA or re:LIT on, the HD skins and Project 2DFX stay off: they don't
  load together yet.
- Your mods' textures are read over MacAndreas's AI upscaling (Game Settings,
  AI Upscaling): an HD weapon icons mod, say, replaces the upscaled icons.
  Live Upscaling takes textures up to 256 px by default, which leaves HD mods'
  textures as they are; its Textures Up To (512 or 1024 px) upscales theirs
  too, on the Neural Engine in pieces: slower the first time, and a bigger
  cache.
- BulletWorks and Izzy's Lively Vehicle Physics are recompiled with the game
  (BulletWorks' bullet holes, casings and reloading; Izzy's suspension,
  wheelspin, solid doors and stalls). They were made to work together.
- SkyGfx Extended (Junior_Djjr's SkyGfx, after aap's SkyGfx) is the SkyGfx
  MacAndreas uses: the PS2 version's look, with trees and plants that sway in
  the wind. It's on unless you turn it off. It has no licence, so MacAndreas
  never ships it: it is built on your Mac from its source as your mods are
  installed, and uses aap's SkyGfx's release's files (downloaded with it). Its
  settings, SkyGfx's and its own (Wind on every plant, Distant models in
  reflections), are behind its Settings button. With it, Proper Fixes' trees
  sway too.
- V Vegetation Mix needs SkyGfx Extended's wind (its trees keep the wind in
  their vertex colours and are see-through without it) and Proper Fixes.

### Your own mods: the Mods folder

In the Mods tab, under Mod Loader: Your Mods, **Open Mods Folder**
(`~/Library/Application Support/MacAndreas/Mods`). Put each mod in it as you would in Modloader's
folder: as its own folder, or as the `.zip`, `.7z` or `.rar` you downloaded.
CLEO scripts can also go in its `CLEO` folder. Then **Install Mods** (the Build
tab) puts them in: files at once, plugins compiled with the game.

**Getting a mod ready with an AI assistant.** Many mods come with Windows
instructions: copy this into the game's folder, replace that in `gta3.img`,
add a line to `gta.dat`. An AI assistant (ChatGPT, Claude, Gemini) can turn
them into a folder for the Mods folder: give it the mod's readme and the list
of its files, and ask for the folder as Modloader would take it (the models
and textures loose, the `.ide`, `.ipl` and data lines in files of their own,
a plugin with its `.ini` beside it). It can also tell you which kind of mod it
is (the table above): whether it needs a recompile, or can't work on the Mac.

## Playing

**Controls on a Mac.** A Mac's keyboard has no numeric keypad, Insert or
right Control, so MacAndreas lays the game's keys out for it (Controller Setup
in the game's menu changes any of them; a keypad, if yours has one, still
works as a second key):

| | Keys |
|---|---|
| Walk, drive | W A S D (or the arrow keys) |
| Jump / sprint | Space / Shift |
| Radio station | - and =, the wheel, or a two-finger swipe left or right on a trackpad |
| Special controls (turrets, the tow truck's hook, the forklift, the Hydra's thrust, hydraulics) | I J K L |
| Planes and the Hydra | W / S thrust, ↑ ↓ pitch, A D roll, Q E turn |
| Look behind / centre the camera | B / 3 |
| Zoom (aiming, the camera) | fn+↑ / fn+↓ or the wheel |

The mouse's Invert, Steering and Flying start off (Mouse Settings turns them
on). The first few times you get into a vehicle, a help box shows its keys, as
the game's own help boxes do.

- **Close the window** (its red button): the game asks "Are you sure you want
  to quit?" in its own menu; Yes, or the red button again, quits.
- **Cmd+W**: pauses the game (its pause menu) instead of closing it.
- **Cmd+Q**, or Quit in the menu bar: quits at once.
- The title and loading screens fill the screen, as in the original game.
- **Missions open only at some hours** (the burglaries, and the ones whose
  marker says "Come back between 20:00 and 6:00", say): the game moves on to the hour the
  mission opens, fading in from black as after a night's sleep, a day on if
  it passes midnight, and the mission starts.

## Roadmap

| Version | What it brings |
|---|---|
| **1.x** | The game on Apple silicon at 60 fps without mods, and the catalogue's mods made to work with it. |
| **2.0** (now) | A new design in light and dark: the tabs down the side, one search for everything in the app, a new icon. |
| **2.x** | Faster upscaling and antialiasing, and the heaviest mods made lighter. Then a save for every mission, and multiplayer (open.mp and SA-MP). |

## Privacy

MacAndreas asks once, the first time it opens, whether to share anonymous
usage stats; nothing is sent unless you choose Share, and App Settings turns
it off again. [PRIVACY.md](PRIVACY.md) says what is sent, when, and how long
it's kept.
