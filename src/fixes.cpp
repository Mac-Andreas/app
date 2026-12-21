#include "options.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <cfenv>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <execinfo.h>
#include <map>
#include <mutex>
#include <string>
#include <unordered_set>
#include <vector>

#include "x86/lifted.h"

namespace recomp {
extern void (*g_guest_free_watch)(uint64_t addr, uint64_t size);
}
#include "x86/runtime.h"
#include "runtime/vsync.h"

#if __has_include("asi.inc")
#include "asi.inc"
#else
constexpr struct {
  const char* name;
  uint32_t base;
  bool load;
  const char* sha;
} kAsiPlugins[] = {{nullptr, 0, false, nullptr}};
#endif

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
void f_0156CD80_lifted(Ctx& c);
void f_004E0A70_lifted(Ctx& c);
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

void f_0156CD80(Ctx& c) {
  constexpr uint32_t kChannels = 0x008E3FFC, kOnThread = 0x008E3FE4, kWaitForSingleObject = 0x00858088;
  if (!Rd32(kOnThread) || Rd8(0x0156CD9D) != 0x8B) return f_0156CD80_lifted(c);
  const uint32_t channel = Rd32(kChannels) + Rd32(c.esp + 4) * 0x30;
  while (Rd32(channel + 0x04)) {
    Wr8(channel + 0x0D, 1);
    std::atomic_thread_fence(std::memory_order_seq_cst);
    if (!Rd32(channel + 0x04)) break;
    CallGuest(c, Rd32(kWaitForSingleObject), {Rd32(channel + 0x14), 20});
  }
  Wr8(channel + 0x0E, 0);
  c.eax = Rd32(channel + 0x10);
  c.esp += 4;
}

