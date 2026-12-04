#include "options.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

#include "runtime/display.h"
#include "runtime/input.h"
#include "runtime/vsync.h"
#include "textengine.h"
#include "x86/lifted.h"
#include "x86/runtime.h"

namespace macandreas {

bool AsiLearnWantsGame();
void NpcRecordFrame();
void NpcTourFrame(recomp::Ctx& c);

void LogStack(const char* where, uint32_t esp) {
  static const bool on = std::getenv("SA_TEST_STACK") != nullptr;
  if (!on) return;
  static std::map<std::string, uint32_t> last;
  auto [it, first] = last.try_emplace(where, esp);
  const uint32_t moved = it->second > esp ? it->second - esp : esp - it->second;
  if (!first && moved < 4096) return;
  it->second = esp;
  const recomp::Thread* t = recomp::CurrentThread();
  std::fprintf(stderr, "stack: %-22s esp %08X%s (thread %04X's stack %08X-%08X)\n", where, esp,
               t && esp >= t->stack_lo && esp < t->stack_hi ? "" : " OUTSIDE", t ? unsigned(t->tid) : 0u,
               t ? uint32_t(t->stack_lo) : 0u, t ? uint32_t(t->stack_hi) : 0u);
}

namespace {

Options g_opts;
Options g_started;
bool g_loaded = false;

std::string IniPath() {
  const char* dir = std::getenv("SA_USER_FILES");
  const char* home = std::getenv("HOME");
  return (dir && *dir ? std::string(dir) : std::string(home ? home : "") + "/Documents/MacAndreas") + "/MacAndreas.ini";
}

void ApplyAim() { recomp::SetRightClickLatch(g_opts.trackpad_patch != 0, false, g_opts.trackpad_sprint != 0); }

void ApplyAnisotropy() { recomp::SetAnisotropy(1 << std::clamp(g_opts.anisotropy, 0, 4)); }

void FromEnvironment() {
  if (const char* e = std::getenv("SA_ASPECT"))
    g_opts.aspect = !std::strcmp(e, "16:10") ? 1 : !std::strcmp(e, "16:9") ? 2 : 0;
  if (const char* e = std::getenv("SA_PS2SKY")) g_opts.ps2sky = *e == '1';
  if (const char* e = std::getenv("SA_TRACKPAD_PATCH")) g_opts.trackpad_patch = *e != '0';
  if (const char* e = std::getenv("SA_TRACKPAD_SPRINT")) g_opts.trackpad_sprint = *e != '0';
}

void Load() {
  if (g_loaded) return;
  g_loaded = true;
  if (FILE* f = std::fopen(IniPath().c_str(), "r")) {
    char key[64];
    int v;
    while (std::fscanf(f, " %63[^=]=%d", key, &v) == 2) {
      const std::string k(key);
      if (k == "ultra") g_opts.graphics = v;
      else if (k == "widescreen_default") g_opts.widescreen_default = v;
      else if (k == "streamer") g_opts.streamer = v;
      else if (k == "vsync") g_opts.vsync = v;
      else if (k == "anisotropy") g_opts.anisotropy = std::clamp(v, 0, 4);
    }
    std::fclose(f);
  }
  FromEnvironment();
  g_started = g_opts;
  ApplyAim();
  const char* ev = std::getenv("SA_VSYNC");
  recomp::SetVsync(ev ? (*ev && *ev != '0') : g_opts.vsync != 0);
  ApplyAnisotropy();
}

void Save() {
  if (FILE* f = std::fopen(IniPath().c_str(), "w")) {
    std::fprintf(f, "ultra=%d\nwidescreen_default=%d\nstreamer=%d\nvsync=%d\nanisotropy=%d\n", g_opts.graphics,
                 g_opts.widescreen_default, g_opts.streamer, g_opts.vsync, g_opts.anisotropy);
    std::fclose(f);
  }
}

}

const Options& CurrentOptions() {
  Load();
  return g_opts;
}

void ApplyFrameLimit() {
  Load();
  int fps = 60;
  if (g_opts.vsync) fps = std::max(recomp::DesktopRefreshRate(), 60) * 21 / 20;
  if (const char* e = std::getenv("SA_FRAME_LIMIT")) fps = std::clamp(std::atoi(e), 30, 240);
  recomp::Wr32(0x00C1704C, uint32_t(fps));
}

}

