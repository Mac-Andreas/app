#include <CommonCrypto/CommonDigest.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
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
} kAsiPlugins[] = {{nullptr, 0, false}};
constexpr const char* kAsiPatchesSha = "";
#endif

namespace recomp::gen {
void f_00824570_lifted(Ctx& c);
}

namespace macandreas {
namespace {

using namespace recomp;

constexpr uint32_t kCode[][2] = {{0x00401000, 0x00857000}, {0x01556000, 0x01577000}};

std::vector<uint8_t> g_before;
bool g_loaded = false;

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

}

void WriteLearnt(const char* learn, const std::string& changes) {
  if (FILE* f = std::fopen(learn, "w")) {
    std::fprintf(f, "# asi %s: the bytes of the game's code the ASI plugins changed\n",
                 std::getenv("SA_ASI_ID") ? std::getenv("SA_ASI_ID") : "?");
    std::fputs(changes.c_str(), f);
    std::fclose(f);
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
  if (kAsiPlugins[0].name) {
    macandreas::Snapshot();
    const gaddr load = hle::BindImport("kernel32.dll", "LoadLibraryA");
    for (int i = 0; kAsiPlugins[i].name; i++) {
      if (!kAsiPlugins[i].load) continue;
      const uint32_t saved = c.esp;
      c.esp -= 256;
      PutStr(c.esp, kAsiPlugins[i].name);
      const uint32_t h = uint32_t(CallGuest(c, load, {c.esp}));
      c.esp = saved;
      std::fprintf(stderr, "asi: %s %s\n", kAsiPlugins[i].name, h ? "loaded" : "didn't load");
    }
    macandreas::g_loaded = true;
  }
  if (std::getenv("SA_ASI_LEARN") || std::getenv("SA_TEST_LOAD") || std::getenv("SA_TEST_INPUT"))
    Wr8(0x00C920CC, 1);
  f_00824570_lifted(c);
}

}