void f_004E0A70(Ctx& c) {
  constexpr uint32_t kNew = 0x0082119A, kSize = 0x1F84;
  struct Beats {
    uint32_t tracks = 0, track = 0;
    std::array<uint8_t, kSize> data;
  };
  static std::array<Beats, 4> kept;
  static size_t next = 0;
  const uint32_t tracks = c.ecx, track = Rd32(c.esp + 4);
  for (const Beats& b : kept)
    if (b.tracks && b.tracks == tracks && b.track == track) {
      const uint32_t to = uint32_t(CallGuest(c, kNew, {kSize}));
      if (!to) break;
      std::memcpy(g_guest_base + to, b.data.data(), kSize);
      c.eax = to;
      c.esp += 8;
      return;
    }
  f_004E0A70_lifted(c);
  if (!c.eax) return;
  Beats& b = kept[next++ % kept.size()];
  std::memcpy(b.data.data(), g_guest_base + c.eax, kSize);
  b.tracks = tracks;
  b.track = track;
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
void VehicleSoundsOnce() {
  static bool done = false;
  if (done) return;
  done = true;
  constexpr uint32_t kTable = 0x00860AF0, kCount = 232, kEach = 36;
  const char* packs = std::getenv("SA_PACKS_DIR");
  if (!packs || !*packs) return;
  FILE* f = std::fopen((std::string(packs) + "/sounds/vehicle-audio.bin").c_str(), "rb");
  if (!f) return;
  uint8_t head[8], t[kCount * kEach];
  const bool ok = std::fread(head, 1, 8, f) == 8 && std::memcmp(head, "VAUD", 4) == 0 && head[4] == (kCount & 0xFF) &&
                  head[5] == (kCount >> 8) && head[6] == kEach && head[7] == 0 && std::fread(t, 1, sizeof t, f) == sizeof t;
  std::fclose(f);
  if (!ok) return;
  int changed = 0;
  for (uint32_t i = 0; i < kCount; i++) {
    bool differs = false;
    for (uint32_t b = 0; b < kEach; b++)
      if (Rd8(kTable + i * kEach + b) != t[i * kEach + b]) {
        Wr8(kTable + i * kEach + b, t[i * kEach + b]);
        differs = true;
      }
    changed += differs;
  }
  std::fprintf(stderr, "[macandreas] vehicle sounds: %d vehicles as the sound mod has them\n", changed);
}
void f_005B4E60(Ctx& c) {
  VehicleSoundsOnce();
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

void f_007F37C0_lifted(Ctx& c);
void f_007F3820_lifted(Ctx& c);
void f_007FDE70_lifted(Ctx& c);
namespace {
std::mutex g_textures_mu;
std::unordered_set<uint32_t> g_textures;
bool TextureGuardOn() {
  static const bool on = [] {
    const char* e = std::getenv("SA_TEXTURE_GUARD");
    return !e || *e != '0';
  }();
  return on;
}
struct Freed {
  uint64_t size;
  int n;
  void* frames[16];
};
std::mutex g_freed_mu;
std::map<uint64_t, Freed> g_freed;
std::deque<uint64_t> g_freed_order;
void WatchFrees(uint64_t addr, uint64_t size) {
  Freed f;
  f.size = size;
  f.n = backtrace(f.frames, 16);
  std::lock_guard<std::mutex> l(g_freed_mu);
  g_freed[addr] = f;
  g_freed_order.push_back(addr);
  while (g_freed_order.size() > 400000) {
    g_freed.erase(g_freed_order.front());
    g_freed_order.pop_front();
  }
}
const bool g_texture_watch = [] {
  const char* e = std::getenv("SA_TEXTURE_WATCH");
  if (e && *e == '1') recomp::g_guest_free_watch = WatchFrees;
  return e && *e == '1';
}();
void SayFreedBlock(uint32_t p) {
  std::lock_guard<std::mutex> l(g_freed_mu);
  auto it = g_freed.upper_bound(p);
  if (it != g_freed.begin() && (--it, p < it->first + it->second.size)) {
    std::fprintf(stderr, "  in the block %08llX, %llu bytes, freed by:\n", (unsigned long long)it->first,
                 (unsigned long long)it->second.size);
    backtrace_symbols_fd(it->second.frames, it->second.n, 2);
  } else {
    std::fprintf(stderr, "  in no block freed since the watch began\n");
  }
}
}
void f_007F37C0(Ctx& c) {
  f_007F37C0_lifted(c);
  if (c.eax && TextureGuardOn()) {
    std::lock_guard<std::mutex> l(g_textures_mu);
    g_textures.insert(c.eax);
  }
}
void f_007F3820(Ctx& c) {
  const uint32_t texture = Rd32(c.esp + 4);
  if (texture && TextureGuardOn() && int32_t(Rd32(texture + 0x54)) <= 1) {
    std::lock_guard<std::mutex> l(g_textures_mu);
    g_textures.erase(texture);
  }
  f_007F3820_lifted(c);
}
void f_007FDE70(Ctx& c) {
  const uint32_t texture = Rd32(c.esp + 4);
  if (texture && TextureGuardOn()) {
    bool have;
    {
      std::lock_guard<std::mutex> l(g_textures_mu);
      have = g_textures.count(texture) != 0;
    }
    if (!have) {
      static uint64_t times = 0;
      if (times++ < 5 || (times & (times - 1)) == 0) {
        std::fprintf(stderr, "game: %08X isn't a texture (drawn from %08X): drawn without one (%llu so far)\n", texture,
                     Rd32(c.esp), (unsigned long long)times);
        if (g_texture_watch && times <= 3) SayFreedBlock(texture);
      }
      Wr32(c.esp + 4, 0);
    }
  }
  f_007FDE70_lifted(c);
}

void f_0070BA00_lifted(Ctx& c);
namespace {
constexpr uint32_t kLampPoolReturn = 0x006FD431, kLampFactorAt = 0x006FD3BC;
constexpr uint32_t kSpriteBright = 0x00B7C4E4, kFarClip = 0x00B7C4F0, kFogStart = 0x00B7C4F4, kLightOnGround = 0x00B7C4F8;
float PoolF(uint32_t va) {
  const uint32_t b = Rd32(va);
  float f;
  std::memcpy(&f, &b, 4);
  return f;
}
void PoolPut(uint32_t va, float f) {
  uint32_t b;
  std::memcpy(&b, &f, 4);
  Wr32(va, b);
}
float FogThick() {
  const float far = PoolF(kFarClip), fog = PoolF(kFogStart);
  return fog < 0.0f && far > 1.0f ? std::clamp(-fog / (far - fog), 0.0f, 1.0f) : 0.0f;
}
float FogClear(float x, float y, float z) {
  const float far = PoolF(kFarClip), from = std::max(PoolF(kFogStart), 0.0f);
  const uint32_t cm = Rd32(0x00B6F03C), cam = cm ? cm + 0x30 : 0x00B6F02C;
  const float away = std::hypot(PoolF(cam) - x, PoolF(cam + 4) - y, PoolF(cam + 8) - z);
  return far > from + 1.0f ? std::clamp((far - away) / (far - from), 0.0f, 1.0f) : 1.0f;
}
uint32_t LampPoolTexture(Ctx& c) {
  static uint32_t texture = 0;
  static bool tried = false;
  if (tried) return texture;
  tried = true;
  constexpr uint32_t kSide = 128;
  const uint32_t ecx = c.ecx, edx = c.edx;
  const uint32_t raster = uint32_t(recomp::CallGuest(c, 0x007FB230, {kSide, kSide, 32, 0x0504}));
  const uint32_t pixels = raster ? uint32_t(recomp::CallGuest(c, 0x007FB2D0, {raster, 0, 1})) : 0;
  if (pixels) {
    const uint32_t stride = std::max<uint32_t>(Rd32(raster + 0x18), kSide * 4);
    for (uint32_t y = 0; y < kSide; y++) {
      uint8_t* row = recomp::GPtr(pixels + y * stride);
      for (uint32_t x = 0; x < kSide; x++) {
        const float dx = (float(x) + 0.5f) / (kSide / 2) - 1.0f, dy = (float(y) + 0.5f) / (kSide / 2) - 1.0f;
        const float r = std::sqrt(dx * dx + dy * dy);
        float light = 0;
        if (r < 1.0f) {
          const float fall = std::pow(1.0f + (r * 2.4f) * (r * 2.4f), -1.5f);
          const float t = std::clamp((1.0f - r) / 0.55f, 0.0f, 1.0f);
          light = fall * t * t * (3.0f - 2.0f * t);
        }
        const uint8_t v = uint8_t(std::lround(255.0f * light));
        row[x * 4] = row[x * 4 + 1] = row[x * 4 + 2] = v;
        row[x * 4 + 3] = 255;
      }
    }
    recomp::CallGuest(c, 0x007FAEC0, {raster});
    texture = uint32_t(recomp::CallGuest(c, 0x007F37C0, {raster}));
    if (texture) Wr32(texture + 0x50, 0x3302);
  }
  c.ecx = ecx;
  c.edx = edx;
  return texture;
}

struct Lamp {
  float x, y, z, light;
  uint32_t seen;
};
std::vector<Lamp> g_lamps;
constexpr uint32_t kGameMs = 0x00B7CB84, kLampKept = 15000;
void SeeLamp(uint32_t pos, float light) {
  const uint32_t now = Rd32(kGameMs);
  const Lamp at{PoolF(pos), PoolF(pos + 4), PoolF(pos + 8), light, now};
  for (Lamp& l : g_lamps)
    if (std::abs(l.x - at.x) < 0.5f && std::abs(l.y - at.y) < 0.5f && std::abs(l.z - at.z) < 1.0f) {
      l = at;
      return;
    }
  std::erase_if(g_lamps, [&](const Lamp& l) { return now - l.seen > kLampKept; });
  if (g_lamps.size() < 256) g_lamps.push_back(at);
}
}
void f_0070BA00(Ctx& c) {
  static const bool on = [] {
    const char* e = std::getenv("SA_LAMP_POOLS");
    return !e || *e != '0';
  }();
  const uint32_t a = c.esp;
  if (!on || Rd32(a) != kLampPoolReturn || (Rd32(a + 0x08) & 0xFF) != 2) {
    f_0070BA00_lifted(c);
    return;
  }
  const uint32_t light = c.esi;
  const int r = Rd8(light + 0x10), g = Rd8(light + 0x11), b = Rd8(light + 0x12), strength = Rd8(light + 0x29);
  const int peak = std::max({r, g, b}), least = std::min({r, g, b});
  const int given = std::max({int32_t(Rd32(a + 0x28)), int32_t(Rd32(a + 0x2C)), int32_t(Rd32(a + 0x30))});
  if (peak > 0 && strength > 0 && given > 0) {
    const uint32_t at = Rd32(kLampFactorAt);
    float factor = at ? PoolF(at) : 1.0f / 256.0f;
    if (!(factor > 1e-5f && factor < 10.0f)) factor = 1.0f / 256.0f;
    const float glow = std::max(PoolF(kSpriteBright) * 0.1f, 0.01f);
    const float lit = std::clamp(float(given) / (float(peak * strength) * factor * glow), 0.0f, 1.0f);
    const float ground = std::clamp(PoolF(kLightOnGround) * 0.1f, 0.0f, 1.0f) * std::clamp(glow / 0.1f, 0.0f, 1.0f);
    const uint32_t pos = Rd32(a + 0x10);
    const float clear = FogClear(PoolF(pos), PoolF(pos + 4), PoolF(pos + 8)), thick = FogThick();
    const bool indoors = Rd32(kCurrArea) != 0;
    const float most = least * 10 < peak ? 60.0f : 125.0f;
    const float want = most * (1.0f - std::exp(-float(strength) / 40.0f * (indoors ? 0.5f : 1.1f))) * lit * ground * clear *
                       (1.0f - 0.15f * thick);
    const float k = want / float(peak);
    Wr32(a + 0x28, uint32_t(std::clamp(int(std::lround(float(r) * k)), 0, 255)));
    Wr32(a + 0x2C, uint32_t(std::clamp(int(std::lround(float(g) * k)), 0, 255)));
    Wr32(a + 0x30, uint32_t(std::clamp(int(std::lround(float(b) * k)), 0, 255)));
    if (const uint32_t texture = LampPoolTexture(c)) {
      Wr32(a + 0x0C, texture);
      const float size = std::abs(PoolF(a + 0x14));
      const float wider = std::clamp(13.0f / std::max(size, 0.1f), 1.0f, 1.6f) * (1.0f + 0.35f * thick);
      for (uint32_t o : {0x14u, 0x18u, 0x1Cu, 0x20u}) PoolPut(a + o, PoolF(a + o) * wider);
    }
    if (PoolF(a + 0x3C) > 120.0f) PoolPut(a + 0x3C, 120.0f);
    if (strength >= 20 && least * 10 >= peak) SeeLamp(pos, lit * ground * std::min(1.0f, float(strength) / 40.0f) * (1.0f - 0.5f * thick));
    static const bool say = std::getenv("SA_LAMP_DEBUG") != nullptr;
    static int said = 0;
    if (say && said < 3000 && ++said % 25 == 1)
      std::fprintf(stderr, "lamp: at %.1f, %.1f, %.1f light %d %d %d x%d, lit %.2f glow %.2f ground %.2f clear %.2f thick %.2f, game's %d -> %d %d %d, %.1f m\n",
                   PoolF(pos), PoolF(pos + 4), PoolF(pos + 8), r, g, b, strength, lit, glow, ground, clear, thick, given,
                   int(Rd32(a + 0x28)), int(Rd32(a + 0x2C)), int(Rd32(a + 0x30)), PoolF(a + 0x14));
  }
  f_0070BA00_lifted(c);
}

bool NaturalFogOn() {
  static const bool on = [] {
    const char* e = std::getenv("SA_FOG");
    return !e || *e != '0';
  }();
  return on;
}
void f_006FC180_lifted(Ctx& c);
void f_006FC180(Ctx& c) {
  const uint32_t a = c.esp, from = Rd32(a);
  const float thick = NaturalFogOn() && !(from >= 0x006FC5A0 && from < 0x006FC7A0) ? FogThick() : 0.0f;
  if (thick > 0.05f) {
    const uint32_t on = Rd32(a + 0x08), pos = Rd32(a + 0x1C);
    uint32_t at = on ? 0 : pos;
    if (on) {
      constexpr uint32_t kSizes[] = {0x7C4, 0xA18, 0x38, 0x19C, 0x38};
      for (uint32_t k = 0; k < 5 && !at; k++) {
        const uint32_t pool = Rd32(0x00B74490 + 4 * k), first = pool ? Rd32(pool) : 0, count = pool ? Rd32(pool + 8) : 0;
        if (!first || on < first || on >= first + count * kSizes[k] || (on - first) % kSizes[k]) continue;
        const uint32_t matrix = Rd32(on + 0x14);
        at = matrix ? matrix + 0x30 : on + 4;
      }
    }
    if (at) {
      const float through = std::sqrt(FogClear(PoolF(at), PoolF(at + 4), PoolF(at + 8)));
      for (uint32_t o : {0x0Cu, 0x10u, 0x14u}) Wr32(a + o, uint32_t(std::lround(float(Rd32(a + o) & 0xFF) * through)));
    }
    PoolPut(a + 0x20, PoolF(a + 0x20) * (1.0f + 1.4f * thick));
  }
  f_006FC180_lifted(c);
}

void f_0070E780_lifted(Ctx& c);
void f_0070E780(Ctx& c) {
  const uint32_t a = c.esp, from = Rd32(a);
  if (from >= 0x007002D0 && from < 0x00700B70) {
    const int32_t r = int32_t(Rd32(a + 0x18)), g = int32_t(Rd32(a + 0x1C)), b = int32_t(Rd32(a + 0x20));
    const int32_t peak = std::max({r, g, b});
    constexpr int32_t kMost = 150;
    if (peak > kMost || std::min({r, g, b}) < 0) {
      const float k = peak > kMost ? float(kMost) / float(peak) : 1.0f;
      for (uint32_t o : {0x18u, 0x1Cu, 0x20u})
        Wr32(a + o, uint32_t(std::clamp(int(std::lround(float(int32_t(Rd32(a + o))) * k)), 0, 255)));
    }
    static const bool say = std::getenv("SA_LAMP_DEBUG") != nullptr;
    static int said = 0;
    if (say && peak > kMost && said++ < 40)
      std::fprintf(stderr, "lamp fog: %d %d %d -> %d %d %d, intensity %d\n", r, g, b, int(Rd32(a + 0x18)), int(Rd32(a + 0x1C)),
                   int(Rd32(a + 0x20)), int(int16_t(Rd32(a + 0x24))));
  }
  f_0070E780_lifted(c);
}

void f_007EF450_lifted(Ctx& c);
void f_007EF450(Ctx& c) {
  static const bool on = [] {
    const char* e = std::getenv("SA_FOG_SOFT");
    return !e || *e != '0';
  }();
  const uint32_t a = c.esp, from = Rd32(a);
  if (!on || from < 0x00716C90 || from >= 0x00717230) {
    f_007EF450_lifted(c);
    return;
  }
  constexpr int kWispLayers = 4;
  constexpr float kWispStep = 0.6f;
  constexpr uint32_t kVertex = 0x24, kColour = 0x18;
  const uint32_t verts = Rd32(a + 4), count = Rd32(a + 8), matrix = Rd32(a + 0x0C), flags = Rd32(a + 0x10);
  const uint32_t cm = Rd32(0x00B6F03C), cam = cm ? cm + 0x30 : 0x00B6F02C;
  const float cx = PoolF(cam), cy = PoolF(cam + 4), cz = PoolF(cam + 8);
  if (!verts || !count || count > 0x800) {
    f_007EF450_lifted(c);
    return;
  }
  for (uint32_t i = 0; i < count; i++) {
    const uint32_t at = verts + i * kVertex + kColour, colour = Rd32(at), alpha = colour >> 24;
    Wr32(at, (colour & 0x00FFFFFF) | (((alpha + kWispLayers / 2) / kWispLayers) << 24));
  }
  const uint32_t ecx = c.ecx, edx = c.edx;
  for (int layer = 0; layer + 1 < kWispLayers; layer++) {
    if (recomp::CallGuest(c, 0x007EF450, {verts, count, matrix, flags})) {
      recomp::CallGuest(c, 0x007EF6B0, {3});
      recomp::CallGuest(c, 0x007EF520, {});
    }
    for (uint32_t i = 0; i < count; i++) {
      const uint32_t at = verts + i * kVertex;
      const float x = PoolF(at), y = PoolF(at + 4), z = PoolF(at + 8);
      const float away = std::hypot(x - cx, y - cy, z - cz);
      if (away < 0.5f) continue;
      const float k = std::min(kWispStep, away * 0.2f) / away;
      PoolPut(at, x + (cx - x) * k);
      PoolPut(at + 4, y + (cy - y) * k);
      PoolPut(at + 8, z + (cz - z) * k);
    }
  }
  c.ecx = ecx;
  c.edx = edx;
  f_007EF450_lifted(c);
}

void FogFrame() {
  static const float density = [] { const char* e = std::getenv("SA_FOG_DENSITY"); return e ? float(std::atof(e)) : 0.0f; }();
  static const float height = [] { const char* e = std::getenv("SA_FOG_HEIGHT"); return e ? float(std::atof(e)) : 0.0f; }();
  static float ground = 0;
  static bool had = false;
  recomp::NaturalFog fog;
  const uint32_t ped = Rd32(0x00B7CD98), matrix = ped ? Rd32(ped + 0x14) : 0;
  if (NaturalFogOn() && matrix && !Rd32(kCurrArea)) {
    static float px = 0, py = 0;
    const float x = PoolF(matrix + 0x30), y = PoolF(matrix + 0x34), z = PoolF(matrix + 0x38) - 1.0f;
    const bool moved = std::hypot(x - px, y - py) > 40.0f, standing = (Rd8(ped + 0x46C) & 1) != 0;
    if (!had || moved) ground = z - (standing ? 0.0f : 6.0f);
    else if (standing) ground += (z - ground) * 0.02f;
    else if (z < ground) ground = z;
    px = x;
    py = y;
    had = true;
    const float thick = std::min(FogThick() / 0.57f, 1.0f);
    fog.density = density > 0 ? density : 1.4f + 3.8f * thick;
    fog.height = height > 0 ? height : 300.0f * std::pow(0.2f, thick);
    fog.ground = ground;
    fog.up = 2;
  } else {
    had = false;
  }
  recomp::SetNaturalFog(fog);
}

void f_00707CA0_lifted(Ctx& c);
void f_00707CA0(Ctx& c) {
  static const bool on = [] {
    const char* e = std::getenv("SA_LAMP_SHADOWS");
    return !e || *e != '0';
  }();
  const uint32_t entity = Rd32(c.esp + 4);
  if (!on || !entity || g_lamps.empty() || Rd32(kCurrArea)) {
    f_00707CA0_lifted(c);
    return;
  }
  const uint32_t matrix = Rd32(entity + 0x14), at = matrix ? matrix + 0x30 : entity + 4, now = Rd32(kGameMs);
  const float x = PoolF(at), y = PoolF(at + 4), z = PoolF(at + 8);
  float lx = 0, ly = 0, lz = 0, lamps = 0;
  for (const Lamp& l : g_lamps) {
    if (now - l.seen > kLampKept) continue;
    const float dx = l.x - x, dy = l.y - y, up = l.z - z;
    if (up < 1.0f || up > 14.0f) continue;
    const float h = up + 1.0f, d2 = dx * dx + dy * dy;
    if (d2 > 24.0f * 24.0f) continue;
    const float w = l.light * std::pow(1.0f + d2 / (h * h), -1.5f), n = std::sqrt(d2 + h * h);
    lx += w * dx / n;
    ly += w * dy / n;
    lz += w * h / n;
    lamps += w;
  }
  if (lamps < 0.004f) {
    f_00707CA0_lifted(c);
    return;
  }
  constexpr uint32_t kToSun = 0x00B7CA50, kSunNow = 0x00B79FD0, kStrength = 0x00B7C4E8;
  const uint32_t sun = kToSun + Rd32(kSunNow) * 0x0C;
  const float sx = PoolF(sun), sy = PoolF(sun + 4), sz = PoolF(sun + 8);
  const uint16_t strength = Rd16(kStrength);
  const float m = lamps / (lamps + 0.06f);
  float tx = lx / lamps * m + sx * (1 - m), ty = ly / lamps * m + sy * (1 - m), tz = lz / lamps * m + sz * (1 - m);
  const float side = std::sqrt(tx * tx + ty * ty);
  tz = std::max(tz, side * 0.45f);
  if (side < 0.12f) tx += 0.12f;
  const float n = std::sqrt(tx * tx + ty * ty + tz * tz);
  PoolPut(sun, tx / n);
  PoolPut(sun + 4, ty / n);
  PoolPut(sun + 8, tz / n);
  const float thick = FogThick();
  Wr16(kStrength, uint16_t(std::lround(float(int16_t(strength)) * (1 - m) + 190.0f * (1.0f - 0.6f * thick) * m)));
  static const bool say = std::getenv("SA_LAMP_DEBUG") != nullptr;
  static int said = 0;
  if (say && said < 2000 && ++said % 40 == 1)
    std::fprintf(stderr, "lamp shadow: %08X at %.1f, %.1f: %zu lamps, light %.3f, %.0f%% theirs, to %.2f, %.2f, %.2f (the sky %.2f, %.2f, %.2f at %d)\n",
                 entity, x, y, g_lamps.size(), lamps, m * 100, tx / n, ty / n, tz / n, sx, sy, sz, int16_t(strength));
  f_00707CA0_lifted(c);
  PoolPut(sun, sx);
  PoolPut(sun + 4, sy);
  PoolPut(sun + 8, sz);
  Wr16(kStrength, strength);
}

}

namespace recomp::native::lively {
namespace {

using lift::Rd;
namespace run = x87::run;

constexpr uint32_t kAtan2Table = 0x7A0E0;
constexpr uint32_t kAtan2Normal = 0x6E9F0;
constexpr uint32_t kAtan2ZeroX = 0x6EA80;
constexpr uint32_t kAtan2ZeroY = 0x6EA50;
constexpr uint32_t kClassTable = 0x77A5E;
constexpr uint32_t kGuardCheckPtr = 0x721BC;
constexpr uint32_t kGuardCheck = 0x57745;
constexpr uint32_t kCookie = 0x82000;
constexpr uint32_t kUserMatherr = 0x83A1C;
constexpr uint32_t kFastFlag = 0x83A40;

constexpr uint16_t kC0 = 0x0100, kC1 = 0x0200, kC2 = 0x0400, kC3 = 0x4000;
constexpr uint32_t kCrtCw = 0x137F;
constexpr uint32_t kHalfPiAt = 0x77A3A;
constexpr run::V kPi = {0xC90FDAA22168C235ull, 0x4000};
constexpr run::V kHalfPi = {0xC90FDAA22168C235ull, 0x3FFF};

uint32_t Rd32(uint32_t va) { return Rd<uint32_t>(g_guest_base, va); }

uint32_t Base() {
  static const uint32_t base = [] {
    uint32_t b = 0;
    for (int i = 0; kAsiPlugins[i].name; i++)
      if (!std::strcmp(kAsiPlugins[i].name, "LivelyVehiclePhysics.asi") &&
          !std::strncmp(kAsiPlugins[i].sha, "a8d2ad3dfa69", 12))
        b = kAsiPlugins[i].base;
    if (!b) return 0u;
    static const uint8_t kHead[16] = {5, 'a', 't', 'a', 'n', '2', 0, 0, 0, 0, 0, 0, 0, 2, 0x10, 0};
    static const uint8_t kClasses[16] = {8, 4, 8, 8, 8, 4, 8, 8, 0, 4, 12, 8, 0, 4, 12, 8};
    static const uint8_t kRet0[3] = {0xC2, 0, 0};
    const run::V pi = run::ConstValue(kCrtCw, x87::Const::Pi);
    const bool ok = pi.sig == kPi.sig && pi.se == kPi.se &&
                    !std::memcmp(g_guest_base + b + kAtan2Table, kHead, 16) &&
                    Rd32(b + kAtan2Table + 0x10) == b + kAtan2Normal &&
                    Rd32(b + kAtan2Table + 0x14) == b + kAtan2ZeroX &&
                    Rd32(b + kAtan2Table + 0x20) == b + kAtan2ZeroY &&
                    Rd32(b + kAtan2Table + 0x24) == b + kAtan2ZeroY &&
                    !std::memcmp(g_guest_base + b + kClassTable, kClasses, 16) &&
                    Rd32(b + kGuardCheckPtr) == b + kGuardCheck &&
                    !std::memcmp(g_guest_base + b + kGuardCheck, kRet0, 3) &&
                    lift::Rd<uint64_t>(g_guest_base, b + kHalfPiAt) == kHalfPi.sig &&
                    lift::Rd<uint16_t>(g_guest_base, b + kHalfPiAt + 8) == kHalfPi.se;
    if (!ok) std::fprintf(stderr, "game: Lively Vehicle Physics' atan2 is not the one known: lifted\n");
    return ok ? b : 0u;
  }();
  return base;
}

bool Normal(const x87::F80& v) { return uint32_t(v.se & 0x7FFF) - 1 < 0x7FFE && (v.sig >> 63); }

uint16_t Sw(uint16_t sw, uint32_t flags, bool up) { return uint16_t(((sw | flags) & ~kC1) | (up ? kC1 : 0)); }

bool PiMinus(run::V r, run::V pi, run::RV* out) {
  const int d = int(pi.se) - int(r.se & 0x7FFF);
  if (d < 1 || d > 63 || !(r.sig >> 63) || (r.se & 0x8000)) return false;
  const uint64_t yh = r.sig >> d, yl = r.sig << (64 - d);
  uint64_t lo = 0 - yl, hi = pi.sig - yh - (yl != 0);
  uint64_t exp = pi.se;
  if (!(hi >> 63)) {
    hi = hi << 1 | lo >> 63;
    lo <<= 1;
    exp--;
  }
  const bool up = lo > (1ull << 63) || (lo == (1ull << 63) && (hi & 1));
  if (up && ++hi == 0) {
    hi = 1ull << 63;
    exp++;
  }
  *out = {hi, exp | (lo ? uint64_t(0x20) << 16 : 0) | uint64_t(up) << 32};
  return true;
}

bool Atan2(Ctx& c, uint32_t base) {
  x87::State& s = c.fpu;
  const uint32_t cw = s.cw, t0 = s.top, t1 = (t0 + 1) & 7;
  const uint8_t empty = s.empty;
  if ((cw & 0x3F) != 0x3F || ((empty >> t0) & 1) || ((empty >> t1) & 1)) return false;
  const x87::F80 x = s.r[t0], y = s.r[t1];
  const bool nx = Normal(x), ny = Normal(y), zx = !(x.se & 0x7FFF), zy = !(y.se & 0x7FFF);
  if (!(nx || zx) || !(ny || zy)) return false;
  const bool sx = x.se >> 15, sy = y.se >> 15;
  const uint32_t cookie = Rd32(base + kCookie), fast = Rd32(base + kFastFlag);
  const bool matherr = std::rotr(Rd32(base + kUserMatherr) ^ cookie, int(cookie & 31)) != 0;
  const uint16_t sw = s.sw;
  uint32_t flags = 0;
  if (matherr) flags = run::Flags(run::StoreF64Fast(cw, run::ToV(y))) | run::Flags(run::StoreF64Fast(cw, run::ToV(x)));
  s.cw = kCrtCw;
  const uint16_t ycc = ny ? kC2 : y.sig ? kC3 | kC2 : kC3;
  s.sw = uint16_t(((sw | flags) & ~(kC0 | kC1 | kC2 | kC3)) | ycc);
  uint32_t column = 0, ecx = (sy ? 0x400u : 0) | (sx ? 0x4u : 0);
  run::V r;
  if (nx && ny) {
    s.r[t0].se &= 0x7FFF;
    s.r[t1].se &= 0x7FFF;
    x87::Patan(s);
    r = run::ToV(s.r[t1]);
    if (sx) {
      run::RV d;
      if (!PiMinus(r, kPi, &d)) d = run::ArithFast(kCrtCw, x87::Op::SubR, r, kPi);
      s.r[t0] = run::ToF80(kPi);
      r = run::Val(d);
      s.sw = Sw(s.sw, run::Flags(d), run::Up(d));
    }
    if (sy) {
      r.se ^= 0x8000;
      s.sw &= uint16_t(~kC1);
    }
    s.r[t1] = run::ToF80(r);
  } else {
    column = (zx ? 4 : 0) + (zy ? 16 : 0);
    if (zx && !zy) {
      r = kHalfPi;
      ecx = sy ? 0x404u : 0;
    } else {
      r = sx ? kPi : run::V{0, 0};
    }
    if (sy) r.se ^= 0x8000;
    s.r[t1] = run::ToF80(r);
    s.empty = uint8_t(empty | (1u << t0));
    s.top = uint8_t(t1);
    s.sw &= uint16_t(~kC1);
  }
  if (!fast) {
    const run::SV d = run::StoreF64Fast(kCrtCw, r);
    const uint32_t e = uint32_t(d.bits >> 52) & 0x7FF;
    if (nx && ny && (e == 0 || e == 0x7FF)) {
      s.r[t0] = x;
      s.r[t1] = y;
      s.top = uint8_t(t0);
      s.empty = empty;
      s.sw = sw;
      s.cw = cw;
      return false;
    }
    s.sw = Sw(s.sw, run::Flags(d), run::Up(d));
  }
  s.cw = (cw & 0x1F3F) | 0x40;
  Flags f;
  UnpackEFlags(f, c.eflags);
  if (fast)
    (void)lift::Sub<4>(f, fast, 0);
  else
    (void)lift::Logic<2>(f, 0x20);
  c.eflags = PackEFlags(f);
  c.eax = fast ? column : 0x20;
  c.ecx = ecx;
  c.edx = base + kAtan2Table;
  c.ret_to = Rd32(c.esp);
  c.esp += 4;
  return true;
}

bool SameFpu(const x87::State& a, const x87::State& b) {
  for (int i = 0; i < 8; i++)
    if (a.r[i].sig != b.r[i].sig || a.r[i].se != b.r[i].se) return false;
  return a.cw == b.cw && a.sw == b.sw && a.empty == b.empty && a.top == b.top &&
         a.unmasked_fault == b.unmasked_fault && a.fip == b.fip && a.fdp == b.fdp && a.fop == b.fop;
}
bool SameCpu(const Ctx& a, const Ctx& b) {
  return a.eax == b.eax && a.ecx == b.ecx && a.edx == b.edx && a.ebx == b.ebx && a.esp == b.esp &&
         a.ebp == b.ebp && a.esi == b.esi && a.edi == b.edi && a.eflags == b.eflags && a.ret_to == b.ret_to;
}

}

void _CIatan2(Ctx& c, GuestFn original) {
  static const bool native = [] {
    const char* e = std::getenv("SA_LVP_ATAN2_NATIVE");
    return !e || *e != '0';
  }();
  const uint32_t base = native ? Base() : 0;
  if (!base) return original(c);
  static const bool check = std::getenv("SA_LVP_ATAN2_CHECK") != nullptr;
  if (!check) {
    if (!Atan2(c, base)) original(c);
    return;
  }
  static uint64_t calls = 0, natives = 0, differ = 0;
  Ctx mine = c;
  const x87::F80 x = c.fpu.r[c.fpu.top], y = c.fpu.r[(c.fpu.top + 1) & 7];
  const uint32_t cw = c.fpu.cw;
  const bool done = Atan2(mine, base);
  original(c);
  if (done) {
    natives++;
    if ((!SameFpu(mine.fpu, c.fpu) || !SameCpu(mine, c)) && differ++ < 10) {
      const x87::F80 rm = mine.fpu.r[mine.fpu.top], rc = c.fpu.r[c.fpu.top];
      std::fprintf(stderr,
                   "lvp atan2 check: differs: y %04X:%016llX x %04X:%016llX cw %04X: %04X:%016llX sw %04X "
                   "eax %08X ecx %08X fl %08X, the original's %04X:%016llX sw %04X eax %08X ecx %08X fl %08X\n",
                   y.se, (unsigned long long)y.sig, x.se, (unsigned long long)x.sig, cw, rm.se,
                   (unsigned long long)rm.sig, mine.fpu.sw, mine.eax, mine.ecx, mine.eflags, rc.se,
                   (unsigned long long)rc.sig, c.fpu.sw, c.eax, c.ecx, c.eflags);
    }
  }
  if ((++calls & 0xFFFFF) == 0)
    std::fprintf(stderr, "lvp atan2 check: %llu calls, %llu native, %llu different\n", (unsigned long long)calls,
                 (unsigned long long)natives, (unsigned long long)differ);
}

}