namespace recomp::gen {

void f_006A0050_lifted(Ctx& c);
void f_0057C8F0_lifted(Ctx& c);
void f_00576FE0_lifted(Ctx& c);
void f_005794A0_lifted(Ctx& c);
void f_00576860_lifted(Ctx& c);
void f_00718600_lifted(Ctx& c);
void f_004EB3C0_lifted(Ctx& c);
void f_0053BEE0_lifted(Ctx& c);
void f_00705B60_lifted(Ctx& c);

namespace {

using macandreas::g_opts;

constexpr uint32_t kCalloc = 0x0072F460;
constexpr uint32_t kRwEngineGetNumVideoModes = 0x007F2CC0;
constexpr uint32_t kRwEngineGetVideoModeInfo = 0x007F2CF0;
constexpr uint32_t kSelectScreenVM = 0x00745C70;
constexpr uint32_t kMenuReinit = 0x0057C520;
constexpr uint32_t kSaveSettings = 0x0057C660;
constexpr uint32_t kResetBackBufferVerts = 0x007046D0;

constexpr uint32_t kScreens = 0x008CE008;
constexpr int kDisplay = 4, kAdvancedDisplay = 27;
constexpr int kRows = 3, kDisplayRows = 2, kAudioRows = 1;
constexpr const char* kKeys[kRows] = {"MA_VSY", "MA_ANI", "MA_STR"};
constexpr int kAudio = 3, kMouse = 39;
constexpr uint8_t kBorrowedAction = 0x2E;
constexpr uint8_t kFxQualityAction = 0x2A;
constexpr uint32_t kFxQuality = 0x00A9AE54;
constexpr uint32_t kScreenWidth = 0x00C17044, kScreenHeight = 0x00C17048;
constexpr uint32_t kDraw2DPolygon = 0x007285B0;

int OurRow(uint32_t row) {
  char k[9] = {};
  for (int i = 0; i < 8; i++) k[i] = char(Rd8(row + 1 + uint32_t(i)));
  for (int i = 0; i < kRows; i++)
    if (!std::strcmp(k, kKeys[i])) return i;
  return -1;
}

uint32_t Row(int page, int row) { return kScreens + uint32_t(page) * 0xE2 + 10 + uint32_t(row) * 0x12; }

constexpr int kVisible = 7;
uint8_t g_list[6 + 7 + kRows][0x12];
uint8_t g_fixed[2][0x12];
int g_count = 0, g_top = 0;
bool g_scrolling = false;
bool g_drawing = false;
char g_label[9] = {};

int ListRow(const char* key) {
  for (int i = 0; i < g_count; i++) {
    char k[9] = {};
    std::memcpy(k, g_list[i] + 1, 8);
    if (!std::strcmp(k, key)) return i;
  }
  return -1;
}

void PutList() {
  for (int v = 0; v < kVisible; v++)
    for (int i = 0; i < 0x12; i++) Wr8(Row(kDisplay, v) + uint32_t(i), g_list[g_top + v][i]);
  for (int f = 0; f < 2; f++)
    for (int i = 0; i < 0x12; i++) Wr8(Row(kDisplay, kVisible + f) + uint32_t(i), g_fixed[f][i]);
  for (int r = kVisible + 2; r < 12; r++)
    for (int i = 0; i < 0x12; i++) Wr8(Row(kDisplay, r) + uint32_t(i), 0);
  for (int v = 0; v < kVisible; v++) {
    Wr16(Row(kDisplay, v) + 12, v ? 0 : uint16_t(g_list[0][12] | g_list[0][13] << 8));
    Wr16(Row(kDisplay, v) + 14, v ? 0 : uint16_t(g_list[0][14] | g_list[0][15] << 8));
  }
}

void AddAudioRows() {
  if (Rd8(Row(kAudio, 5)) != 0x20 || Rd8(Row(kAudio, 6)) != 5 || Rd8(Row(kAudio, 7)) != 2 || Rd8(Row(kAudio, 8)) != 0)
    return;
  uint8_t tail[2][0x12];
  for (int f = 0; f < 2; f++)
    for (int i = 0; i < 0x12; i++) tail[f][i] = Rd8(Row(kAudio, 6 + f) + uint32_t(i));
  for (int k = 0; k < kAudioRows; k++) {
    const uint32_t r = Row(kAudio, 6 + k);
    for (int i = 0; i < 0x12; i++) Wr8(r + uint32_t(i), 0);
    Wr8(r, kBorrowedAction);
    const char* key = kKeys[kDisplayRows + k];
    for (size_t i = 0; i < std::strlen(key); i++) Wr8(r + 1 + uint32_t(i), uint8_t(key[i]));
    Wr8(r + 9, 12);
    Wr8(r + 10, kAudio);
    Wr8(r + 16, Rd8(Row(kAudio, 5) + 16));
    Wr8(r + 12, Rd8(Row(kAudio, 5) + 12));
  }
  Wr16(Row(kAudio, 6) + 14, 352);
  tail[0][14] = uint8_t(382 & 0xFF);
  tail[0][15] = uint8_t(382 >> 8);
  tail[1][14] = uint8_t(408 & 0xFF);
  tail[1][15] = uint8_t(408 >> 8);
  for (int f = 0; f < 2; f++)
    for (int i = 0; i < 0x12; i++) Wr8(Row(kAudio, 6 + kAudioRows + f) + uint32_t(i), tail[f][i]);
}

void AddRows() {
  static bool done = false;
  if (done) return;
  done = true;
  if (Rd8(Row(kDisplay, 6)) != 5 || Rd8(Row(kDisplay, 7)) != 5 || Rd8(Row(kDisplay, 8)) != 2 ||
      Rd8(Row(kAdvancedDisplay, 6)) != 56)
    return;
  uint8_t rows[6 + 7 + kRows][0x12];
  int count = 0;
  auto take = [&](int page, int r) {
    for (int i = 0; i < 0x12; i++) rows[count][i] = Rd8(Row(page, r) + uint32_t(i));
    if (page != kDisplay) {
      rows[count][10] = kDisplay;
      rows[count][16] = Rd8(Row(kDisplay, 0) + 16);
    }
    count++;
  };
  for (int r = 0; r < 6; r++) take(kDisplay, r);
  for (int r = 0; r < 7; r++) take(kAdvancedDisplay, r);
  for (int k = 0; k < kDisplayRows; k++, count++) {
    uint8_t* e = rows[count];
    std::memset(e, 0, 0x12);
    e[0] = kBorrowedAction;
    std::memcpy(e + 1, kKeys[k], std::strlen(kKeys[k]));
    e[9] = 12;
    e[10] = kDisplay;
    e[16] = Rd8(Row(kDisplay, 0) + 16);
  }
  static const char* const kOrder[] = {
      "FED_BRI", "FEM_LOD", "FED_FXQ", "FED_RES", "FED_WIS", "FED_AAS", "FED_MIP", "MA_ANI", "FEM_FRM", "MA_VSY",
      "MAP_LEG", "FED_RDR", "FED_HUD", "FED_SUB", "FED_GLS"};
  int n = 0;
  bool used[6 + 7 + kRows] = {};
  for (const char* key : kOrder)
    for (int i = 0; i < count; i++) {
      char k[9] = {};
      std::memcpy(k, rows[i] + 1, 8);
      if (!used[i] && !std::strcmp(k, key)) {
        std::memcpy(g_list[n++], rows[i], 0x12);
        used[i] = true;
        break;
      }
    }
  for (int i = 0; i < count; i++)
    if (!used[i]) {
      std::memcpy(g_list[n], g_list[n - 1], 0x12);
      std::memcpy(g_list[n - 1], rows[i], 0x12);
      n++;
    }
  for (int i = 0; i < 0x12; i++) {
    g_fixed[0][i] = Rd8(Row(kDisplay, 7) + uint32_t(i));
    g_fixed[1][i] = Rd8(Row(kDisplay, 8) + uint32_t(i));
  }
  g_count = n;
  g_top = 0;
  g_scrolling = true;
  PutList();
  AddAudioRows();
}

void Scroll(uint32_t menu) {
  if (!g_scrolling || int8_t(Rd8(menu + 0x15D)) != kDisplay) return;
  const int sel = int(Rd32(menu + 0x54));
  int top = g_top;
  if (sel == kVisible - 1 && top + kVisible < g_count) {
    top++;
    Wr32(menu + 0x54, uint32_t(kVisible - 2));
  } else if (sel == 0 && top > 0) {
    top--;
    Wr32(menu + 0x54, 1);
  }
  if (top != g_top) {
    g_top = top;
    PutList();
  }
}

std::string Value(int k) {
  if (k == 0) return g_opts.vsync ? "ON" : "OFF";
  if (k == 1) {
    static const char* const kLevels[] = {"OFF", "2X", "4X", "8X", "16X"};
    return kLevels[std::clamp(g_opts.anisotropy, 0, 4)];
  }
  return g_opts.streamer ? "ON" : "OFF";
}

const char* kNames[kRows] = {"VSYNC", "ANISOTROPIC FILTERING", "STREAMER MODE"};

uint32_t GuestText(Ctx& c, int slot, const std::string& s) {
  static uint32_t buf[24] = {};
  if (!buf[slot]) buf[slot] = uint32_t(CallGuest(c, kCalloc, {64, 1, 0}));
  for (size_t j = 0; j < 63; j++) Wr8(buf[slot] + uint32_t(j), j < s.size() ? uint8_t(s[j]) : 0);
  return buf[slot];
}

uint32_t FloatBits(float f) {
  uint32_t b;
  std::memcpy(&b, &f, 4);
  return b;
}

void Chevron(Ctx& c, float x, float y, bool down) {
  static uint32_t rgba = 0;
  if (!rgba) rgba = uint32_t(CallGuest(c, kCalloc, {4, 1, 0}));
  Wr32(rgba, 0xFFF1CBACu);
  const float sx = float(Rd32(kScreenWidth)) / 640.0f, sy = float(Rd32(kScreenHeight)) / 448.0f;
  const float cx = x * sx, cy = y * sy, w = 9 * sx, h = 5 * sy;
  float v[8];
  if (down) {
    const float p[8] = {cx - w, cy - h, cx + w, cy - h, cx, cy + h, cx, cy + h};
    std::memcpy(v, p, sizeof v);
  } else {
    const float p[8] = {cx, cy - h, cx, cy - h, cx - w, cy + h, cx + w, cy + h};
    std::memcpy(v, p, sizeof v);
  }
  CallGuest(c, kDraw2DPolygon, {FloatBits(v[0]), FloatBits(v[1]), FloatBits(v[2]), FloatBits(v[3]), FloatBits(v[4]),
                                FloatBits(v[5]), FloatBits(v[6]), FloatBits(v[7]), rgba});
}

int32_t ModeFor(Ctx& c, int aspect) {
  const int32_t n = int32_t(CallGuest(c, kRwEngineGetNumVideoModes, {}));
  int32_t best = -1;
  long best_px = 0;
  int ww = 0, wh = 0;
  const bool windowed = WindowedSize(&ww, &wh);
  c.esp -= 32;
  const uint32_t info = c.esp;
  for (int32_t i = 0; i < n; i++) {
    CallGuest(c, kRwEngineGetVideoModeInfo, {info, uint32_t(i)});
    const int w = int(Rd32(info)), h = int(Rd32(info + 4)), depth = int(Rd32(info + 8));
    const uint32_t flags = Rd32(info + 12);
    if (!(flags & 1) || depth != 32 || w < 640 || h < 480) continue;
    if (aspect == 0 && windowed) {
      if (w == ww && h == wh) best = i;
      continue;
    }
    const double a = double(w) / h;
    const double want = aspect == 1 ? 1.6 : aspect == 2 ? 16.0 / 9.0 : 0;
    if (want && std::abs(a - want) > 0.02) continue;
    if (long(w) * h > best_px) {
      best_px = long(w) * h;
      best = i;
    }
  }
  c.esp += 32;
  return best;
}

void ApplyAspect(Ctx& c) {
  const int32_t mode = ModeFor(c, g_opts.aspect);
  if (mode < 0) return;
  const uint32_t menu = c.ecx;
  if (int32_t(Rd32(menu + 0xD4)) == mode) return;
  Wr32(menu + 0xD8, uint32_t(mode));
  Wr32(menu + 0xD4, uint32_t(mode));
  CallGuest(c, kSelectScreenVM, {uint32_t(mode)});
  c.ecx = menu;
  CallGuest(c, kMenuReinit, {});
  Wr8(menu + 0xB8, 1);
  c.ecx = menu;
  CallGuest(c, kSaveSettings, {});
  CallGuest(c, kResetBackBufferVerts, {});
  c.ecx = menu;
}

}

namespace {
struct Sweep {
  std::vector<std::pair<int, int>> steps;
  size_t at = 0;
  uint64_t step_start = 0, last = 0;
  std::vector<double> ms;
};

void SweepFrame(Ctx& c, Sweep& sw) {
  using clock = std::chrono::steady_clock;
  const uint64_t now = uint64_t(std::chrono::duration_cast<std::chrono::nanoseconds>(
                                    clock::now().time_since_epoch()).count());
  if (sw.at >= sw.steps.size()) return;
  const auto [weather, hour] = sw.steps[sw.at];
  if (!sw.step_start) {
    sw.step_start = now;
    sw.ms.clear();
    CallGuest(c, 0x0072A4F0, {uint32_t(weather)});
  }
  Wr8(0x00B70153, uint8_t(hour));
  Wr8(0x00B70152, 0);
  const double t = double(now - sw.step_start) / 1e9;
  if (t > 4 && sw.last) sw.ms.push_back(double(now - sw.last) / 1e6);
  sw.last = now;
  if (t < 12) return;
  std::vector<double> v = sw.ms;
  std::sort(v.begin(), v.end());
  double sum = 0;
  for (double x : v) sum += x;
  const double fps = v.empty() ? 0 : 1000.0 * double(v.size()) / sum;
  const double p99 = v.empty() ? 0 : v[std::min(v.size() - 1, v.size() * 99 / 100)];
  std::fprintf(stderr, "game: sweep weather %2d hour %2d: %6.1f fps, p99 %6.1f ms, worst %6.1f ms\n",
               weather, hour, fps, p99, v.empty() ? 0 : v.back());
  std::fflush(stderr);
  sw.at++;
  sw.step_start = 0;
  if (sw.at == sw.steps.size()) std::_Exit(0);
}
}

void TestHooks(Ctx& c);
void f_0053BEE0(Ctx& c) {
  macandreas::LogStack("Process: start", c.esp);
  TestHooks(c);
  macandreas::NpcTourFrame(c);
  macandreas::LogStack("Process: after hooks", c.esp);
  f_0053BEE0_lifted(c);
  macandreas::LogStack("Process: end", c.esp);
  macandreas::NpcRecordFrame();
}

void TestHooks(Ctx& c) {
  static int state = -1;
  static float tx = 0, ty = 0, tz = 0;
  static int frames = 0;
  static Sweep sweep;
  if (state == -1) {
    const char* e = std::getenv("SA_TEST_TELEPORT");
    state = e && std::sscanf(e, "%f,%f,%f", &tx, &ty, &tz) == 3 ? 0 : 1;
    if (const char* w = std::getenv("SA_TEST_SWEEP"))
      for (const char* p = w; *p;) {
        int weather = 0, hour = 0, n = 0;
        if (std::sscanf(p, "%d:%d%n", &weather, &hour, &n) != 2) break;
        sweep.steps.push_back({weather, hour});
        p += n;
        if (*p == ',') p++;
      }
  }
  if (state == 1 && !sweep.steps.empty() && Rd32(0x00B7CD98)) SweepFrame(c, sweep);
  if (state != 0) return;
  const uint32_t ped = Rd32(0x00B7CD98);
  if (!ped || ++frames < 120) return;
  state = 1;
  Wr32(0x00B72914, 0);
  Wr8(ped + 0x2F, 0);
  macandreas::LogStack("teleport: before", c.esp);
  CallGuest(c, 0x004094B0, {0});
  macandreas::LogStack("teleport: area done", c.esp);
  CallGuest(c, 0x0055FF20, {0});
  if (const char* h = std::getenv("SA_TEST_HOUR")) {
    Wr8(0x00B70153, uint8_t(std::atoi(h)));
    Wr8(0x00B70152, 0);
  }
  const uint32_t ecx = c.ecx;
  c.ecx = ped;
  CallGuest(c, 0x005E4110, {FloatBits(tx), FloatBits(ty), FloatBits(tz), 0});
  c.ecx = ecx;
  macandreas::LogStack("teleport: moved", c.esp);
  std::fprintf(stderr, "game: test teleport to %.0f, %.0f, %.0f\n", tx, ty, tz);
}

void f_004EB3C0(Ctx& c) {
  macandreas::CurrentOptions();
  if (g_opts.streamer) Wr8(c.esp + 4, 13);
  f_004EB3C0_lifted(c);
}

void f_005794A0(Ctx& c) {
  AddRows();
  const uint32_t menu = c.ecx;
  static const int test_slot = [] {
    const char* e = std::getenv("SA_TEST_LOAD");
    return e ? std::atoi(e) : 0;
  }();
  static bool test_loaded = false;
  if (test_slot >= 1 && test_slot <= 8 && !test_loaded && int8_t(Rd8(menu + 0x15D)) == 34) {
    test_loaded = true;
    Wr8(menu + 0x15F, uint8_t(test_slot - 1));
    CallGuest(c, 0x00573680, {13});
    c.ecx = menu;
  }
  if (int8_t(Rd8(menu + 0x15D)) == 34 && macandreas::AsiLearnWantsGame()) {
    CallGuest(c, 0x00573330, {});
    c.ecx = menu;
  }
  Scroll(menu);
  g_drawing = g_scrolling && int8_t(Rd8(menu + 0x15D)) == kDisplay;
  f_005794A0_lifted(c);
  g_drawing = false;
  if (g_scrolling && int8_t(Rd8(menu + 0x15D)) == kDisplay) {
    const uint32_t esp = c.esp;
    if (g_top > 0) Chevron(c, 320, 118, false);
    if (g_top + kVisible < g_count) Chevron(c, 320, 345, true);
    c.esp = esp;
  }
}

void f_00705B60(Ctx& c) {
  macandreas::CurrentOptions();
  if (macandreas::g_started.graphics) {
    const uint32_t power = Rd32(c.esp + 4) & 0xFF;
    if (power >= 6 && power <= 7) Wr32(c.esp + 4, power + 2);
  }
  f_00705B60_lifted(c);
}

void f_0057C8F0(Ctx& c) {
  const uint32_t menu = c.ecx;
  f_0057C8F0_lifted(c);
  if (g_opts.graphics) Wr32(kFxQuality, 3);
  for (uint32_t at : {menu + 0xC8, menu + 0xCC})
    if (int32_t(Rd32(at)) > 3) Wr32(at, 3);
  macandreas::CurrentOptions();
  if (!g_opts.widescreen_default) {
    Wr8(0x00BA6793, 1);
    g_opts.widescreen_default = 1;
    macandreas::Save();
  }
}

void f_006A0050(Ctx& c) {
  AddRows();
  macandreas::CurrentOptions();
  static int pending = -1;
  const uint32_t key = Rd32(c.esp + 4);
  char k[9] = {};
  for (int i = 0; i < 8; i++) {
    k[i] = char(Rd8(key + uint32_t(i)));
    if (!k[i]) break;
  }
  uint32_t text = 0;
  for (int i = 0; i < kRows && !text; i++)
    if (!std::strcmp(k, kKeys[i])) {
      text = macandreas::OwnText(c, kKeys[i], GuestText(c, i, kNames[i]));
      pending = i;
    }
  if (!text && pending >= 0 && (!std::strcmp(k, "FEM_ON") || !std::strcmp(k, "FEM_OFF"))) {
    const std::string v = Value(pending);
    text = GuestText(c, kRows + pending, v);
    if (v == "ON" || v == "OFF") text = macandreas::OwnText(c, v == "ON" ? "FEM_ON" : "FEM_OFF", text);
  }
  if (!text && g_opts.graphics && !std::strcmp(k, "FED_FXV"))
    text = macandreas::OwnText(c, "MA_ULT", GuestText(c, 21, "ULTRA"));
  if (text) {
    if (std::strncmp(k, "MA_", 3) != 0) pending = -1;
    c.eax = text;
    c.esp += 8;
    return;
  }
  pending = -1;
  if (g_drawing) std::memcpy(g_label, k, sizeof g_label);
  macandreas::TextGet(c, f_006A0050_lifted);
}

void f_00718600(Ctx& c) {
  if (g_drawing && !std::strcmp(g_label, "FED_AAS")) {
    const uint32_t src = Rd32(c.esp + 4);
    const uint8_t d = Rd8(src);
    if (d >= '1' && d <= '3' && !Rd8(src + 1)) {
      Wr32(c.esp + 4, GuestText(c, 20, d == '1' ? "2X" : "4X"));
    }
  }
  f_00718600_lifted(c);
}

void f_00576860(Ctx& c) {
  if (g_drawing && g_scrolling) {
    const int row = ListRow(g_label);
    const int slot = row - g_top;
    if (row >= 0 && (slot < 0 || slot >= kVisible)) {
      c.eax = 0;
      c.esp += 4 + 7 * 4;
      return;
    }
    if (row >= 0) {
      float y = float(Rd32(kScreenHeight)) * (125.0f + 30.0f * float(slot)) / 448.0f;
      uint32_t b;
      std::memcpy(&b, &y, 4);
      Wr32(c.esp + 8, b);
    }
  }
  f_00576860_lifted(c);
}

void f_00576FE0(Ctx& c) {
  const uint32_t menu = c.ecx;
  const int page = int8_t(Rd8(menu + 0x15D));
  const int row = int(Rd32(menu + 0x54));
  const uint32_t r = page >= 0 && row >= 0 && row < 12 ? Row(page, row) : 0;
  const int ours = r ? OurRow(r) : -1;
  const bool fx = r && Rd8(r) == kFxQualityAction;
  if (ours < 0 && !fx) {
    f_00576FE0_lifted(c);
    return;
  }
  const int step = int8_t(Rd8(c.esp + 4)) < 0 ? -1 : 1;
  macandreas::CurrentOptions();
  if (fx) {
    const int q = int(Rd32(kFxQuality));
    const int level = (q >= 3 && g_opts.graphics ? 4 : q) + step;
    const int next = (level + 5) % 5;
    Wr32(kFxQuality, uint32_t(next > 3 ? 3 : next));
    g_opts.graphics = next == 4;
    CallGuest(c, kSaveSettings, {});
    c.ecx = menu;
  } else {
    if (ours == 0) {
      g_opts.vsync ^= 1;
      recomp::SetVsync(g_opts.vsync != 0);
      macandreas::ApplyFrameLimit();
    } else if (ours == 1) {
      g_opts.anisotropy = (g_opts.anisotropy + step + 5) % 5;
      macandreas::ApplyAnisotropy();
    } else {
      g_opts.streamer ^= 1;
    }

  }
  macandreas::Save();
  c.ecx = menu;
  c.esp += 16;
}

}
