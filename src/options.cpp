#include "options.h"

#include <algorithm>
#include <cctype>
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
#include "win32/input_state.h"
#include "win32/user32_window.h"
#include "runtime/vsync.h"
#include "textengine.h"
#include "x86/lifted.h"
#include "x86/runtime.h"

namespace macandreas {

bool AsiLearnWantsGame();
bool AsiLoaded(const char* name);
bool InAsiImage(const char* name, uint32_t va);
#ifdef __APPLE__
void ConfirmQuit();
#endif
void NpcRecordFrame();
void NpcTourFrame(recomp::Ctx& c);

constexpr const char* kTrueMenu = "TrueMenuSA.asi";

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
bool g_loaded = false;

std::string IniPath() {
  const char* dir = std::getenv("SA_USER_FILES");
  const char* home = std::getenv("HOME");
  return (dir && *dir ? std::string(dir) : std::string(home ? home : "") + "/Documents/MacAndreas") + "/MacAndreas.ini";
}

int g_sprint_scancode = 44;
void ApplyAim() {
  recomp::SetRightClickLatch(g_opts.trackpad_patch != 0, false, g_opts.trackpad_sprint != 0, g_sprint_scancode);
  recomp::SetKeyRemap([](int scancode, bool down, bool shift) -> int {
    static int as = 0;
    if (scancode != 43) return 0;
    if (!down) {
      const int was = as;
      as = 0;
      return was;
    }
    as = recomp::Rd8(0x00BA6748 + 0x5C) && macandreas::AsiLoaded(macandreas::kTrueMenu) ? (shift ? 20 : 8) : 0;
    return as;
  });
}

void ApplyAnisotropy() { recomp::SetAnisotropy(1 << std::clamp(g_opts.anisotropy, 0, 4)); }

void FromEnvironment() {
  if (const char* e = std::getenv("SA_ASPECT"))
    g_opts.aspect = !std::strcmp(e, "16:10") ? 1 : !std::strcmp(e, "16:9") ? 2 : 0;
  if (const char* e = std::getenv("SA_PS2SKY")) g_opts.ps2sky = *e == '1';
  if (const char* e = std::getenv("SA_TRACKPAD_PATCH")) g_opts.trackpad_patch = *e != '0';
  if (const char* e = std::getenv("SA_TRACKPAD_SPRINT")) g_opts.trackpad_sprint = *e != '0';
}

constexpr int kNoLimiter = -2;
int g_limiter_file = kNoLimiter;
bool g_limiter_new = false;
int LimiterInFile() {
  int found = kNoLimiter;
  if (FILE* f = std::fopen(IniPath().c_str(), "r")) {
    char key[64];
    int v;
    while (std::fscanf(f, " %63[^=]=%d", key, &v) == 2)
      if (!std::strcmp(key, "limiter")) found = std::clamp(v, -1, 3);
    std::fclose(f);
  }
  return found;
}
bool TakeLimiterFromFile() {
  const int v = LimiterInFile();
  if (v == kNoLimiter || v == g_limiter_file) return false;
  if (g_opts.limiter == g_limiter_file || g_limiter_file == kNoLimiter) g_opts.limiter = v;
  g_limiter_file = v;
  return true;
}

void Save() {
  TakeLimiterFromFile();
  if (FILE* f = std::fopen(IniPath().c_str(), "w")) {
    std::fprintf(f, "ultra=%d\nultra_mod=%d\nwidescreen_default=%d\nstreamer=%d\nvsync=%d\nanisotropy=%d\n",
                 g_opts.graphics, g_opts.ultra_mod, g_opts.widescreen_default, g_opts.streamer, g_opts.vsync,
                 g_opts.anisotropy);
    std::fprintf(f, "mac_keys=%d\nhelp_radio=%d\nhelp_special=%d\nhelp_fly=%d\n", g_opts.mac_keys, g_opts.help_radio,
                 g_opts.help_special, g_opts.help_fly);
    std::fprintf(f, "subtitles_default=%d\nintro_seen=%d\nlimiter=%d\n", g_opts.subtitles_default, g_opts.intro_seen,
                 g_opts.limiter);
    std::fclose(f);
    g_limiter_file = g_opts.limiter;
  }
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
      else if (k == "subtitles_default") g_opts.subtitles_default = v;
      else if (k == "intro_seen") g_opts.intro_seen = v;
      else if (k == "vsync") g_opts.vsync = v;
      else if (k == "anisotropy") g_opts.anisotropy = std::clamp(v, 0, 4);
      else if (k == "ultra_mod") g_opts.ultra_mod = v != 0;
      else if (k == "mac_keys") g_opts.mac_keys = v;
      else if (k == "help_radio") g_opts.help_radio = v;
      else if (k == "help_special") g_opts.help_special = v;
      else if (k == "help_fly") g_opts.help_fly = v;
      else if (k == "limiter") g_limiter_file = g_opts.limiter = std::clamp(v, -1, 3);
    }
    std::fclose(f);
  }
  g_limiter_new = g_limiter_file == kNoLimiter;
  FromEnvironment();
  const char* eu = std::getenv("SA_ULTRA");
  const int ultra_mod = eu && *eu == '1';
  const bool changed = ultra_mod != g_opts.ultra_mod || (!ultra_mod && g_opts.graphics);
  if (ultra_mod && !g_opts.ultra_mod) g_opts.graphics = 1;
  if (!ultra_mod) g_opts.graphics = 0;
  if (ultra_mod != g_opts.ultra_mod)
    std::fprintf(stderr, "game: Visual FX Quality %s\n",
                 ultra_mod ? "has ULTRA (an HD texture mod is in), chosen" : "has no ULTRA (no HD texture mod)");
  g_opts.ultra_mod = ultra_mod;
  if (changed) Save();
  ApplyAim();
  const char* ev = std::getenv("SA_VSYNC");
  recomp::SetVsync(ev ? (*ev && *ev != '0') : g_opts.vsync != 0);
  ApplyAnisotropy();
}


}

const Options& CurrentOptions() {
  Load();
  return g_opts;
}

void IntroSeen() {
  CurrentOptions();
  if (g_opts.intro_seen) return;
  g_opts.intro_seen = 1;
  Save();
}

namespace {
constexpr uint32_t kFrameLimit = 0x00C1704C;
constexpr uint32_t kMenuFrameLimiter = 0x00BA6794;
int g_limit = 0;
int g_limiter_on = -1;

int ScreenHz() {
#ifdef __APPLE__
  return ScreenRate();
#else
  return std::max(recomp::DesktopRefreshRate(), 30);
#endif
}
bool LimiterOn() { return g_opts.limiter >= 0 ? g_opts.limiter == 1 || g_opts.limiter == 2 : ScreenHz() < 119; }

int WantedLimit() {
  static const int fixed = [] {
    const char* e = std::getenv("SA_FRAME_LIMIT");
    return e && *e ? std::clamp(std::atoi(e), 30, 240) : 0;
  }();
  if (fixed) return fixed;
  const int cap = g_opts.limiter == 2 ? 30 : g_opts.limiter == 3 ? 250 : LimiterOn() ? 60 : 120, hz = ScreenHz();
  return g_opts.vsync && cap * 21 / 20 >= hz ? std::max(hz, 60) * 21 / 20 : cap;
}
}

void ApplyFrameLimit() {
  Load();
  g_limit = WantedLimit();
  recomp::Wr32(kFrameLimit, uint32_t(g_limit));
}

void LimiterFrame() {
  Load();
  const int now = recomp::Rd8(kMenuFrameLimiter) != 0;
  if (g_limiter_on < 0 ? g_limiter_new && !now : now != g_limiter_on) {
    const int as_screen = ScreenHz() < 119;
    g_opts.limiter = now == as_screen ? -1 : now;
    Save();
  }
  static auto look = std::chrono::steady_clock::now();
  if (const auto t = std::chrono::steady_clock::now(); t >= look) {
    look = t + std::chrono::seconds(1);
    TakeLimiterFromFile();
  }
  g_limiter_new = false;
  const int on = LimiterOn();
  if (on != now) recomp::Wr8(kMenuFrameLimiter, uint8_t(on));
  g_limiter_on = on;
  const int want = WantedLimit();
  if (want != g_limit && int(recomp::Rd32(kFrameLimit)) == g_limit) {
    std::fprintf(stderr, "game: at most %d frames a second (Frame Limiter %s%s, a screen of %d Hz)\n", want,
                 on ? "on" : "off", g_opts.limiter < 0 ? " by itself" : "", ScreenHz());
    recomp::Wr32(kFrameLimit, uint32_t(want));
    g_limit = want;
  }
}

void LimiterDefaults() {
  if (g_limiter_on < 0) return;
  g_opts.limiter = -1;
  g_limiter_on = recomp::Rd8(kMenuFrameLimiter) != 0;
  Save();
}

namespace {
constexpr uint32_t kMenu = 0x00BA6748, kGameState = 0x00C8D4C0;
bool g_quit_ask = false;
bool MenuActive() { return recomp::Rd8(kMenu + 0x5C) != 0; }
void OpenMenu() {
  if (!recomp::Rd8(0x00BA6831) && !MenuActive()) recomp::Wr8(kMenu + 0x33, 1);
}
}

void PauseGame() {
  if (recomp::Rd32(kGameState) == 9) OpenMenu();
}

bool AskQuit() {
  const uint32_t state = recomp::Rd32(kGameState);
  if (state != 7 && state != 9) return false;
#ifdef __APPLE__
  if (AsiLoaded(kTrueMenu)) {
    OpenMenu();
    ConfirmQuit();
    return true;
  }
#endif
  if (MenuActive() && int8_t(recomp::Rd8(kMenu + 0x15D)) == 35) return false;
  g_quit_ask = true;
  OpenMenu();
  return true;
}

bool TakeQuitAsk() {
  const bool ask = g_quit_ask;
  g_quit_ask = false;
  return ask;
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
int SetMacKeys(Ctx& c, bool defaults);
void SetMacMouse();
bool MacKeysOn();
void MacKeysHelpFrame(Ctx& c);
}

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
constexpr int kPages = 44, kSparePage = 43;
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
  if (macandreas::AsiLoaded(macandreas::kTrueMenu)) {
    bool empty = !Rd8(kScreens + uint32_t(kSparePage) * 0xE2);
    for (int r = 0; r < 12; r++) empty = empty && !Rd8(Row(kSparePage, r)) && !Rd8(Row(kSparePage, r) + 1);
    if (empty)
      for (int k = 0; k < 6; k++)
        for (int i = 0; i < 0x12; i++) Wr8(Row(kSparePage, k) + uint32_t(i), rows[k][i]);
  }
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

std::vector<double> ShotSeconds() {
  std::vector<double> v;
  const char* p = std::getenv("SA_SHOT_SECONDS");
  while (p && *p) {
    char* end;
    const double from = std::strtod(p, &end);
    if (end == p) break;
    p = end;
    double to = from, step = 1;
    if (*p == '-') {
      to = std::strtod(p + 1, &end);
      if (end == p + 1) break;
      p = end;
    }
    if (*p == '/') {
      step = std::strtod(p + 1, &end);
      if (end == p + 1) break;
      p = end;
    }
    if (!(step > 0)) step = 1;
    for (int k = 0; from + k * step <= to + 1e-6 && v.size() < 10000; k++) v.push_back(from + k * step);
    if (*p != ',') break;
    p++;
  }
  if (p && *p) std::fprintf(stderr, "game: test SA_SHOT_SECONDS not understood from \"%s\"\n", p);
  std::sort(v.begin(), v.end());
  return v;
}

void LoadPlace(Ctx& c, uint32_t at, float x, float y, float z, bool scene) {
  Wr32(at, FloatBits(x)), Wr32(at + 4, FloatBits(y)), Wr32(at + 8, FloatBits(z));
  CallGuest(c, 0x005619D0, {});
  CallGuest(c, 0x0040ED80, {at});
  if (scene) CallGuest(c, 0x0040EB70, {at});
  CallGuest(c, 0x00561A00, {});
}

float RdF(uint32_t at) {
  const uint32_t b = Rd32(at);
  float v;
  std::memcpy(&v, &b, 4);
  return v;
}

