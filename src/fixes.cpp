#include "options.h"
#include <algorithm>
#include <cfenv>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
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
void f_0054F0D0_lifted(Ctx& c);
void f_004C6620_lifted(Ctx& c);
void f_004C4BC0_lifted(Ctx& c);
void f_006E7760_lifted(Ctx& c);
void f_00734EA0_lifted(Ctx& c);
void f_005D95B0_lifted(Ctx& c);
void f_005D9730_lifted(Ctx& c);
void f_005D97D0_lifted(Ctx& c);
void f_004165B0_lifted(Ctx& c);
void f_00413AC0_lifted(Ctx& c);
void f_008572A0_lifted(Ctx& c);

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

namespace {
void ClearEnvMapData(Ctx& c, uint32_t offset) {
  const uint32_t object = Rd32(c.esp + 4);
  Wr32(object + offset, 0);
  c.eax = object;
  c.esp += 4;
}
}
void f_005D95B0(Ctx& c) {
  if (Rd32(0x00C02D28)) return f_005D95B0_lifted(c);
  ClearEnvMapData(c, Rd32(c.esp + 8));
}
void f_005D9730(Ctx& c) {
  if (Rd32(0x00C02D2C)) return f_005D9730_lifted(c);
  ClearEnvMapData(c, Rd32(c.esp + 8));
}
void f_005D97D0(Ctx& c) {
  if (Rd32(0x00C02D30)) return f_005D97D0_lifted(c);
  ClearEnvMapData(c, Rd32(0x008D12CC));
}

void f_00734EA0(Ctx& c) {
  constexpr uint32_t kHeatHazeDraw = 0x00701FEE;
  constexpr uint32_t kFrameCopy = 0x00C402D8;
  constexpr uint32_t kScreenW = 0x00C17044, kScreenH = 0x00C17048;
  constexpr uint32_t kTimeMs = 0x00B7CB84;
  constexpr uint32_t kVerts = 0x00C5F958, kIndices = 0x00C4B958;
  constexpr int kCols = 40, kRows = 128, kBatch = 16;
  static const bool game = [] {
    const char* e = std::getenv("SA_HEAT_HAZE");
    return e && std::strcmp(e, "game") == 0;
  }();
  if (game || Rd32(c.esp) != kHeatHazeDraw || Rd32(c.esp + 8) != kVerts) {
    f_00734EA0_lifted(c);
    return;
  }
  const uint32_t raster = Rd32(kFrameCopy);
  const uint32_t alpha = Rd32(kVerts + 16) >> 24;
  const int sw = int(Rd32(kScreenW)), sh = int(Rd32(kScreenH));
  const int rw = raster ? int(Rd32(raster + 0x0C)) : 0, rh = raster ? int(Rd32(raster + 0x10)) : 0;
  c.eax = 1;
  if (!alpha || sw <= 0 || sh <= 0 || rw <= 0 || rh <= 0) {
    c.esp += 4;
    return;
  }

  struct Vertex {
    float x, y, z, rhw;
    uint32_t colour;
    float u, v;
  };
  static_assert(sizeof(Vertex) == 28, "RwIm2DVertex");
  Vertex proto;
  std::memcpy(&proto, GPtr(kVerts), sizeof proto);
  proto.colour = 0xFFFFFFFFu;

  constexpr float kTau = 6.2831853f;
  const float w = float(sw), h = float(sh);
  const float t = float(Rd32(kTimeMs) % 3600000u) / 1000.0f;
  const float amp = std::min(std::min(float(alpha) / 255.0f, 1.0f) * h * 0.0035f, h * 0.002f);
  const float fade = 0.025f * h;
  auto smooth = [](float e) {
    e = std::clamp(e, 0.0f, 1.0f);
    return e * e * (3.0f - 2.0f * e);
  };
  float bend1[kCols + 1], bend2[kCols + 1], cx[kCols + 1], ex[kCols + 1], xs[kCols + 1];
  for (int i = 0; i <= kCols; i++) {
    const float x = w * float(i) / kCols, xn = x / h;
    xs[i] = x;
    bend1[i] = 1.2f * std::sin(kTau * (1.2f * xn + 0.30f * t));
    bend2[i] = 1.5f * std::sin(kTau * (1.9f * xn - 0.40f * t)) + 1.3f;
    cx[i] = kTau * (0.9f * xn + 0.35f * t);
    ex[i] = smooth(std::min(x, w - x) / fade);
  }

  static Vertex verts[(kCols + 1) * (kBatch + 1)];
  static uint16_t indices[kCols * kBatch * 6];
  for (int r0 = 0; r0 < kRows; r0 += kBatch) {
    const int rows = std::min(kBatch, kRows - r0);
    Vertex* v = verts;
    for (int j = r0; j <= r0 + rows; j++) {
      const float y = h * float(j) / kRows, yn = y / h;
      const float ey = smooth(std::min(y, h - y) / fade);
      const float p1 = kTau * (13.0f * yn + 1.1f * t), p2 = kTau * (21.0f * yn + 1.9f * t);
      const float p3 = kTau * (17.0f * yn + 1.5f * t), py = 2.0f * std::sin(kTau * (1.3f * yn - 0.2f * t));
      for (int i = 0; i <= kCols; i++, v++) {
        const float patch = 0.55f + 0.45f * std::sin(cx[i] + py);
        const float a = amp * ex[i] * ey * patch;
        const float dx = a * (0.6f * std::sin(p1 + bend1[i]) + 0.4f * std::sin(p2 + bend2[i]));
        const float dy = 0.4f * a * std::sin(p3 + kTau * 2.3f * xs[i] / h);
        *v = proto;
        v->x = xs[i] - 0.5f;
        v->y = y - 0.5f;
        v->u = (xs[i] + dx) / float(rw);
        v->v = (y + dy) / float(rh);
      }
    }
    uint16_t* n = indices;
    for (int j = 0; j < rows; j++)
      for (int i = 0; i < kCols; i++) {
        const uint16_t tl = uint16_t(j * (kCols + 1) + i), tr = uint16_t(tl + 1);
        const uint16_t bl = uint16_t(tl + kCols + 1), br = uint16_t(bl + 1);
        *n++ = tl, *n++ = bl, *n++ = tr;
        *n++ = tr, *n++ = bl, *n++ = br;
      }
    const uint32_t nv = uint32_t(v - verts), ni = uint32_t(n - indices);
    std::memcpy(GPtr(kVerts), verts, nv * sizeof(Vertex));
    std::memcpy(GPtr(kIndices), indices, ni * sizeof(uint16_t));
    CallGuest(c, 0x00734EA0, {3u, kVerts, nv, kIndices, ni});
  }
  c.eax = 1;
  c.esp += 4;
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
  if (std::getenv("SA_POOL_LOG"))
    std::fprintf(stderr, "game: pool %s: %u\n", reinterpret_cast<const char*>(GPtr(Rd32(c.esp + 8))), Rd32(c.esp + 4));
}
}
void f_00550180(Ctx& c) { AtLeast(c, 200000); f_00550180_lifted(c); }
void f_00550250(Ctx& c) { AtLeast(c, 16000); f_00550250_lifted(c); }
void f_00550320(Ctx& c) { AtLeast(c, 2000); f_00550320_lifted(c); }
void f_00550570(Ctx& c) { AtLeast(c, 60000); f_00550570_lifted(c); }
void f_005506F0(Ctx& c) { AtLeast(c, 10000); f_005506F0_lifted(c); }
void f_005507C0(Ctx& c) { AtLeast(c, 30000); f_005507C0_lifted(c); }
void f_0054F0D0(Ctx& c) { AtLeast(c, 10000); f_0054F0D0_lifted(c); }

