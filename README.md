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

ASI plugins and CLEO mods are translated with the game: MacAndreas learns what
each plugin changes in the game's code and builds those changes in.