int SurfacesUnder(Ctx& c, uint32_t at, uint32_t cp, float x, float y, float top, float bottom, float* z, bool* walk,
                  int most) {
  int n = 0;
  for (float from = top; n < most && from > bottom;) {
    Wr32(at, FloatBits(x)), Wr32(at + 4, FloatBits(y)), Wr32(at + 8, FloatBits(from));
    if (!(CallGuest(c, 0x005674E0, {at, FloatBits(bottom), cp, cp + 0x30, 1, 0, 0, 1, 0, 0, 0}) & 0xFF)) break;
    z[n] = RdF(cp + 8);
    walk[n] = RdF(cp + 0x18) >= 0.7f;
    if (!(z[n] < from)) break;
    from = z[n++] - 0.05f;
  }
  return n;
}

struct Ground {
  int mode = 0;
  float hint = 0;
};

Ground GroundAsked() {
  Ground g;
  const char* e = std::getenv("SA_TEST_GROUND");
  if (!e || !*e || !std::strcmp(e, "high")) return g;
  if (!std::strncmp(e, "low:", 4)) {
    char* end;
    g.hint = std::strtof(e + 4, &end);
    if (end != e + 4) {
      g.mode = 2;
      return g;
    }
  }
  if (!std::strcmp(e, "street") || !std::strcmp(e, "low")) {
    g.mode = 1;
    return g;
  }
  std::fprintf(stderr, "game: test SA_TEST_GROUND not understood from \"%s\": the highest surface\n", e);
  return g;
}

bool GroundUnder(Ctx& c, uint32_t at, uint32_t cp, float x, float y, const Ground& g, float* z, std::string* how) {
  constexpr int kMost = 32;
  float h[kMost];
  bool walk[kMost];
  *how = "";
  if (g.mode == 0) {
    if (SurfacesUnder(c, at, cp, x, y, 600.0f, -100.0f, h, walk, 1) < 1) return false;
    *z = h[0];
    return true;
  }
  auto lowest = [&](int n, bool* walkable) {
    for (int i = n - 1; i >= 0; i--)
      if (walk[i]) {
        *walkable = true;
        return i;
      }
    *walkable = false;
    return n - 1;
  };
  char note[160];
  if (g.mode == 2) {
    const int n = SurfacesUnder(c, at, cp, x, y, g.hint + 2.0f, g.hint - 5.0f, h, walk, kMost);
    bool walkable = false;
    const int i = n ? lowest(n, &walkable) : -1;
    if (i >= 0 && walkable) {
      *z = h[i];
      std::snprintf(note, sizeof note, "; the lowest to stand on of %d between z %.1f and %.1f", n, g.hint - 5.0f,
                    g.hint + 2.0f);
      *how = note;
      return true;
    }
  }
  const int n = SurfacesUnder(c, at, cp, x, y, 600.0f, -100.0f, h, walk, kMost);
  if (n < 1) return false;
  bool walkable = false;
  const int i = lowest(n, &walkable);
  *z = h[i];
  std::snprintf(note, sizeof note, "; %s%s of %d, the highest at z %.1f",
                g.mode == 2 ? "none to stand on near the hint: " : "",
                walkable ? "the lowest to stand on" : "the lowest", n, h[0]);
  *how = note;
  return true;
}

int EntryExitInto(int area, float x, float y, float z, std::string* name) {
  const uint32_t pool = Rd32(0x0096A7D8);
  if (!pool) return -1;
  const uint32_t objs = Rd32(pool), flags = Rd32(pool + 4), size = Rd32(pool + 8);
  int best = -1;
  float best_d = 60.0f * 60.0f;
  for (uint32_t i = 0; i < size && i < 4096; i++) {
    if (Rd8(flags + i) & 0x80) continue;
    const uint32_t e = objs + i * 0x3C;
    if (Rd8(e + 0x32) != uint8_t(area)) continue;
    const float dx = RdF(e + 0x20) - x, dy = RdF(e + 0x24) - y, dz = RdF(e + 0x28) - z;
    const float d = dx * dx + dy * dy + dz * dz;
    if (d >= best_d) continue;
    best_d = d;
    best = int(Rd8(e + 0x33));
    char n[9] = {};
    for (int k = 0; k < 8; k++) n[k] = char(Rd8(e + uint32_t(k)));
    *name = n;
  }
  return best;
}

struct TestPedSpec {
  double at = 0;
  int model = -1;
  int type = -1;
  int weapon = -1;
  int behaviour = 0;
  float health = -1;
  float dist = 3, angle = 0, side = 0;
  bool angled = false, mission = false, done = false;
};

std::vector<TestPedSpec> TestPedsAsked() {
  std::vector<TestPedSpec> out;
  const char* e = std::getenv("SA_TEST_PED");
  if (!e) return out;
  static const std::map<std::string, int> kTypes = {
      {"model", -1}, {"civ", -2},        {"gang", -3},      {"civmale", 4},   {"civfemale", 5}, {"cop", 6},
      {"ballas", 7}, {"grove", 8},       {"fam", 8},        {"vagos", 9},     {"rifa", 10},     {"danang", 11},
      {"mafia", 12}, {"triad", 13},      {"aztecas", 14},   {"dealer", 17},   {"medic", 18},    {"fireman", 19},
      {"criminal", 20}, {"prostitute", 22}};
  static const std::map<std::string, int> kBehaviours = {
      {"stand", 0}, {"idle", 0}, {"walk", 1}, {"wander", 1}, {"attack", 2}, {"kill", 2}, {"flee", 3}};
  std::string all(e);
  size_t from = 0;
  while (from <= all.size()) {
    size_t to = all.find(';', from);
    if (to == std::string::npos) to = all.size();
    const std::string item = all.substr(from, to - from);
    from = to + 1;
    std::vector<std::string> f;
    for (size_t a = 0;;) {
      const size_t b = item.find(':', a);
      std::string s = item.substr(a, b == std::string::npos ? std::string::npos : b - a);
      for (char& ch : s) ch = char(std::tolower(uint8_t(ch)));
      f.push_back(s);
      if (b == std::string::npos) break;
      a = b + 1;
    }
    if (f.size() < 2 || f[0].empty() || f[1].empty()) {
      if (!item.empty()) std::fprintf(stderr, "game: test SA_TEST_PED item \"%s\" not understood\n", item.c_str());
      continue;
    }
    TestPedSpec p;
    p.at = std::atof(f[0].c_str());
    p.model = std::atoi(f[1].c_str());
    if (f.size() > 2 && !f[2].empty()) {
      if (std::isdigit(uint8_t(f[2][0]))) p.type = std::atoi(f[2].c_str());
      else if (!f[2].compare(0, 4, "gang") && f[2].size() > 4 && std::isdigit(uint8_t(f[2][4])))
        p.type = 6 + std::atoi(f[2].c_str() + 4);
      else if (auto t = kTypes.find(f[2]); t != kTypes.end()) p.type = t->second;
      else std::fprintf(stderr, "game: test SA_TEST_PED type \"%s\" not known: the model's own\n", f[2].c_str());
    }
    if (f.size() > 3 && !f[3].empty()) {
      p.dist = float(std::atof(f[3].c_str()));
      if (const size_t slash = f[3].find('/'); slash != std::string::npos) {
        p.angle = float(std::atof(f[3].c_str() + slash + 1));
        p.angled = true;
      }
    }
    if (f.size() > 4 && !f[4].empty() && f[4] != "-") p.weapon = std::atoi(f[4].c_str());
    if (f.size() > 5 && !f[5].empty()) {
      if (auto b = kBehaviours.find(f[5]); b != kBehaviours.end()) p.behaviour = b->second;
      else std::fprintf(stderr, "game: test SA_TEST_PED behaviour \"%s\" not known: stand\n", f[5].c_str());
    }
    if (f.size() > 6) p.mission = f[6] == "mission";
    if (f.size() > 7 && !f[7].empty()) p.health = float(std::atof(f[7].c_str()));
    int same = 0;
    for (const TestPedSpec& q : out)
      if (!q.angled && !p.angled && q.at == p.at && q.dist == p.dist) same++;
    p.side = 1.2f * float((same + 1) / 2) * (same % 2 ? 1.0f : -1.0f);
    out.push_back(p);
  }
  return out;
}

uint32_t TestPed(Ctx& c, const TestPedSpec& s, uint32_t at, uint32_t cp, std::string* why, int* type_made) {
  constexpr float kPi = 3.14159265f;
  auto fail = [why](const char* reason) {
    *why = reason;
    return 0u;
  };
  const uint32_t player = Rd32(0x00B7CD98);
  const uint32_t m = player ? Rd32(player + 0x14) : 0;
  if (!m) return fail("no player");
  if (s.model < 0 || s.model >= 20000) return fail("no such model");
  const uint32_t mi = Rd32(0x00A9B0C8 + 4 * uint32_t(s.model));
  const uint32_t mine = Rd32(0x00A9B0C8 + 4 * uint32_t(Rd16(player + 0x22)));
  if (!mi || !mine || Rd32(mi) != Rd32(mine)) return fail("not a ped's model");
  if (const uint32_t pool = Rd32(0x00B74490)) {
    const uint32_t flags = Rd32(pool + 4), size = Rd32(pool + 8);
    uint32_t room = 0;
    for (uint32_t i = 0; i < size && i < 100000; i++) room += (Rd8(flags + i) & 0x80) ? 1 : 0;
    if (room < 4) return fail("the ped pool is full");
  } else {
    return fail("no ped pool");
  }
  const int own = int(Rd32(mi + 0x28));
  int type = s.type;
  if (type == -1) type = own;
  else if (type == -2) type = own == 5 ? 5 : 4;
  else if (type == -3) type = own >= 7 && own <= 16 ? own : 7;
  if (type < 4 || type > 31 || type == 21) type = 4;
  *type_made = type;
  int arg = s.model;
  if (type == 6)
    arg = s.model == 283 ? 7 : s.model == 284 ? 1 : s.model == 285 ? 2 : s.model == 286 ? 4 : s.model == 287 ? 5 : 0;
  auto request = [&](int model) { CallGuest(c, 0x004087E0, {uint32_t(model), 2}); };
  request(s.model);
  if (type == 6 && arg == 0 && (s.model < 280 || s.model > 283)) request(280);
  if (s.weapon > 0) {
    const int wm = int32_t(Rd32(0x00C8AAB8 + uint32_t(s.weapon) * 0x70 + 0x0C));
    if (wm > 0) request(wm);
  }
  CallGuest(c, 0x0040EA10, {0});
  if (Rd8(0x008E4CD0 + uint32_t(s.model) * 0x14) != 1)
    return fail("its model didn't load");
  const float px = RdF(m + 0x30), py = RdF(m + 0x34), pz = RdF(m + 0x38);
  const float face = std::atan2(-RdF(m + 0x10), RdF(m + 0x14));
  const float dir = face + s.angle * kPi / 180;
  const float x = px - std::sin(dir) * s.dist + RdF(m + 0x00) * s.side;
  const float y = py + std::cos(dir) * s.dist + RdF(m + 0x04) * s.side;
  float z = pz, h[1];
  bool walk[1];
  if (cp && SurfacesUnder(c, at, cp, x, y, pz + 1.5f, pz - 6.0f, h, walk, 1) == 1) z = h[0] + 1.0f;
  Wr32(at, FloatBits(x)), Wr32(at + 4, FloatBits(y)), Wr32(at + 8, FloatBits(z));
  const uint32_t ped =
      uint32_t(CallGuest(c, 0x00612710, {uint32_t(type), uint32_t(arg), at, s.behaviour == 1 ? 1u : 0u}));
  if (!ped) return fail("CPopulation::AddPed made none");
  Wr8(ped + 0x2F, uint8_t(Rd32(0x00B72914)));
  float rad = dir + kPi;
  if (rad > kPi) rad -= 2 * kPi;
  c.ecx = ped;
  CallGuest(c, 0x0043E0C0, {FloatBits(rad)});
  Wr32(ped + 0x558, FloatBits(rad));
  Wr32(ped + 0x55C, FloatBits(rad));
  if (s.mission) {
    c.ecx = ped;
    CallGuest(c, 0x005E47E0, {2});
    Wr32(0x00C0EC24, Rd32(0x00C0EC24) + 1);
  }
  if (s.weapon >= 0) {
    c.ecx = ped;
    CallGuest(c, 0x005E6080, {uint32_t(s.weapon), 500, 0});
    c.ecx = ped;
    CallGuest(c, 0x005E6280, {uint32_t(s.weapon)});
  }
  const uint32_t tm = Rd32(ped + 0x47C) + 4;
  auto task = [&](uint32_t size, uint32_t ctor, std::initializer_list<uint64_t> args, int slot) {
    const uint32_t t = uint32_t(CallGuest(c, 0x0061A5A0, {size}));
    if (!t) return;
    c.ecx = t;
    CallGuest(c, ctor, args);
    c.ecx = tm;
    CallGuest(c, 0x00681AF0, {t, uint32_t(slot), 0});
  };
  if (s.behaviour != 1)
    task(0x20, 0x0062F310, {999999, 1, 0, FloatBits(8.0f)}, 4);
  if (s.behaviour == 2)
    task(0x38, 0x00620E30, {player, 0xFFFFFFFFu, 0, 0, 0, 1}, 3);
  if (s.behaviour == 3)
    task(0x40, 0x0065C430, {player, 1, FloatBits(100.0f), 0xFFFFFFFFu, 1000, FloatBits(1.0f)}, 3);
  if (s.health >= 0) Wr32(ped + 0x540, FloatBits(s.health));
  return ped;
}

