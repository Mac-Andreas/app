#include <CommonCrypto/CommonDigest.h>
#include <crt_externs.h>
#include <strings.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "x86/hle.h"
#include "x86/lifted.h"
#include "x86/runtime.h"

#if __has_include("asi.inc")
#include "asi.inc"
#else
constexpr struct {
  const char* name;
  uint32_t base;
  bool load;
  const char* sha;
} kAsiPlugins[] = {{nullptr, 0, false, nullptr}};
constexpr const char* kAsiPatchesSha = "";
constexpr const char* kAsiSet = "";
constexpr bool kAsiUnion = false;
#endif
#if __has_include("patches.inc")
#include "patches.inc"
#endif
#if __has_include("asi-cover.inc")
#include "asi-cover.inc"
#else
constexpr struct {
  uint32_t va, n;
  const char* bytes;
} kAsiVariants[] = {{0, 0, nullptr}};
constexpr uint32_t kAsiLive[] = {0};
constexpr struct {
  uint32_t va, n;
} kAsiLeftOut[] = {{0, 0}};
#endif

namespace macandreas {
#if __has_include("patches.inc")
constexpr bool kVisibleListsApplied = kVisibleLists;
constexpr bool kArchiveSlotsApplied = kArchiveSlots;
#else
constexpr bool kVisibleListsApplied = false;
constexpr bool kArchiveSlotsApplied = false;
#endif
}

namespace recomp::gen {
void f_00824570_lifted(Ctx& c);
}