void f_00502610_lifted(Ctx& c);
void f_00502610(Ctx& c) {
  f_00502610_lifted(c);
  if (c.eax == 0) c.eax = 1;
}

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
ModelStore g_damage{"breakable object models", 0x00B1BF58, 0x00B1BF5C, 70, 0x24, {}, false, 0, 0};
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
void f_00534120_lifted(Ctx& c);

namespace {
uint32_t g_no_col = 0;
}
void f_00534120(Ctx& c) {
  const uint32_t ent = c.ecx;
  const int16_t id = ent ? int16_t(Rd16(ent + 0x22)) : -1;
  const uint32_t mi = id >= 0 && id < 20000 ? Rd32(kModelInfos + 4u * uint32_t(id)) : 0;
  if (mi && !Rd32(mi + 0x14)) {
    if (!g_no_col) {
      g_no_col = uint32_t(CallGuest(c, kCalloc, {1u, 0x30u}));
      c.ecx = ent;
      const float v[10] = {-1, -1, -1, 1, 1, 1, 0, 0, 0, 1.7320508f};
      for (int i = 0; g_no_col && i < 10; i++) {
        uint32_t bits;
        std::memcpy(&bits, &v[i], 4);
        Wr32(g_no_col + 4u * uint32_t(i), bits);
      }
    }
    if (g_no_col) {
      Wr32(mi + 0x14, g_no_col);
      Wr8(mi + 0x12, uint8_t(Rd8(mi + 0x12) & 0x7F));
    }
  }
  if (g_no_col && mi && Rd32(mi + 0x14) == g_no_col) Wr32(ent + 0x1C, Rd32(ent + 0x1C) & ~1u);
  f_00534120_lifted(c);
}

void f_005534B0_lifted(Ctx& c);
void f_005534B0(Ctx& c) {
  const uint32_t ent = Rd32(c.esp + 4);
  const bool lod = ent && Rd8(ent + 0x34) > 0 && !(Rd32(ent + 0x1C) & 0x100000);
  if (!ent || Rd32(lod ? 0x00B76840u : 0x00B76844u) >= 1000) {
    c.esp += 4;
    return;
  }
  f_005534B0_lifted(c);
}