bool CollisionIn(Ctx& c, uint32_t at, float x, float y, int area) {
  Wr32(at, FloatBits(x)), Wr32(at + 4, FloatBits(y));
  return (CallGuest(c, 0x00410CE0, {at, uint32_t(area)}) & 0xFF) != 0;
}

uint32_t TestCar(Ctx& c, int model, float rad, uint32_t* status) {
  const uint32_t ped = Rd32(0x00B7CD98);
  if (!ped || (Rd32(ped + 0x58C) && (Rd8(ped + 0x46D) & 1))) return 0;
  const uint32_t car = uint32_t(CallGuest(c, 0x0043A0B0, {uint32_t(model)}));
  if (!car) return 0;
  c.ecx = car;
  CallGuest(c, 0x0043E0C0, {FloatBits(rad)});
  const uint32_t sub = Rd32(car + 0x590);
  c.ecx = car;
  if (sub == 9) CallGuest(c, 0x006BEEB0, {});
  else if (sub != 5) CallGuest(c, 0x00401C57, {});
  if (const uint32_t intelligence = Rd32(ped + 0x47C)) {
    c.ecx = intelligence;
    CallGuest(c, 0x00601640, {1});
  }
  c.esp -= 0x20;
  const uint32_t task = c.esp;
  c.ecx = task;
  CallGuest(c, 0x006470E0, {car, 0});
  Wr8(task + 0x18, 1);
  c.ecx = task;
  CallGuest(c, 0x0064B950, {ped});
  c.ecx = task;
  CallGuest(c, 0x00647170, {});
  c.esp += 0x20;
  *status = Rd8(car + 0x36) >> 3;
  Wr8(car + 0x36, Rd8(car + 0x36) & 7);
  Wr8(car + 0x3BA, 0);
  Wr8(car + 0x3D0, 0);
  return car;
}

struct GameInputEvent {
  double t;
  int kind;
  bool down;
  uint8_t vk;
  uint8_t code;
  float dx, dy;
};

uint8_t VkForKeyName(const char* name) {
  static constexpr struct {
    const char* name;
    uint8_t vk;
  } kSides[] = {{"LSHIFT", 0xA0}, {"RSHIFT", 0xA1}, {"LCTRL", 0xA2}, {"RCTRL", 0xA3}, {"LALT", 0xA4}, {"RALT", 0xA5}};
  for (const auto& k : kSides)
    if (!SDL_strcasecmp(name, k.name)) return k.vk;
  const SDL_Scancode sc = SDL_GetScancodeFromName(name);
  if (sc >= SDL_SCANCODE_A && sc <= SDL_SCANCODE_Z) return uint8_t('A' + (sc - SDL_SCANCODE_A));
  if (sc >= SDL_SCANCODE_1 && sc <= SDL_SCANCODE_9) return uint8_t('1' + (sc - SDL_SCANCODE_1));
  if (sc >= SDL_SCANCODE_F1 && sc <= SDL_SCANCODE_F12) return uint8_t(0x70 + (sc - SDL_SCANCODE_F1));
  switch (sc) {
    case SDL_SCANCODE_0: return '0';
    case SDL_SCANCODE_SPACE: return 0x20;
    case SDL_SCANCODE_RETURN: return 0x0D;
    case SDL_SCANCODE_ESCAPE: return 0x1B;
    case SDL_SCANCODE_TAB: return 0x09;
    case SDL_SCANCODE_BACKSPACE: return 0x08;
    case SDL_SCANCODE_LSHIFT: return 0xA0;
    case SDL_SCANCODE_RSHIFT: return 0xA1;
    case SDL_SCANCODE_LCTRL: return 0xA2;
    case SDL_SCANCODE_RCTRL: return 0xA3;
    case SDL_SCANCODE_LALT: return 0xA4;
    case SDL_SCANCODE_RALT: return 0xA5;
    case SDL_SCANCODE_LEFT: return 0x25;
    case SDL_SCANCODE_UP: return 0x26;
    case SDL_SCANCODE_RIGHT: return 0x27;
    case SDL_SCANCODE_DOWN: return 0x28;
    case SDL_SCANCODE_MINUS: return 0xBD;
    case SDL_SCANCODE_EQUALS: return 0xBB;
    default: return 0;
  }
}

uint8_t GenericVk(uint8_t vk) {
  return vk == 0xA0 || vk == 0xA1 ? 0x10 : vk == 0xA2 || vk == 0xA3 ? 0x11 : vk == 0xA4 || vk == 0xA5 ? 0x12 : vk;
}

std::vector<GameInputEvent> GameInputLoad(const char* path) {
  std::vector<GameInputEvent> q;
  FILE* f = path ? std::fopen(path, "r") : nullptr;
  if (!f) {
    std::fprintf(stderr, "game: test input (game clock): can't open %s\n", path ? path : "(none)");
    return q;
  }
  char line[256];
  while (std::fgets(line, sizeof line, f)) {
    if (char* h = std::strchr(line, '#')) *h = 0;
    double t;
    char cmd[32] = {}, a[64] = {}, b[64] = {};
    const int n = std::sscanf(line, "%lf %31s %63s %63s", &t, cmd, a, b);
    if (n < 2) continue;
    const std::string c = cmd;
    if (c == "move" && n == 4) {
      q.push_back({t, 2, false, 0, 0, float(std::atof(a)), float(std::atof(b))});
    } else if (c == "click" || (c == "hold" && n == 4)) {
      const bool right = n >= 3 && std::string(a) == "right";
      const double up = t + (c == "hold" ? std::atof(b) : 0.08);
      q.push_back({t, 1, true, uint8_t(right ? 2 : 1), uint8_t(right ? 1 : 0), 0, 0});
      q.push_back({up, 1, false, uint8_t(right ? 2 : 1), uint8_t(right ? 1 : 0), 0, 0});
    } else if (c == "key" && n >= 3) {
      const uint8_t vk = VkForKeyName(a);
      bool ext = false;
      const uint8_t sc = vk ? recomp::ScanCodeForVk(vk, &ext) : 0;
      if (!vk || !sc) {
        std::fprintf(stderr, "game: test input (game clock): key %s not known\n", a);
        continue;
      }
      const uint8_t code = uint8_t(sc | (ext ? 0x80 : 0));
      q.push_back({t, 0, true, vk, code, 0, 0});
      q.push_back({t + (n >= 4 ? std::atof(b) : 0.08), 0, false, vk, code, 0, 0});
    } else {
      std::fprintf(stderr, "game: test input (game clock): line not played: %s", line);
    }
  }
  std::fclose(f);
  std::stable_sort(q.begin(), q.end(), [](const GameInputEvent& x, const GameInputEvent& y) { return x.t < y.t; });
  std::fprintf(stderr, "game: test input (game clock): %zu events from %s\n", q.size(), path);
  return q;
}

void SetKeyState(uint8_t vk, bool down) {
  for (const uint8_t k : {vk, GenericVk(vk)}) {
    if (down && !recomp::g_key_down[k]) {
      recomp::g_key_pressed_since[k] = 1;
      recomp::g_key_toggled[k] = !recomp::g_key_toggled[k];
    }
    recomp::g_key_down[k] = down;
  }
}

void GameInputFrame(Ctx& c, const std::vector<GameInputEvent>& q, size_t& next, double since) {
  bool moved = false;
  std::vector<std::pair<int, uint8_t>> pressed;
  for (; next < q.size() && q[next].t <= since; next++) {
    const GameInputEvent& ev = q[next];
    if (ev.kind == 2) {
      if (moved) break;
      moved = true;
      if (const int dx = int(std::lround(ev.dx))) recomp::EmitRawInput(recomp::RawInput::MouseX, 0, dx);
      if (const int dy = int(std::lround(ev.dy))) recomp::EmitRawInput(recomp::RawInput::MouseY, 0, dy);
      continue;
    }
    const std::pair<int, uint8_t> k{ev.kind, ev.vk};
    if (!ev.down && std::find(pressed.begin(), pressed.end(), k) != pressed.end()) break;
    if (ev.down) pressed.push_back(k);
    if (ev.kind == 1) {
      recomp::EmitRawInput(recomp::RawInput::MouseButton, ev.code, ev.down ? 1 : 0);
      SetKeyState(ev.vk, ev.down);
      continue;
    }
    const bool was_down = recomp::g_key_down[GenericVk(ev.vk)];
    SetKeyState(ev.vk, ev.down);
    if (!ev.down || !was_down) recomp::EmitRawInput(recomp::RawInput::Key, ev.code, ev.down ? 1 : 0);
    uint32_t lp = 1u | (uint32_t(ev.code & 0x7F) << 16) | ((ev.code & 0x80) ? 1u << 24 : 0);
    if (!ev.down) lp |= 0xC0000000u;
    else if (was_down) lp |= 0x40000000u;
    const uint8_t gvk = GenericVk(ev.vk);
    const bool sys = recomp::g_key_down[0x12] || gvk == 0x79 || gvk == 0x12;
    const uint32_t msg = ev.down ? (sys ? 0x104u : 0x100u) : (sys ? 0x105u : 0x101u);
    const uint32_t ps = Rd32(0x00C17054), hwnd = ps ? Rd32(ps) : 0;
    const uint32_t ecx = c.ecx;
    CallGuest(c, 0x00747EB0, {hwnd, msg, gvk, lp});
    c.ecx = ecx;
  }
}

bool FollowCamera(Ctx& c, uint32_t at, const float* cam) {
  const uint32_t ped = Rd32(0x00B7CD98);
  if (!ped || !at) return false;
  uint32_t e = ped;
  if (Rd32(ped + 0x58C) && (Rd8(ped + 0x46D) & 1)) e = Rd32(ped + 0x58C);
  const uint32_t m = Rd32(e + 0x14);
  if (!m) return false;
  const float step = RdF(0x00B7CB5C);
  const float px = RdF(m + 0x30) + RdF(e + 0x44) * step, py = RdF(m + 0x34) + RdF(e + 0x48) * step,
              pz = RdF(m + 0x38) + RdF(e + 0x4C) * step;
  float fx = RdF(m + 0x10), fy = RdF(m + 0x14);
  const float len = std::sqrt(fx * fx + fy * fy);
  if (len < 1e-3f) fx = 0, fy = 1;
  else fx /= len, fy /= len;
  const float rx = fy, ry = -fx;
  constexpr uint32_t kCamera = 0x00B6F028;
  Wr32(kCamera + 0x86C, FloatBits(px + rx * cam[0] + fx * cam[1]));
  Wr32(kCamera + 0x870, FloatBits(py + ry * cam[0] + fy * cam[1]));
  Wr32(kCamera + 0x874, FloatBits(pz + cam[2]));
  for (uint32_t i = 0; i < 3; i++) Wr32(kCamera + 0x878 + 4 * i, 0);
  Wr8(kCamera + 0x4E, 0);
  Wr32(at, FloatBits(px + rx * cam[3] + fx * cam[4]));
  Wr32(at + 4, FloatBits(py + ry * cam[3] + fy * cam[4]));
  Wr32(at + 8, FloatBits(pz + cam[5]));
  c.ecx = kCamera;
  CallGuest(c, 0x0050C8B0, {at, 2, 1});
  return true;
}

int SurfaceUnder(Ctx& c, uint32_t at, uint32_t cp, float x, float y, float top, float bottom, float* z) {
  float h[1];
  bool walk[1];
  if (!at || !cp || SurfacesUnder(c, at, cp, x, y, top, bottom, h, walk, 1) != 1) return -1;
  *z = h[0];
  return int(Rd8(cp + 0x23));
}

