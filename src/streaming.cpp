#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>

#include <sys/sysctl.h>
#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#endif

#include "x86/runtime.h"

#if __has_include("patches.inc")
#include "patches.inc"
#else
constexpr bool kStreamUnsigned = false;
#endif

namespace macandreas {

namespace {

constexpr uint32_t kMemoryAvailable = 0x008A5A80;
constexpr uint32_t kVehiclesWanted = 0x008A5A84;
constexpr int kMinMB = 256, kMaxMB = 4096;
constexpr int kSignedMaxMB = 1920;

int DefaultMB() {
  uint64_t bytes = 0;
  size_t n = sizeof bytes;
  if (sysctlbyname("hw.memsize", &bytes, &n, nullptr, 0) != 0) return 2048;
  return (bytes >> 30) <= 8 ? 2048 : 4096;
}

int ChosenMB() {
  int mb = 0;
#ifdef __APPLE__
  const CFStringRef app = CFSTR("io.github.mac-andreas.MacAndreas");
  CFPreferencesAppSynchronize(app);
  if (CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("StreamMB"), app)) {
    if (CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(CFNumberRef(v), kCFNumberIntType, &mb);
    CFRelease(v);
  }
#endif
  return mb > 0 ? mb : DefaultMB();
}

}

void StreamingFrame() {
  using Clock = std::chrono::steady_clock;
  static Clock::time_point next{};
  const Clock::time_point now = Clock::now();
  if (now < next) return;
  next = now + std::chrono::seconds(2);
  const int mb = std::clamp(ChosenMB(), kMinMB, kStreamUnsigned ? kMaxMB : kSignedMaxMB);
  const uint32_t bytes = std::min<uint32_t>(uint32_t(mb) * 1024u, 4194303u) << 10;
  const uint32_t cars = uint32_t(std::clamp(12 + (mb - 1024) / 256, 12, 22));
  if (recomp::Rd32(kMemoryAvailable) != bytes || recomp::Rd32(kVehiclesWanted) != cars) {
    recomp::Wr32(kMemoryAvailable, bytes);
    recomp::Wr32(kVehiclesWanted, cars);
    std::fprintf(stderr, "streaming: %d MB, %u car models kept loaded\n", mb, cars);
  }
}

}
