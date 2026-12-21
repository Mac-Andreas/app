# Permissions

What MacAndreas uses from other people, all from GitHub, and on what terms.

**Mod authors:** create a pull request that updates this file, adding a row
with your name and your mod (and any limits). Your pull request marks the
permission as granted by you, the author, and approves your mod for
recompiling for the Mac and bundling with MacAndreas.

| Mod | Author | GitHub | Licence or permission | How MacAndreas uses it |
|---|---|---|---|---|
| SwARc | JTM-rootstorm | [JTM-rootstorm/SwARc](https://github.com/JTM-rootstorm/SwARc) | MIT | The translator and Mac runtime it builds with |
| Ghidra | the NSA | [NationalSecurityAgency/ghidra](https://github.com/NationalSecurityAgency/ghidra) | Apache-2.0 | Maps the game's code for the translator, on your Mac; never shipped |
| bc7enc | Richard Geldreich, Jr. | [richgel999/bc7enc_rdo](https://github.com/richgel999/bc7enc_rdo) | MIT or public domain | Its encoder is in tools/hd (one change, marked): compresses mods' uncompressed textures to BC7 on your Mac |
| FidelityFX Super Resolution 1 | AMD | [GPUOpen-Effects/FidelityFX-FSR](https://github.com/GPUOpen-Effects/FidelityFX-FSR) | MIT | Its upscaling shader, in the patch to SwARc: sharpens the picture up to your screen below 100% Render Scale |
| SilentPatch | Silent (CookiePLMonster) | [CookiePLMonster/SilentPatch](https://github.com/CookiePLMonster/SilentPatch) | MIT | Shipped, on by default |
| High FPS Fixes | sonochiwa (Rashid Mamarimov) | [sonochiwa/sa-high-fps-fixes](https://github.com/sonochiwa/sa-high-fps-fixes) | MIT | Shipped, built from source, on by default (its settings file is MacAndreas's) |
| plugin-sdk | DK22Pac | [DK22Pac/plugin-sdk](https://github.com/DK22Pac/plugin-sdk) | zlib | SA-MixSets, PedFuncs, VehFuncs and Real Traffic Fix are built with it |
| CLEO 5 | the CLEO team | [cleolibrary/CLEO5](https://github.com/cleolibrary/CLEO5) | MIT | Shipped, on by default |
| CLEO+ | Junior_Djjr | [JuniorDjjr/CLEOPlus](https://github.com/JuniorDjjr/CLEOPlus) | MIT | Shipped, on by default |
| SA-MixSets | Junior_Djjr (Valdir da Costa Júnior) | [JuniorDjjr/SA-MixSets](https://github.com/JuniorDjjr/SA-MixSets) | MIT | Shipped, built from source, off until you turn it on (its settings file is MacAndreas's: the repository has none) |
| PedFuncs | Junior_Djjr (Valdir da Costa Júnior) | [JuniorDjjr/PedFuncs](https://github.com/JuniorDjjr/PedFuncs) | MIT | Shipped, built from source, off until you turn it on |
| VehFuncs | Junior_Djjr (Valdir da Costa Júnior) | [JuniorDjjr/VehFuncs](https://github.com/JuniorDjjr/VehFuncs) | MIT | Shipped, built from source, off until you turn it on |
| Real Traffic Fix | Junior_Djjr (Valdir da Costa Júnior) | [JuniorDjjr/real-traffic-fix](https://github.com/JuniorDjjr/real-traffic-fix) | MIT | Shipped, built from source, off until you turn it on (its settings file is MacAndreas's: the repository has none) |
| Wheel Detach | Junior_Djjr (Valdir da Costa Júnior) | [JuniorDjjr/wheel-detach](https://github.com/JuniorDjjr/wheel-detach) | MIT | Shipped, built from source, off until you turn it on |
| ModelExtras | Grinch_, Caner Karaca, Ameer, KaiQ | [user-grinch/ModelExtras](https://github.com/user-grinch/ModelExtras) | MIT (Dear ImGui, nlohmann/json, AixLog: MIT; CIniReader: zlib) | Shipped, built from source, with Revamped Vehicles Project or on its own; its editor (Studio) left out |
| Project 2DFX | ThirteenAG | [ThirteenAG/III.VC.SA.IV.Project2DFX](https://github.com/ThirteenAG/III.VC.SA.IV.Project2DFX) | GPL-3.0 | Shipped, off until you turn it on |
| ModelVariations | ViperJohnGR | [ViperJohnGR/ModelVariations](https://github.com/ViperJohnGR/ModelVariations) | GPL-3.0 | Shipped, off until you turn it on |
| ExGangWars | Silent (CookiePLMonster) | [CookiePLMonster/ExGangWars](https://github.com/CookiePLMonster/ExGangWars) | MIT | Shipped, off until you turn it on |
| BloodStains | Ahmed Hazem | [qhmedhazem/BloodStains](https://github.com/qhmedhazem/BloodStains) | MIT (with safetyhook, BSL-1.0, and Zydis, MIT) | Shipped, on until you turn it off: built from its source (packaging/bloodstains.pin) with its painting made lighter (scripts/bloodstains-patch.py) |
| SkyGfx | aap | [aap/skygfx](https://github.com/aap/skygfx) | None stated | Never shipped: its release is downloaded with SkyGfx Extended, which uses its files (its own plugin isn't installed) |
| SkyGfx Extended | Junior_Djjr (Valdir da Costa Júnior), after aap's SkyGfx | [JuniorDjjr/skygfx](https://github.com/JuniorDjjr/skygfx) | None stated | Never shipped, built or not: built on your Mac from its source (packaging/skygfxext.pin) as your mods are installed (on unless you turn it off), with plugin-sdk's RenderWare headers; uses SkyGfx's release's files |
| Open Downgrader | Ivan Potiienko (xxanqw) | [xxanqw](https://github.com/xxanqw) (its repository: GitHub id 1152859475) | MIT | Its patches, downloaded when a copy is downgraded, never shipped |