void f_0059FD50_lifted(Ctx& c);
void f_0059FD50(Ctx& c) {
  const uint32_t obj = c.ecx;
  const uint32_t scale = Rd32(obj + 0x15C), flags = Rd32(obj + 0x140);
  if (Rd32(obj + 0x18) || (scale == 0x3F800000u && !(flags & 0x20000u))) {
    f_0059FD50_lifted(c);
    return;
  }
  Wr32(obj + 0x15C, 0x3F800000u);
  Wr32(obj + 0x140, flags & ~0x20000u);
  f_0059FD50_lifted(c);
  Wr32(obj + 0x15C, scale);
  Wr32(obj + 0x140, (Rd32(obj + 0x140) & ~0x20000u) | (flags & 0x20000u));
}

void f_005372D0_lifted(Ctx& c);
void f_005372D0(Ctx& c) {
  static const bool debug = [] {
    const char* e = std::getenv("SA_DEBUG_CLUMPS");
    return e && *e && *e != '0';
  }();
  if (debug) {
    const uint32_t stream = Rd32(c.esp + 4), id = Rd32(c.esp + 8);
    const uint32_t info = 0x008E4CC0 + id * 0x14;
    const uint32_t mem = Rd32(stream + 0x14), size = Rd32(stream + 0x10), at = Rd32(stream + 0xC);
    std::fprintf(stderr,
                 "clump: model %u, archive %u at sector %u, %u sectors; stream %u of %u bytes: chunk %08X, %u bytes\n",
                 id, Rd8(info + 7), Rd32(info + 8), Rd32(info + 0xC), at, size, mem ? Rd32(mem + at) : 0,
                 mem ? Rd32(mem + at + 4) : 0);
    std::fflush(stderr);
  }
  f_005372D0_lifted(c);
}

void f_005B4E60_lifted(Ctx& c);
namespace {
constexpr uint32_t kColBuffer = 0x00BC40D8, kColBufferSize = 0x8000;
uint32_t g_col_big = 0, g_col_big_size = 0;
}
void f_005B4E60(Ctx& c) {
  const uint32_t file = Rd32(c.esp + 4);
  const uint8_t slot = Rd8(c.esp + 8);
  const uint32_t esp = c.esp;
  c.esp -= 0x40;
  const uint32_t head = c.esp + 0x10, name = c.esp + 0x18;
  const uint32_t fd = uint32_t(CallGuest(c, 0x00538900, {file, 0x00859C6Cu}));
  int version = 0;
  while (CallGuest(c, 0x00538950, {fd, head, 8u})) {
    const uint32_t fourcc = Rd32(head), size = Rd32(head + 4);
    if (fourcc == 0x324C4F43) version = 1;
    else if (fourcc == 0x334C4F43) version = 2;
    else if (fourcc == 0x4C4C4F43) version = 0;
    if (size < 0x18 || size > 0x4000000) break;
    CallGuest(c, 0x00538950, {fd, name, 0x18u});
    const uint32_t body = size - 0x18;
    uint32_t buf = kColBuffer;
    if (body > kColBufferSize) {
      if (body > g_col_big_size) {
        const uint32_t want = (body + 0xFFFF) & ~0xFFFFu;
        if (const uint32_t m = uint32_t(CallGuest(c, kCalloc, {1u, want}))) g_col_big = m, g_col_big_size = want;
      }
      if (body > g_col_big_size) break;
      buf = g_col_big;
    }
    CallGuest(c, 0x00538950, {fd, buf, body});
    const uint32_t mi = uint32_t(CallGuest(c, 0x004C5940, {name, 0u}));
    if (!mi || !(Rd8(mi + 0x12) & 0x80)) continue;
    uint32_t col = Rd32(mi + 0x14);
    if (!col) {
      col = uint32_t(CallGuest(c, 0x0040FC30, {0x30u}));
      if (!col) continue;
      c.ecx = col;
      CallGuest(c, 0x0040FB60, {});
      c.ecx = mi;
      CallGuest(c, 0x004C4BC0, {col, 1u});
    }
    if (version == 0) CallGuest(c, 0x00537580, {buf, col, name});
    else if (version == 1) CallGuest(c, 0x00537EE0, {buf, body, col, name});
    else CallGuest(c, 0x00537CE0, {buf, body, col, name});
    Wr8(col + 0x28, slot);
  }
  CallGuest(c, 0x005389D0, {fd});
  c.esp = esp + 4;
}

void f_004C6620(Ctx& c) { AddModel(c, g_atomics, f_004C6620_lifted); }

void f_004C66B0(Ctx& c) { AddModel(c, g_times, f_004C66B0_lifted); }

void f_004C6740_lifted(Ctx& c);
void f_004C6740(Ctx& c) { AddModel(c, g_clumps, f_004C6740_lifted); }

