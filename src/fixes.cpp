#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>

#include "x86/lifted.h"
#include "x86/runtime.h"

namespace recomp::gen {

namespace {

constexpr uint32_t kVehiclePool = 0x00B74494;
constexpr uint32_t kIsCarUpsideDown = 0x00463830;

constexpr uint32_t kMirrorZones = 0x00C815C0, kMirrorCount = 0x00C87AC4;
constexpr int kMirrorMax = 72, kMirrorSize = 0x18, kExtraMirrors = 512;
constexpr uint32_t kCalloc = 0x0072F460;
constexpr uint32_t kZoneContains = 0x0072D850;
uint32_t g_extra_mirrors = 0;
int g_extra_mirror_count = 0;

}

void f_0072DC10_lifted(Ctx& c);
void f_0072DA70_lifted(Ctx& c);
void f_00550180_lifted(Ctx& c);
void f_00550250_lifted(Ctx& c);
void f_00550320_lifted(Ctx& c);
void f_00550570_lifted(Ctx& c);
void f_005506F0_lifted(Ctx& c);
void f_005507C0_lifted(Ctx& c);
void f_004C6620_lifted(Ctx& c);
void f_004C4BC0_lifted(Ctx& c);
void f_006E7760_lifted(Ctx& c);

void f_006E7760(Ctx& c) {
  constexpr uint32_t kCamera = 0x00B6F028, kColour = 0x008D37E8, kFogCount = 0x00C228E4;
  auto f32 = [](uint32_t va) {
    const uint32_t b = Rd32(va);
    float f;
    std::memcpy(&f, &b, 4);
    return f;
  };
  const uint32_t matrix = Rd32(kCamera + 0x14);
  const float z = matrix ? f32(matrix + 0x38) : f32(kCamera + 0x0C);
  const float keep = std::clamp(1.0f - (z - 15.0f) / 45.0f, 0.0f, 1.0f);
  const uint32_t colour = Rd32(kColour);
  const uint32_t alpha = uint32_t(std::lround(float(colour >> 24) * keep));
  if (!alpha) Wr32(kFogCount, 0);
  Wr32(kColour, (colour & 0x00FFFFFFu) | alpha << 24);
  f_006E7760_lifted(c);
  Wr32(kColour, colour);
}

void f_004C4BC0(Ctx& c) {
  const bool from_colfile = Rd32(c.esp) == 0x005B4F63;
  const uint32_t col = Rd32(c.esp + 4);
  f_004C4BC0_lifted(c);
  if (from_colfile) c.edi = col;
}

namespace {
void AtLeast(Ctx& c, uint32_t n) {
  if (Rd32(c.esp + 4) < n) Wr32(c.esp + 4, n);
}
}
void f_00550180(Ctx& c) { AtLeast(c, 200000); f_00550180_lifted(c); }
void f_00550250(Ctx& c) { AtLeast(c, 16000); f_00550250_lifted(c); }
void f_00550320(Ctx& c) { AtLeast(c, 2000); f_00550320_lifted(c); }
void f_00550570(Ctx& c) { AtLeast(c, 30000); f_00550570_lifted(c); }
void f_005506F0(Ctx& c) { AtLeast(c, 10000); f_005506F0_lifted(c); }
void f_005507C0(Ctx& c) { AtLeast(c, 30000); f_005507C0_lifted(c); }

namespace {
struct ModelStore {
  const char* what;
  uint32_t count, objects;
  int max, size;
  uint8_t blank[0x40];
  bool have_blank;
  uint32_t extra;
  int extra_count;
};
ModelStore g_atomics{"object models", 0x00AAE950, 0x00AAE954, 14000, 0x20, {}, false, 0, 0};
ModelStore g_times{"timed object models", 0x00B1C960, 0x00B1C964, 169, 0x24, {}, false, 0, 0};
ModelStore g_clumps{"animated object models", 0x00B1E958, 0x00B1E95C, 92, 0x24, {}, false, 0, 0};
constexpr uint32_t kModelInfos = 0x00A9B0C8;
constexpr int kExtraModels = 8000;

void AddModel(Ctx& c, ModelStore& st, void (*lifted)(Ctx&)) {
  const int32_t count = int32_t(Rd32(st.count));
  if (!st.have_blank && count < st.max) {
    for (int i = 0; i < st.size; i++)
      st.blank[i] = Rd8(st.objects + uint32_t((st.max - 1) * st.size + i));
    st.have_blank = true;
  }
  if (count == 0) st.extra_count = 0;
  if (count < st.max || !st.have_blank) {
    lifted(c);
    return;
  }
  const uint32_t id = Rd32(c.esp + 4);
  if (!st.extra) st.extra = uint32_t(CallGuest(c, kCalloc, {kExtraModels, uint32_t(st.size)}));
  if (!st.extra || st.extra_count >= kExtraModels) {
    std::fprintf(stderr, "game: no room for %s (model %u)\n", st.what, id);
    c.eax = 0;
    c.esp += 4;
    return;
  }
  if (st.extra_count == 0) std::fprintf(stderr, "game: more %s than the game has room for: the rest kept apart\n", st.what);
  const uint32_t mi = st.extra + uint32_t(st.extra_count++) * uint32_t(st.size);
  for (int i = 0; i < st.size; i++) Wr8(mi + uint32_t(i), st.blank[i]);
  const uint32_t ecx = c.ecx;
  c.ecx = mi;
  CallGuest(c, Rd32(Rd32(mi) + 0x18), {});
  c.ecx = ecx;
  Wr32(kModelInfos + id * 4, mi);
  c.eax = mi;
  c.esp += 4;
}
}

void f_004C66B0_lifted(Ctx& c);

void f_004C6620(Ctx& c) { AddModel(c, g_atomics, f_004C6620_lifted); }

void f_004C66B0(Ctx& c) { AddModel(c, g_times, f_004C66B0_lifted); }

void f_004C6740_lifted(Ctx& c);
void f_004C6740(Ctx& c) { AddModel(c, g_clumps, f_004C6740_lifted); }

void f_0072DC10(Ctx& c) {
  if (int32_t(Rd32(kMirrorCount)) < kMirrorMax) {
    f_0072DC10_lifted(c);
    return;
  }
  if (!g_extra_mirrors) g_extra_mirrors = uint32_t(CallGuest(c, kCalloc, {kExtraMirrors * kMirrorSize, 1, 0}));
  if (!g_extra_mirrors || g_extra_mirror_count >= kExtraMirrors) {
    c.esp += 4;
    return;
  }
  const uint32_t slot = kMirrorZones + kMirrorMax * kMirrorSize;
  uint8_t keep[kMirrorSize];
  for (int i = 0; i < kMirrorSize; i++) keep[i] = Rd8(slot + uint32_t(i));
  Wr32(kMirrorCount, kMirrorMax);
  f_0072DC10_lifted(c);
  const uint32_t to = g_extra_mirrors + uint32_t(g_extra_mirror_count++) * kMirrorSize;
  for (int i = 0; i < kMirrorSize; i++) {
    Wr8(to + uint32_t(i), Rd8(slot + uint32_t(i)));
    Wr8(slot + uint32_t(i), keep[i]);
  }
  Wr32(kMirrorCount, kMirrorMax);
  if (g_extra_mirror_count == 1)
    std::fprintf(stderr, "game: more than 72 mirror zones: the rest kept apart\n");
}

void f_0072DA70(Ctx& c) {
  const uint32_t x = Rd32(c.esp + 4), y = Rd32(c.esp + 8), z = Rd32(c.esp + 12);
  f_0072DA70_lifted(c);
  if (c.eax || !g_extra_mirror_count) return;
  const uint32_t ecx = c.ecx;
  uint32_t found = 0;
  for (int k = 0; k < g_extra_mirror_count && !found; k++) {
    const uint32_t zone = g_extra_mirrors + uint32_t(k) * kMirrorSize;
    c.ecx = zone;
    if (uint8_t(CallGuest(c, kZoneContains, {x, y, z}))) found = zone;
  }
  c.ecx = ecx;
  c.eax = found;
}

void f_00747EB0_lifted(Ctx& c);
void f_00747EB0(Ctx& c) {
  constexpr uint32_t kGameState = 0x00C8D4C0, kMediaControl = 0x00C920D8;
  const uint32_t state = Rd32(kGameState);
  if (Rd32(c.esp + 8) == 0x1C && !Rd32(kMediaControl) && (state == 2 || state == 4)) {
    Wr32(kGameState, 5);
    f_00747EB0_lifted(c);
    if (Rd32(kGameState) == 5) Wr32(kGameState, state);
    return;
  }
  f_00747EB0_lifted(c);
}

void f_004655E0(Ctx& c) {
  auto f32 = [](uint32_t va) {
    const uint32_t b = Rd32(va);
    float f;
    std::memcpy(&f, &b, 4);
    return f;
  };
  const uint32_t step = uint32_t(int32_t(f32(0x00B7CB5C) * f32(0x00858B38) * f32(0x00858C4C)));
  const uint32_t pool = Rd32(kVehiclePool);
  const uint32_t objects = pool ? Rd32(pool) : 0, flags = pool ? Rd32(pool + 4) : 0;
  const int32_t size = pool ? int32_t(Rd32(pool + 8)) : 0;
  const uint32_t self = c.ecx;
  for (uint32_t k = 0; k < 6; k++) {
    const uint32_t at = self + 8 * k;
    const int32_t handle = int32_t(Rd32(at));
    const int32_t index = handle >> 8;
    const bool live = handle != -1 && index >= 0 && index < size &&
                      Rd8(flags + uint32_t(index)) == uint8_t(handle) && objects + uint32_t(index) * 0xA18 != 0;
    if (!live) {
      Wr32(at, 0xFFFFFFFFu);
      Wr32(at + 4, 0);
      continue;
    }
    const uint32_t car = objects + uint32_t(index) * 0xA18;
    bool upside_down = false;
    if (Rd32(car + 0x14)) {
      upside_down = uint8_t(CallGuest(c, kIsCarUpsideDown, {car})) != 0;
      c.ecx = self;
    }
    Wr32(at + 4, upside_down ? Rd32(at + 4) + step : 0);
  }
  c.esp += 4;
}

}
