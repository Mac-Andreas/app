# Acknowledgements

Credit goes to the respective owners of the game and of each tool and mod
below. MacAndreas uses your own legally owned copy and contains no part of the
game.

## The translation

- [SwARc / x86recomp](https://github.com/JTM-rootstorm/SwARc) by JTM-rootstorm
  (MIT): translates the game and reimplements Windows for macOS.
- [Liberty Pro Max](https://github.com/Awis13/liberty-pro-max) by Awis13
  (GPL-3.0): the approach MacAndreas follows.
- [Ghidra](https://github.com/NationalSecurityAgency/ghidra) by the NSA
  (Apache-2.0): maps the game's code for the translator.
- [plugin-sdk](https://github.com/DK22Pac/plugin-sdk) by DK22Pac and the reverse
  engineering community: addresses and names, used as reference.
- [Ultimate ASI Loader](https://github.com/ThirteenAG/Ultimate-ASI-Loader) by
  ThirteenAG (MIT): how plugins are loaded and started (InitializeASI), as the
  game does it on your Mac (src/asi.cpp).
- [bc7enc](https://github.com/richgel999/bc7enc_rdo) by Richard Geldreich, Jr.
  (MIT or public domain): compresses mods' uncompressed textures to BC7 on
  your Mac (tools/hd/bc7enc.cpp, its licence in tools/hd/LICENSE-bc7enc).

## Mods MacAndreas ships

- [SilentPatch](https://github.com/CookiePLMonster/SilentPatch) and
  [ExGangWars](https://github.com/CookiePLMonster/ExGangWars) by Silent (MIT).
- FramerateVigilante by [Junior_Djjr](https://github.com/JuniorDjjr) and
  ThirteenAG (MIT), built with plugin-sdk.
- [CLEO 5](https://github.com/cleolibrary/CLEO5) by the CLEO team (MIT) and
  [CLEO+](https://github.com/JuniorDjjr/CLEOPlus) by Junior_Djjr (MIT).
- [BloodStains](https://github.com/qhmedhazem/BloodStains) by Ahmed Hazem (MIT),
  with [safetyhook](https://github.com/cursey/safetyhook) (BSL-1.0) and
  [Zydis](https://github.com/zyantific/zydis) (MIT).
- [Project 2DFX](https://github.com/ThirteenAG/III.VC.SA.IV.Project2DFX) by
  ThirteenAG (GPL-3.0).
- [ModelVariations](https://github.com/ViperJohnGR/ModelVariations) by
  ViperJohnGR (GPL-3.0).
- [MixSets](https://github.com/JuniorDjjr/SA-MixSets),
  [PedFuncs](https://github.com/JuniorDjjr/PedFuncs),
  [VehFuncs](https://github.com/JuniorDjjr/VehFuncs) and
  [Real Traffic Fix](https://github.com/JuniorDjjr/real-traffic-fix) by
  Junior_Djjr (MIT), built from their source.
- [NightSky](https://github.com/xyranaut/NightSky-SA) (MIT), MacAndreas's own,
  built from its source. Its stars come from the Yale Bright Star Catalogue,
  5th revised edition (Hoffleit and Warren; public domain). Its planets
  follow E. M. Standish's approximate positions (JPL), and its moon and time
  Jean Meeus's *Astronomical Algorithms*. HD Sky's Milky Way is NASA's Deep
  Star Maps 2020 (NASA/Goddard Space Flight Center Scientific Visualization
  Studio, Ernie Wright; public domain), from the Gaia DR2 (ESA/Gaia/DPAC),
  Hipparcos-2 and Tycho-2 catalogues.
- [Enhanced Photo Camera](https://github.com/xyranaut/EnhancedPhotoCamera)
  (MIT), MacAndreas's own, built from its source.
- [RainFX](https://github.com/xyranaut/RainFX-SA) (MIT), MacAndreas's own, built
  from its source. Its idea comes from Rain Mods by TrushinVlad, updated by
  ArtemQa146.

## Used when you ask

- [SkyGfx](https://github.com/aap/skygfx) by aap.
- Open Downgrader by Ivan Potiienko ([xxanqw](https://github.com/xxanqw), MIT),
  whose patches downgrade other copies.

## Built with

[LLVM and clang](https://github.com/llvm/llvm-project),
[Zydis](https://github.com/zyantific/zydis), [SDL 3](https://github.com/libsdl-org/SDL),
[glslang](https://github.com/KhronosGroup/glslang),
[SPIRV-Cross](https://github.com/KhronosGroup/SPIRV-Cross),
[FFmpeg](https://github.com/FFmpeg/FFmpeg),
[FidelityFX Super Resolution 1](https://github.com/GPUOpen-Effects/FidelityFX-FSR)
(AMD, MIT), [FreeType](https://github.com/freetype/freetype),
[Fontconfig](https://gitlab.freedesktop.org/fontconfig/fontconfig),
[xwin](https://github.com/Jake-Shadle/xwin), [CMake](https://github.com/Kitware/CMake),
[Ninja](https://github.com/ninja-build/ninja), [xdelta](https://github.com/jmacd/xdelta),
[The Unarchiver](https://github.com/MacPaw/XADMaster), [7-Zip](https://github.com/ip7z/7zip)
and [Homebrew](https://github.com/Homebrew/brew), each under its own licence.

The app's About tab lists them all, with their licences and repositories; what
MacAndreas may ship, and on what terms, is in
[`packaging/PERMISSIONS.md`](packaging/PERMISSIONS.md).
