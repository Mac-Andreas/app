#ifdef __APPLE__
#include <mach/mach_time.h>
#endif

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <thread>

#include "options.h"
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

uint64_t Now() {
  return uint64_t(std::chrono::duration_cast<std::chrono::nanoseconds>(
                      std::chrono::steady_clock::now().time_since_epoch()).count());
}
void SleepFor(uint64_t ns) {
#ifdef __APPLE__
  static const mach_timebase_info_data_t tb = [] {
    mach_timebase_info_data_t t;
    mach_timebase_info(&t);
    return t;
  }();
  mach_wait_until(mach_absolute_time() + ns * tb.denom / tb.numer);
#else
  std::this_thread::sleep_for(std::chrono::nanoseconds(ns));
#endif
}

void PaceFrame() {
  const uint32_t limit = Rd32(kFrameLimit);
  if (limit < 10 || limit > 1000) return;
  const uint64_t period = 1000000000ull / limit;
  static uint64_t next = 0;
  const uint64_t now = Now();
  next = next ? next + period : now;
  if (next > now + period) next = now + period;
  if (next <= now) next = now;
  else SleepFor(next - now);
}

}

void f_00619B60(Ctx& c) {
  static const bool session = (macandreas::SessionStart(), true);
  (void)session;
  if (Rd32(c.esp + 4) == kRsRwTerminate || Rd32(c.esp + 4) == kRsTerminate) macandreas::SessionEnd();
  const int limit = FpsLimit();
  static bool limiter_hidden = false;
  if (limiter_hidden) Wr8(kMenuFrameLimiter, 1);
  limiter_hidden = false;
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
  const bool frame = Rd32(c.esp + 4) == kRsIdle, menu_frame = Rd32(c.esp + 4) == kRsIdle + 1;
  if (frame || menu_frame) {
    if (limit < 0) {
      macandreas::LimiterFrame();
    } else if (frame) {
      Wr8(kMenuFrameLimiter, limit > 0 ? 1 : 0);
      if (limit > 0) Wr32(kFrameLimit, uint32_t(limit));
    }
    if (Rd8(kFrameWait) == 0xE8) {
      Wr8(kFrameWait + 1, 0x43);
      Wr8(kFrameWait, 0xEB);
    }
  }
  f_00619B60_lifted(c);
  if ((frame || menu_frame) && limit != 0) {
    PaceFrame();
    if (Rd8(kMenuFrameLimiter)) {
      limiter_hidden = true;
      Wr8(kMenuFrameLimiter, 0);
    }
  }
}

}
