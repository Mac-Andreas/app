# Testing MacAndreas

How MacAndreas is tested: what each kind of test checks, which combinations
of mods, places and settings have been played, and every frame rate measured
so far. It's for contributors and maintainers. Status: Build 206
(12 December 2026).

Every test here ran on one Mac: an M1 with 8 GB of memory, the game in a
window at 3360 × 1976 (the screen's usable area) unless a row says
otherwise. CI doesn't run them: it builds the app and checks that
`patches/swarc.patch` applies to SwARc at the commit in `swarc.pin` and that
the lifter builds (`.github/workflows/build.yml`). The game can only be built
from a copy of the game, so every in-game test runs on a Mac that has one.

- [The kinds of test](#the-kinds-of-test)
- [SwARc's unit tests](#swarcs-unit-tests)
- [Exactness of native code and fast paths](#exactness-of-native-code-and-fast-paths)
- [The in-game harness](#the-in-game-harness)
- [Playing the saves](#playing-the-saves)
- [The mod-set matrix](#the-mod-set-matrix)
- [Mod scenes](#mod-scenes)
- [Feature checks](#feature-checks)
- [Launcher screenshots](#launcher-screenshots)
- [Rules every test follows](#rules-every-test-follows)
- [Combinations tested](#combinations-tested)
- [Frame rates](#frame-rates)
- [Running the tests](#running-the-tests)

## The kinds of test

| Kind | What it checks | Where it lives |
|---|---|---|
| SwARc's unit tests | The x87 and SSE models, the HLE layer, guest memory, audio, the shader translator and the GPU layer, against references | SwARc's `tests/` (with `patches/swarc.patch`), run by `ctest` |
| Exactness checks | Each piece of the game or a plugin that runs natively, and each fast path, gives the same bits as the code it stands for | The unit tests, the game's check modes (`SA_MATRIX_CHECK`, `SA_SHADOW_CHECK`), differential tests |
| The in-game harness | The built game run unattended: a save loaded, the player placed, input played, things made in the world, pictures and logs | `src/options.cpp`, and SwARc's runtime (input, screenshots, statistics) |
| Playing the saves | Each of eight saves loads and plays a minute and a half: walking, weapons, a car, the wanted level, rain | The harness |
| Mod sets | The game with many sets of mods: none, the reference set, halves, random sets, nearly all | The harness |
| Mod scenes | Each mod in the catalogue seen doing what it's for, in a scene of its own, with and without it | The harness |
| Feature checks | One check per fix or feature: what it should change, measured | The harness's logs |
| Frame rates | One standard scene, arms alternated | `SA_GFX_STATS` |
| Launcher screenshots | The app's tabs, drawn to PNG by a test copy with a home of its own | `app/launcher.mm`'s test arguments |

## SwARc's unit tests

SwARc (the lifter and the runtime) is fetched at the commit in `swarc.pin`
and patched with `patches/swarc.patch`, which carries MacAndreas's changes to
the tests too. On an Apple silicon Mac these run:

| Test (`ctest` name) | What it covers |
|---|---|
| `x87_fast` | The x87 model's fast paths against its exact SoftFloat paths, instruction by instruction on identical states, comparing registers, the status word (flags, C1) and the tag word bit for bit. Six sections: the integer fast paths (add, sub, mul, div of normal operands, `fst m32/m64`, `fsin`/`fcos`/`fsincos`); `fpatan`'s double-double path; the inline forms lifted runs call; the host-double forms at control word `0x027F`; the host-double forms at `0x007F` (PC=24, the game thread's); the host-float forms at `0x007F`. It also counts each fast path's precondition, taken and passed over, and fails if one is never exercised (the test would compare SoftFloat with itself). Usage: `x87_fast_test [cases] [seed]` (2,000,000 cases by default, a random seed printed) |
| `x87_fast_mutation_1` … `_29` | The same test built with one planted bug each (`RECOMP_X86_MUTATION=<n>`, `x87.h`'s `Mutated`), 200,000 cases. Each passes only when the test catches its bug. 1–17: the integer fast paths and the inline run forms; 18–19: the host doubles at PC=24 (the double-rounding midpoint check, float's normal range); 20–27: the host floats at PC=24; 28–29: `fpatan`'s double-double path (the rounding mode ignored; a table constant's low half dropped) |
| `sse_rsqrt` | `RSQRTPS` is the correctly rounded 1/√x, checked exhaustively with exact arithmetic |
| `hle_abi`, `hle_dup` | HLE argument order under the Win64 and System V ABIs; a function registered twice is fatal |
| `win32_text`, `pe` | UTF-8 ↔ UTF-16; the PE loader's bounds checks and the x64 unwinder's epilogue decoding |
| `guest_alloc`, `lazy_mem`, `write_watch`, `platform_fault` | Guest reservations and heap sizes at their edges; lazily read-back GPU surfaces and write watches through real page faults; fault contexts and `RedirectToCall` |
| `pacing` | The frame pacer's rate, and that it waits without spinning (runs alone: timing) |
| `digital_reverb`, `fast2d`, `reverb`, `audio_source` | The Miles-compatible reverb and Fast 2D sample levels against hashes of their output recorded when they matched the original; the EAX reverb stays stable at its limits; raw sample decoding |
| `hlsl_*`, `hlsl_frontend`, `hlsl_bytecode` | The shader translator: HLSL sources to GLSL that `glslangValidator` compiles for Vulkan, reflection compared with each `.reflect` file, `error.hlsl` must fail with its message; shader model 1.1–3.0 bytecode, hand-assembled |
| `gfx_ff`, `gfx_program` | `gfx::Device` on SDL_GPU: explicit fixed-function draws against the stateful ones (including the regression for the shadow box: a render target without alpha never gets alpha written). They need a Vulkan device and are skipped (exit 77) without one |
| `gl_draw` | The GL context's vertex arrays and immediate mode against a reference model (SwARc's; SA doesn't use GL) |

These need an x86-64 host, so they don't build on Apple silicon: `x87` (the
model against the host's own x87), `sse_ftz`, `fxsave`, `lift_semantics`,
`lift_isa64_*` and `lift_fixture_*` (the lifter's instruction forms run
lifted and natively). `runtime_thread` runs on Linux only.

**Results recorded.** `x87_fast` at 2,000,000 cases a section: 0 mismatches
in every section (12 December, before the `fpatan` section was added). The
PC=24 host doubles came with Build 196 (planted bugs 18 and 19 caught, 20 of
20 tests passing), the host floats with Build 198 (20–27 caught, 28 of 28),
and `fpatan`'s double-double path with Build 206 (8 million cases, 0
mismatches, float and double inputs answered by the fast path every time; 28
and 29 caught).

## Exactness of native code and fast paths

A piece of the game or of a plugin may run natively, or a fast path may skip
the exact model, only when it gives the same bits. Each was shown so before
it shipped, and most keep a switch that turns them off for an A/B run.

| What | Since | How it runs | How it was shown exact | Switch |
|---|---|---|---|---|
| x87 on host doubles at PC=24 | Build 196 | Lifted x87 runs on the game thread (control word `0x007F`) in host doubles, each result rounded again to 24 bits | By argument: the 24-bit grid and its midpoints lie on the 53-bit grid and rounding is monotonic, so rounding twice is rounding once, except an inexact double result exactly on a 24-bit midpoint, which is declined to the exact path, as are results outside float's normal range. `x87_fast`: 2,000,000 PC=24 cases, 0 mismatches; bugs 18 and 19 caught | `SA_X87_DOUBLE24=0` |
| x87 on host floats at PC=24 | Build 198 | The same runs in host floats (only the float body is compiled now: 24 minutes against 30 for doubles, 42 for both) | A kept result r (2^-126 < \|r\| < 2^128, or an exact zero) is the x87's PC=24 result; PE and C1 come from the exact sign of x − r on doubles (TwoSum for add and subtract). 2,000,000 cases, 0 mismatches; bugs 20–27 caught | `SA_X87_SINGLE=0` |
| `fpatan` (`FastAtan`) | Build 206 | Double-double arithmetic instead of 128-bit SoftFloat | A written error bound (< 2^-96; the slow path within 2^-108), and a fallback to the exact path within 2^36 units of a rounding boundary of the 128-bit result. 8 million cases, 0 mismatches; bugs 28 and 29 caught | — |
| SSE arithmetic | Build 151 | Host float operations when MXCSR masks all exceptions, rounds to nearest and PE is already set, with normal operands and results; else SoftFloat | A differential test: 3 million cases, 0 mismatches | — |
| `CvtFloat` inline | Build 206 | The conversion's fast path inline at its 5 sites in lifted code | Against the out-of-line `CvtFloat` on 28 million random and special lanes and MXCSR values: 0 different | — |
| RenderWare's matrix multiply (`0x8572A0`) | Build 177 | Floats in the x87's order, no fused multiply-adds, the x87's rounding mode; any other precision, or an output overlapping an input, runs the game's | `SA_MATRIX_CHECK=1` runs both and compares every result: 9.4 million multiplies (8 Dec) and 12.6 million (9 Dec), 0 different | `SA_MATRIX_CHECK=1` |
| Stencil shadow volumes (`0x70FAE0`, `0x710310`) | Build 185 | Native volume builders | `SA_SHADOW_CHECK=1` builds each volume both ways in the game and compares: 32,768 volumes, 0 different | `SA_SHADOW_NATIVE=0`, `SA_SHADOW_CHECK=1` |
| Collision: sphere against triangle (`0x4165B0`), line against triangle (`0x413AC0`) | Builds 167, 169 | Only the first step natively: the plane test, decided only outside ten times the float rounding bound (sphere: a slack of 1e-5 × Σ\|terms\| + 1e-6, in doubles); everything else is the game's own test | By argument (outside the slack, the game's float test can't decide otherwise). `SA_COLLISION_STATS=1` counts: 87% of sphere tests and 71% of line tests decided natively | `SA_COLLISION_NATIVE=0`, `SA_COLLISION_STATS=1` |

Some checks of the build itself:

- **The plugins' changes.** A run with plugins logs either
  `asi: the plugins' changes are all this build's` or how many bytes of their
  changes aren't (`src/asi.cpp`): every test run's log is checked for it.
- **The lifter on all cores** gives byte-identical output to one core (204
  files compared, Build 109–114).
- **Plugins MacAndreas builds from pinned sources** are built with
  `/Brepro`, so a rebuild gives the same bytes; NightSky, RainFX, 3D Birds and
  Enhanced Photo Camera were checked identical to the copies `prebuilt/`
  carries.
- **CLEO scripts compiled from source** (Fair Police, Wanted Star Rules) must
  match the official `.cs` files' SHA-256 byte for byte.
- **`patches/swarc.patch`** is checked to apply to a clean checkout at the pin
  and reproduce the working tree (CI checks that it applies).

## The in-game harness

The development game (`out/game`, with the mods in `dist/packs`) is driven by
environment variables. Most live in `src/options.cpp`; input, screenshots and
the frame statistics are SwARc's runtime's (their names take the game's
prefix, `SA_`).

**Play's clock.** A run loads a save, teleports the player and (with
`SA_TEST_INPUT_WAIT`) waits until the place has settled; from then on ("play
starts") every time below counts: input, cars, people, shots, heartbeats. With `SA_TEST_CLOCK=game` they count
the game's own clock, so a slow run and a fast one see the same moments.

### Placing the game

| Option | What it does |
|---|---|
| `SA_TEST_LOAD=<slot>` | From the main menu, save slot 1–8 loads, as Load Game does |
| `SA_TEST_TELEPORT="x,y,z[,heading[,area]]"` | Two seconds into the loaded game the player is moved there, the place made ready first (as the game's trip skip does). A z of -100 or less means on the ground there. `area`: an interior's number (its buildings, people and colours set as the game's own doors set them); an interior wants its z, or `SA_TEST_GROUND=low:<z>` |
| `SA_TEST_GROUND=high\|street\|low:<z>` | Which surface the ground search takes: the highest from 600 m down (the default: roofs and bridges win), the lowest one can stand on, or the lowest one from 2 m above z to 5 m below it |
| `SA_TEST_HOUR=<h>` or `<h:mm>` | The clock, set once (it then runs a game minute a second) |
| `SA_TEST_MINUTE=<ms>` | A game minute that long (the sky held still for pictures) |
| `SA_TEST_WEATHER=<n>` | That weather (the game's weather number), held |
| `SA_TEST_SWEEP="weather:hour,..."` | Each weather at its hour, held 12 s, the last 8 s measured (frames a second, 99th-percentile and worst frame); then the game quits |
| `SA_TEST_INPUT_WAIT=1` | Scripted input waits for play to start |
| `SA_TEST_SETTLE=<s>`, `SA_TEST_SETTLE_QUEUE=<n>` | Play starts once the game has settled after the teleport: 20 frames in a row under 150 ms with fewer than n (10) models waiting to stream, at least 1 s after the teleport and at most s (20) seconds after it. 0: at the teleport |
| `SA_TEST_CLOCK=game` | Play's times count the game's clock (its time step summed). Below about 17 frames a second the game's world moves slower than the wall clock |
| `SA_TEST_MOVE="s:x,y,z[,heading]"` | A second teleport, s seconds into play (a held camera stays put) |
| `SA_TEST_QUIT=<s>` | The game ends s seconds into play |
| `SA_TEST_SKIP_INTRO_AT=<s>[esc][,...]` | Space (or Escape) that many seconds into each intro movie |

### Input

`SA_TEST_INPUT=<file>` plays scripted input, one command a line, times in
seconds (from play's start with `SA_TEST_INPUT_WAIT`):

```
2.00 key H 0.05          # a key held that long (SDL scancode names: letters, digits, Space, Return, F1-F12...)
4.0 key W 2.0
13.5 hold left 1.2       # a mouse button held (aiming)
8 move 600 0             # relative mouse motion
12 click right
60 quit                  # the app quitting (Cmd+Q); `close`: the window's close button
```

`goto` and `pointer` place the menu cursor. Key names with a space in them
(Left Shift, Left Alt) can't be written.

### Things made in the world

| Option | What it does |
|---|---|
| `SA_TEST_CAR="s:model"` | A car as the car cheat makes it, facing the teleport's heading, the player put at the wheel and driving it (its autopilot idle, so it doesn't drive itself) |
| `SA_TEST_PED="s:model[:type[:dist[:weapon[:behaviour[:who[:health]]]]]];..."` | People made as the game's population makes them, `dist` metres ahead (`dist/angle` to a side), facing the player. `type`: civ, cop, gang, grove, ballas…; `behaviour`: stand, walk, attack, flee; `who`: random or mission; `health`: 10 makes the first hit kill |
| `SA_TEST_WANTED="s:level"` | The wanted level set, with no crime |
| `SA_TEST_FIRE="s"` | A fire on the ground 6 m ahead (20 s to burn, not spreading), its strength logged each second |
| `SA_TEST_BLOOD="s[,every]"` | Blood spurting 1.5 m ahead at chest height, as a bullet makes it |
| `SA_TEST_EXPLOSION="s:type[:dist[/angle]];..."` | An explosion of that type at that spot (as the script command makes one) |
| `SA_TEST_WEAPON=<n>` | That weapon in hand (43: the photo camera) |
| `SA_TEST_FIGHT="style[:moves]"` | The player's fighting style (4 street, 5 boxing, 6 kung fu, 7 knee and head) |

### Camera and pictures

| Option | What it does |
|---|---|
| `SA_TEST_CAMERA="dx,dy,dz,lx,ly,lz"` | The camera held at the teleport's point plus d, looking at the point plus l |
| `SA_TEST_CAMERA_FOLLOW="dx,dy,dz,lx,ly,lz"` | The same, moving with the player's vehicle (its place and heading) |
| `SA_TEST_HUD=0` | The HUD and the radar off |
| `SA_SHOT_EVERY=<n>`, `SA_SHOT_FROM=<frame>`, `SA_SHOT_DIR=<dir>` | Every nth presented frame from that frame, as `frame_NNNNN.bmp` |
| `SA_SHOT_SECONDS="s,s,from-to/step"` | Screenshots at those seconds of play, whatever the frame rate |
| `SA_TEST_TEXT="help:KEY;sub:KEY;big:KEY:STYLE"` | Those texts shown as a help box, a subtitle and a big message |
| `SA_TEST_TITLE_CLICKS=L,R,C,H,...` | Double-clicks on the window's title bar, one each 2 s from 12 s (L left, R right, C Control, H as if the game held the pointer), the frame logged after each |
| `MACANDREAS_TEXT_COMPARE=1`, `MACANDREAS_TEXT_LOG=1` | The game's own letters drawn under MacAndreas's (in magenta); each text logged |

### What it logs

| Option | What it logs |
|---|---|
| (always, after a teleport) | `game: test teleport to …`, `game: test play starts …` (how long it waited, models still waiting), and every 10 s a heartbeat: frames in those 10 s, where the player is, health, on foot or in a car, the wanted level, weapon, camera mode, the presented frame, both clocks |
| `SA_GFX_STATS=1` | Each second, `gfx stats: N fps` with draws, flushes, uploads (vertices by kind, indices, textures), readbacks and GPU memory (textures, vertex arena, kept vertices, upload ring); a `d3d9 draw stats` line by draw kind |
| `SA_TEST_PEEK="B7C4E8/2,B7CD98:134,..."` | Game values with each heartbeat: an address, any `:offset` (a pointer followed), and `/1`, `/2`, `/4` or `/f` |
| `SA_TEST_NEAR="x,y,r"` | Each second, the vehicles and people within r m of a point with their models, a running count of vehicles that came by, and the ground's surface |
| `SA_TEST_TRACK="s,from-to/step"` | The player's vehicle at those seconds: place, speed, heading, roll, pitch, health |
| `SA_TEST_IPL="<prefix>"` | Each second for 40 s: buildings within 150 m with and without their model made, streaming memory, models requested, and the map blocks with that prefix |
| `SA_FAULT_LOG=1` | Every guest fault (guest address, host pc) |
| `SA_MODS_LOG=1` | Each file read from a mod in place of the game's |
| `SA_POOL_LOG=1`, `SA_TRACE=1` | The pools' sizes; every HLE call |
| `SA_TEST_STACK=1`, `SA_TEST_STACK_CALLS=<addr,...>` | The guest stack pointer where it moves (debugging) |
| `SA_DEBUG_CLUMPS=1`, `SA_DEBUG_BIGDRAWS=1`, `SA_DEBUG_FFVS=1` | Each model file read and given to its model; the big draws; the generated vertex stages |

Crash reports go to `~/Library/Application Support/SA/crashes`; a run is
also checked for `FATAL` and `MessageBox:` lines.

### Check modes and A/B switches

| Option | Effect |
|---|---|
| `SA_MATRIX_CHECK=1`, `SA_SHADOW_CHECK=1` | Run the native code and the game's, compare, report differences (slower: testing only) |
| `SA_X87_DOUBLE24=0`, `SA_X87_SINGLE=0`, `SA_X87_DOUBLE=0`, `SA_X87_RUNS=0` | The x87 paths off, one by one: host doubles at PC=24, host floats, host doubles at all, lifted runs (every instruction alone through the model) |
| `SA_COLLISION_NATIVE=0`, `SA_SHADOW_NATIVE=0` | The game's own collision tests, shadow volumes |
| `SA_GFX_NO_BIND_CACHE=1` | Samplers, viewport, scissor and stencil reference set again for every draw |
| `SA_FF_REPACK=1`, `SA_FF_SPEC=0` | The old vertex repacking; one uniform-driven shader instead of one per state |
| `SA_MSAA=0\|2\|4` | Antialiasing samples forced (0: none offered) |
| `SA_RENDER_SCALE=<0.25–1>` | The game started at that share of the window's size |
| `SA_STREAM_MB=<n>` | The streaming budget, even past the cap (to measure what it costs) |
| `SA_SHADOW_SHARP=0`, `SA_SHADOW_BLUR=<n>` | The game's own shadow sizes and blur |
| `SA_HEAT_HAZE=game`, `SA_RAIN_FIRE=0` | The game's heat haze squares; rain not putting fires out |
| `SA_ULTRA=1` | As if an HD texture mod were installed (Visual FX Quality's ULTRA) |

### Unattended runs

`SA_BACKGROUND=1` (no focus or pointer grab; message boxes answered),
`SA_FULLSCREEN=window`, `SA_PACKS_DIR` and `SA_HD_DIR` (which mods and HD
textures), `SA_TRACKPAD_PATCH=1`, `SA_WIDESCREEN=1`, and
`MTL_HUD_ENABLED=1` (Apple's frame-rate HUD on the test window). Learning and
test runs skip the intro movies.

## Playing the saves

Each save slot (1–8) is loaded and played: the player teleported to Grove
Street at noon (`2495,-1668,13.4`, heading -90), then scripted input from
the start of play: health and weapons cheats, walking, sprinting, a jump,
weapons chosen and fired, a car (`SA_TEST_CAR="25:489"`) driven and left, the
wanted level raised by its cheat, rain by its cheat. It passes only when,
82 s after the teleport, the game still runs, no crash report or message box
came, the save loaded, the heartbeats kept coming (not frozen), the player
moved 20 m or more, was in a car, and the wanted level went up. (Until
5 December a pass meant only "still running": frozen games and blocking
message boxes passed.)

The eight saves are spread over the story. Facts that matter for tests:
slots 6 and 8 start at Verdant Meadows (`418,2537,10`, area 10); slot 2 is an
early save, whose player gets four stars outside LS, so far places use slot 6
or 8; with Open SA's indoor zones, slot 8 shows no stars at night, so sky
pictures use slot 6; a new game (no save) plays the opening cutscene.

| Date | Build | Mods | Result |
|---|---|---|---|
| 6 Dec | 151 (in QC) | The full set with NightSky and RainFX | 8 of 8 |
| 9 Dec | 178 | The reference set | 7 of 8 (slot 5: a CLEO plugin's change not yet learnt) |
| 10 Dec | 184 | The reference set, streaming capped at 1280 MB | The opening cutscene and saves 2 and 6 pass (they had run out of guest heap) |
| 10 Dec | 185 | LocalDent's build | LocalDent with VehDeform crashed in a car (save 2); without VehDeform both saves pass. Dynamic Glass: saves pass |
| 10 Dec | 186 | With Ragdoll Bullet Physics | Saves 2 and 6 run with no crash |
| 12 Dec | 196 | The reference set | 7 of 8 (slot 8: "the wanted level never went up": at ~20 fps the cheat's 50 ms key presses can be missed) |
| 12 Dec | 198 | The reference set | 8 of 8 |

## The mod-set matrix

From 5 to 7 December, before Build 151, the game was played with many sets of
mods, each with every save (the play-through above):

| Set | What's in it |
|---|---|
| none-on, none-off | No mods; the default patches (SilentPatch, FramerateVigilante) on, off |
| user | The reference set (the mods the maintainer plays with) |
| half-1, half-2 | Two halves of the installable mods |
| all-a, all-b, full-all-a | Nearly every installable mod (variants) |
| random-11, -22, -33, -44 | That many mods picked at random |
| German | A translated game language |

| Run | Result |
|---|---|
| 3 (7 Dec 02:45) | none-on 8/8, none-off 8/8, half-1 7/8, user 5/8, half-2 4/8, all-a 0/8, all-b 0/8, full-all-a 0/8, random-11 1/8, random-22 0/8, random-33 0/8, random-44 0/8; German fine. In all: 33 pass, 28 too slow, 22 crashes |
| Between | After the CLEO+ fix: random-22 2/2, German 2/2, half-1 8/8 |
| 4 (7 Dec 07:34) | After the fixes run 3 found (archive layout, CLEO+ with the CLEO mods, SkyGfx's render lists): 52 pass, 44 too slow, 2 crashes. The light sets pass (none 8/8, random-22 8/8, half-1 7/8, random-33 7/8); the heavy sets ran at 0.2–1.1 fps on 8 GB, too slow for the wanted level to go up, with no crash |
| After run 4 | random-33 10/10, half-1 7/8 |
| Pairs (7 Dec) | HD Skins with Open SA 3/4, with re:LIT 3/4, Project 2DFX with Open SA 4/4 (the misses: timing); the reference set with HD Skins 0/2, too slow, no crash |

Since Build 151 the game is built once with every carried plugin's changes,
so a set of mods is only a different `dist/packs`: no build per set.

## Mod scenes

Every mod in the catalogue (`catalog/mods/*.json`) gets a scene of its own: a
save, a place, an hour, a weather, a camera, scripted input and the people or
cars it needs, chosen from the mod's own files (readme, ini, map files, its
CLEO scripts read) so that what the mod does is in frame. The scene's
screenshots, heartbeats and peeks are then read for that one thing. A mod
whose scene shows it working is marked Ready in the catalogue (its status
line removed).

**Arms.** Where the proof is "it looks different with the mod", the scene
runs twice: arm A with the mod, arm B without it, with the same slot, place,
hour, weather, camera, input and people. Arm B comes from one of:

- **A copy of the installed mods without the plugin.** For plugins and CLEO
  mods, a copy of `dist/packs` without that mod's plugin files. The game build
  is the same (build once), so nothing is compiled.
- **A build without the mod.** For mods merged into the game's archives or
  data files: the reference set built again minus those mods. Mods that
  replace the same files are dropped in separate builds (Animation Fix and
  Melee Overhaul both replace the fighting animations).
- **A build of its own.** For mods that can't be on with others: Revamped
  Vehicles without 90s Atmosphere, LocalDent without VehDeform and Dynamic
  Glass, Dynamic Glass without BulletWorks, Lively Vehicle Physics, VehDeform
  and LocalDent, SkyGfx Extended with V Vegetation Mix in SkyGfx's place. Its
  arm B is that build's mods without the plugin, or the reference set.

The game has no random seed, so random people and traffic still differ
between arms. Some mods need only arm A (the stock game can't do it at all:
a fan that turns, a gang member riding a car's bed); motion is then measured
as changed pixels between shots in a crop against a control area.

**Verdicts.**

| Verdict | Means |
|---|---|
| WORKS | The shots or the log show the mod doing what it's for, which the stock game can't. Judged by eye where no B arm was run (said so); an A/B makes it airtight |
| NOT SHOWN | The proof wasn't seen: the scene or the harness kept it out of frame. Not a failure: the scene is fixed and run again |
| BROKEN | The mod was seen doing the wrong thing ("suspect" until traced) |
| NEEDS LISTEN | A sound mod that ran as designed: only listening can judge it |

A run itself is checked before its shots are read: no teleport, no shots, a
`FATAL`, a crash report, a message box or the mod not installed make it a
problem run.

**Rounds.** All on 12 December.

| Round | Harness | Scenes | WORKS | NOT SHOWN | BROKEN | NEEDS LISTEN | What it led to |
|---|---|---|---|---|---|---|---|
| 1 | Before Build 198's fixes: shots timed in frames | 37 (plus Car Wash and UFO Photos, which crashed: the first in the harness's peek past a null pointer, the second later traced to Lively Vehicle Physics) | 8 | 27 | 0 | 2 | The ground search failed away from where the save starts; the test car drove itself; shots timed in frames missed; a 10 s stall at the LSPD. Fixed in Build 198. Running the player's installed game the same way found its saves crashing as they loaded (a newer Project 2DFX release; fixed in Build 197) |
| 2 | Build 198's: ground found, the car the player's, play starting once settled, shots by seconds | 38 (one crashed: Wind Farm, traced to Lively Vehicle Physics) | 12 | 24 | 0 | 2 | 13 mods Ready (Build 199). Still: the LSPD stall, roofs taken for ground, no people to act on |
| Own builds | As round 2 | 3 (VE-001, VE-005, VE-006) | | | | | Each ran in its own build, no crash; judged in round 4 |
| 3 | Build 200's: people made on cue, interiors, the ground's choice, settling on the streaming queue | 27 | 13 | 14 | 0 | 0 | By then 22 of 39 mods WORK; 38 of 64 catalogue mods Ready (Build 202) |
| 4 | A/B arms; three own builds | 17 scenes, 32 arms (no crash) | 6 | 10 | 1 (VehDeform: the dent undoes itself 2.4 s later) | 0 | 26 of the 39 WORK, plus Revamped Vehicles and LocalDent; 46 of 63 Ready (Build 206). Found the stock fire at ~1 fps without Combat FX (fixed in Build 206) |
| 5 | The working tree after Build 206: the game's clock; people's health, explosions, a following camera, counts near a point, a second teleport, vehicle tracking, fighting styles | 15 scenes, 38 arms (three runs an arm for Melee Overhaul), plus SkyGfx Extended alone; no crash | 7 | 5 | 1 (Ragdoll Bullet Physics: deaths and blasts look the same without it) | 0 | VehDeform WORKS once the car is drawn 50+ frames before the crash (its own first check undoes earlier dents, on Windows too); 53 of 63 Ready (Build 207). Found Gang Rider's scene at ~8 fps |

The two sound mods (Vehicle Sound Revamped, Rain Audio Fix) still need a
listen.

## Feature checks

Each fix or feature that the harness can measure was measured before it
shipped:

| Build | Check | Result |
|---|---|---|
| 161 | Quitting (Cmd+Q) from Grove Street with the full set | Clean exit, twice |
| 164 | Visual FX Quality's ULTRA by `SA_ULTRA`, six starts in a home of their own | ULTRA chosen when an HD texture mod comes in, gone (Very High) when it goes, a lower choice kept |
| 181 | Pale cutscene characters, by a per-draw state log | Cause found in the HD cutscene cars' texture stage left on; fixed |
| 184 | Streaming budget (temporary diagnostics) | With the old 2–4 GB budget streaming reached 1,513 MB and the guest heap ran out; capped at 1,280 MB, the opening cutscene and saves 2 and 6 pass |
| 186 | Heat haze: frame-to-frame change on an LV street | 11.0 → 2.1 |
| 187 | Buildings popping (`SA_TEST_IPL`, Grove Street) | Buildings within 150 m with their model made: 109–179, changing each second, against 317 expected, with Project 2DFX's IDE draw distances; 345 steady with them set to 0 |
| 187 | Rain puts fires out (`SA_TEST_FIRE`) | The same fire: 31 s dry, 14 s in heavy rain |
| 190 | Title-bar double-clicks (`SA_TEST_TITLE_CLICKS=L,L,R,C,H,L`) | Filled → 1260 × 773 → filled → unchanged three times → 1260 × 773 |
| 193 | Drops on the screen (`SA_TEST_BLOOD`, rain at Grove Street) | Water drops in rain with no flicker; red drops after each spurt (7.1 m away); none with both off |
| 199–200 | Lively Vehicle Physics' crash (Wind Farm scene, `SA_FAULT_LOG`) | With it 4 crashes in 7 runs, without it 0 in 4, without SkyGfx 1 in 4; with its breakable glass off 0 in 7 |
| 201 | Trees and buildings flickering under the Grove Street bridge (`SA_TEST_IPL`) | 284–308 of 443 drawn, changing each second; without Project 2DFX 328 steady; its draw-distance changer off 329; after the fix 326–327 |
| 204 | The Birds Update's birds with 3D Birds (`SA_TEST_PEEK` on the bird count) | 1–6 birds, winged, crossing the view at Verdant Meadows |
| 205 | SkyGfx Extended with V Vegetation Mix, a storm at Grove Street | No FATAL, the plugins' changes all the build's, trees solid |

## Launcher screenshots

The app is checked by pictures of its tabs, drawn by a test copy of
MacAndreas.app:

- Its own bundle identifier and defaults (download scan and automatic updates
  off), started with its own home folder (`CFFIXED_USER_HOME`), so the real
  app's settings, caches and builds are never read or written.
- Its version reads "Build TEST<n>" (n counting up with each rebuild), never a
  real-looking build number.
- Its binary is replaced by deleting it and copying the new one (copying over
  a signed binary gets it killed).
- Arguments (`app/launcher.mm`): `-SelectTab <n>`, `-ScrollTo <pt>`,
  `-ShotTo <file.png>` (the window drawn to a file, no Screen Recording
  needed), `-ShotAfter <s>`, `-ModSearch <text>`, `-SearchFilter <tag>`,
  `-ShowCompare <s>`, `-TestWidth <pt>`, `-TestMemoryGB <n>` (as a Mac with
  that much memory), `-TestZoom`, `-TestZoomRight`, `-TestZoomControl`
  (real title-bar double-clicks), `-MPList <n>`, `-MPSelectFirst 1`,
  `-GameApp <path>` (a stand-in game, its stamp signed with the test home's
  own key).
- Stand-in files in the test home check the tidying code (old caches, kept
  builds, held GitHub releases) without touching the real ones.

## Rules every test follows

1. **One game or compile at a time.** A test waits while any game (the
   player's too), build step or `ninja` runs, and never stops the player's
   game. Two `ninja` runs in `out/` at once are never allowed.
2. **The player's settings are put back.** The development game reads the
   same user files folder as the player's game (`~/Documents/MacAndreas`).
   The game's settings file and `MacAndreas.ini` are copied before every run
   and put back after it, failed runs included.
3. **The player's caches are never written.** Tests use their own copy of the
   download cache (`MACANDREAS_PACKS_CACHE`), the development checkout's
   `out/` and `dist/`, never the installed app's build folder. No test plugin
   goes in the real Mods folder (the learning step reads it). A copied build
   folder can't be used (CMake's absolute paths write back into the
   original).
4. **The player's game is never changed.** The installed SA.app and
   MacAndreas.app are not rebuilt, replaced or reconfigured by tests.
5. **A quiet Mac for frame rates.** No compile, translation (MADLAD-400 takes
   several GB), archive unpacking or other heavy app; the load average is
   checked between runs; arms alternate.
6. **Unattended runs** use `SA_BACKGROUND=1`, a window, and always an
   `SA_SHOT_DIR` (screenshots once landed in the repository's root). If an
   edit or a build fails, the test isn't run. A script is never edited while
   it runs (bash reads it as it goes).

## Combinations tested

### Mod sets

| Set | What's in it | Used for |
|---|---|---|
| No mods | Nothing but what MacAndreas installs by default | Baselines |
| none-on, none-off | No mods; the default patches (SilentPatch, FramerateVigilante) on or off | The mod-set matrix |
| The reference set | The mods the maintainer plays with, as the installed app's choice. It grew: Open SA, re:LIT and 31 plugins (5 Dec); 38 mods (8 Dec); 64 switched on (12 Dec, with RoSA, Proper Fixes, Open SA, re:LIT, SkyGfx, HD Skins, Project 2DFX) | Frame rates, saves, mod scenes |
| Reference + RoSA, + RoSA + Proper Fixes | 8–9 Dec, before both joined the set | Their cost |
| RoSA alone | 8 Dec | Its cost alone |
| half-1, half-2, all-a, all-b, full-all-a, random-11/22/33/44, German | See [the mod-set matrix](#the-mod-set-matrix) | Crashes and memory with many mods |
| Pairs | HD Skins with Open SA or re:LIT; Project 2DFX with Open SA | Lifting the app's earlier hold on them |
| Every pack on | 10 Dec | Found a Metal pipeline fault with SkyGfx (fixed, Build 184) |
| The reference set minus merged mods | Without Animation Fix, Project Immerse-Yourself and 3D Weapons; without Melee Overhaul | Mod scenes' B arms |
| Installed mods minus one plugin | Same build, one plugin's files out | Mod scenes' B arms |
| Builds of their own | Revamped Vehicles (with ModelExtras) without 90s Atmosphere; LocalDent without VehDeform and Dynamic Glass; Dynamic Glass without BulletWorks, Lively, VehDeform and LocalDent; SkyGfx Extended with V Vegetation Mix; SkyGfx Extended alone | Mods that can't be on with others |
| Halving a crashing set | e.g. HD Skins + Project Immerse-Yourself (an archive-layout bug); Lively with and without SkyGfx and its glass | Finding a crash's cause |

### Mods that can't be on together

From the catalogue (`without`, `needs`) and the install recipes:

| Mod | Not with | Needs |
|---|---|---|
| VE-001 Revamped Vehicles Project | VE-002 90s Atmosphere Vehicle Pack | VehFuncs (ModelExtras comes with it) |
| VE-005 LocalDent | VE-003 VehDeform (crashes in a car), VE-006 Dynamic Glass | |
| VE-006 Dynamic Glass Shattering | CE-001 BulletWorks, VE-004 Lively Vehicle Physics (it switches itself off beside them), VE-005 LocalDent, VE-003 VehDeform | |
| VT-010 SkyGfx Extended | (the only SkyGfx from Build 207; before it, one or the other with aap's SkyGfx) | |
| QL-008 Proper Fixes | | RoSA, SkyGfx Extended |
| WO-009 V Vegetation Mix | | SkyGfx Extended, Proper Fixes |
| WO-004 Santa Maria Pier Extended | | Proper Fixes, CLEO, CLEO+ |
| VE-002 90s Atmosphere Vehicle Pack | | VehFuncs |
| NP-003 Animation Fix, NP-006 Melee Overhaul | Both replace the fighting animations: with both on, Melee Overhaul's are used | |
| VE-004 Lively Vehicle Physics | Its breakable glass is kept off (it crashed beside SkyGfx's vehicle pipeline) | |

### Saves, places, hours and weathers

| Place | Point (teleport) | Hour, weather | Used for |
|---|---|---|---|
| LSPD plaza (Pershing Square) | `1540,-1675,-200,270` (on the ground, heading 270), save 8 | Noon, weather 0 | The standard frame-rate scene; profiles |
| Pershing Square | `1479,-1675,14` | 13 h | The first benchmark (29 Nov) |
| Outside the LSPD | `1576,-1693` | | The heavy-vertex spot (6 Dec) |
| Grove Street | `2495,-1668,13.4`, heading -90 | Noon; 21 h; 23 h; rain, storm | Saves; many mod scenes; the fire; lamps; drops; SkyGfx Extended |
| Under the Grove Street bridge | `2495,-1668` | | Buildings popping and flickering |
| Verdant Meadows airstrip | `380,2500` (slots 6, 8) | Noon | Cars on the runway, birds |
| Wind farm | `60,700,75` | 14 h, weather 13 | Wind Farm, Lively's crash |
| Las Venturas street | `2040,1520` | 13 h, weather 11 | Heat haze |
| SF Doherty, the LV Strip, Grove Street, the plaza | | Night | RoSA and Proper Fixes |
| LS, Montgomery, the desert, Chiliad, the LV Strip, SF | | 0–2 h (a game minute a second) | NightSky |
| Interiors | CJ's house (area 3), Ammu-Nation (area 1), the Lil' Probe Inn (area 18) | | Sleep to Save, 3D Weapons, UFO Photos |
| Others, one mod each | A ladder at Easter Bay Chemicals, the Market Ammu-Nation doors, the Ganton gym, the Pig Pen, the Santa Maria pier (20 h), a Flint dirt track, Close Shops' spots (22:30), the desert by the Big Ear | As the mod needs | Mod scenes |

`SA_TEST_SWEEP` (every weather at every hour) exists, but no sweep's results
have been kept yet.

### Cameras, rendering and the CPU model

| Dimension | Values tested |
|---|---|
| Camera | The player's; held (`SA_TEST_CAMERA`); following the car (`SA_TEST_CAMERA_FOLLOW`); HUD on or off; the photo camera |
| Render scale | 100%, 75%, 50% measured (the app offers 100, 85, 75, 67, 50%) |
| Antialiasing | Off (`SA_MSAA=0`: every A/B frame-rate run); the game's own setting (RoSA runs, saves, mod scenes); 4× (the early measurements) |
| VSYNC | As the game's setting; the early baseline and the 50% render-scale run were held at 60 by it |
| x87 | The exact path (before Build 196, or `SA_X87_SINGLE=0` now); host doubles at PC=24 (196); host floats (198). A measurement-only build with the FPU left at double precision (as Direct3D's FPU_PRESERVE leaves it: not exact for the game, never shipped) measured the headroom |
| Shadows | The game's sizes and blur (`SA_SHADOW_SHARP=0`) against MacAndreas's |
| Runtime and binary | Old and new SwARc libraries with the same game; old and new game binaries |

## Frame rates

### How they're measured

**The standard scene.** Save 8, teleported to the LSPD plaza
(`1540,-1675`, on the ground, heading 270), noon, weather 0, no input: the
player stands. Antialiasing off, render scale 100%, the window at
3360 × 1976, the reference set. `SA_GFX_STATS=1` prints the frame rate each
second; the run is stopped 220 s after launch, and the samples after the
teleport are kept, the first three dropped (about 90 of them). Each run gives the median, the
mean and the slowest tenth (the 10th percentile).

**A/B runs.** The two arms alternate (B, A, B, A …), three to six rounds,
with the same binary and an environment switch where there is one, else the
old and new libraries or binaries. The load average is checked between runs.

**Profiles.** `sample` on the game 60 s after the teleport (10 s; later
30 s at 10 ms intervals, which disturbs it less). `sample` slows the game a
lot (no mods: 60 → ~10 fps while sampled), so only shares within one profile
are compared, never times.

### Read with care

- **The reference set grew.** 31 plugins with Open SA and re:LIT on 5 Dec,
  38 mods on 8 Dec, 64 on 12 Dec (RoSA and Proper Fixes among them). The plaza
  had ~1,900 draws a frame on 8 Dec and ~2,800 on 10 Dec. So 34 fps on
  9 Dec and 27 fps on 12 Dec aren't comparable: only arms of the same A/B
  are.
- **Antialiasing.** A/B runs have it off; the RoSA and Proper Fixes runs, the
  saves and the mod scenes use the game's setting.
- **A busy Mac** (a compile, a translation, the system's photo analysis)
  can halve the numbers or worse: rows marked busy don't compare with
  anything.
- **Single runs are noisy**: several fps between runs of the same build
  (Build 176's rounds: 23 to 34 fps for one arm as the load average moved).
  The first samples after a teleport may still be loading; at the LSPD the place
  can stall for seconds as it streams in, which drags a run's slowest tenth
  to ~1 fps.
- **Frame rates by weather and hour** taken before 1 Dec had the stack checks
  on and aren't valid; none are kept.

### Now

| Scene | Build 206 | Before |
|---|---|---|
| The standard scene, the reference set (64 mods) | median 26.9 fps (of five rounds' medians; means 23.6) | 19.1 (Build 205; means 19.2) |
| The stock fire, 6 m away, without Combat FX | 18–28 fps | 2.9–4.0 |

The aim is a game that could run at 120 fps, played capped at 60.

### The game with no mods

| Date | Build | Scene, settings | fps | Notes |
|---|---|---|---|---|
| 25–26 Nov | early | In the game, uncapped | ~26 | GPU 23–29 ms a frame even in the pause menu |
| 26 Nov | early | The same, the fixed-function shader specialised per state | ~34 | GPU 25 → 6 ms; now CPU-bound |
| 29 Nov | early | Pershing Square, 13 h, VSYNC on | ~44 (frames 14–20 ms); ~52 uncapped | Indoors and in the crowd |
| 6 Dec | before 151 | Plaza, standing, 4× MSAA | 46.8 | Static vertices kept on the GPU |
| 6 Dec | before 151 | The same with Project 2DFX alone | 33.8 | +1,000 draws a frame |
| 7 Dec | 154–155 | Plaza | 44.8 | 1.55 MB of vertices a frame |
| 7–8 Dec | 156–159 | No mods, while a MADLAD-400 translation ran | ~13 (from ~57) | Swapping; the set with mods didn't even open its window |

For the standard scene without mods at three render scales, see
[Render scale](#render-scale-build-162).

### The standard scene with the reference set, build by build

Antialiasing off, 100%, unless said.

| Date | Build | Run | Median | Mean | Slowest tenth | What changed |
|---|---|---|---|---|---|---|
| 6 Dec | before 151 | Outside the LSPD (`1576,-1693`), one run | <1 | | | 140–190 MB of vertices a frame |
| 7 Dec | before 155 | Plaza | 0.3 | | | 241 MB of vertices a frame, ~1,770 draws |
| 7 Dec | before 155 | Plaza | 0.4 | | | Vertices down to 4.1 MB a frame (streams kept): memory-bound now |
| 7 Dec | 155 | Plaza | ~30 | | | GPU buffers shrink after a burst (was 0.3–1) |
| 8 Dec | 162 | One run | 21 | | | |
| 8 Dec | 167 | Game collision, new COM registry | | 29.8 | min 22.3 | Means of ~91 samples |
| 8 Dec | 167 | Native collision step, old COM | | 30.6 | min 26.4 | |
| 8 Dec | 167 | Both new | | 32.2 | min 27.5 | Each worth ~5–8% |
| 8 Dec | 169 | Collision checks off / Build 167 / Build 169 | 31.0 / 32.3 / 32.9 | | | The line test natively (~+2%, near the noise) |
| 8 Dec | 170 | Before / after | 33.0 / 34.2 | 32.3 / 34.0 | 29.0 / 32.1 | COM lookups cheaper |
| 8 Dec | dev | Matrix multiply native / not | 33.2 / 33.4 | | | No gain seen (later shown to be noise; shipped in 177) |
| 9 Dec 03:08–03:27 | 176 | Runtime A/B, 3 rounds, new / old (load average 2–6) | 23.1 / 22.0, 26.2 / 26.9, 34.0 / 30.6 | 22.3 / 21.0, 24.1 / 25.7, 32.6 / 29.8 | 16.7 / 17.7, 18.9 / 21.4, 30.5 / 26.7 | COM cache, `final` classes, uniforms rebuilt only where changed. The quiet round: +11% |
| 9 Dec 04:58–05:16 | 176 | 3 more rounds, new / old (load ~2) | 36.3 / 28.0, 29.3 / 27.1, 28.6 / 29.7 | 33.9 / 28.0, 28.4 / 25.7, 28.2 / 29.4 | 28.9 / 25.2, 25.6 / 22.0, 25.5 / 27.3 | The same arms |
| 9 Dec 14:42 | 177 | One run | 35.3 | 33.6 | 32.1 | Matrix multiply and the shadows' edge toggle native |
| 10 Dec | 185 | Rounds on a busy Mac | 16–20 | | | ~2,800 draws a frame; too noisy for the A/B |
| 12 Dec | before 196 | FPU left at double precision (measurement only, not exact) / as shipped, 3 rounds | 21.2 / 16.6, 19.2 / 15.9, 19.1 / 18.8 | | | The x87 emulation's share: the headroom |
| 12 Dec | 196 | x87 host doubles at PC=24 on / off (`SA_X87_DOUBLE24=0`), 5 rounds | 20.1 / 14.6, 18.8 / 16.7, 18.2 / 17.5, 19.1 / 17.6, 21.1 / 19.2 (19.5 / 17.1) | | 17.4 / 14.9 | +14%; slowest tenth +17% |
| 12 Dec | 198 | Host floats / the exact path (`SA_X87_SINGLE=0`), 2 rounds | 21.4 / 17.7, 22.6 / 17.0 | | 17.8 / 0.9, 20.4 / 12.2 | +27% over Build 195; ~+5–11% over 196's doubles |
| 12 Dec | 206 | New / Build 205's binary and libraries, 5 rounds | 26.9 / 17.4, 26.9 / 19.1, 25.7 / 23.3, 26.9 / 16.6, 24.4 / 22.6 | 23.6 / 19.2 (all rounds) | | `fpatan` and `CvtFloat` faster, one thread-local, tighter vertex and index copies. New won every round |

### Render scale (Build 162)

The standard scene, antialiasing off:

| Mods | 100% | 75% | 50% |
|---|---|---|---|
| None | 48 | 52 | 58 (VSYNC's 60 cap) |
| The reference set | 21 | | 27 |

So the heavy set was mostly CPU-bound (~1,900 draws a frame and the plugins'
work), which is why the work after this went into per-draw CPU cost.

### Heavy sets and HD texture packs

| Date | Build | Scene | Set | fps | Notes |
|---|---|---|---|---|---|
| 6 Dec | before 151 | Plaza | all-a (nearly every mod) | ~1 | 6.5 GB footprint on 8 GB, ~8 GB swap |
| 7 Dec | matrix run 3 | LSPD | The heavy sets | 0.1–0.5 | 75–336 MB of vertices a frame |
| 7 Dec | matrix run 4 | LSPD | The heavy sets | 0.2–1.1 | |
| 7 Dec | 156 | LSPD | all-b | 0.1 → 18 | Shader draws' vertices kept on the GPU (295 → 0 MB a frame) |
| 8 Dec | 173 | Plaza, noon, MSAA as set | RoSA alone (reduced textures) | 60 | GPU 554 MB in ~1,840 textures |
| 8 Dec | 173 | Plaza, noon, MSAA as set, one run each, 4.8 GB swap used by other apps | The 38-mod reference set | median 31.7, slowest tenth 26.6 | GPU 216 MB |
| 8 Dec | 173 | The same | + RoSA (reduced) | median 29.2, slowest tenth 24.4 | GPU 760 MB; peak memory ~0.9–1.3 GB |
| 8 Dec | 174 | Plaza (busy Mac: 5.5 GB swap) | + RoSA | 11–13 | Not comparable |
| 8 Dec | 174 | The same | + RoSA + Proper Fixes | 12–20 | Not comparable |
| 9 Dec | 175–176 | Plaza, quiet, MSAA as set, two runs each, alternating | Reference / + RoSA / + RoSA + Proper Fixes | 31 / 27–32 / 26–28 (medians) | Proper Fixes costs ~3–4 fps |

### Other scenes

| Date | Build | Scene | fps | Notes |
|---|---|---|---|---|
| 10 Dec | 186 | Grove Street, save 6, on foot, the reference set with Ragdoll Bullet Physics | ~16 with its 5 substeps, ~27 with 3 (shipped), 33 without it | |
| 12 Dec | 205 | Grove Street, storm, noon, the reference set with SkyGfx Extended and V Vegetation Mix | 50–52 | |
| 12 Dec | 206 | The stock fire 6 m ahead at Grove Street, 21 h, without Combat FX | 18–28 (was 2.9–4.0) | Its particles' draws copied a whole buffer each: 56–69 → 1.2–1.5 MB of vertices a frame |
| 12 Dec | mod scenes, round 4 | The same fire, arm B | 0.4–1.7 | 63.8 MB of shader-path vertices, ~4,300 draws a frame; with Combat FX 0 MB |
| 12 Dec | mod scenes, round 1 | All scenes | 20–60 | From the heartbeats |
| 12 Dec | mod scenes, round 2 | AnimatedAC's roof in Angel Pine | ~5 | 84, then 53 frames in 10 s |

**Mod scenes, round 4: frames between the 10 s and 20 s heartbeats**
(divide by 10 for frames a second). Arms ran at different speeds, mostly not
because of the mod (traffic, people, a crash that went differently); round 5
counts the game's clock to make that not matter.

| Scene | A (with) | B (without) |
|---|---|---|
| CE-002 Combat FX Upgrade (the fire) | 251 | 18 |
| VE-003 VehDeform | 152 | 107 |
| NP-006 Melee Overhaul | 308 | 212 |
| NP-009 Busy Pedestrians | 156 | 326 |
| VE-005 LocalDent | 207 | 123 |
| GR-005 Gang Rider | 59 | (one arm) |
| NP-010 Dirt Roads | 105 | 79 |

### What the profiles found

- 29 Nov, no mods: game logic 37%, the scene 20%, mirrors 8%, shadows 6%.
- 8 Dec (before Build 167), the reference set against none (main thread):
  collision 3.7% → 14.6%, the world's processing 10% → 25%, rendering
  9% → 25%, Direct3D draws in the runtime 6.5% → 17%.
- Build 175: 63% lifted game code, 37% the runtime (Metal and the driver 7%,
  the GPU layer 5%, COM lookups ~5.5%, memory copies 4%).
- 12 Dec: x87 emulation was 32–37% of the game thread, which led to Builds
  196 and 198. Build 205: Lively Vehicle Physics' `atan2` (`fpatan`) 5.2%,
  `CvtFloat` 1.9%, which led to Build 206.

## Running the tests

### SwARc's unit tests

Tools: `brew install cmake ninja sdl3 freetype fontconfig llvm@22 glslang spirv-cross pkg-config ffmpeg`.

```sh
# SwARc at the pin with MacAndreas's patch (as scripts/build.sh and CI fetch it)
git clone https://github.com/JTM-rootstorm/SwARc swarc
git -C swarc checkout "$(cut -d' ' -f2 swarc.pin)"
git -C swarc apply ../patches/swarc.patch

cd swarc
cmake --preset release
ninja -C out/build/release                       # everything, the tests included
ctest --test-dir out/build/release --output-on-failure

ctest --test-dir out/build/release -R '^x87_fast'      # the x87 fast paths and the 29 planted bugs
out/build/release/tests/x86/x87_fast_test 8000000      # more cases (a seed may follow)
```

### The development game

`scripts/build.sh` (and the app's Recompile) also puts the built SA.app in
Applications, over the player's: for tests, build in the checkout with these
steps instead.

```sh
GAME=/path/to/your/SA                  # your copy's folder
scripts/lift.sh "$GAME"                # translate your .exe (once, and after manifest changes)
MACANDREAS_PACKS_CACHE=/path/to/test-cache \
MACANDREAS_PACKS_OFF="" MACANDREAS_PACKS_ON="osa,skygfx,..." \
  scripts/make-packs.sh "$GAME"        # the mods of the set to test, into dist/packs
scripts/asi-learn.sh "$GAME"           # the plugins' changes learnt, the game built with them
ninja -C out -j8 game                  # or the build alone
```

Give `make-packs.sh` the set to test: without `MACANDREAS_PACKS_ON` and
`_OFF` it builds the defaults, not your set. Point `MACANDREAS_PACKS_CACHE` at
a copy of the download cache, never your own.

### An in-game run

Back up your settings first (rule 2), then:

```sh
G=/path/to/your/SA
SA_BACKGROUND=1 SA_FULLSCREEN=window SA_GFX_STATS=1 \
SA_PACKS_DIR=$PWD/dist/packs SA_HD_DIR=$PWD/dist/hd \
SA_TEST_LOAD=8 SA_TEST_TELEPORT="1540,-1675,-200,270" SA_TEST_HOUR=12 SA_TEST_WEATHER=0 \
SA_TEST_INPUT=/path/to/input.txt SA_TEST_INPUT_WAIT=1 SA_TEST_QUIT=60 \
SA_SHOT_SECONDS="5-55/10" SA_SHOT_DIR=/tmp/shots \
  out/game --game-dir "$G" > run.log 2>&1
grep -E '^game: test|gfx stats|FATAL|MessageBox|this build' run.log
```

That's the standard scene with shots every 10 s. For a frame rate, add
`SA_MSAA=0`, drop the input (an empty file), run for 220 s
(`SA_TEST_QUIT` or a timeout) and take the median of the `gfx stats` samples
after the teleport, less the first three. For an A/B, alternate the arms in
the same way, with the switch from
[Check modes and A/B switches](#check-modes-and-ab-switches) in one of them.

`/usr/bin/timeout` strips `DYLD_*` variables (it's protected by the system):
to run an arm against other SwARc libraries, put
`env DYLD_LIBRARY_PATH=… out/game …` after `timeout`, not before it.
