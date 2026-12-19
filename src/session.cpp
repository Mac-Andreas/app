#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <mutex>
#include <string>
#include <thread>

#include "options.h"
#include "runtime/vsync.h"
#include "x86/runtime.h"

namespace macandreas {
namespace {

constexpr uint32_t kGameState = 0x00C8D4C0;
constexpr uint32_t kMenuActive = 0x00BA67A4;
constexpr uint32_t kWidth = 0x00C17044, kHeight = 0x00C17048;
constexpr uint32_t kFrameLimit = 0x00C1704C;
constexpr uint32_t kFxQuality = 0x00A9AE54;

std::mutex g_mu;
std::string g_path;
time_t g_started = 0;
uint32_t g_seconds_at[241] = {};
uint32_t g_played = 0;
bool g_ended = false;

std::string Value(const char* name, const char* def, size_t max = 24) {
  const char* e = std::getenv(name);
  if (!e || !*e) return def;
  std::string out;
  for (const char* p = e; *p && out.size() < max; p++)
    if (std::isalnum(static_cast<unsigned char>(*p)) || std::strchr(".,=_-", *p)) out += *p;
  return out.empty() ? def : out;
}

int FpsAt(double share) {
  uint64_t n = 0;
  for (uint32_t c : g_seconds_at) n += c;
  if (!n) return 0;
  const uint64_t want = uint64_t(share * double(n - 1));
  uint64_t seen = 0;
  for (int fps = 0; fps <= 240; fps++)
    if ((seen += g_seconds_at[fps]) > want) return fps;
  return 240;
}

double FpsMean() {
  uint64_t n = 0, frames = 0;
  for (int fps = 0; fps <= 240; fps++) {
    n += g_seconds_at[fps];
    frames += uint64_t(fps) * g_seconds_at[fps];
  }
  return n ? double(frames) / double(n) : 0;
}
int FpsLowest() {
  for (int fps = 0; fps <= 240; fps++)
    if (g_seconds_at[fps]) return fps;
  return 0;
}
int FpsHighest() {
  for (int fps = 240; fps >= 0; fps--)
    if (g_seconds_at[fps]) return fps;
  return 0;
}

void Write() {
  const std::string tmp = g_path + ".tmp";
  FILE* f = std::fopen(tmp.c_str(), "w");
  if (!f) return;
  const Options& o = CurrentOptions();
  const time_t now = std::time(nullptr);
  std::fprintf(f,
               "{\"v\":2,\"started\":%lld,\"updated\":%lld,\"ended\":%s,\"seconds\":%lld,\"play_seconds\":%u,"
               "\"fps_median\":%d,\"fps_p10\":%d,\"fps_avg\":%.1f,\"fps_p1\":%d,\"fps_p01\":%d,\"fps_min\":%d,"
               "\"fps_max\":%d,\"resolution\":\"%ux%u\",\"render_scale\":\"%s\",\"msaa\":\"%s\","
               "\"fullscreen\":\"%s\",\"vsync\":%d,\"anisotropy\":%d,\"fx_quality\":%u,\"ultra\":%d,"
               "\"frame_limit\":%u,\"npu\":\"%s\",\"tags\":\"%s\"}\n",
               (long long)g_started, (long long)now, g_ended ? "true" : "false", (long long)(now - g_started), g_played,
               FpsAt(0.5), FpsAt(0.1), FpsMean(), FpsAt(0.01), FpsAt(0.001), FpsLowest(), FpsHighest(),
               recomp::Rd32(kWidth), recomp::Rd32(kHeight),
               Value("SA_RENDER_SCALE", "1").c_str(), Value("SA_MSAA", "").c_str(),
               Value("SA_FULLSCREEN", "desktop").c_str(), o.vsync, o.anisotropy, recomp::Rd32(kFxQuality),
               o.graphics, recomp::Rd32(kFrameLimit),
               Value("SA_NPU_FRAMEGEN", "").empty() ? Value("SA_NPU_UPSCALE", "off").c_str() : "framegen",
               Value("MACANDREAS_SESSION_TAGS", "", 600).c_str());
  std::fclose(f);
  std::rename(tmp.c_str(), g_path.c_str());
}

void Sample() {
  int last = recomp::PresentedFrames();
  auto next = std::chrono::steady_clock::now();
  for (int tick = 1;; tick++) {
    next += std::chrono::seconds(1);
    std::this_thread::sleep_until(next);
    const int now = recomp::PresentedFrames();
    const int frames = std::max(0, now - last);
    last = now;
    std::lock_guard<std::mutex> hold(g_mu);
    if (g_ended) return;
    if (recomp::Rd32(kGameState) == 9 && !recomp::Rd8(kMenuActive)) {
      g_seconds_at[std::min(frames, 240)]++;
      g_played++;
    }
    if (tick % 30 == 0) Write();
  }
}

}

void SessionStart() {
  const char* dir = std::getenv("MACANDREAS_SESSIONS");
  if (!dir || !*dir) return;
  mkdir(dir, 0755);
  g_started = std::time(nullptr);
  char name[48];
  std::snprintf(name, sizeof name, "/%lld-%d.json", (long long)g_started, int(getpid()));
  {
    std::lock_guard<std::mutex> hold(g_mu);
    g_path = std::string(dir) + name;
    Write();
  }
  std::thread(Sample).detach();
}

void SessionEnd() {
  std::lock_guard<std::mutex> hold(g_mu);
  if (g_path.empty() || g_ended) return;
  g_ended = true;
  Write();
}

}