void f_004C6650_lifted(Ctx& c);
void f_004C6650(Ctx& c) { AddModel(c, g_damage, f_004C6650_lifted); }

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
  if (Rd32(c.esp + 8) == 0x10 && Rd32(c.esp + 16) != 0x54495551u  && macandreas::AskQuit()) {
    c.eax = 0;
    c.esp += 4 + 16;
    return;
  }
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

void f_004165B0(Ctx& c) {
  static const bool native = [] {
    const char* e = std::getenv("SA_COLLISION_NATIVE");
    return !e || *e != '0';
  }();
  if (!native) return f_004165B0_lifted(c);
  float sphere[4];
  std::memcpy(sphere, GPtr(Rd32(c.esp + 4)), sizeof sphere);
  int16_t plane[4];
  std::memcpy(plane, GPtr(Rd32(c.esp + 16)), sizeof plane);
  const double tx = plane[0] / 4096.0 * sphere[0], ty = plane[1] / 4096.0 * sphere[1],
               tz = plane[2] / 4096.0 * sphere[2], d = plane[3] / 128.0;
  const double away = std::fabs(tx + ty + tz - d);
  const double slack = 1e-5 * (std::fabs(tx) + std::fabs(ty) + std::fabs(tz) + std::fabs(d)) + 1e-6;
  static const bool stats = std::getenv("SA_COLLISION_STATS") != nullptr;
  static uint64_t asked = 0, decided = 0;
  if (stats && (++asked & 0x3FFFFF) == 0)
    std::fprintf(stderr, "collision: %llu sphere-triangle tests, %.1f%% decided natively\n",
                 (unsigned long long)asked, 100.0 * double(decided) / double(asked));
  if (away > double(sphere[3]) + slack) {
    if (stats) decided++;
    c.eax &= 0xFFFFFF00u;
    c.esp += 4;
    return;
  }
  f_004165B0_lifted(c);
}

void f_00413AC0(Ctx& c) {
  static const bool native = [] {
    const char* e = std::getenv("SA_COLLISION_NATIVE");
    return !e || *e != '0';
  }();
  if (!native) return f_00413AC0_lifted(c);
  float line[8];
  std::memcpy(line, GPtr(Rd32(c.esp + 4)), sizeof line);
  int16_t plane[4];
  std::memcpy(plane, GPtr(Rd32(c.esp + 16)), sizeof plane);
  const double nx = plane[0] / 4096.0, ny = plane[1] / 4096.0, nz = plane[2] / 4096.0, d = plane[3] / 128.0;
  auto side = [&](const float* p, double* slack) {
    const double tx = nx * p[0], ty = ny * p[1], tz = nz * p[2];
    *slack = 1e-5 * (std::fabs(tx) + std::fabs(ty) + std::fabs(tz) + std::fabs(d)) + 1e-6;
    return tx + ty + tz - d;
  };
  double s0, s1;
  const double e0 = side(line, &s0), e1 = side(line + 4, &s1);
  static const bool stats = std::getenv("SA_COLLISION_STATS") != nullptr;
  static uint64_t asked = 0, decided = 0;
  if (stats && (++asked & 0x3FFFFF) == 0)
    std::fprintf(stderr, "collision: %llu line-triangle tests, %.1f%% decided natively\n",
                 (unsigned long long)asked, 100.0 * double(decided) / double(asked));
  if ((e0 > s0 && e1 > s1) || (e0 < -s0 && e1 < -s1)) {
    if (stats) decided++;
    c.eax &= 0xFFFFFF00u;
    c.esp += 4;
    return;
  }
  f_00413AC0_lifted(c);
}

void f_0070FA70(Ctx& c) {
  const uint32_t list = c.ecx, count_at = c.edx;
  const uint16_t a = uint16_t(c.edi), b = uint16_t(Rd32(c.esp + 4));
  const uint32_t n = Rd16(count_at);
  for (uint32_t i = 0; i < n; i++) {
    const uint32_t e = list + 4 * i;
    const uint16_t x = Rd16(e), y = Rd16(e + 2);
    if ((x == a && y == b) || (x == b && y == a)) {
      if (n > 1) {
        Wr16(e, Rd16(list + 4 * (n - 1)));
        Wr16(e + 2, Rd16(list + 4 * (n - 1) + 2));
      }
      Wr16(count_at, uint16_t(n - 1));
      c.eax = i;
      c.esp += 4;
      return;
    }
  }
  Wr16(list + 4 * n, a);
  Wr16(list + 4 * n + 2, b);
  Wr16(count_at, uint16_t(n + 1));
  c.eax = n;
  c.esp += 4;
}