struct Near {
  float x = 0, y = 0, r = 0;
  bool on = false;
  double next = 0;
  std::vector<uint32_t> seen;
};

void NearLog(Ctx& c, Near& nr, uint32_t at, uint32_t cp, double since) {
  std::string out[2];
  int count[2] = {};
  for (int k = 0; k < 2; k++) {
    const uint32_t pool = Rd32(0x00B74490 + 4 * uint32_t(k)), size_of = k ? 0xA18 : 0x7C4;
    if (!pool) continue;
    const uint32_t objs = Rd32(pool), flags = Rd32(pool + 4), size = Rd32(pool + 8);
    for (uint32_t i = 0; i < size && i < 100000; i++) {
      const uint8_t b = Rd8(flags + i);
      if (b & 0x80) continue;
      const uint32_t e = objs + i * size_of, m = Rd32(e + 0x14);
      const float x = m ? RdF(m + 0x30) : RdF(e + 4), y = m ? RdF(m + 0x34) : RdF(e + 8);
      if ((x - nr.x) * (x - nr.x) + (y - nr.y) * (y - nr.y) > nr.r * nr.r) continue;
      count[k]++;
      char item[48];
      std::snprintf(item, sizeof item, "%s%u@%.0fm", out[k].empty() ? "" : " ", unsigned(Rd16(e + 0x22)),
                    std::sqrt((x - nr.x) * (x - nr.x) + (y - nr.y) * (y - nr.y)));
      out[k] += item;
      const uint32_t id = i << 8 | b;
      if (k && std::find(nr.seen.begin(), nr.seen.end(), id) == nr.seen.end()) nr.seen.push_back(id);
    }
  }
  float z = 0, pz = 0;
  const int here = SurfaceUnder(c, at, cp, nr.x, nr.y, 600.0f, -100.0f, &z);
  int under_player = -1;
  if (const uint32_t ped = Rd32(0x00B7CD98)) {
    const uint32_t m = Rd32(ped + 0x14);
    if (m) under_player = SurfaceUnder(c, at, cp, RdF(m + 0x30), RdF(m + 0x34), RdF(m + 0x38) + 0.5f,
                                       RdF(m + 0x38) - 6.0f, &pz);
  }
  std::fprintf(stderr, "game: test near %.0f, %.0f (%.0f m) at %.1f s: %d vehicles [%s], %d peds [%s]; %zu vehicles "
               "so far; surface %d under the point (z %.1f), %d under the player\n", nr.x, nr.y, nr.r, since, count[1],
               out[1].c_str(), count[0], out[0].c_str(), nr.seen.size(), here, z, under_player);
}

struct TestBlast {
  double at = 0;
  int type = 2;
  float dist = 3, angle = 0;
  bool done = false;
};

std::vector<TestBlast> TestBlastsAsked() {
  std::vector<TestBlast> out;
  const char* e = std::getenv("SA_TEST_EXPLOSION");
  for (const char* p = e; p && *p;) {
    TestBlast b;
    int n = 0;
    if (std::sscanf(p, "%lf:%d%n", &b.at, &b.type, &n) < 2) {
      std::fprintf(stderr, "game: test SA_TEST_EXPLOSION not understood from \"%s\"\n", p);
      break;
    }
    p += n;
    if (*p == ':') {
      char* end;
      b.dist = std::strtof(p + 1, &end);
      p = end;
      if (*p == '/') b.angle = std::strtof(p + 1, &end), p = end;
    }
    out.push_back(b);
    while (*p && *p != ';') p++;
    if (*p == ';') p++;
  }
  return out;
}

void TestBlastNow(Ctx& c, const TestBlast& b, uint32_t at, uint32_t cp) {
  constexpr float kPi = 3.14159265f;
  const uint32_t player = Rd32(0x00B7CD98);
  const uint32_t m = player ? Rd32(player + 0x14) : 0;
  if (!m) return;
  const float face = std::atan2(-RdF(m + 0x10), RdF(m + 0x14)), dir = face + b.angle * kPi / 180;
  const float px = RdF(m + 0x30), py = RdF(m + 0x34), pz = RdF(m + 0x38);
  const float x = px - std::sin(dir) * b.dist, y = py + std::cos(dir) * b.dist;
  float z = pz - 1.0f, h[1];
  bool walk[1];
  if (cp && SurfacesUnder(c, at, cp, x, y, pz + 1.5f, pz - 6.0f, h, walk, 1) == 1) z = h[0];
  const uint64_t made = CallGuest(c, 0x00736A50, {0, 0, uint32_t(b.type), FloatBits(x), FloatBits(y), FloatBits(z), 0,
                                                  1, FloatBits(-1.0f), 0});
  std::fprintf(stderr, "game: test explosion type %d at %.1f, %.1f, %.1f (%.1f m ahead%s): %s\n", b.type, x, y, z, b.dist,
               b.angle != 0 ? ", turned" : "", (made & 0xFF) ? "made" : "not made");
}
}

void TestHooks(Ctx& c);
void f_0053BEE0(Ctx& c) {
  macandreas::LogStack("Process: start", c.esp);
  TestHooks(c);
  MacKeysHelpFrame(c);
  macandreas::NpcTourFrame(c);
  macandreas::LogStack("Process: after hooks", c.esp);
  f_0053BEE0_lifted(c);
  macandreas::LogStack("Process: end", c.esp);
  macandreas::NpcRecordFrame();
}

void TestIplLog() {
  const char* e = std::getenv("SA_TEST_IPL");
  if (!e) return;
  {
    auto fl = [](uint32_t at) {
      const uint32_t b = Rd32(at);
      float v;
      std::memcpy(&v, &b, 4);
      return v;
    };
    auto used = [](uint32_t pool) {
      int n = 0;
      if (!pool) return n;
      const uint32_t flags = Rd32(pool + 4), size = Rd32(pool + 8);
      for (uint32_t i = 0; i < size && i < 200000; i++) n += (Rd8(flags + i) & 0x80) ? 0 : 1;
      return n;
    };
    std::string out;
    const uint32_t pool = Rd32(0x008E3FB0);
    const uint32_t objs = pool ? Rd32(pool) : 0, flags = pool ? Rd32(pool + 4) : 0, size = pool ? Rd32(pool + 8) : 0;
    const size_t want = std::strlen(e);
    for (uint32_t i = 0; i < size && i < 512; i++) {
      if (Rd8(flags + i) & 0x80) continue;
      const uint32_t def = objs + i * 0x34;
      char name[17] = {};
      for (int k = 0; k < 16; k++) name[k] = char(Rd8(def + 0x10 + uint32_t(k)));
      if (strncasecmp(name, e, want)) continue;
      char item[160];
      std::snprintf(item, sizeof item, " %s=%s[%.0f,%.0f..%.0f,%.0f]", name, Rd8(def + 0x2D) ? "in" : "out", fl(def),
                    fl(def + 4), fl(def + 8), fl(def + 12));
      out += item;
    }
    int near_with = 0, near_without = 0;
    if (const uint32_t ped = Rd32(0x00B7CD98)) {
      const uint32_t pm = Rd32(ped + 0x14);
      const float px = pm ? fl(pm + 0x30) : fl(ped + 4), py = pm ? fl(pm + 0x34) : fl(ped + 8);
      const uint32_t bp = Rd32(0x00B74498);
      const uint32_t bo = bp ? Rd32(bp) : 0, bf = bp ? Rd32(bp + 4) : 0, bs = bp ? Rd32(bp + 8) : 0;
      for (uint32_t i = 0; i < bs && i < 200000; i++) {
        if (Rd8(bf + i) & 0x80) continue;
        const uint32_t b = bo + i * 0x38, m = Rd32(b + 0x14);
        const float x = m ? fl(m + 0x30) : fl(b + 4), y = m ? fl(m + 0x34) : fl(b + 8);
        if ((x - px) * (x - px) + (y - py) * (y - py) > 150.0f * 150.0f) continue;
        if (Rd32(b + 0x18)) near_with++;
        else near_without++;
      }
    }
    std::fprintf(stderr, "game: test ipl: %d buildings, near: %d drawn, %d without a model; streaming %u of %u MB, "
                 "%u requested;%s\n", used(Rd32(0x00B74498)), near_with, near_without, Rd32(0x008E4CB4) >> 20,
                 Rd32(0x008A5A80) >> 20, Rd32(0x008E4CB8), out.c_str());
  }
}

void TestHeartbeat(double s, double game_s, double wall_s) {
  static int beats = 0, frames = 0;
  frames++;
  static int ipl_logged = -1;
  if (std::getenv("SA_TEST_IPL") && int(s) != ipl_logged && s < 40) {
    ipl_logged = int(s);
    TestIplLog();
  }
  if (s < 10.0 * (beats + 1)) return;
  beats++;
  auto f = [](uint32_t at) {
    const uint32_t bits = Rd32(at);
    float v;
    std::memcpy(&v, &bits, 4);
    return v;
  };
  const uint32_t ped = Rd32(0x00B7CD98);
  if (!ped) {
    std::fprintf(stderr, "game: test %d s: %d frames, no player, presented frame %d; game time %.1f s, wall %.1f s\n",
                 beats * 10, frames, recomp::PresentedFrames(), game_s, wall_s);
  } else {
    const uint32_t m = Rd32(ped + 0x14);
    const uint32_t pos = m ? m + 0x30 : ped + 0x4;
    const uint32_t data = Rd32(ped + 0x480);
    const uint32_t wanted = data ? Rd32(data) : 0;
    const bool in_car = Rd32(ped + 0x58C) && (Rd8(ped + 0x46D) & 1);
    const uint32_t cam = 0x00B6F028 + 0x174 + 0x238 * Rd8(0x00B6F081);
    char area[24] = "";
    if (const uint32_t a = Rd32(0x00B72914)) std::snprintf(area, sizeof area, ", area %u", a);
    std::fprintf(stderr, "game: test %d s: %d frames, player at %.0f, %.0f, %.0f, health %.0f, %s, wanted %u, weapon %u, "
                 "camera mode %u, presented frame %d%s; game time %.1f s, wall %.1f s\n",
                 beats * 10, frames, f(pos), f(pos + 4), f(pos + 8), f(ped + 0x540), in_car ? "in a car" : "on foot",
                 wanted ? Rd32(wanted + 0x2C) : 0u, Rd32(ped + 0x5A0 + 0x1C * Rd8(ped + 0x718)),
                 uint32_t(Rd16(cam + 0x0C)), recomp::PresentedFrames(), area, game_s, wall_s);
  }
  if (const char* e = std::getenv("SA_TEST_PEEK")) {
    std::string out;
    for (const char* p = e; *p;) {
      const char* item = p;
      char* end;
      uint32_t at = uint32_t(std::strtoul(p, &end, 16));
      p = end;
      bool null = false;
      while (*p == ':') {
        const uint32_t ptr = null ? 0 : Rd32(at);
        null = null || !ptr;
        at = ptr + uint32_t(std::strtoul(p + 1, &end, 16));
        p = end;
      }
      char size = '4';
      if (*p == '/') size = p[1], p += 2;
      char v[48];
      if (null) std::snprintf(v, sizeof v, "null");
      else if (size == '1') std::snprintf(v, sizeof v, "%u", unsigned(Rd8(at)));
      else if (size == '2') std::snprintf(v, sizeof v, "%d", int(int16_t(Rd16(at))));
      else if (size == 'f') std::snprintf(v, sizeof v, "%g", double(f(at)));
      else std::snprintf(v, sizeof v, "0x%08X", Rd32(at));
      out += " " + std::string(item, size_t(p - item)) + "=" + v;
      if (*p == ',') p++;
      else if (*p) break;
    }
    std::fprintf(stderr, "game: test peek%s\n", out.c_str());
  }
  int used[5] = {};
  for (int k = 0; k < 5; k++) {
    const uint32_t pool = Rd32(0x00B74490 + 4 * k);
    if (!pool) continue;
    const uint32_t map = Rd32(pool + 4), size = Rd32(pool + 8);
    for (uint32_t i = 0; i < size && i < 100000; i++) used[k] += !(Rd8(map + i) & 0x80);
  }
  std::fprintf(stderr, "game: test pools: %d peds, %d vehicles, %d buildings, %d objects, %d dummies\n", used[0],
               used[1], used[2], used[3], used[4]);
  std::fflush(stderr);
  frames = 0;
}

