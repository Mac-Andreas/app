#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include "intro.h"
#include "options.h"
#include "runtime/display.h"
#include "x86/lifted.h"
#include "x86/runtime.h"

namespace macandreas {
bool AsiLoaded(const char* name);
}

namespace recomp::gen {

void f_00746190_lifted(Ctx& c);
void f_00619600_lifted(Ctx& c);
void f_006FF420_lifted(Ctx& c);
void f_0072FC70_lifted(Ctx& c);
void f_00514D60_lifted(Ctx& c);

namespace {

constexpr uint32_t kRwEngineGetCurrentSubSystem = 0x007F2C60;
constexpr uint32_t kRwEngineGetNumVideoModes = 0x007F2CC0;
constexpr uint32_t kRwEngineGetVideoModeInfo = 0x007F2CF0;
constexpr uint32_t kFreeVideoModeList = 0x00745A80;
constexpr uint32_t kCalloc = 0x0072F460;

constexpr uint32_t kModeList = 0x00C920D0;
constexpr uint32_t kModeListSubSystem = 0x008D6248;

constexpr uint32_t kVideoMode = 0x008D6220;
constexpr uint32_t kNoModeChosen = 0x008D6218;
constexpr uint32_t kMenuVideoMode = 0x00BA6820, kMenuDisplayVideoMode = 0x00BA681C;

constexpr uint32_t kRwVideoModeExclusive = 1;

struct VideoMode {
  int32_t width, height, depth;
  uint32_t flags;
};

VideoMode ModeInfo(Ctx& c, int32_t index) {
  c.esp -= 32;
  const uint32_t info = c.esp;
  CallGuest(c, kRwEngineGetVideoModeInfo, {info, uint32_t(index)});
  VideoMode m{int32_t(Rd32(info)), int32_t(Rd32(info + 4)), int32_t(Rd32(info + 8)),
              Rd32(info + 12)};
  c.esp += 32;
  return m;
}

bool Selectable(const VideoMode& m) {
  return (m.flags & kRwVideoModeExclusive) && m.width >= 640 && m.height >= 480 && m.depth == 32;
}

}

void f_00745AF5(Ctx& c) {
  const bool refresh = c.eax != 0;
  if (refresh) {
    if (uint32_t(CallGuest(c, kRwEngineGetCurrentSubSystem, {})) == Rd32(kModeListSubSystem)) {
      c.eax = Rd32(kModeList);
      c.esp += 4;
      return;
    }
    CallGuest(c, kFreeVideoModeList, {});
  }
  Wr32(kModeListSubSystem, uint32_t(CallGuest(c, kRwEngineGetCurrentSubSystem, {})));
  const int32_t n = int32_t(CallGuest(c, kRwEngineGetNumVideoModes, {}));
  const uint32_t list = uint32_t(CallGuest(c, kCalloc, {uint32_t(n), 4, 0}));
  Wr32(kModeList, list);
  for (int32_t i = 0; i < n; i++) {
    const VideoMode m = ModeInfo(c, i);
    uint32_t name = 0;
    if (Selectable(m)) {
      name = uint32_t(CallGuest(c, kCalloc, {100, 1, 0}));
      char s[100];
      if (macandreas::AsiLoaded("TrueMenuSA.asi"))
        std::snprintf(s, sizeof s, "%d X %d", m.width, m.height);
      else
        std::snprintf(s, sizeof s, "%d X %d X %d", m.width, m.height, m.depth);
      PutStr(name, s);
    }
    Wr32(list + 4 * uint32_t(i), name);
  }
  c.eax = list;
  c.esp += 4;
}

struct NpuLimit {
  int side;
  long pixels;
};
NpuLimit NpuMax() {
  const char* u = std::getenv("SA_NPU_UPSCALE");
  const char* g = std::getenv("SA_NPU_FRAMEGEN");
  const float scale = u ? float(std::atof(u)) : 1.0f;
  const bool gen = g && *g == '1';
  if (scale <= 1.01f && !gen) return {0, 0};
  NpuLimit l{1280, 1280L * 1280};
  if (gen) l.pixels = 1280L * 720;
  if (scale > 1.9f) l = {960, std::min(l.pixels, 960L * 960)};
  return l;
}

void f_00746190(Ctx& c) {
  const uint32_t no_mode = Rd32(kNoModeChosen);
  int dw = 0, dh = 0;
  DesktopSize(&dw, &dh);
  const int32_t n = int32_t(CallGuest(c, kRwEngineGetNumVideoModes, {}));
  int32_t want = -1;
  const NpuLimit lim = NpuMax();
  if (lim.side) {
    const double aspect = dh ? double(dw) / dh : 16.0 / 10.0;
    double best_score = 0;
    for (int32_t i = 0; i < n; i++) {
      const VideoMode m = ModeInfo(c, i);
      if (!Selectable(m) || m.width > lim.side || m.height > lim.side || long(m.width) * m.height > lim.pixels)
        continue;
      const double off = std::abs(double(m.width) / m.height - aspect);
      const double score = double(m.width) * m.height / (1.0 + 50.0 * off);
      if (score > best_score) {
        best_score = score;
        want = i;
      }
    }
  }
  int ww = 0, wh = 0;
  const bool windowed = !lim.side && WindowedSize(&ww, &wh);
  if (windowed) {
    dw = ww;
    dh = wh;
  }
  bool scaled = false;
  if (want < 0) {
    static const float scale = [] {
      const char* e = std::getenv("SA_RENDER_SCALE");
      const float s = e ? float(std::atof(e)) : 1.0f;
      return s >= 0.25f && s <= 2.0f && std::abs(s - 1.0f) > 0.01f ? s : 1.0f;
    }();
    if (scale != 1.0f) {
      const int sw = int(std::lround(float(dw) * scale)) & ~1, sh = int(std::lround(float(dh) * scale)) & ~1;
      for (int32_t i = 0; i < n && want < 0; i++) {
        const VideoMode m = ModeInfo(c, i);
        if (Selectable(m) && m.width == sw && m.height == sh) want = i;
      }
      scaled = want >= 0;
    }
  }
  if (want < 0 && !windowed && macandreas::CurrentOptions().aspect) {
    const double shape = macandreas::CurrentOptions().aspect == 1 ? 1.6 : 16.0 / 9.0;
    long best = 0;
    for (int32_t i = 0; i < n; i++) {
      const VideoMode m = ModeInfo(c, i);
      if (Selectable(m) && std::abs(double(m.width) / m.height - shape) < 0.02 && m.width <= dw &&
          long(m.width) * m.height > best) {
        best = long(m.width) * m.height;
        want = i;
      }
    }
  }
  if (want < 0)
    for (int32_t i = 0; i < n; i++) {
      const VideoMode m = ModeInfo(c, i);
      if (Selectable(m) && m.width == dw && m.height == dh) {
        want = i;
        break;
      }
    }
  if (want >= 0) {
    const VideoMode m = ModeInfo(c, want);
    std::fprintf(stderr, "game: starting at %dx%d%s%s\n", m.width, m.height,
                 lim.side ? " for the Neural Engine" : windowed ? ", the window's" : ", the display's",
                 scaled ? " at its render scale" : "");
    Wr32(kVideoMode, uint32_t(want));
    Wr32(kMenuVideoMode, uint32_t(want));
    Wr32(kMenuDisplayVideoMode, uint32_t(want));
    Wr32(kNoModeChosen, 0);
  }
  f_00746190_lifted(c);
  Wr32(kNoModeChosen, no_mode);
}

namespace {

bool WidescreenFix() {
  static const bool on = [] {
    const char* e = std::getenv("SA_WIDESCREEN");
    return !(e && *e == '0');
  }();
  return on;
}

constexpr uint32_t kScreenWidth = 0x00C17044, kScreenHeight = 0x00C17048;
constexpr uint32_t kAspectRatio = 0x00C3EFA4;
constexpr uint32_t kMenuWidescreen = 0x00BA6793;
constexpr uint32_t kSceneCamera = 0x00C1703C;
constexpr uint32_t kFov = 0x008D5038;

float RdF(uint32_t va) {
  const uint32_t b = Rd32(va);
  float f;
  std::memcpy(&f, &b, 4);
  return f;
}
void WrF(uint32_t va, float f) {
  uint32_t b;
  std::memcpy(&b, &f, 4);
  Wr32(va, b);
}

}

bool WidescreenOn() { return WidescreenFix() && Rd8(kMenuWidescreen) != 0; }

void f_006FF420(Ctx& c) {
  const uint32_t w = Rd32(kScreenWidth), h = Rd32(kScreenHeight);
  if (WidescreenOn() && w && h) {
    WrF(kAspectRatio, float(w) / float(h));
    c.esp += 4;
    return;
  }
  f_006FF420_lifted(c);
}

void f_0072FC70(Ctx& c) {
  if (WidescreenOn() && Rd32(c.esp + 4) == Rd32(kSceneCamera)) {
    const float aspect = RdF(c.esp + 16);
    if (aspect > 4.0f / 3.0f) WrF(c.esp + 12, RdF(c.esp + 12) * aspect * 0.75f);
  }
  f_0072FC70_lifted(c);
}

void f_00514D60(Ctx& c) {
  const float fov = RdF(kFov), aspect = RdF(kAspectRatio);
  const bool widen = WidescreenOn() && aspect > 4.0f / 3.0f + 0.01f && fov > 1.0f && fov < 170.0f;
  if (widen) {
    const double half = std::atan(std::tan(double(fov) * M_PI / 360.0) * double(aspect) * 0.75);
    WrF(kFov, float(half * 360.0 / M_PI));
  }
  f_00514D60_lifted(c);
  if (widen) WrF(kFov, fov);
}

namespace {
constexpr uint32_t kStretchX = 0x00859520;
struct HudShape {
  uint32_t saved = 0;
  bool on = false;
  HudShape() {
    static const bool want = [] {
      const char* e = std::getenv("SA_HUD_WIDE");
      return !(e && *e == '0');
    }();
    const float aspect = RdF(kAspectRatio);
    if (!want || !WidescreenOn() || !(aspect > 4.0f / 3.0f + 0.01f)) return;
    saved = Rd32(kStretchX);
    WrF(kStretchX, (1.0f / 640.0f) * (4.0f / 3.0f) / aspect);
    on = true;
  }
  ~HudShape() {
    if (on) Wr32(kStretchX, saved);
  }
};
}

void f_0058FAE0_lifted(Ctx& c);
void f_0058FAE0(Ctx& c) {
  HudShape shape;
  f_0058FAE0_lifted(c);
}

void f_0058D490_lifted(Ctx& c);
void f_0058D490(Ctx& c) {
  HudShape shape;
  f_0058D490_lifted(c);
}

void f_0058D7D0_lifted(Ctx& c);
void f_0058D7D0(Ctx& c) {
  const float w = float(Rd32(kScreenWidth)), h = float(Rd32(kScreenHeight));
  const float ux = RdF(kStretchX), uy = RdF(0x00859524);
  const float across = w * ux * 47.0f, down = h * uy * 58.0f;
  static const bool square = [] {
    const char* e = std::getenv("SA_HUD_SQUARE_ICON");
    return !e || *e != '0';
  }();
  if (!square || !(w > 0 && h > 0 && across > 0 && down > across + 0.5f)) {
    f_0058D7D0_lifted(c);
    return;
  }
  const uint32_t saved = Rd32(0x00859524);
  WrF(0x00859524, across / (h * 58.0f));
  f_0058D7D0_lifted(c);
  Wr32(0x00859524, saved);
}

void f_00619600(Ctx& c) {
  f_00619600_lifted(c);
  macandreas::ApplyFrameLimit();
}

void f_0058FF60_lifted(Ctx& c);
void f_0058FF60(Ctx& c) {
  macandreas::PlayIntro();
  f_0058FF60_lifted(c);
}

}