void f_0070FAE0_lifted(Ctx& c);
void f_00710310_lifted(Ctx& c);
namespace {

constexpr uint32_t kShadowEdges = 0x00C6A170, kShadowLocal = 0x00C6A174, kShadowWorld = 0x00C6A178;
constexpr uint32_t kShadowLight = 0x008D5244;
constexpr uint32_t kFloatZero = 0x00858B50, kFloat128th = 0x00858B88, kFloat60 = 0x00858B34;
constexpr uint32_t kGetColModel = 0x00535300;
constexpr uint32_t kAllocateMatrix = 0x0054F560;
constexpr uint32_t kUpdateMatrix = 0x0054F1B0;
constexpr uint32_t kBikeLeanMatrix = 0x006B7150;
constexpr uint32_t kInvertMatrix = 0x0059B920;
constexpr uint32_t kMatrixTimes = 0x0059C890;
constexpr uint32_t kTransformPoints = 0x0054EEF0;

struct ShadowVolume {
  bool built = false;
  uint32_t eax = 0;
  int32_t count = 0;
  uint32_t edges = 0;
  int32_t mesh = 0;
  uint32_t local = 0, list = 0;
};

bool ShadowInRange(float v, float lo, float hi) {
  const float a = std::fabs(v);
  return a == 0.0f || (a >= lo && a < hi);
}

inline float ShadowFacing(const float* a, const float* b, const float* c, const float* l) {
#pragma clang fp contract(off)
  const float e1x = b[0] - a[0], e1y = b[1] - a[1], e1z = b[2] - a[2];
  const float e2x = c[0] - a[0], e2y = c[1] - a[1], e2z = c[2] - a[2];
  const float nx = e2z * e1y - e2y * e1z;
  const float ny = e2x * e1z - e2z * e1x;
  const float nz = e2y * e1x - e2x * e1y;
  return l[2] * nz + ny * l[1] + nx * l[0];
}

bool BuildShadowVolume(Ctx& c, uint32_t obj, bool vehicles, uint8_t* out, ShadowVolume& v) {
#pragma clang fp contract(off)
  if (Rd32(kFloatZero) != 0 || Rd32(kFloat128th) != 0x3C000000u) return false;
  const uint32_t ent = Rd32(obj);
  float push;
  if (vehicles) {
    const uint32_t kind = (Rd8(ent + 0x36) & 7) == 2 ? Rd32(ent + 0x594) : 0;
    push = kind == 3 || kind == 4 ? 40.0f : 5.0f;
  } else {
    std::memcpy(&push, GPtr(kFloat60), 4);
  }
  c.ecx = ent;
  const uint32_t data = Rd32(uint32_t(CallGuest(c, kGetColModel, {})) + 0x2C);
  if (!data || Rd32(data + 0x20) != uint32_t(int32_t(int16_t(Rd16(obj + 4))))) {
    v.built = false;
    v.eax = data & 0xFFFFFF00u;
    return true;
  }
  if (!Rd32(ent + 0x14)) {
    c.ecx = ent;
    CallGuest(c, kAllocateMatrix, {});
    c.ecx = ent + 4;
    CallGuest(c, kUpdateMatrix, {Rd32(ent + 0x14)});
  }
  uint32_t matrix = Rd32(ent + 0x14);
  if (vehicles && (Rd8(ent + 0x36) & 7) == 2 && Rd32(ent + 0x590) == 9) {
    c.ecx = ent;
    CallGuest(c, kBikeLeanMatrix, {});
    matrix = ent + 0x5CC;
  }
  const uint32_t esp = c.esp, frame = (esp - 0x100) & ~0xFu;
  const uint32_t inverse = frame, origin = frame + 0x50, light = frame + 0x60, result = frame + 0x70;
  c.esp = frame;
  Wr32(inverse + 0x40, 0);
  Wr32(inverse + 0x44, 0);
  CallGuest(c, kInvertMatrix, {matrix, inverse});
  float dir[3], t0[3], t1[3];
  std::memcpy(dir, GPtr(kShadowLight), 12);
  for (uint32_t k = 0; k < 3; k++) Wr32(origin + 4 * k, 0);
  CallGuest(c, kMatrixTimes, {result, inverse, origin});
  std::memcpy(t0, GPtr(result), 12);
  std::memcpy(GPtr(light), dir, 12);
  CallGuest(c, kMatrixTimes, {result, inverse, light});
  std::memcpy(t1, GPtr(result), 12);
  const int32_t mesh = int32_t(Rd32(data + 0x24));
  const uint32_t local = Rd32(kShadowLocal), world = Rd32(kShadowWorld), list = Rd32(kShadowEdges);
  const uint32_t packed = Rd32(data + 0x28);
  for (int32_t i = 0; i < mesh; i++)
    for (uint32_t k = 0; k < 3; k++) {
      const float f = float(int16_t(Rd16(packed + 6 * uint32_t(i) + 2 * k))) * 0.0078125f;
      std::memcpy(GPtr(local + 12 * uint32_t(i) + 4 * k), &f, 4);
    }
  CallGuest(c, kTransformPoints, {world, uint32_t(mesh), matrix, local});
  c.esp = esp;
  const float l[3] = {t1[0] - t0[0], t1[1] - t0[1], t1[2] - t0[2]};
  bool exact = ShadowInRange(push, 0x1p-20f, 0x1p20f);
  for (int k = 0; k < 3; k++)
    exact = exact && ShadowInRange(l[k], 0x1p-112f, 0x1p100f) && ShadowInRange(dir[k], 0x1p-100f, 0x1p100f);
  const int32_t triangles = int16_t(Rd16(obj + 4));
  const uint32_t tri = Rd32(data + 0x2C);
  for (int32_t t = 0; exact && t < triangles; t++)
    for (uint32_t k = 0; k < 3; k++) exact = exact && int32_t(Rd16(tri + 8 * uint32_t(t) + 2 * k)) < mesh;
  for (int32_t i = 0; exact && i < mesh; i++)
    for (uint32_t k = 0; k < 3; k++) {
      float f;
      std::memcpy(&f, GPtr(world + 12 * uint32_t(i) + 4 * k), 4);
      exact = exact && !std::isnan(f);
    }
  if (!exact) return false;

  const float along[3] = {dir[0] * push, dir[1] * push, dir[2] * push};
  const int32_t size = int32_t(Rd32(obj + 8));
  int32_t n = 0;
  auto put = [&](const void* xyz) {
    std::memcpy(out + 12 * size_t(n), xyz, 12);
    n++;
  };
  auto pushed = [&](const uint32_t* p, float* q) {
    for (int k = 0; k < 3; k++) {
      float f;
      std::memcpy(&f, &p[k], 4);
      q[k] = f + along[k];
    }
  };
  uint8_t* const edges = GPtr(list);
  uint32_t listed = 0, high = 0;
  auto toggle = [&](uint32_t a, uint32_t b) {
    const uint32_t ab = a | b << 16, ba = b | a << 16;
    for (uint32_t i = 0; i < listed; i++) {
      uint32_t e;
      std::memcpy(&e, edges + 4 * i, 4);
      if (e == ab || e == ba) {
        uint32_t last;
        std::memcpy(&last, edges + 4 * (listed - 1), 4);
        if (listed > 1) std::memcpy(edges + 4 * i, &last, 4);
        listed = (listed - 1) & 0xFFFF;
        return;
      }
    }
    std::memcpy(edges + 4 * listed, &ab, 4);
    high = std::max(high, listed + 1);
    listed = (listed + 1) & 0xFFFF;
  };
  for (int32_t t = 0; t < triangles; t++) {
    const uint32_t at = tri + 8 * uint32_t(t);
    const uint32_t i0 = Rd16(at), i1 = Rd16(at + 2), i2 = Rd16(at + 4);
    float a[3], b[3], cc[3];
    uint32_t wa[3], wb[3], wc[3];
    std::memcpy(a, GPtr(local + 12 * i0), 12);
    std::memcpy(b, GPtr(local + 12 * i1), 12);
    std::memcpy(cc, GPtr(local + 12 * i2), 12);
    std::memcpy(wa, GPtr(world + 12 * i0), 12);
    std::memcpy(wb, GPtr(world + 12 * i1), 12);
    std::memcpy(wc, GPtr(world + 12 * i2), 12);
    if (!(ShadowFacing(a, b, cc, l) >= 0.0f)) {
      float pa[3], pb[3], pc[3];
      pushed(wa, pa);
      pushed(wb, pb);
      pushed(wc, pc);
      if (n + 3 >= size) break;
      put(pa);
      put(pc);
      put(pb);
    } else {
      toggle(i0, i1);
      toggle(i1, i2);
      toggle(i2, i0);
      if (n + 3 >= size) break;
      put(wa);
      put(wc);
      put(wb);
    }
  }
  for (uint32_t i = 0; i < listed; i++) {
    uint32_t wa[3], wb[3];
    std::memcpy(wa, GPtr(world + 12 * uint32_t(Rd16(list + 4 * i))), 12);
    std::memcpy(wb, GPtr(world + 12 * uint32_t(Rd16(list + 4 * i + 2))), 12);
    float pa[3], pb[3];
    pushed(wa, pa);
    pushed(wb, pb);
    if (n + 6 >= size) break;
    put(wa);
    put(wb);
    put(pa);
    put(wb);
    put(pb);
    put(pa);
  }
  v.built = true;
  v.eax = 1;
  v.count = n;
  v.edges = high;
  v.mesh = mesh;
  v.local = local;
  v.list = list;
  return true;
}

void CheckShadowVolume(Ctx& c, uint32_t obj, bool vehicles, void (*game)(Ctx&)) {
  static std::vector<uint8_t> mine, edges, local;
  static uint64_t volumes = 0, differ = 0, games = 0;
  mine.assign(size_t(std::max(int32_t(Rd32(obj + 8)), 0)) * 12, 0);
  ShadowVolume v;
  const bool native = BuildShadowVolume(c, obj, vehicles, mine.data(), v);
  if (native && v.built) {
    edges.assign(GPtr(v.list), GPtr(v.list) + 4 * size_t(v.edges));
    local.assign(GPtr(v.local), GPtr(v.local) + 12 * size_t(std::max(v.mesh, 0)));
  }
  game(c);
  if (!native) {
    games++;
  } else {
    volumes++;
    const char* what = nullptr;
    int32_t at = -1;
    if (c.eax != v.eax) {
      what = "eax";
    } else if (v.built && int32_t(Rd32(obj + 0x0C)) != v.count) {
      what = "vertex count";
    } else if (v.built) {
      const uint8_t* g = GPtr(Rd32(obj + 0x10));
      for (int32_t i = 0; i < v.count && at < 0; i++)
        if (std::memcmp(g + 12 * size_t(i), mine.data() + 12 * size_t(i), 12)) at = i;
      if (at >= 0)
        what = "vertex";
      else if (!edges.empty() && std::memcmp(GPtr(v.list), edges.data(), edges.size()))
        what = "silhouette list";
      else if (!local.empty() && std::memcmp(GPtr(v.local), local.data(), local.size()))
        what = "decompressed vertices";
    }
    if (what && differ++ < 10) {
      std::fprintf(stderr, "shadow check: %s differs (%s, object %08X, cw %04X): count %d, the game's %d",
                   what, vehicles ? "vehicle" : "building", obj, unsigned(c.fpu.cw), v.count,
                   int32_t(Rd32(obj + 0x0C)));
      if (at >= 0) {
        float m[3], g[3];
        std::memcpy(m, mine.data() + 12 * size_t(at), 12);
        std::memcpy(g, GPtr(Rd32(obj + 0x10) + 12 * uint32_t(at)), 12);
        std::fprintf(stderr, "; vertex %d %a %a %a, the game's %a %a %a", at, m[0], m[1], m[2], g[0], g[1], g[2]);
      }
      std::fprintf(stderr, "\n");
    }
  }
  if (((volumes + games) & 0x3FFF) == 0)
    std::fprintf(stderr, "shadow check: %llu volumes, %llu different, %llu left to the game\n",
                 (unsigned long long)volumes, (unsigned long long)differ, (unsigned long long)games);
}

void ShadowVolumeNative(Ctx& c, bool vehicles, void (*game)(Ctx&)) {
  static const bool on = [] {
    const char* e = std::getenv("SA_SHADOW_NATIVE");
    return !e || *e != '0';
  }();
  static const bool check = std::getenv("SA_SHADOW_CHECK") != nullptr;
  if (!on || (c.fpu.cw & 0x0F3Fu) != 0x003Fu || c.fpu.empty != 0xFF) return game(c);
  const uint32_t obj = Rd32(c.esp + 4);
  if (check) return CheckShadowVolume(c, obj, vehicles, game);
  ShadowVolume v;
  if (!BuildShadowVolume(c, obj, vehicles, GPtr(Rd32(obj + 0x10)), v)) return game(c);
  if (v.built) Wr32(obj + 0x0C, uint32_t(v.count));
  c.eax = v.eax;
  c.ecx = Rd32(uint32_t(c.fs_base));
  c.esp += 4;
}

}