void TestHooks(Ctx& c) {
  using clock = std::chrono::steady_clock;
  static int state = -1;
  static float tx = 0, ty = 0, tz = 0, heading = 0;
  static bool turn = false;
  static int area = 0;
  static Ground ground;
  static int frames = 0;
  static Sweep sweep;
  static clock::time_point started{};
  static double settle_max = 0, settle_note = 0;
  static uint32_t settle_queue = 10;
  static clock::time_point placed{}, last{};
  static int fast = 0, waited_frames = 0;
  constexpr float kHoldZ = 100.0f;
  constexpr int kGroundTries = 60;
  static int tries = 0;
  const float hold_z = ground.mode == 2 ? ground.hint + 2.0f : kHoldZ;
  static uint32_t at = 0, cp = 0;
  struct KeepEcx {
    Ctx& ctx;
    const uint32_t value;
    ~KeepEcx() { ctx.ecx = value; }
  } keep{c, c.ecx};
  if (state == -1) {
    const char* e = std::getenv("SA_TEST_TELEPORT");
    const int got = e ? std::sscanf(e, "%f,%f,%f,%f,%d", &tx, &ty, &tz, &heading, &area) : 0;
    state = got >= 3 ? 0 : 1;
    turn = got >= 4;
    if (got < 5 || area < 0 || area > 255) area = 0;
    ground = GroundAsked();
    if (const char* w = std::getenv("SA_TEST_SWEEP"))
      for (const char* p = w; *p;) {
        int weather = 0, hour = 0, n = 0;
        if (std::sscanf(p, "%d:%d%n", &weather, &hour, &n) != 2) break;
        sweep.steps.push_back({weather, hour});
        p += n;
        if (*p == ',') p++;
      }
    if (std::getenv("SA_TEST_INPUT_WAIT")) {
      const char* s = std::getenv("SA_TEST_SETTLE");
      settle_max = s && *s ? std::max(0.0, std::atof(s)) : 20.0;
      if (const char* q = std::getenv("SA_TEST_SETTLE_QUEUE"); q && *q)
        settle_queue = uint32_t(std::max(1, std::atoi(q)));
    }
  }
  auto set_hour = [] {
    if (const char* h = std::getenv("SA_TEST_HOUR")) {
      Wr8(0x00B70153, uint8_t(std::atoi(h)));
      const char* colon = std::strchr(h, ':');
      Wr8(0x00B70152, uint8_t(colon ? std::atoi(colon + 1) : 0));
    }
  };
  static const bool game_clock = [] {
    const char* e = std::getenv("SA_TEST_CLOCK");
    return e && !std::strcmp(e, "game");
  }();
  static double game_s = 0;
  auto start = [&](const char* how) {
    state = 1;
    started = clock::now();
    game_s = 0;
    if (settle_max > 0) set_hour();
    const bool own_input = game_clock && std::getenv("SA_TEST_INPUT_WAIT");
    if (!own_input) recomp::RestartTestInput();
    std::fprintf(stderr, "game: test play starts %s, presented frame %d: times count from here%s\n", how,
                 recomp::PresentedFrames(), game_clock ? " (the game's clock)" : "");
    if (game_clock && !own_input && std::getenv("SA_TEST_INPUT"))
      std::fprintf(stderr, "game: test SA_TEST_CLOCK=game without SA_TEST_INPUT_WAIT: SA_TEST_INPUT plays on the "
                   "runtime's (wall) clock from the start\n");
    std::fflush(stderr);
  };
  if (state == 1 && !sweep.steps.empty() && Rd32(0x00B7CD98)) SweepFrame(c, sweep);
  if (state == 1 && started != clock::time_point{}) {
    const double wall = std::chrono::duration<double>(clock::now() - started).count();
    game_s += double(RdF(0x00B7CB5C)) * 0.02;
    const double since = game_clock ? game_s : wall;
    TestHeartbeat(since, game_s, wall);
    if (game_clock && std::getenv("SA_TEST_INPUT_WAIT")) {
      static const std::vector<GameInputEvent> input = GameInputLoad(std::getenv("SA_TEST_INPUT"));
      static size_t next_input = 0;
      GameInputFrame(c, input, next_input, since);
    }
    static const std::vector<double> shots = ShotSeconds();
    static size_t next_shot = 0;
    if (next_shot < shots.size() && since >= shots[next_shot]) {
      const double asked = shots[next_shot];
      int more = -1;
      for (; next_shot < shots.size() && since >= shots[next_shot]; next_shot++) more++;
      const int frame = recomp::RequestShot();
      char also[96] = "";
      if (more > 0) std::snprintf(also, sizeof also, " and %d more falling in this frame", more);
      if (game_clock) std::snprintf(also + std::strlen(also), sizeof also - std::strlen(also), ", wall %.2f s", wall);
      std::fprintf(stderr, "game: test shot at %.2f s (asked for %.2f s%s): frame_%05d\n", since, asked, also, frame);
    }
    static float follow[6];
    static const bool following = [] {
      const char* e = std::getenv("SA_TEST_CAMERA_FOLLOW");
      return e && std::sscanf(e, "%f,%f,%f,%f,%f,%f", &follow[0], &follow[1], &follow[2], &follow[3], &follow[4],
                              &follow[5]) == 6;
    }();
    if (following) {
      if (!at) at = uint32_t(CallGuest(c, kCalloc, {12, 1, 0}));
      static bool logged = false;
      if (FollowCamera(c, at, follow) && !logged) {
        logged = true;
        std::fprintf(stderr, "game: test camera following the player's %s at %+.1f,%+.1f,%+.1f looking at "
                     "%+.1f,%+.1f,%+.1f (right, ahead, up)\n", Rd32(Rd32(0x00B7CD98) + 0x58C) ? "vehicle" : "self",
                     follow[0], follow[1], follow[2], follow[3], follow[4], follow[5]);
      }
    }
    static Near nr = [] {
      Near n;
      const char* e = std::getenv("SA_TEST_NEAR");
      n.on = e && std::sscanf(e, "%f,%f,%f", &n.x, &n.y, &n.r) == 3 && n.r > 0;
      return n;
    }();
    if (nr.on && since >= nr.next) {
      nr.next = std::floor(since) + 1;
      if (!at) at = uint32_t(CallGuest(c, kCalloc, {12, 1, 0}));
      if (!cp) cp = uint32_t(CallGuest(c, kCalloc, {64, 1, 0}));
      NearLog(c, nr, at, cp, since);
    }
    static std::vector<TestBlast> blasts = TestBlastsAsked();
    for (TestBlast& b : blasts) {
      if (b.done || since < b.at) continue;
      b.done = true;
      if (!at) at = uint32_t(CallGuest(c, kCalloc, {12, 1, 0}));
      if (!cp) cp = uint32_t(CallGuest(c, kCalloc, {64, 1, 0}));
      if (at) TestBlastNow(c, b, at, cp);
    }
    struct TestMove {
      double at;
      float to[4];
      int got;
    };
    static std::vector<TestMove> moves = [] {
      std::vector<TestMove> v;
      const char* e = std::getenv("SA_TEST_MOVE");
      for (; e && *e; e = std::strchr(e, ';') ? std::strchr(e, ';') + 1 : nullptr) {
        TestMove m{};
        m.got = std::sscanf(e, "%lf:%f,%f,%f,%f", &m.at, &m.to[0], &m.to[1], &m.to[2], &m.to[3]);
        if (m.got >= 4) v.push_back(m);
      }
      return v;
    }();
    static size_t moved = 0;
    if (moved < moves.size() && since >= moves[moved].at) {
      const TestMove& m = moves[moved++];
      if (const uint32_t ped = Rd32(0x00B7CD98)) {
        c.ecx = ped;
        CallGuest(c, 0x005E4110, {FloatBits(m.to[0]), FloatBits(m.to[1]), FloatBits(m.to[2]), 0});
        if (m.got >= 5) {
          const float rad = m.to[3] * 3.14159265f / 180;
          c.ecx = ped;
          CallGuest(c, 0x0043E0C0, {FloatBits(rad)});
          Wr32(ped + 0x558, FloatBits(rad));
          Wr32(ped + 0x55C, FloatBits(rad));
        }
        std::fprintf(stderr, "game: test move to %.1f, %.1f, %.1f\n", m.to[0], m.to[1], m.to[2]);
      }
    }
    static const std::vector<double> track = [] {
      const char* keep = std::getenv("SA_SHOT_SECONDS");
      const std::string saved = keep ? keep : "";
      const char* e = std::getenv("SA_TEST_TRACK");
      if (!e) return std::vector<double>{};
      setenv("SA_SHOT_SECONDS", e, 1);
      std::vector<double> v = ShotSeconds();
      if (keep) setenv("SA_SHOT_SECONDS", saved.c_str(), 1);
      else unsetenv("SA_SHOT_SECONDS");
      return v;
    }();
    static size_t next_track = 0;
    if (next_track < track.size() && since >= track[next_track]) {
      while (next_track < track.size() && since >= track[next_track]) next_track++;
      if (const uint32_t ped = Rd32(0x00B7CD98)) {
        const bool in_car = Rd32(ped + 0x58C) && (Rd8(ped + 0x46D) & 1);
        const uint32_t e = in_car ? Rd32(ped + 0x58C) : ped, m = Rd32(e + 0x14);
        if (m) {
          constexpr float kDeg = 57.2957795f;
          const float vx = RdF(e + 0x44), vy = RdF(e + 0x48), vz = RdF(e + 0x4C);
          const float kmh = std::sqrt(vx * vx + vy * vy + vz * vz) * 50 * 3.6f;
          const float heading = std::atan2(-RdF(m + 0x10), RdF(m + 0x14)) * kDeg;
          std::fprintf(stderr, "game: test track at %.2f s: %s at %.2f, %.2f, %.2f, %.1f km/h, heading %.1f, roll %+.2f, "
                       "pitch %+.2f, health %.1f%s\n", since, in_car ? "vehicle" : "player", RdF(m + 0x30), RdF(m + 0x34),
                       RdF(m + 0x38), kmh, heading < 0 ? heading + 360 : heading,
                       std::asin(std::clamp(RdF(m + 0x08), -1.0f, 1.0f)) * kDeg,
                       std::asin(std::clamp(RdF(m + 0x18), -1.0f, 1.0f)) * kDeg,
                       RdF(e + (in_car ? 0x4C0 : 0x540)), !in_car && (Rd32(ped + 0x46C) >> 26 & 1) ? ", crouched" : "");
        }
      }
    }
    static const double quit_at = [] {
      const char* e = std::getenv("SA_TEST_QUIT");
      return e && *e ? std::atof(e) : -1.0;
    }();
    if (quit_at > 0 && since >= quit_at) {
      std::fprintf(stderr, "game: test quit at %.2f s (wall %.1f s)\n", since, wall);
      std::fflush(stderr);
      std::_Exit(0);
    }
    static int save_at = -2, save_slot = 0;
    if (save_at == -2) {
      const char* e = std::getenv("SA_TEST_SAVE");
      if (!e || std::sscanf(e, "%d:%d", &save_at, &save_slot) != 2 || save_slot < 1 || save_slot > 8) save_at = -1;
    }
    if (save_at >= 0 && since >= save_at) {
      save_at = -1;
      const uint32_t ecx = c.ecx;
      c.ecx = 0x00C17034;
      const uint32_t r = uint32_t(CallGuest(c, 0x00619060, {uint32_t(save_slot - 1)})) & 0xFF;
      c.ecx = ecx;
      std::fprintf(stderr, "game: test save to slot %d: %s (%u)\n", save_slot, r ? "failed" : "saved", r);
    }
    static int car_at = -2, car_model = 0;
    if (car_at == -2) {
      const char* e = std::getenv("SA_TEST_CAR");
      if (!e || std::sscanf(e, "%d:%d", &car_at, &car_model) != 2) car_at = -1;
    }
    if (car_at >= 0 && since >= car_at) {
      car_at = -1;
      float rad = heading * 3.14159265f / 180;
      if (const uint32_t ped = Rd32(0x00B7CD98); ped && !turn) {
        const uint32_t b = Rd32(ped + 0x558);
        std::memcpy(&rad, &b, 4);
      }
      uint32_t status = 0;
      const uint32_t car = TestCar(c, car_model, rad, &status);
      const float deg = std::fmod(std::fmod(rad * 180 / 3.14159265f, 360.0f) + 360.0f, 360.0f);
      if (car)
        std::fprintf(stderr, "game: test car %d spawned facing %.0f, the player at the wheel (status %u%s)\n",
                     car_model, deg, status, status ? ", made the player's: 0" : ", the player's");
      else
        std::fprintf(stderr, "game: test car %d not spawned\n", car_model);
    }
    static std::vector<TestPedSpec> peds = TestPedsAsked();
    for (TestPedSpec& p : peds) {
      if (p.done || since < p.at) continue;
      p.done = true;
      if (!at) at = uint32_t(CallGuest(c, kCalloc, {12, 1, 0}));
      if (!cp) cp = uint32_t(CallGuest(c, kCalloc, {64, 1, 0}));
      if (!at) continue;
      static const char* const kHow[] = {"standing", "walking", "attacking the player", "fleeing from the player"};
      std::string why;
      int type = 0;
      const uint32_t ped = TestPed(c, p, at, cp, &why, &type);
      char where[96] = "";
      if (p.angled)
        std::snprintf(where, sizeof where, " %.0f degrees to the %s", std::fabs(p.angle),
                      p.angle < 0 ? "right" : "left");
      if (p.side != 0)
        std::snprintf(where + std::strlen(where), sizeof where - std::strlen(where), " %.1f m to the %s",
                      std::fabs(p.side), p.side < 0 ? "left" : "right");
      if (!ped) {
        std::fprintf(stderr, "game: test ped %d not spawned: %s\n", p.model, why.c_str());
        continue;
      }
      const uint32_t pm = Rd32(ped + 0x14);
      const uint32_t in_hand = Rd32(ped + 0x5A0 + 0x1C * Rd8(ped + 0x718));
      std::fprintf(stderr, "game: test ped %d spawned as model %u, type %d, %s, %s, %.1f m ahead%s at %.1f, %.1f, "
                   "%.1f, facing the player, %s (weapon in hand %u), health %.0f\n", p.model,
                   unsigned(Rd16(ped + 0x22)), type, p.mission ? "mission" : "random", kHow[p.behaviour], p.dist,
                   where, pm ? RdF(pm + 0x30) : 0.0f, pm ? RdF(pm + 0x34) : 0.0f, pm ? RdF(pm + 0x38) : 0.0f,
                   p.weapon >= 0 ? "the weapon given" : "the weapons his type has", in_hand, RdF(ped + 0x540));
    }
    static double wanted_at = -2;
    static int wanted_level = 0;
    if (wanted_at == -2) {
      const char* e = std::getenv("SA_TEST_WANTED");
      if (!e || std::sscanf(e, "%lf:%d", &wanted_at, &wanted_level) != 2 || wanted_at < 0) wanted_at = -1;
    }
    if (wanted_at >= 0 && since >= wanted_at) {
      wanted_at = -1;
      const uint32_t ped = Rd32(0x00B7CD98);
      const uint32_t data = ped ? Rd32(ped + 0x480) : 0;
      const uint32_t wanted = data ? Rd32(data) : 0;
      if (wanted) {
        c.ecx = wanted;
        CallGuest(c, 0x00562470, {uint32_t(std::clamp(wanted_level, 0, 6))});
      }
      std::fprintf(stderr, "game: test wanted level %d asked: now %u\n", wanted_level,
                   wanted ? Rd32(wanted + 0x2C) : 0u);
    }
    static int fire_at = -2;
    static uint32_t fire = 0;
    static double fire_since = 0, fire_logged = 0;
    if (fire_at == -2) {
      const char* e = std::getenv("SA_TEST_FIRE");
      fire_at = e && *e ? std::atoi(e) : -1;
    }
    if (fire_at >= 0 && since >= fire_at) {
      fire_at = -1;
      const uint32_t ped = Rd32(0x00B7CD98);
      const uint32_t m = ped ? Rd32(ped + 0x14) : 0;
      if (m) {
        auto rf = [](uint32_t va) {
          const uint32_t b = Rd32(va);
          float v;
          std::memcpy(&v, &b, 4);
          return v;
        };
        const float x = rf(m + 0x30) + rf(m + 0x10) * 6, y = rf(m + 0x34) + rf(m + 0x14) * 6, z = rf(m + 0x38) - 0.9f;
        const uint32_t ecx = c.ecx;
        c.ecx = 0x00B71F80;
        fire = uint32_t(CallGuest(c, 0x00539F00, {FloatBits(x), FloatBits(y), FloatBits(z), FloatBits(0.8f), 1, 0,
                                                  20000, 0}));
        c.ecx = ecx;
        fire_since = fire_logged = since;
        std::fprintf(stderr, "game: test fire %s at %.0f, %.0f, %.0f (rain %.2f)\n", fire ? "started" : "not started",
                     x, y, z, rf(0x00C81324));
      }
    }
    static int blood_at = -2, blood_every = 0;
    if (blood_at == -2) {
      const char* e = std::getenv("SA_TEST_BLOOD");
      blood_at = e && *e ? std::atoi(e) : -1;
      const char* comma = e ? std::strchr(e, ',') : nullptr;
      blood_every = comma ? std::atoi(comma + 1) : 0;
    }
    if (blood_at >= 0 && since >= blood_at) {
      blood_at = blood_every > 0 ? blood_at + blood_every : -1;
      const uint32_t ped = Rd32(0x00B7CD98);
      const uint32_t m = ped ? Rd32(ped + 0x14) : 0;
      if (m) {
        auto rf = [](uint32_t va) {
          const uint32_t b = Rd32(va);
          float v;
          std::memcpy(&v, &b, 4);
          return v;
        };
        const float x = rf(m + 0x30) + rf(m + 0x10) * 1.5f, y = rf(m + 0x34) + rf(m + 0x14) * 1.5f,
                    z = rf(m + 0x38) + 0.4f;
        c.esp -= 32;
        const uint32_t pt = c.esp, dir = c.esp + 16;
        Wr32(pt, FloatBits(x)), Wr32(pt + 4, FloatBits(y)), Wr32(pt + 8, FloatBits(z));
        Wr32(dir, FloatBits(0)), Wr32(dir + 4, FloatBits(0)), Wr32(dir + 8, FloatBits(1));
        const uint32_t ecx = c.ecx;
        c.ecx = 0x00A9AE00;
        CallGuest(c, 0x0049EB00, {pt, dir, 8, FloatBits(1.0f)});
        c.ecx = ecx;
        c.esp += 32;
        std::fprintf(stderr, "game: test blood at %.1f, %.1f, %.1f\n", x, y, z);
      }
    }
    if (fire && since - fire_logged >= 1.0) {
      fire_logged = since;
      auto rf = [](uint32_t va) {
        const uint32_t b = Rd32(va);
        float v;
        std::memcpy(&v, &b, 4);
        return v;
      };
      if (!(Rd8(fire) & 1)) {
        std::fprintf(stderr, "game: test fire out after %.0f s\n", since - fire_since);
        fire = 0;
      } else {
        std::fprintf(stderr, "game: test fire %.0f s: strength %.2f, burns %d ms more, rain %.2f\n", since - fire_since,
                     rf(fire + 0x1C), int32_t(Rd32(fire + 0x18) - Rd32(0x00B7CB84)), rf(0x00C81324));
      }
    }
  }
  if (state == 3) {
    const auto now = clock::now();
    const double ms = std::chrono::duration<double, std::milli>(now - last).count();
    last = now;
    waited_frames++;
    fast = ms < 150 ? fast + 1 : 0;
    const double waited = std::chrono::duration<double>(now - placed).count();
    const uint32_t waiting = Rd32(0x008E4CB8);
    char how[240];
    if (waited >= 1 && fast >= 20 && waiting < settle_queue) {
      std::snprintf(how, sizeof how, "%.1f s after the teleport, settled (%d frames; the last %d under 150 ms, "
                    "%u models waiting to stream, fewer than %u)", waited, waited_frames, fast, waiting, settle_queue);
      start(how);
    } else if (waited >= settle_max) {
      std::snprintf(how, sizeof how, "%.1f s after the teleport, NOT settled by SA_TEST_SETTLE's %.0f s (%d frames; "
                    "the last %d under 150 ms, %u models waiting to stream, %u or more)", waited, settle_max,
                    waited_frames, fast, waiting, settle_queue);
      start(how);
    } else if (waited >= settle_note + 5) {
      settle_note += 5;
      std::fprintf(stderr, "game: test settling %.0f s after the teleport: %d frames, the last %.0f ms, %d in a row "
                   "under 150 ms, %u models waiting to stream\n", settle_note, waited_frames, ms, fast, waiting);
      std::fflush(stderr);
    }
    return;
  }
  const uint32_t ped = Rd32(0x00B7CD98);
  if (state == 2) {
    if (!ped) return;
    tries++;
    LoadPlace(c, at, tx, ty, hold_z, false);
    float gz;
    std::string how;
    if (GroundUnder(c, at, cp, tx, ty, ground, &gz, &how)) {
      std::fprintf(stderr, "game: test ground under %.1f, %.1f found at z %.2f (try %d%s): the player at z %.2f\n", tx,
                   ty, gz, tries, how.c_str(), gz + 1);
      tz = gz + 1;
    } else if (tries >= kGroundTries) {
      std::fprintf(stderr, "game: test ground under %.1f, %.1f NOT found in %d tries (collision there: %s): the "
                   "player put at z %.0f as asked (the game moves him to a path node)\n", tx, ty, tries,
                   CollisionIn(c, at, tx, ty, area) ? "in" : "not in", tz);
    } else {
      if (tries % 10 == 0)
        std::fprintf(stderr, "game: test ground under %.1f, %.1f not found yet (try %d; collision there: %s)\n", tx,
                     ty, tries, CollisionIn(c, at, tx, ty, area) ? "in" : "not in");
      c.ecx = ped;
      CallGuest(c, 0x005E4110, {FloatBits(tx), FloatBits(ty), FloatBits(hold_z), 0});
      return;
    }
  } else {
    if (state != 0) return;
    if (!ped || ++frames < 120) return;
    state = 1;
    {
      const uint32_t m = Rd32(ped + 0x14);
      const uint32_t pos = m ? m + 0x30 : ped + 0x4;
      float p[3];
      for (int i = 0; i < 3; i++) {
        const uint32_t b = Rd32(pos + 4 * uint32_t(i));
        std::memcpy(&p[i], &b, 4);
      }
      std::fprintf(stderr, "game: test start at %.0f, %.0f, %.0f, area %d\n", p[0], p[1], p[2],
                   int32_t(Rd32(0x00B72914)));
    }
    Wr32(0x00B72914, uint32_t(area));
    Wr8(ped + 0x2F, uint8_t(area));
    macandreas::LogStack("teleport: before", c.esp);
    CallGuest(c, 0x004094B0, {uint32_t(area)});
    macandreas::LogStack("teleport: area done", c.esp);
    int sky = 0;
    if (area) {
      CallGuest(c, 0x006122C0, {});
      std::string name;
      sky = EntryExitInto(area, tx, ty, tz > -100 ? tz : ground.mode == 2 ? ground.hint : tz, &name);
      if (sky >= 0)
        std::fprintf(stderr, "game: test area %d: the entry-exit %s leads there, its sky colour %d\n", area,
                     name.c_str(), sky);
      else
        std::fprintf(stderr, "game: test area %d: no entry-exit leads there within 60 m: no colours of its own\n",
                     area);
      if (tz <= -100 && ground.mode != 2)
        std::fprintf(stderr, "game: test area %d with no z: give one, or SA_TEST_GROUND=low:<z> (the search from 600 m "
                     "down finds the outdoors)\n", area);
    }
    if (sky > 0) CallGuest(c, 0x0055FEC0, {uint32_t(sky - 1), 0});
    else CallGuest(c, 0x0055FF20, {0});
    set_hour();
    if (const char* e = std::getenv("SA_TEST_MINUTE")) Wr32(0x00B7015C, uint32_t(std::max(1, std::atoi(e))));
    if (const char* w = std::getenv("SA_TEST_WEATHER")) CallGuest(c, 0x0072A4F0, {uint32_t(std::atoi(w))});
    if (!at) at = uint32_t(CallGuest(c, kCalloc, {12, 1, 0}));
    if (!cp) cp = uint32_t(CallGuest(c, kCalloc, {64, 1, 0}));
    if (at) LoadPlace(c, at, tx, ty, tz > -100 ? tz : hold_z, true);
    float gz;
    std::string how;
    if (tz <= -100 && at && cp) {
      if (GroundUnder(c, at, cp, tx, ty, ground, &gz, &how)) {
        std::fprintf(stderr, "game: test ground under %.1f, %.1f found at z %.2f (try 1%s): the player at z %.2f\n",
                     tx, ty, gz, how.c_str(), gz + 1);
        tz = gz + 1;
      } else {
        state = 2;
        tries = 1;
        std::fprintf(stderr, "game: test ground under %.1f, %.1f not found yet (collision there: %s): the player "
                     "held at z %.0f while it comes in\n", tx, ty, CollisionIn(c, at, tx, ty, area) ? "in" : "not in",
                     hold_z);
        c.ecx = ped;
        CallGuest(c, 0x005E4110, {FloatBits(tx), FloatBits(ty), FloatBits(hold_z), 0});
        return;
      }
    }
  }
  c.ecx = ped;
  CallGuest(c, 0x005E4110, {FloatBits(tx), FloatBits(ty), FloatBits(tz), 0});
  if (turn) {
    const float rad = heading * 3.14159265f / 180;
    c.ecx = ped;
    CallGuest(c, 0x0043E0C0, {FloatBits(rad)});
    Wr32(ped + 0x558, FloatBits(rad));
    Wr32(ped + 0x55C, FloatBits(rad));
    c.ecx = 0x00B6F028;
    CallGuest(c, 0x0050BD40, {});
  }
  float cam[6];
  if (const char* e = std::getenv("SA_TEST_CAMERA");
      e && at && std::sscanf(e, "%f,%f,%f,%f,%f,%f", &cam[0], &cam[1], &cam[2], &cam[3], &cam[4], &cam[5]) == 6) {
    constexpr uint32_t kCamera = 0x00B6F028;
    Wr32(kCamera + 0x86C, FloatBits(tx + cam[0]));
    Wr32(kCamera + 0x870, FloatBits(ty + cam[1]));
    Wr32(kCamera + 0x874, FloatBits(tz + cam[2]));
    for (uint32_t i = 0; i < 3; i++) Wr32(kCamera + 0x878 + 4 * i, 0);
    Wr8(kCamera + 0x4E, 0);
    Wr32(at, FloatBits(tx + cam[3])), Wr32(at + 4, FloatBits(ty + cam[4])), Wr32(at + 8, FloatBits(tz + cam[5]));
    c.ecx = kCamera;
    CallGuest(c, 0x0050C8B0, {at, 2, 1});
    std::fprintf(stderr, "game: test camera at %+.0f,%+.0f,%+.0f looking at %+.0f,%+.0f,%+.0f\n", cam[0], cam[1],
                 cam[2], cam[3], cam[4], cam[5]);
  }
  if (const char* e = std::getenv("SA_TEST_WEAPON")) {
    const int type = std::atoi(e);
    const int model = int32_t(Rd32(0x00C8AAB8 + uint32_t(type) * 0x70 + 0x0C));
    if (model > 0) {
      CallGuest(c, 0x004087E0, {uint32_t(model), 2});
      CallGuest(c, 0x0040EA10, {0});
    }
    c.ecx = ped;
    CallGuest(c, 0x005E6080, {uint32_t(type), 500, 1});
    c.ecx = ped;
    CallGuest(c, 0x005E6280, {uint32_t(type)});
    std::fprintf(stderr, "game: test weapon %d (model %d) given, in hand\n", type, model);
  }
  if (const char* e = std::getenv("SA_TEST_FIGHT"); e && *e) {
    int style = 4, moves = 6;
    std::sscanf(e, "%d:%d", &style, &moves);
    Wr8(ped + 0x72D, uint8_t(style));
    Wr8(ped + 0x72E, uint8_t(moves));
    std::fprintf(stderr, "game: test fighting style %d, moves %d\n", style, moves);
  }
  if (const char* e = std::getenv("SA_TEST_CAMERA_FOLLOW"); e && at) {
    float f[6];
    if (std::sscanf(e, "%f,%f,%f,%f,%f,%f", &f[0], &f[1], &f[2], &f[3], &f[4], &f[5]) == 6) FollowCamera(c, at, f);
  }
  if (const char* e = std::getenv("SA_TEST_HUD"); e && *e == '0') {
    Wr8(0x00BA6769, 0);
    Wr32(0x00BA676C, 2);
  }
  macandreas::LogStack("teleport: moved", c.esp);
  if (area) std::fprintf(stderr, "game: test teleport to %.0f, %.0f, %.0f, area %d\n", tx, ty, tz, area);
  else std::fprintf(stderr, "game: test teleport to %.0f, %.0f, %.0f\n", tx, ty, tz);
  placed = last = clock::now();
  fast = waited_frames = 0;
  settle_note = 0;
  if (settle_max > 0) state = 3;
  else start("at the teleport");
}

