# How MacAndreas got faster

Each version that made the game faster has a page here: what was slow, what changed and the figures before and after.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="charts/gains-dark.svg">
  <img src="charts/gains-light.svg" alt="Frames per second before and after each version, each in its own test" width="840">
</picture>

| Version | What it did | Date |
|---|---|---|
| [v1.11](v1.11.md) | Big mods stop filling the graphics memory | 7 December 2026 |
| [v1.12](v1.12.md) | Antialiasing becomes your choice | 7 December 2026 |
| [v1.13](v1.13.md) | Render Scale and quicker collision checks | 8 December 2026 |
| [v1.14](v1.14.md) | Less to prepare for each object | 9 December 2026 |
| [v1.20](v1.20.md) | Decimal maths on the Mac's own hardware | 12 December 2026 |
| [v1.21](v1.21.md) | Busy streets and fires | 12 December 2026 |
| [v2.1](v2.1.md) | Antialiasing and upscaling done properly | 19 December 2026 |
| [v2.2](v2.2.md) | A third less work for each frame | 19 December 2026 |
| [v2.3](v2.3.md) | Waiting without working | 20 December 2026 |
| [v2.4](v2.4.md) | High frame rates that play right | 20 December 2026 |

## Where it stands now

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="charts/now-dark.svg">
  <img src="charts/now-light.svg" alt="Version 2.4.1 average frames per second: no mods 143, HD texture mods 97, gameplay mods 90, every mod 30" width="840">
</picture>

With no mods or a light set, the game is ready for a 120 Hz screen. With every mod on it isn't yet and a police chase is the hardest part:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="charts/today-dark.svg">
  <img src="charts/today-light.svg" alt="Share of the main thread in a police chase: the game itself 47 percent, ragdoll physics 23, interiors 10, blood 9, scripts 6, everything else 5" width="840">
</picture>

## Why not just use more cores?

The game dates from a time when PCs had one core. Each step needs the result of the one before and mods plug into the same chain. In a police chase, about 89% of the work is on one core.

Work that is finished and no longer changes can move elsewhere. Graphics commands did in [version 2.2](v2.2.md).

**Performance or efficiency cores?** An M1 has four of each. Held to the efficiency cores, the same game runs at about a quarter of the speed, so the main thread belongs on a performance core. The efficiency cores suit helpers such as sound and preparing textures.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="charts/cores-dark.svg">
  <img src="charts/cores-light.svg" alt="No mods: 162 frames per second as macOS runs it, 42 on efficiency cores only" width="840">
</picture>

## How the figures are made

- **One Mac:** a MacBook Air M1 with 8 GB of memory. Newer Macs are faster.
- **The same play:** a script presses the same keys at the same moments or the game stands at the same busy place, the plaza in front of the police station.
- **Fair comparisons:** old and new versions take turns where the difference is small. Where heat would spoil the result, the pages count processor work instead of frames.
- **Don't compare pages with each other.** The mods, the picture size and the scene changed over time. Compare the two figures within one chart.

## What's next

1. A benchmark inside the game, so you can measure your own Mac and mods.
2. The four biggest costs in a police chase: ragdoll physics, collision checks while driving, the interiors mod and what is left of the blood mod.
3. Less memory on 8 GB Macs, for fewer stutters.
