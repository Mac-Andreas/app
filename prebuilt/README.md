# Prebuilt open-licence mods

What MacAndreas.app carries that is built ahead of time, each under a licence
that lets MacAndreas ship it (see [`packaging/PERMISSIONS.md`](../packaging/PERMISSIONS.md)).
CI copies these into the app (`packaging/bundled-mods.txt`); on a player's Mac
they're translated with the game when it's built, as they are: the changes
MacAndreas learnt for them (`packaging/asi-learnt`) are for these very files.

| File | What | Licence |
|---|---|---|
| `highfpsfixes-<commit>.asi`, `.ini` | High FPS Fixes (sonochiwa), built from its source at `packaging/highfpsfixes.pin` (`scripts/build-hff.sh`), with MacAndreas's settings (`packaging/HighFpsFixes.ini`) | MIT |
| `bloodstains-<commit>.asi`, `.ini` | BloodStains (Ahmed Hazem), built from its source at `packaging/bloodstains.pin`, its painting made lighter (`scripts/build-bloodstains.sh`, `scripts/bloodstains-patch.py`) | MIT (with SafetyHook, BSL-1.0, and Zydis, MIT) |
| `nightsky-<commit>.asi`, `.ini`, `.txd` | NightSky (MacAndreas's own), built from its source at `packaging/nightsky.pin` (`scripts/build-nightsky.sh`); the `.txd` is HD Sky's Milky Way (NASA's Deep Star Maps 2020, public domain) and star | MIT; the Milky Way public domain |
| `photocamera-<commit>.asi`, `.ini` | Enhanced Photo Camera (MacAndreas's own), built from its source at `packaging/photocamera.pin` (`scripts/build-photocamera.sh`) | MIT |
| `birds3d-<commit>.asi`, `.ini` | 3D Birds (MacAndreas's own), built from its source at `packaging/birds3d.pin` (`scripts/build-birds3d.sh`) | MIT |
| `rainfx-<commit>.asi`, `.ini` | RainFX (MacAndreas's own), built from its source at `packaging/rainfx.pin` (`scripts/build-rainfx.sh`) | MIT |
| `juniordjjr-<mod>-<version>-<commit>.zip` | SA-MixSets, PedFuncs, VehFuncs, Real Traffic Fix, Wheel Detach (Junior_Djjr), built from their sources (`scripts/build-juniordjjr.sh`, `packaging/juniordjjr.pin`), licences inside | MIT |
| `modelextras-<version>-<commit>.zip` | ModelExtras (Grinch_, Caner Karaca, Ameer, KaiQ), built from its source (`scripts/build-modelextras.sh`, `packaging/modelextras.pin`), its light and plate textures and sounds, licences inside | MIT |
| `silentpatchsa-<version>.zip` | SilentPatch (Silent), its release as published | MIT |
| `github-gh2dfx-v4.4.zip` | Project 2DFX v4.4 (ThirteenAG), its release as published, held there (`packaging/held-mods.txt`); source: [ThirteenAG/III.VC.SA.IV.Project2DFX](https://github.com/ThirteenAG/III.VC.SA.IV.Project2DFX/tree/v4.4) | GPL-3.0 |

Nothing here is the game's, or anyone's without such a licence.