void f_0070FAE0(Ctx& c) { ShadowVolumeNative(c, true, f_0070FAE0_lifted); }
void f_00710310(Ctx& c) { ShadowVolumeNative(c, false, f_00710310_lifted); }

void f_008572A0(Ctx& c) {
#pragma clang fp contract(off)
  const uint32_t cw = c.fpu.cw;
  const uint32_t out = Rd32(c.esp + 4), a = Rd32(c.esp + 8), b = Rd32(c.esp + 12);
  if ((cw & 0x300) != 0 || (out < b + 64 && b < out + 64)) return f_008572A0_lifted(c);
  float A[16], B[16];
  std::memcpy(A, GPtr(a), sizeof A);
  std::memcpy(B, GPtr(b), sizeof B);
  static const int kModes[4] = {FE_TONEAREST, FE_DOWNWARD, FE_UPWARD, FE_TOWARDZERO};
  const int rc = int(cw >> 10) & 3;
  const int was = rc ? std::fegetround() : 0;
  if (rc) std::fesetround(kModes[rc]);
  float R[16];
  for (int row = 0; row < 4; row++) {
    const float x = A[row * 4], y = A[row * 4 + 1], z = A[row * 4 + 2];
    for (int k = 0; k < 3; k++) {
      float v = B[k] * x;
      v = v + B[4 + k] * y;
      v = v + B[8 + k] * z;
      if (row == 3) v = v + B[12 + k];
      R[row * 4 + k] = v;
    }
  }
  if (rc) std::fesetround(was);
  static const bool check = std::getenv("SA_MATRIX_CHECK") != nullptr;
  if (check) {
    static uint64_t calls = 0, differ = 0;
    f_008572A0_lifted(c);
    const uint8_t* g = GPtr(out);
    for (int row = 0; row < 4; row++)
      if (std::memcmp(g + row * 16, &R[row * 4], 12)) {
        if (differ++ < 10)
          std::fprintf(stderr, "matrix check: row %d differs (cw %04X): %a %a %a, the game's %a %a %a\n", row,
                       cw, R[row * 4], R[row * 4 + 1], R[row * 4 + 2], ((const float*)(g + row * 16))[0],
                       ((const float*)(g + row * 16))[1], ((const float*)(g + row * 16))[2]);
        break;
      }
    if ((++calls & 0xFFFFF) == 0)
      std::fprintf(stderr, "matrix check: %llu multiplies, %llu different\n", (unsigned long long)calls,
                   (unsigned long long)differ);
    return;
  }
  uint8_t* o = GPtr(out);
  for (int row = 0; row < 4; row++) std::memcpy(o + row * 16, &R[row * 4], 12);
  c.esp += 4;
}

