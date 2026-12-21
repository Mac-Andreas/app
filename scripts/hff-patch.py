#!/usr/bin/env python3
"""High FPS Fixes' source made ready for MacAndreas (scripts/build-hff.sh):

    scripts/hff-patch.py SRC_DIR

- its fixes go in as it loads, not from a thread of its own (nothing else is
  running yet, and the game would start without them);
- the functions it takes over go back through scripts/hff-gateways.cpp, not
  through code made at run time (MinHook's and its own);
- its limits in pool, cutscenes and some missions only set the game's limit:
  MacAndreas's own pacing keeps it (src/framerate.cpp), so the game's code
  isn't changed while it runs;
- SA_HFF_<key>=0 or 1 in the environment comes before the settings file (tests),
  SA_HFF_HANDLING=0 is its classicHandling (the app's switch).
Every change must be found exactly once, so another version of it says so.
"""
import pathlib
import sys

src = pathlib.Path(sys.argv[1]) / 'src'


def change(name, *pairs):
    p = src / name
    s = p.read_text().replace('\r\n', '\n')
    for old, new in pairs:
        if s.count(old) != 1:
            sys.exit(f'{name}: found {s.count(old)} times, not once: {old[:60]!r}')
        s = s.replace(old, new)
    p.write_text(s)


change('HighFpsFixes.cpp', ('''        if (HANDLE thread = CreateThread(nullptr, 0, Initialize, nullptr, 0,
                                         nullptr)) {
            CloseHandle(thread);
        }
''', '''        Initialize(nullptr);
'''))
change('core/patch.cpp', ('''namespace hff {

namespace {

enum class''', '''uint8_t* HffWayBack(uintptr_t at, size_t size);

namespace hff {

namespace {

enum class'''), ('''    auto* gateway = static_cast<uint8_t*>(VirtualAlloc(
        nullptr, size + 5, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE));
''', '''    auto* gateway = HffWayBack(address, size);
'''), ('''    std::memcpy(gateway, reinterpret_cast<const void*>(address), size);
    gateway[size] = 0xE9;
    const int32_t gatewayBack = static_cast<int32_t>(
        address + size - reinterpret_cast<uintptr_t>(gateway + size + 5));
    std::memcpy(gateway + size + 1, &gatewayBack, sizeof(gatewayBack));
''', ''), ('''        ReleasePatchRange(address);
        VirtualFree(gateway, 0, MEM_RELEASE);
        return false;
''', '''        ReleasePatchRange(address);
        return false;
'''), ('''        ReleasePatchRange(address);
        VirtualFree(gateway, 0, MEM_RELEASE);
        patch.gateway = nullptr;
    } else if''', '''        ReleasePatchRange(address);
        patch.gateway = nullptr;
    } else if'''), ('''        ReleasePatchRange(address);
        VirtualFree(gateway, 0, MEM_RELEASE);
        patch.gateway = nullptr;
        patch.installed = false;
''', '''        ReleasePatchRange(address);
        patch.gateway = nullptr;
        patch.installed = false;
'''), ('''        VirtualFree(patch.gateway, 0, MEM_RELEASE);
''', ''))
change('framerate/auto_limit.cpp', ('''    g_autoLimitTogglesGate = !FrameLimitHoldsGate()
                          && !MemoryMatches(kFrameLimiterGate, openGate);
''', '''    (void)openGate;
    g_autoLimitTogglesGate = false;
'''))
change('core/config.cpp', ('''bool ReadSetting(const char* section, const char* key, bool defaultValue) {
    RegisterConfigKey(section, key);
''', '''bool ReadSetting(const char* section, const char* key, bool defaultValue) {
    RegisterConfigKey(section, key);
    char asked[4]{};
    if (GetEnvironmentVariableA((std::string("SA_HFF_") + key).c_str(), asked, sizeof asked) == 1
        && (asked[0] == '0' || asked[0] == '1')) {
        return asked[0] == '1';
    }
'''))
change('core/fixes.cpp', ('''#include <atomic>
''', '''#include <windows.h>

#include <atomic>
'''), ('''    g_classicHandling = ReadSetting("vehicles", "classicHandling", false);
''', '''    char asked[4]{};
    g_classicHandling = ReadSetting("vehicles", "classicHandling", false)
        || (GetEnvironmentVariableA("SA_HFF_HANDLING", asked, sizeof asked) == 1 && asked[0] == '0');
'''))
