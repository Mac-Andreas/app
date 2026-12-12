#include <CommonCrypto/CommonDigest.h>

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

void AsiFrame() {
  static int frames = 0, in_game = 0;
  static int calls = 0;
  if (std::getenv("SA_ASI_DEBUG") && calls++ < 3) std::fprintf(stderr, "asi: frame hook (loaded %d)\n", int(g_loaded));
  if (!g_loaded) return;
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
    const gaddr load = hle::BindImport("kernel32.dll", "LoadLibraryA");
    for (int i = 0; kAsiPlugins[i].name; i++) {
      macandreas::g_chosen.push_back(false);
      if (!kAsiPlugins[i].load) continue;
      if (kAsiUnion && !macandreas::Chosen(kAsiPlugins[i].name, kAsiPlugins[i].sha)) continue;
      macandreas::g_chosen.back() = true;
      const uint32_t saved = c.esp;
      c.esp -= 256;
      PutStr(c.esp, kAsiPlugins[i].name);
      const uint32_t h = uint32_t(CallGuest(c, load, {c.esp}));
      c.esp = saved;
      std::fprintf(stderr, "asi: %s %s\n", kAsiPlugins[i].name, h ? "loaded" : "didn't load");
    }
    macandreas::g_loaded = true;
    if (const char* learn = std::getenv("SA_ASI_LEARN")) macandreas::WriteLearnt(learn, macandreas::Changes());
  }
  if (std::getenv("SA_ASI_LEARN") || std::getenv("SA_TEST_LOAD") || std::getenv("SA_TEST_INPUT"))
    Wr8(0x00C920CC, 1);
  f_00824570_lifted(c);
}

}
