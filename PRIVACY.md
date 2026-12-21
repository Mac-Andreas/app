# Privacy: MacAndreas's anonymous usage stats

MacAndreas can send anonymous usage stats, so we can see what works on which
Macs and make it better. It sends them only if you say so.

## When it asks

The first time MacAndreas opens, it asks once: **Share** or **Don't Share**.
Nothing is kept or sent before you answer, and nothing is sent if you choose
Don't Share. You can change your answer at any time in **App Settings →
Privacy → Share Anonymous Usage Stats**.

## What is sent

Only if you chose Share:

- **When MacAndreas opens:** its version and build number, your macOS version,
  your Mac's chip (for example "Apple M1"), how many CPU cores (performance
  and efficiency) and GPU cores it has, its unified memory in GB and the
  language MacAndreas is shown in.
- **When a Recompile or Install Mods ends:** whether it finished, failed or was
  stopped, the name of the step it failed in, how long it took, which kind of
  recompile it was, and how many threads it used.
- **The game's performance:** for each time you play, how long the game ran
  and was played, the frames a second (their average, median, slowest tenth,
  slowest 1% and 0.1%, lowest and highest, counted a second at a time), the
  resolution, render scale, antialiasing, VSYNC and the graphics settings
  (SkyGfx's, the upscaling's, MacAndreas's own graphics mods), and whether the
  game quit normally or crashed. The game writes this to
  `~/Library/Application Support/MacAndreas/sessions/`; the next time
  MacAndreas opens it keeps the run for its Log tab (`runs.json` beside it,
  which never leaves your Mac), sends it only if sharing was on while you
  played, then deletes the file.
- **The mods switched on:** the catalogue's mod ids (like `VT-010`), the
  names of the mods that come with MacAndreas, and the names of your own mods
  switched on in Your Mods (each folder's or archive's name, as you have it,
  and the loader it needs), so the site can show which ones players use most.
  On the site a rude word in a name is partly starred. Rename a mod's folder
  before you install it if its name says something about you.
- **A summary of each day (Lens):** how many times MacAndreas was opened, how
  long each tab was shown, which buttons were pressed and which settings were
  changed, by the names they have in MacAndreas's code (for example `play`,
  `NoPackSkyGfxExt`), and how many times.
- **Steps reached, once each:** first launch, a game chosen, the game built,
  the game played.

A random install id (a UUID made on your Mac when you turn sharing on) ties
your Mac's events together. It isn't linked to you, your Apple account or
your Mac's serial number.

## What is never sent

Your name, your Mac's name, your files or their paths, your game folder,
anything you type (searches, nicknames, server addresses), your choices in
settings other than the graphics settings above, your saves, or your Mac's IP
address (see below).

## When and how it is sent

Events wait in a queue file on your Mac
(`~/Library/Application Support/MacAndreas/usage-stats.json`, with the day's
summary in `usage-day.json`). MacAndreas sends them in the background, in
small batches, when it opens and every few minutes while it's open, over
HTTPS to an endpoint on Supabase (the hosting MacAndreas's stats use). If it
can't reach it, it tries again later. Sending never slows MacAndreas down.

Test copies and development builds of MacAndreas never send anything.

## Your IP address

Like any connection on the internet, the hosting provider (Supabase) sees
the IP address your Mac connects from while it delivers a batch, and may keep
it for a short time in its own request logs. MacAndreas's stats don't store
it: only the fields above are saved.

## Turning it off

Turn off **App Settings → Privacy → Share Anonymous Usage Stats**. MacAndreas
then deletes what it hadn't sent yet (the queue and the day's summary; the
game's session files stay for the Log tab and are never sent), asks the stats to delete everything sent under your
install id (again at each launch until it's done, if your Mac is offline),
and forgets the install id. If you turn it on again later, it starts with a
new install id: your Mac is never listed twice.

## How long it is kept

Events are deleted after 180 days.

## What is public

Everyone's totals (never single events or install ids) are public on the
MacAndreas website's Analytics: <https://mac-andreas.github.io/#analytics-app>.

From Build 231, the website's Builds tab also lists the latest Recompiles that
finished, one by one: the chip, the memory, the day (not the hour), how long
it took, which kind of Recompile and MacAndreas's build. Not whose Mac: no
install id and no code. Recompiles made with earlier builds are only in the
totals.

For each chip (and each chip with its memory), the website also shows the day
of the last game session played on it, not the hour, and the MacAndreas
version that made that game. Not whose Mac, and never in a Mac's own row.

Each Mac that shares is also listed there on its own, under a short code:
`MA-` and six letters or digits, made one way from its install id (the code
can't be turned back into the install id). A Mac's row shows its chip, its
CPU and GPU cores, memory, macOS version and MacAndreas version, and its own totals: games played,
their frame rates, how its sessions ended and how long its Recompiles took.
Never its language, its mods, its Lens summary or its single events. **App
Settings → Privacy → Your Mac on the Benchmarks** shows your Mac's code, and
Show opens the website at it.
