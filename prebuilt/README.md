# Prebuilt open-licence mods

What MacAndreas.app carries that is built ahead of time, each under a licence
that lets MacAndreas ship it (see [`packaging/PERMISSIONS.md`](../packaging/PERMISSIONS.md)).
CI copies these into the app (`packaging/bundled-mods.txt`); on a player's Mac
they're translated with the game when it's built.

| File | What | Licence |
|---|---|---|
| `frameratevigilante-<commit>.asi` | FramerateVigilante (Junior_Djjr, ThirteenAG), built from its source (`scripts/build-fv.sh`) | MIT |
| `juniordjjr-<mod>-<version>-<commit>.zip` | SA-MixSets, PedFuncs, VehFuncs, Real Traffic Fix (Junior_Djjr), built from their sources (`scripts/build-juniordjjr.sh`, `packaging/juniordjjr.pin`), licences inside | MIT |
| `silentpatchsa-<version>.zip` | SilentPatch (Silent), its release as published | MIT |

Nothing here is the game's, or anyone's without such a licence.