void f_004EB3C0(Ctx& c) {
  macandreas::CurrentOptions();
  if (g_opts.streamer) Wr8(c.esp + 4, 13);
  f_004EB3C0_lifted(c);
}

namespace {
bool g_test_loaded = false;
int g_undrawn = 0;
void StartAtMainMenu(Ctx& c, uint32_t menu) {
  static const int test_slot = [] {
    const char* e = std::getenv("SA_TEST_LOAD");
    return e ? std::atoi(e) : 0;
  }();
  if (test_slot >= 1 && test_slot <= 8 && !g_test_loaded && int8_t(Rd8(menu + 0x15D)) == 34 &&
      !macandreas::AsiLoaded(macandreas::kTrueMenu)) {
    g_test_loaded = true;
    Wr8(menu + 0x15F, uint8_t(test_slot - 1));
    CallGuest(c, 0x00573680, {13});
    c.ecx = menu;
  }
  if (int8_t(Rd8(menu + 0x15D)) == 34 && macandreas::AsiLearnWantsGame()) {
    CallGuest(c, 0x00573330, {});
    c.ecx = menu;
  }
}
}

void MenuFrame(Ctx& c) {
  constexpr uint32_t kMenu = 0x00BA6748;
  static bool said = false;
  if (!said && Rd32(0x00C8D4C0) == 7 && Rd8(kMenu + 0x5C) && macandreas::AsiLoaded(macandreas::kTrueMenu)) {
    said = true;
    std::fprintf(stderr, "menu: TrueMenu's menus, the game's menu on page %d\n", int(int8_t(Rd8(kMenu + 0x15D))));
  }
  if (Rd32(0x00C8D4C0) != 7 || !Rd8(kMenu + 0x5C) || int8_t(Rd8(kMenu + 0x15D)) != 34) {
    g_undrawn = 0;
    return;
  }
  if (++g_undrawn < 10) return;
  if (g_undrawn == 10) std::fprintf(stderr, "menu: the main menu is drawn by a plugin: its starts from here\n");
  const uint32_t saved = c.ecx;
  c.ecx = kMenu;
  StartAtMainMenu(c, kMenu);
  static const bool resume = std::getenv("SA_TEST_LOAD") && macandreas::AsiLoaded(macandreas::kTrueMenu);
  if (resume) {
    static const uint64_t from = SDL_GetTicks();
    static size_t next = 0;
    static const std::vector<GameInputEvent> keys = [] {
      std::vector<GameInputEvent> q;
      for (double t = 2; t < 30; t += 4)
        q.push_back({t, 0, true, 0x0D, 0x1C, 0, 0}), q.push_back({t + 0.2, 0, false, 0x0D, 0x1C, 0, 0});
      return q;
    }();
    GameInputFrame(c, keys, next, double(SDL_GetTicks() - from) / 1000);
  }
  c.ecx = saved;
}