namespace macandreas {
namespace {

using namespace recomp;

constexpr uint32_t kCode[][2] = {{0x00401000, 0x00857000}, {0x01556000, 0x01577000}};

std::vector<uint8_t> g_before;
bool g_loaded = false;
std::vector<bool> g_chosen;
std::vector<uint32_t> g_handles;

void Snapshot() {
  g_before.clear();
  for (const auto& r : kCode)
    g_before.insert(g_before.end(), reinterpret_cast<const uint8_t*>(GPtr(r[0])),
                    reinterpret_cast<const uint8_t*>(GPtr(r[0])) + (r[1] - r[0]));
}

std::string Changes() {
  std::string out;
  size_t at = 0;
  char line[32];
  for (const auto& r : kCode) {
    const uint8_t* now = reinterpret_cast<const uint8_t*>(GPtr(r[0]));
    const uint32_t n = r[1] - r[0];
    for (uint32_t i = 0; i < n;) {
      if (now[i] == g_before[at + i]) {
        i++;
        continue;
      }
      uint32_t j = i;
      while (j < n && now[j] != g_before[at + j]) j++;
      std::snprintf(line, sizeof line, "%08X ", r[0] + i);
      out += line;
      for (uint32_t k = i; k < j; k++) {
        std::snprintf(line, sizeof line, "%02X", now[k]);
        out += line;
      }
      out += '\n';
      i = j;
    }
    at += n;
  }
  return out;
}

bool Unchanged(uint32_t va, size_t n) {
  size_t at = 0;
  for (const auto& r : kCode) {
    if (va >= r[0] && va + n <= r[1])
      return std::memcmp(GPtr(va), g_before.data() + at + (va - r[0]), n) == 0;
    at += r[1] - r[0];
  }
  return false;
}

std::string Sha256(const std::string& s) {
  unsigned char md[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(s.data(), CC_LONG(s.size()), md);
  std::string hex;
  char b[3];
  for (unsigned char x : md) {
    std::snprintf(b, sizeof b, "%02x", x);
    hex += b;
  }
  return hex;
}

bool Chosen(const char* name, const char* sha) {
  if (const char* only = std::getenv("SA_ASI_ONLY")) {
    const std::string list = "," + std::string(only) + ",";
    return list.find("," + std::string(name) + ",") != std::string::npos;
  }
  const char* packs = std::getenv("SA_PACKS_DIR");
  if (!packs || !*packs) return false;
  std::ifstream f(std::string(packs) + "/asi/" + name, std::ios::binary);
  if (!f) return false;
  const std::string data((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
  unsigned char md[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(data.data(), CC_LONG(data.size()), md);
  char hex[17];
  for (int i = 0; i < 8; i++) std::snprintf(hex + 2 * i, 3, "%02x", md[i]);
  if (sha && std::strcmp(hex, sha) == 0) return true;
  std::fprintf(stderr, "asi: %s isn't the one this build has (changed since): not loaded; MacAndreas translates it again\n",
               name);
  return false;
}

std::string Uncovered() {
  std::vector<std::pair<uint32_t, uint32_t>> live;
  for (int i = 0; kAsiLive[i]; i++) live.push_back({kAsiLive[i], kAsiLive[i] + 5});
  std::string out;
  size_t at = 0;
  char line[32];
  for (const auto& r : kCode) {
    const uint8_t* now = reinterpret_cast<const uint8_t*>(GPtr(r[0]));
    const uint32_t n = r[1] - r[0];
    for (uint32_t i = 0; i < n; i++) {
      if (now[i] == g_before[at + i]) continue;
      const uint32_t va = r[0] + i;
      bool ok = false;
      for (const auto& [lo, hi] : live)
        if (va >= lo && va < hi + 11 && (va < hi || now[i] == 0x90 || now[i] == 0xCC)) ok = true;
      for (int k = 0; !ok && kAsiLeftOut[k].n; k++) ok = va >= kAsiLeftOut[k].va && va < kAsiLeftOut[k].va + kAsiLeftOut[k].n;
      for (int k = 0; !ok && kAsiVariants[k].bytes; k++) {
        const auto& v = kAsiVariants[k];
        ok = va >= v.va && va < v.va + v.n && std::memcmp(GPtr(v.va), v.bytes, v.n) == 0;
      }
      if (ok) continue;
      std::snprintf(line, sizeof line, "%08X %02X\n", va, now[i]);
      out += line;
    }
    at += n;
  }
  return out;
}

int LoadedIndex(const char* name) {
  for (int i = 0; kAsiPlugins[i].name && size_t(i) < g_handles.size(); i++)
    if (g_handles[size_t(i)] && strcasecmp(kAsiPlugins[i].name, name) == 0) return i;
  return -1;
}

}

bool AsiLoaded(const char* name) { return LoadedIndex(name) >= 0; }
bool InAsiImage(const char* name, uint32_t va) {
  static int cached = -2;
  static const char* cached_name = nullptr;
  static uint32_t lo = 0, hi = 0;
  if (!g_loaded) return false;
  if (cached == -2 || cached_name != name) {
    cached_name = name;
    cached = LoadedIndex(name);
    lo = hi = 0;
    if (cached >= 0) {
      lo = g_handles[size_t(cached)];
      const uint32_t pe = Rd32(lo + 0x3C);
      hi = lo + Rd32(lo + pe + 0x50);
    }
  }
  return cached >= 0 && va >= lo && va < hi;
}

void ShortenTrueMenuStyle() {
  const int i = LoadedIndex("TrueMenuSA.asi");
  if (i < 0) return;
  const uint32_t lo = g_handles[size_t(i)], hi = lo + Rd32(lo + Rd32(lo + 0x3C) + 0x50);
  static const char was[] = "Special Edition\0Classic";
  for (uint32_t a = lo; a + sizeof was <= hi; a++) {
    if (Rd8(a) != 'S' || Rd8(a + 7) != ' ') continue;
    bool same = true;
    for (uint32_t k = 0; k < sizeof was && same; k++) same = Rd8(a + k) == uint8_t(was[k]);
    if (!same) continue;
    Wr8(a + 7, 0);
    std::fprintf(stderr, "asi: TrueMenu's Menu style: Special Edition named Special (it fits its column)\n");
    break;
  }
  static const char cap[] = "ESC\0F\0\0\0Q / E";
  for (uint32_t a = lo; a + sizeof cap <= hi; a++) {
    bool same = true;
    for (uint32_t k = 0; k < sizeof cap && same; k++) same = Rd8(a + k) == uint8_t(cap[k]);
    if (!same) continue;
    Wr8(a + 8, 'T'), Wr8(a + 9, 'A'), Wr8(a + 10, 'B'), Wr8(a + 11, 0);
    break;
  }
}

void WriteLearnt(const char* learn, const std::string& changes) {
  if (FILE* f = std::fopen(learn, "w")) {
    std::fprintf(f, "# asi %s: the bytes of the game's code the ASI plugins changed\n",
                 std::getenv("SA_ASI_ID") ? std::getenv("SA_ASI_ID") : "?");
    std::fputs(changes.c_str(), f);
    std::fclose(f);
  }
}

void ReportUncovered(const char* when) {
  const std::string missing = Uncovered();
  if (missing.empty()) {
    std::fprintf(stderr, "asi: the plugins' changes are all this build's (%s)\n", when);
    return;
  }
  std::fprintf(stderr, "asi: %zu bytes of the plugins' changes aren't this build's (%s): MacAndreas learns them\n",
               size_t(std::count(missing.begin(), missing.end(), '\n')), when);
  if (std::getenv("SA_ASI_DEBUG")) std::fputs(missing.c_str(), stderr);
  if (std::getenv("SA_TEST_LOAD")) return;
  if (const char* home = std::getenv("HOME")) {
    const std::string path = std::string(home) + "/Library/Application Support/MacAndreas/asi-unlearnt.txt";
    if (FILE* f = std::fopen(path.c_str(), "w")) {
      std::fprintf(f, "# asi-union %s set", kAsiSet);
      for (int i = 0; kAsiPlugins[i].name; i++)
        if (g_chosen.size() > size_t(i) && g_chosen[i]) std::fprintf(f, " %s", kAsiPlugins[i].name);
      std::fprintf(f, "\n");
      std::fputs(Changes().c_str(), f);
      std::fclose(f);
    }
  }
}

namespace {
constexpr uint32_t kGameState = 0x00C8D4C0;
bool g_want_game = false;
}

bool AsiLearnWantsGame() {
  if (!g_want_game) return false;
  g_want_game = false;
  return true;
}

void MoonCall() {
  constexpr uint32_t kCall = 0x00713C4C;
  if (recomp::Rd8(kCall) != 0xE9) return;
  const uint32_t to = kCall + 5 + recomp::Rd32(kCall + 1);
  for (uint32_t i = 0; i < 48; i++)
    if (recomp::Rd32(to + i) == 0x713C5168u && recomp::Rd8(to + i + 4) == 0x00 && recomp::Rd8(to + i + 5) == 0xC3) return;
  recomp::Wr8(kCall, 0xE8);
  std::fprintf(stderr, "asi: the moon's call: SilentPatch's, a call again (SkyGfx Extended had made it a jump)\n");
}

void AsiFrame() {
  static int frames = 0, in_game = 0;
  static int calls = 0;
  if (std::getenv("SA_ASI_DEBUG") && calls++ < 3) std::fprintf(stderr, "asi: frame hook (loaded %d)\n", int(g_loaded));
  if (!g_loaded) return;
  MoonCall();
  if (std::getenv("SA_ASI_DEBUG") && frames % 10 == 0) std::fprintf(stderr, "asi: frame %d\n", frames);
  const char* learn = std::getenv("SA_ASI_LEARN");
  static std::string at_menu;
  if (++frames == 30 && learn) {
    at_menu = Changes();
    WriteLearnt(learn, at_menu);
    g_want_game = !std::getenv("SA_TEST_LOAD");
  }
  if (frames == 30 && !learn && kAsiUnion) ReportUncovered("by the menu");
  if (Rd32(kGameState) != 9 || ++in_game != 120) return;
  const std::string changes = Changes();
  if (learn) {
    std::string marked;
    size_t from = 0;
    while (from < changes.size()) {
      size_t end = changes.find('\n', from);
      if (end == std::string::npos) end = changes.size();
      const std::string line = changes.substr(from, end - from);
      marked += line;
      if (at_menu.find(line + "\n") == std::string::npos) marked += " late";
      marked += "\n";
      from = end + 1;
    }
    for (from = 0; from < at_menu.size();) {
      size_t end = at_menu.find('\n', from);
      if (end == std::string::npos) end = at_menu.size();
      const std::string line = at_menu.substr(from, end - from);
      from = end + 1;
      const size_t sp = line.find(' ');
      if (sp == std::string::npos || changes.find(line + "\n") != std::string::npos) continue;
      const uint32_t va = uint32_t(std::strtoul(line.c_str(), nullptr, 16));
      if (Unchanged(va, (line.size() - sp - 1) / 2)) marked += line + "\n";
    }
    WriteLearnt(learn, marked);
    std::fprintf(stderr, "asi: learnt %zu bytes of changes -> %s\n", changes.size(), learn);
    std::fflush(stderr);
    std::_Exit(0);
  }
  if (kAsiUnion) {
    ReportUncovered("in a game");
    return;
  }
  if (Sha256(changes) != kAsiPatchesSha)
    std::fprintf(stderr,
                 "asi: the plugins changed the game's code differently from this build (%s): MacAndreas "
                 "rebuilds it\n",
                 Sha256(changes).substr(0, 12).c_str());
  else
    std::fprintf(stderr, "asi: the plugins' changes are this build's\n");
}

}

namespace recomp::gen {

void f_00824570(Ctx& c) {
  if (macandreas::kVisibleListsApplied) {
    const gaddr alloc = hle::BindImport("kernel32.dll", "VirtualAlloc");
    const uint32_t at = uint32_t(CallGuest(c, alloc, {0x6FF00000u, 0x40000u, 0x3000u, 0x04u}));
    if (at != 0x6FF00000u) FatalF("the renderer's lists' memory at 6FF00000 is taken (%08X)", at);
    static constexpr uint32_t kListUses[][3] = {
        {0x005534F5, 0x00B748F8, 0x6FF00000}, {0x00553923, 0x00B748F8, 0x6FF00000},
        {0x00553CB3, 0x00B748F8, 0x6FF00000}, {0x00553529, 0x00B75898, 0x6FF10000},
        {0x00553944, 0x00B75898, 0x6FF10000}, {0x00553A53, 0x00B75898, 0x6FF10000},
        {0x00553B03, 0x00B75898, 0x6FF10000}, {0x00553965, 0x00B74830, 0x6FF20000},
        {0x00553986, 0x00B745D8, 0x6FF30000}, {0x00554AC7, 0x00B745D8, 0x6FF30000},
    };
    for (const auto& u : kListUses)
      if (Rd32(u[0]) == u[1]) Wr32(u[0], u[2]);
  }
  if (macandreas::kArchiveSlotsApplied) {
    constexpr uint32_t kOld = 0x008E48D8, kNew = 0x6FF40000, kEnd = 24 * 0x30;
    const gaddr alloc = hle::BindImport("kernel32.dll", "VirtualAlloc");
    const uint32_t at = uint32_t(CallGuest(c, alloc, {kNew, 0x10000u, 0x3000u, 0x04u}));
    if (at != kNew) FatalF("the archives' list's memory at 6FF40000 is taken (%08X)", at);
    static constexpr uint32_t kUses[] = {
        0x0040757F, 0x004083C1, 0x004083DE, 0x004083E9, 0x004083FA, 0x0040840B, 0x0040841A, 0x0040843B, 0x0040845B,
        0x00408461, 0x00408479, 0x004084A2, 0x004084A8, 0x00408FDC, 0x00409D5A, 0x0040CC54, 0x0040CCC7, 0x005B82F1,
        0x005B82FD, 0x005B8303, 0x01560E68, 0x015663E7, 0x01567B94, 0x01567BA2, 0x01567BBA, 0x01567BD6, 0x01567BE3,
    };
    for (const uint32_t va : kUses) {
      const uint32_t v = Rd32(va);
      if (v == kOld + 8 * 0x30) Wr32(va, kNew + kEnd);
      else if (v == kOld + 0x2C + 8 * 0x30) Wr32(va, kNew + 0x2C + kEnd);
      else if (v >= kOld && v < kOld + 8 * 0x30) Wr32(va, kNew + v - kOld);
    }
  }
  if (kAsiPlugins[0].name) {
    macandreas::Snapshot();
    for (char** e = *_NSGetEnviron(); *e; e++) {
      if (std::strncmp(*e, "SA_HFF_", 7) != 0) continue;
      const char* is = std::strchr(*e, '=');
      if (!is || is - *e > 60 || std::strlen(is + 1) > 8) continue;
      const uint32_t saved = c.esp;
      c.esp -= 256;
      PutStr(c.esp, std::string(*e, size_t(is - *e)).c_str());
      PutStr(c.esp + 128, is + 1);
      CallGuest(c, hle::BindImport("kernel32.dll", "SetEnvironmentVariableA"), {c.esp, c.esp + 128});
      c.esp = saved;
    }
    const gaddr load = hle::BindImport("kernel32.dll", "LoadLibraryA");
    for (int i = 0; kAsiPlugins[i].name; i++) {
      macandreas::g_chosen.push_back(false);
      macandreas::g_handles.push_back(0);
      if (!kAsiPlugins[i].load) continue;
      if (kAsiUnion && !macandreas::Chosen(kAsiPlugins[i].name, kAsiPlugins[i].sha)) continue;
      macandreas::g_chosen.back() = true;
      const uint32_t saved = c.esp;
      c.esp -= 256;
      PutStr(c.esp, kAsiPlugins[i].name);
      const uint32_t h = uint32_t(CallGuest(c, load, {c.esp}));
      c.esp = saved;
      macandreas::g_handles.back() = h;
      std::fprintf(stderr, "asi: %s %s\n", kAsiPlugins[i].name, h ? "loaded" : "didn't load");
      static constexpr struct {
        const char* name;
        const char* sha;
        uint32_t start;
        uint8_t first[6];
        uint32_t step_at, step_was, step_now;
      } kLoaderStarts[] = {
          {"RagDoll_physics.asi", "e53bf82e7cb4", 0x2F30, {0x55, 0x8B, 0xEC, 0x83, 0xE4, 0xF0}, 0x449F, 32, 60},
      };
      for (const auto& s : kLoaderStarts) {
        if (!h || strcasecmp(kAsiPlugins[i].name, s.name) != 0 ||
            std::strncmp(kAsiPlugins[i].sha, s.sha, std::strlen(s.sha)) != 0)
          continue;
        bool same = true;
        for (uint32_t k = 0; k < sizeof s.first; k++) same = same && Rd8(h + s.start + k) == s.first[k];
        if (!same || std::getenv("SA_ASI_NO_LOADER_START")) {
          std::fprintf(stderr, "asi: %s not started (%s)\n", s.name, same ? "SA_ASI_NO_LOADER_START" : "not its build");
          continue;
        }
        CallGuest(c, h + s.start, {});
        std::fprintf(stderr, "asi: %s started at +%X, as its loader does\n", s.name, s.start);
        if (s.step_at && Rd8(h + s.step_at - 1) == 0xB9 && Rd32(h + s.step_at) == s.step_was &&
            !std::getenv("SA_RAGDOLL_STEP_32")) {
          Wr32(h + s.step_at, s.step_now);
          std::fprintf(stderr, "asi: %s: its physics' longest step a frame %u ms (its own %u)\n", s.name, s.step_now,
                       s.step_was);
        }
      }
      if (h && !std::getenv("SA_ASI_NO_INITIALIZE")) {
        const uint32_t was = c.esp;
        c.esp -= 64;
        PutStr(c.esp, "InitializeASI");
        const uint32_t init = uint32_t(CallGuest(c, hle::BindImport("kernel32.dll", "GetProcAddress"), {h, c.esp}));
        c.esp = was;
        if (init) {
          CallGuest(c, init, {});
          std::fprintf(stderr, "asi: %s started by its InitializeASI, as Ultimate ASI Loader does\n", kAsiPlugins[i].name);
        }
      }
    }
    macandreas::g_loaded = true;
    macandreas::ShortenTrueMenuStyle();
    if (const char* learn = std::getenv("SA_ASI_LEARN")) macandreas::WriteLearnt(learn, macandreas::Changes());
  }
  if (std::getenv("SA_ASI_LEARN") || std::getenv("SA_TEST_LOAD") || std::getenv("SA_TEST_INPUT"))
    Wr8(0x00C920CC, 1);
  f_00824570_lifted(c);
}

}
