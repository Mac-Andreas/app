#include <cstdint>
#include <cstdlib>

#include "x86/lifted.h"
#include "x86/runtime.h"

namespace macandreas {
void AsiFrame();
void MenuBarFrame();
void StreamingFrame();
void LogStack(const char* where, uint32_t esp);
void SessionStart();
void SessionEnd();
}

namespace recomp::gen {

void f_00619B60_lifted(Ctx& c);
void MenuFrame(Ctx& c);
void FogFrame();

namespace {

constexpr uint32_t kRsIdle = 0x1A;
constexpr uint32_t kRsRwTerminate = 0x16, kRsTerminate = 0x19;
constexpr uint32_t kFrameLimit = 0x00C1704C;
constexpr uint32_t kFrameWait = 0x0053E923;
constexpr uint32_t kMenuFrameLimiter = 0x00BA6794;

int FpsLimit() {
  static const int n = [] {
    const char* e = std::getenv("SA_FPS_LIMIT");
    return e && *e ? std::atoi(e) : -1;
  }();
  return n;
}

}

void f_00619B60(Ctx& c) {
  static const bool session = (macandreas::SessionStart(), true);
  (void)session;
  if (Rd32(c.esp + 4) == kRsRwTerminate || Rd32(c.esp + 4) == kRsTerminate) macandreas::SessionEnd();
  const int limit = FpsLimit();
  if (Rd32(c.esp + 4) == kRsIdle || Rd32(c.esp + 4) == kRsIdle + 1) {
    macandreas::LogStack(Rd32(c.esp + 4) == kRsIdle ? "event: game frame" : "event: menu frame", c.esp);
    macandreas::AsiFrame();
    if (Rd32(c.esp + 4) == kRsIdle + 1) MenuFrame(c);
    macandreas::StreamingFrame();
    FogFrame();
#ifdef __APPLE__
    macandreas::MenuBarFrame();
#endif
  }
  if (limit >= 0 && Rd32(c.esp + 4) == kRsIdle) {
    Wr8(kMenuFrameLimiter, limit > 0 ? 1 : 0);
    if (limit > 0) Wr32(kFrameLimit, uint32_t(limit));
    if (Rd8(kFrameWait) == 0xE8) {
      Wr8(kFrameWait + 1, 0x43);
      Wr8(kFrameWait, 0xEB);
    }
  }
  f_00619B60_lifted(c);
}

}