namespace {
constexpr uint32_t kRain = 0x00C81324;
constexpr uint32_t kCurrArea = 0x00B72914;
constexpr uint32_t kTimeMs = 0x00B7CB84;
constexpr uint32_t kTimeStep = 0x00B7CB5C;
constexpr uint32_t kFires = 0x00B71F80;
constexpr int kFireCount = 60, kFireSize = 0x28;
constexpr uint32_t kLineOfSightClear = 0x0056A490;
struct FireSky {
  uint32_t checked = 0;
  bool open = true;
};
FireSky g_fire_sky[kFireCount];
uint32_t g_fire_line = 0;

float FireF(uint32_t va) {
  const uint32_t b = Rd32(va);
  float f;
  std::memcpy(&f, &b, 4);
  return f;
}
void FireWrF(uint32_t va, float f) {
  uint32_t b;
  std::memcpy(&b, &f, 4);
  Wr32(va, b);
}
bool RainFireOn() {
  static const bool on = [] {
    const char* e = std::getenv("SA_RAIN_FIRE");
    return !(e && *e == '0');
  }();
  return on;
}
}

void f_0053A570_lifted(Ctx& c);
void f_0053A570(Ctx& c) {
  const uint32_t fire = c.ecx;
  const float rain = FireF(kRain);
  if (!RainFireOn() || !(rain >= 0.05f) || Rd32(kCurrArea) != 0 || fire < kFires ||
      fire >= kFires + uint32_t(kFireCount * kFireSize) || (Rd8(fire) & 2)) {
    f_0053A570_lifted(c);
    return;
  }
  const uint32_t target = Rd32(fire + 0x10);
  if (target && (Rd8(target + 0x36) & 7) == 2 && FireF(target + 0x4C0) > 0.0f) {
    f_0053A570_lifted(c);
    return;
  }
  const uint32_t now = Rd32(kTimeMs);
  FireSky& sky = g_fire_sky[(fire - kFires) / kFireSize];
  if (!sky.checked || now - sky.checked >= 1000) {
    if (!g_fire_line) g_fire_line = uint32_t(CallGuest(c, kCalloc, {2u, 12u}));
    if (g_fire_line) {
      const float x = FireF(fire + 4), y = FireF(fire + 8), z = FireF(fire + 0xC);
      FireWrF(g_fire_line, x), FireWrF(g_fire_line + 4, y), FireWrF(g_fire_line + 8, z + 2.0f);
      FireWrF(g_fire_line + 12, x), FireWrF(g_fire_line + 16, y), FireWrF(g_fire_line + 20, z + 30.0f);
      sky.open = (CallGuest(c, kLineOfSightClear, {g_fire_line, g_fire_line + 12, 1, 0, 0, 1, 0, 0, 0}) & 0xFF) != 0;
      c.ecx = fire;
    }
    sky.checked = now ? now : 1;
  }
  if (!sky.open) {
    f_0053A570_lifted(c);
    return;
  }
  Wr8(fire + 0x20, 0);
  const uint32_t burn = Rd32(fire + 0x18);
  const int32_t left = int32_t(burn - now);
  const float dt = std::clamp(FireF(kTimeStep), 0.0f, 5.0f) * 20.0f;
  const int32_t sooner = int32_t(dt * rain);
  if (left > 0) Wr32(fire + 0x18, left > sooner ? burn - uint32_t(sooner) : now);
  const float strength = FireF(fire + 0x1C);
  f_0053A570_lifted(c);
  if (!(Rd8(fire) & 1)) return;
  const float after = FireF(fire + 0x1C);
  if (after > strength) FireWrF(fire + 0x1C, strength);
  if (after < strength - 0.5f) {
    const int32_t step = int32_t(7000.0f * (1.0f - 0.4f * std::min(rain, 1.0f)));
    const uint32_t next = Rd32(fire + 0x18);
    if (int32_t(next - now) > step) Wr32(fire + 0x18, now + uint32_t(step));
  }
}

}