void f_005794A0(Ctx& c) {
  AddRows();
  const uint32_t menu = c.ecx;
  if (macandreas::TakeQuitAsk() && int8_t(Rd8(menu + 0x15D)) != 35) {
    CallGuest(c, 0x00573680, {35});
    c.ecx = menu;
  }
  if (int8_t(Rd8(menu + 0x15D)) == 34) {
    g_undrawn = 0;
    StartAtMainMenu(c, menu);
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
  const char* sharp = std::getenv("SA_SHADOW_SHARP");
  const bool fine = Rd32(kFxQuality) >= 3 && !(sharp && *sharp == '0');
  if (fine) {
    const uint32_t power = Rd32(c.esp + 4) & 0xFF;
    if (power >= 6 && power <= 7) Wr32(c.esp + 4, power + (g_opts.graphics ? 3 : 2));
    const uint32_t ret = Rd32(c.esp);
    if (ret > 0x00706460 && ret < 0x0070651B) {
      const char* e = std::getenv("SA_SHADOW_BLUR");
      Wr32(c.ecx - 0x14 + 0x1C, uint32_t(e && *e ? std::max(0, std::atoi(e)) : 1));
    }
  }
  f_00705B60_lifted(c);
}

void f_0057C8F0(Ctx& c) {
  const uint32_t menu = c.ecx;
  f_0057C8F0_lifted(c);
  macandreas::g_limiter_on = -1;
  macandreas::CurrentOptions();
  if (MacKeysOn()) {
    const char* dir = std::getenv("SA_USER_FILES");
    const char* home = std::getenv("HOME");
    const std::string set =
        (dir && *dir ? std::string(dir) : std::string(home ? home : "") + "/Documents/MacAndreas") + "/gta_sa.set";
    FILE* f = std::fopen(set.c_str(), "rb");
    if (f) std::fclose(f);
    if (!f) {
      SetMacMouse();
      if (!g_opts.mac_keys) {
        g_opts.mac_keys = 1;
        macandreas::Save();
      }
    } else if (!g_opts.mac_keys) {
      const int changed = SetMacKeys(c, false);
      SetMacMouse();
      g_opts.mac_keys = 1;
      macandreas::Save();
      c.ecx = menu;
      CallGuest(c, kSaveSettings, {});
      c.ecx = menu;
      std::fprintf(stderr, "game: the Mac's keys: %d controls set, the mouse's Invert, Steering and Flying off\n",
                   changed);
    }
  }
  macandreas::CurrentOptions();
  if (g_opts.graphics) Wr32(kFxQuality, 3);
  for (uint32_t at : {menu + 0xC8, menu + 0xCC})
    if (int32_t(Rd32(at)) > 3) Wr32(at, 3);
  macandreas::CurrentOptions();
  if (const char* e = std::getenv("SA_WIDESCREEN"); !(e && *e == '0')) Wr8(0x00BA6793, 1);
  if (!g_opts.widescreen_default) {
    g_opts.widescreen_default = 1;
    macandreas::Save();
  }
  if (!g_opts.subtitles_default) {
    Wr8(menu + 0x44, 1);
    g_opts.subtitles_default = 1;
    macandreas::Save();
  }
}

namespace {
constexpr uint32_t kControls = 0x00B70198;
constexpr uint32_t kSetControllerKey = 0x00530490;
constexpr uint32_t kNoKey = 0x420;
enum : uint32_t {
  kIns = 1013, kDel = 1014, kEnd = 1016,
  kPad1 = 1028, kPad2 = 1029, kPad4 = 1031, kPad6 = 1034, kPad8 = 1036,
  kLShift = 1046, kRCtrl = 1050,
};
constexpr uint32_t kInvertMouseY = 0x00BA6745;
constexpr uint32_t kMouseSteering = 0x00C1CC02, kMouseFlying = 0x00C1CC03;

struct MacKey {
  uint8_t action;
  uint32_t game[2];
  uint32_t mac[2];
};
constexpr MacKey kMacKeys[] = {
    {26, {kIns, '4'}, {'=', '4'}},
    {27, {kDel, 'R'}, {'-', 'R'}},
    {38, {kPad4, kNoKey}, {'J', kPad4}},
    {39, {kPad6, kNoKey}, {'L', kPad6}},
    {40, {kPad2, kEnd}, {'K', kPad2}},
    {41, {kPad8, kDel}, {'I', kPad8}},
    {32, {kPad4, kNoKey}, {'J', kPad4}},
    {33, {kPad6, kNoKey}, {'L', kPad6}},
    {51, {kPad2, kNoKey}, {'K', kPad2}},
    {52, {kPad8, kNoKey}, {'I', kPad8}},
    {14, {kPad1, kNoKey}, {'B', kPad1}},
    {36, {kNoKey, kNoKey}, {'B', kNoKey}},
    {44, {'#', kNoKey}, {'3', '#'}},
    {12, {kLShift, kRCtrl}, {' ', kRCtrl}},
    {13, {' ', kNoKey}, {kLShift, kNoKey}},
};

uint32_t KeyAt(int action, int type) { return Rd32(kControls + 0xB70 + uint32_t(action * 4 + type) * 8); }

bool KeyTaken(uint32_t key, int action) {
  if (key == kNoKey) return false;
  for (int a = 0; a < 59; a++) {
    if (a == action) continue;
    bool ours = false;
    for (const MacKey& m : kMacKeys) ours = ours || (m.action == a && (m.mac[0] == key || m.mac[1] == key));
    if (ours) continue;
    if (KeyAt(a, 0) == key || KeyAt(a, 1) == key) return true;
  }
  return false;
}

bool MacKeysOn() {
  const char* e = std::getenv("SA_MAC_KEYS");
  return !(e && *e == '0');
}

int SetMacKeys(Ctx& c, bool defaults) {
  if (!MacKeysOn()) return 0;
  const uint32_t ecx = c.ecx;
  int changed = 0;
  const bool swap = defaults || (KeyAt(12, 0) == kLShift && KeyAt(13, 0) == ' ');
  for (const MacKey& m : kMacKeys) {
    if ((m.action == 12 || m.action == 13) && !swap) continue;
    for (int type = 0; type < 2; type++) {
      const uint32_t now = KeyAt(m.action, type), want = m.mac[type];
      if (now == want || (!defaults && now != m.game[type])) continue;
      if (!defaults && want != kNoKey && want != ' ' && want != kLShift && KeyTaken(want, m.action)) continue;
      c.ecx = kControls;
      CallGuest(c, kSetControllerKey, {m.action, want, uint32_t(type)});
      changed++;
    }
  }
  c.ecx = ecx;
  for (const MacKey& m : kMacKeys) {
    const uint32_t base = kControls + 0xB70 + uint32_t(m.action) * 0x20;
    uint32_t order = 1;
    for (uint32_t type = 0; type < 2; type++)
      Wr32(base + type * 8 + 4, Rd32(base + type * 8) == kNoKey ? 0 : order++);
    const uint32_t o2 = Rd32(base + 2 * 8 + 4), o3 = Rd32(base + 3 * 8 + 4);
    const bool mouse_first = !o3 || (o2 && o2 <= o3);
    for (uint32_t type : {mouse_first ? 2u : 3u, mouse_first ? 3u : 2u})
      if (Rd32(base + type * 8 + 4)) Wr32(base + type * 8 + 4, order++);
  }
  return changed;
}

void SetMacMouse() {
  if (!MacKeysOn()) return;
  Wr8(kInvertMouseY, 1);
  Wr8(kMouseSteering, 0);
  Wr8(kMouseFlying, 0);
}
}

void f_00530640_lifted(Ctx& c);
void f_00530640(Ctx& c) {
  f_00530640_lifted(c);
  SetMacKeys(c, true);
}

void f_00573AE0_lifted(Ctx& c);
void f_00573AE0(Ctx& c) {
  const uint32_t page = Rd32(c.esp + 4);
  f_00573AE0_lifted(c);
  if (page == 36) SetMacMouse();
  if (page == kDisplay || page == kAdvancedDisplay) macandreas::LimiterDefaults();
}

namespace {
constexpr uint32_t kSetHelpMessage = 0x00588BE0, kHelpText = 0x00BAA7A0;
constexpr uint32_t kPlayerPedAt = 0x00B7CD98;

bool HasSpecialControls(int model) {
  switch (model) {
    case 432: case 601: case 407: case 544: case 520: case 525: case 531:
    case 530: case 443: case 486: case 406: case 552:
      return true;
    default:
      return false;
  }
}

void ShowHelp(Ctx& c, const char* key, const char* english) {
  static uint32_t buf = 0;
  if (!buf) buf = uint32_t(CallGuest(c, kCalloc, {400, 1, 0}));
  uint32_t text = macandreas::OwnText(c, key, 0);
  if (!text) {
    const size_t n = std::min(std::strlen(english), size_t(399));
    for (size_t i = 0; i <= n; i++) Wr8(buf + uint32_t(i), i < n ? uint8_t(english[i]) : 0);
    text = buf;
  }
  CallGuest(c, kSetHelpMessage, {text, 0, 0, 0});
}

int Scancode(uint32_t key) {
  if (key >= 'A' && key <= 'Z') return 4 + int(key - 'A');
  if (key >= '1' && key <= '9') return 30 + int(key - '1');
  switch (key) {
    case '0': return 39;
    case ' ': return 44;
    case 1043: return 43;
    case 1044: return 57;
    case 1045: return 40;
    case 1046: return 225;
    case 1047: return 229;
    case 1049: return 224;
    case 1050: return 228;
    case 1051: return 226;
    case 1052: return 230;
    default: return -1;
  }
}

void MacKeysHelpFrame(Ctx& c) {
  if (const int sc = Scancode(KeyAt(13, 0)); sc != macandreas::g_sprint_scancode) {
    macandreas::g_sprint_scancode = sc;
    macandreas::ApplyAim();
  }
  if (!MacKeysOn()) return;
  static uint32_t last_vehicle = 0;
  static double entered_at = 0, help_changed_at = 0;
  static uint32_t help_sum = 0;
  static bool shown_radio = false, shown_special = false, shown_fly = false;
  const double now = std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
  uint32_t sum = 0;
  for (uint32_t i = 0; i < 32; i++) sum = sum * 31 + Rd8(kHelpText + i);
  if (sum != help_sum) {
    help_sum = sum;
    help_changed_at = now;
  }
  const uint32_t ped = Rd32(kPlayerPedAt);
  uint32_t vehicle = ped && (Rd32(ped + 0x46C) & 0x100) ? Rd32(ped + 0x58C) : 0;
  if (vehicle && Rd32(vehicle + 0x460) != ped) vehicle = 0;
  if (vehicle != last_vehicle) {
    last_vehicle = vehicle;
    entered_at = now;
  }
  if (!vehicle || now - entered_at < 1.5 || now - help_changed_at < 8) return;
  if (macandreas::MenuActive() || Rd8(0x00B7CB49) ) return;
  if (Rd8(0x00B5F851)  || Rd8(0x00B6F065)  ||
      Rd8(0x00B73566) )
    return;
  const int model = int16_t(Rd16(vehicle + 0x22));
  const uint32_t kind = Rd32(vehicle + 0x594);
  auto once = [&](bool& shown, int& count, const char* key, const char* english) {
    if (shown || count >= 3) return false;
    shown = true;
    count++;
    macandreas::Save();
    ShowHelp(c, key, english);
    return true;
  };
  if ((kind == 3 || kind == 4) &&
      once(shown_fly, g_opts.help_fly, "MA_HFLY",
           "Fly with ~k~~VEHICLE_ACCELERATE~ ~k~~VEHICLE_BRAKE~ for thrust, ~k~~VEHICLE_STEERUP~ ~k~~VEHICLE_STEERDOWN~ "
           "(the arrow keys) to pitch, ~k~~VEHICLE_STEERLEFT~ ~k~~VEHICLE_STEERRIGHT~ to roll and "
           "~k~~VEHICLE_LOOKLEFT~ ~k~~VEHICLE_LOOKRIGHT~ to turn."))
    return;
  if (HasSpecialControls(model) &&
      once(shown_special, g_opts.help_special, "MA_HSPC",
           "Special controls: ~k~~VEHICLE_TURRETDOWN~ ~k~~VEHICLE_TURRETLEFT~ ~k~~VEHICLE_TURRETUP~ "
           "~k~~VEHICLE_TURRETRIGHT~."))
    return;
  if (kind == 10) return;
  auto name = [](uint32_t key) { return key > 32 && key < 127 ? std::string(1, char(key)) : std::string(); };
  const std::string down = name(KeyAt(27, 0)), up = name(KeyAt(26, 0));
  const std::string radio =
      !down.empty() && !up.empty()
          ? "Change the radio station with " + down + " and " + up +
                ", the mouse's wheel, or a swipe left or right with two fingers on the trackpad."
          : "Change the radio station with the mouse's wheel, or a swipe left or right with two fingers on the "
            "trackpad.";
  once(shown_radio, g_opts.help_radio, "MA_HRAD", radio.c_str());
}
}

struct TimeLock {
  uint32_t hash;
  uint8_t from, to;
};
constexpr TimeLock kTimeLocks[] = {
    {0x028C6834, 7, 18}, {0x25B94B39, 20, 6},
    {0x72E69CBB, 20, 6}, {0x758B58A2, 22, 6}, {0x9CE8FD97, 9, 17}, {0xEBEFCD01, 12, 5}, {0xEC820918, 12, 20},
};
constexpr uint32_t kClockSecs = 0x00B70150, kClockMins = 0x00B70152, kClockHours = 0x00B70153;
constexpr uint32_t kClockDay = 0x00B70154, kClockMonth = 0x00B70155, kWeekday = 0x00B7014E;
constexpr uint32_t kClockLastMinute = 0x00B70158;
constexpr uint32_t kTimerMs = 0x00B7CB84;
constexpr uint32_t kMonthDays = 0x008CCF23;
constexpr uint32_t kIncrementStat = 0x0055C180;
constexpr uint32_t kTheCamera = 0x00B6F028, kCameraFade = 0x0050AC20;

bool InHours(int h, int from, int to) { return from < to ? h >= from && h < to : h >= from || h < to; }

void NextDay(Ctx& c) {
  uint8_t day = uint8_t(Rd8(kClockDay) + 1), month = Rd8(kClockMonth);
  if (Rd8(kMonthDays + month) <= day) {
    day = 1;
    month = month >= 12 ? 1 : uint8_t(month + 1);
  }
  Wr8(kClockDay, day);
  Wr8(kClockMonth, month);
  const uint8_t wd = Rd8(kWeekday);
  Wr8(kWeekday, wd >= 7 ? 1 : uint8_t(wd + 1));
  CallGuest(c, kIncrementStat, {134, FloatBits(1.0f)});
}

void TimeLockSkip(Ctx& c, const char* key) {
  static uint32_t last = 0;
  const uint32_t hash = macandreas::GxtKeyHash(key);
  for (const TimeLock& t : kTimeLocks) {
    if (t.hash != hash) continue;
    const int now = Rd8(kClockHours);
    const uint32_t ms = Rd32(kTimerMs);
    if (InHours(now, t.from, t.to) || (last && ms - last < 15000)) return;
    last = ms;
    if (t.from <= now) NextDay(c);
    Wr8(kClockHours, t.from);
    Wr8(kClockMins, 0);
    Wr16(kClockSecs, 0);
    Wr32(kClockLastMinute, ms);
    const uint32_t ecx = c.ecx, eax = c.eax;
    c.ecx = kTheCamera;
    CallGuest(c, kCameraFade, {FloatBits(2.0f), 1});
    c.ecx = ecx;
    c.eax = eax;
    std::fprintf(stderr, "game: a mission opens from %02d:00: the clock moved on from %02d:00\n", t.from, now);
    return;
  }
}

void f_006A0050(Ctx& c) {
  AddRows();
  macandreas::CurrentOptions();
  if (macandreas::InAsiImage(macandreas::kTrueMenu, Rd32(c.esp))) {
    f_006A0050_lifted(c);
    return;
  }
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
  TimeLockSkip(c, k);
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
  if (ours >= 0 && macandreas::InAsiImage(macandreas::kTrueMenu, Rd32(c.esp))) {
    const uint8_t action = Rd8(r);
    for (int p = 0; p < kPages; p++)
      for (int k = 0; k < 12; k++) {
        const uint32_t e = Row(p, k);
        if (Rd8(e) != action || OurRow(e) >= 0) continue;
        Wr8(menu + 0x15D, uint8_t(p));
        Wr32(menu + 0x54, uint32_t(k));
        f_00576FE0_lifted(c);
        if (int8_t(Rd8(menu + 0x15D)) == p && Rd32(menu + 0x54) == uint32_t(k)) {
          Wr8(menu + 0x15D, uint8_t(page));
          Wr32(menu + 0x54, uint32_t(row));
        }
        return;
      }
    c.esp += 16;
    return;
  }
  if (ours < 0 && !fx) {
    f_00576FE0_lifted(c);
    return;
  }
  const int step = int8_t(Rd8(c.esp + 4)) < 0 ? -1 : 1;
  macandreas::CurrentOptions();
  if (fx) {
    const int q = int(Rd32(kFxQuality));
    const int levels = g_opts.ultra_mod ? 5 : 4;
    const int level = (q >= 3 && g_opts.graphics ? 4 : q) + step;
    const int next = (level + levels) % levels;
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
