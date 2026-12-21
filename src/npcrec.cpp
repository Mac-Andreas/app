#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <filesystem>
#include <string>

#include "x86/lifted.h"
#include "x86/runtime.h"

namespace macandreas {

namespace {

using recomp::CallGuest;
using recomp::Rd32;
using recomp::Rd8;
using recomp::Wr32;
using recomp::Wr8;

constexpr uint32_t kGameState = 0x00C8D4C0;
constexpr uint32_t kTimeMs = 0x00B7CB84;
constexpr uint32_t kPlayerPed = 0x00B7CD98;
constexpr uint32_t kVehiclePool = 0x00B74494;
constexpr uint32_t kVehicleSize = 0xA18;
constexpr uint32_t kStep = 38;
constexpr uint64_t kMaxBytes = 1ull << 30;

struct Spot {
  const char* name;
  float x, y, z;
};
constexpr Spot kSpots[] = {
    {"LS Pershing Square", 1479.5f, -1732.2f, 13.4f}, {"SF Downtown", -1899.1f, 695.8f, 45.2f},
    {"LV The Strip", 2048.4f, 1343.8f, 10.6f},        {"LS Grove Street", 2489.2f, -1619.1f, 16.5f},
    {"Montgomery", 1298.5f, 269.5f, 19.4f},           {"SF Doherty", -2006.5f, 158.1f, 27.5f},
    {"LV Redsands", 1930.1f, 2025.1f, 10.6f},         {"LS Market", 1058.1f, -1380.9f, 13.4f},
    {"Angel Pine", -2162.2f, -2397.8f, 30.4f},        {"SF Financial", -1755.1f, 925.0f, 24.6f},
    {"LV Old Strip", 2444.6f, 2143.0f, 10.6f},        {"LS Vinewood", 992.5f, -1144.8f, 23.6f},
    {"Fort Carson", -118.4f, 1151.1f, 19.5f},         {"SF Chinatown", -2208.6f, 731.1f, 49.2f},
    {"LV Linden", 2777.2f, 1313.1f, 10.6f},           {"LS Rodeo", 444.5f, -1448.2f, 28.9f},
    {"Dillimore", 657.0f, -600.0f, 16.1f},            {"SF Juniper Hill", -2449.8f, 808.2f, 35.0f},
    {"LV Yellow Bell", 1437.4f, 2589.8f, 10.6f},      {"LS Verona Beach", 834.1f, -1783.9f, 13.6f},
    {"Palomino Creek", 2258.8f, 41.6f, 26.2f},        {"SF Garcia", -2251.4f, 151.4f, 35.0f},
    {"LV Come-A-Lot", 2200.8f, 973.2f, 10.6f},        {"LS Jefferson", 2202.2f, -1127.9f, 25.4f},
    {"Bayside", -2466.2f, 2297.2f, 4.8f},             {"LS East LS", 2371.0f, -1300.9f, 23.8f},
    {"El Quebrados", -1448.4f, 2601.0f, 55.6f},       {"LS Idlewood", 2001.6f, -1752.2f, 13.4f},
    {"Las Barrancas", -806.0f, 1492.0f, 20.8f},       {"LS Unity Station", 1755.5f, -1822.2f, 13.4f},
    {"Blueberry", 232.6f, -156.0f, 1.4f},
};

#pragma pack(push, 1)
struct Sample {
  uint32_t time, handle;
  uint16_t model;
  uint8_t created_by, flags, colour1, colour2, area, zero;
  float right[3], forward[3], position[3], speed[3];
  float health;
};
#pragma pack(pop)
static_assert(sizeof(Sample) == 68, "tools/npc/npc_rec.py reads these");

void Floats(uint32_t va, float* out) {
  for (int i = 0; i < 3; i++) {
    const uint32_t b = Rd32(va + uint32_t(i) * 4);
    std::memcpy(&out[i], &b, 4);
  }
}

uint32_t Bits(float f) {
  uint32_t b;
  std::memcpy(&b, &f, 4);
  return b;
}

float Float(uint32_t va) {
  const uint32_t b = Rd32(va);
  float f;
  std::memcpy(&f, &b, 4);
  return f;
}

int Priority(uint32_t model) {
  switch (model) {
    case 596: case 597: case 598: case 599: case 523: case 427: case 490: case 528: case 601:
      return 3;
    case 420: case 438: case 416: case 407: case 544:
      return 2;
    default:
      return 1;
  }
}

FILE* Open(const char* where) {
  namespace fs = std::filesystem;
  std::string dir = where;
  if (dir == "1") {
    const char* home = std::getenv("HOME");
    if (!home) return nullptr;
    dir = std::string(home) + "/Library/Application Support/SA/npc-recordings";
  }
  std::error_code ec;
  fs::create_directories(dir, ec);
  char name[64];
  const std::time_t t = std::time(nullptr);
  std::strftime(name, sizeof name, "/traffic-%Y%m%d-%H%M%S.bin", std::localtime(&t));
  const std::string path = dir + name;
  FILE* f = std::fopen(path.c_str(), "wbx");
  if (!f) {
    std::fprintf(stderr, "npc recording: can't write %s\n", path.c_str());
    return nullptr;
  }
  const uint32_t header[4] = {0x504E414Du, 0x00003143u, uint32_t(sizeof(Sample)), 0};
  std::fwrite(header, sizeof header, 1, f);
  std::fprintf(stderr, "npc recording: to %s\n", path.c_str());
  return f;
}

}

void NpcRecordFrame() {
  static const char* where = std::getenv("SA_RECORD_NPCS");
  static bool off = !where || !*where || !std::strcmp(where, "0");
  static FILE* f = nullptr;
  static uint32_t last = 0;
  static uint64_t bytes = 0;
  static unsigned steps = 0;
  if (off || Rd32(kGameState) != 9) return;
  const uint32_t now = Rd32(kTimeMs), player = Rd32(kPlayerPed), pool = Rd32(kVehiclePool);
  if (!player || !pool) return;
  if (f && now < last) {
    std::fclose(f);
    f = nullptr;
  }
  if (f && now - last < kStep) return;
  const uint32_t objects = Rd32(pool), slots = Rd32(pool + 4), count = Rd32(pool + 8);
  if (!objects || !slots || !count || count > 4096) return;
  if (!f && !(f = Open(where))) {
    off = true;
    return;
  }
  last = now;
  bool ok = true;
  for (uint32_t i = 0; i < count && ok; i++) {
    const uint8_t slot = Rd8(slots + i);
    if (slot & 0x80) continue;
    const uint32_t v = objects + i * kVehicleSize;
    const uint32_t driver = Rd32(v + 0x460), matrix = Rd32(v + 0x14);
    if (!driver || driver == player || !matrix || Rd8(v + 0x4A4) != 1) continue;
    Sample s{};
    s.time = now;
    s.handle = i << 8 | slot;
    s.model = uint16_t(Rd32(v + 0x22) & 0xFFFF);
    s.created_by = 1;
    s.flags = uint8_t(1 | (Rd8(v + 0x36) >> 3 & 0x1F) << 1);
    s.colour1 = Rd8(v + 0x434);
    s.colour2 = Rd8(v + 0x435);
    s.area = Rd8(v + 0x2F);
    Floats(matrix, s.right);
    Floats(matrix + 0x10, s.forward);
    Floats(matrix + 0x30, s.position);
    Floats(v + 0x44, s.speed);
    const uint32_t health = Rd32(v + 0x4C0);
    std::memcpy(&s.health, &health, 4);
    ok = std::fwrite(&s, sizeof s, 1, f) == 1;
    bytes += sizeof s;
  }
  if (ok && ++steps % 26 == 0) ok = std::fflush(f) == 0;
  if (!ok || bytes > kMaxBytes) {
    std::fprintf(stderr, "npc recording: stopped (%s)\n", ok ? "1 GB recorded" : "can't write");
    std::fclose(f);
    f = nullptr;
    off = true;
  }
}

void NpcTourFrame(recomp::Ctx& c) {
  static const bool on = [] {
    const char* r = std::getenv("SA_RECORD_NPCS");
    const char* t = std::getenv("SA_RECORD_NPCS_TOUR");
    return r && *r && std::strcmp(r, "0") && t && !std::strcmp(t, "1");
  }();
  static size_t spot = 0;
  static uint32_t riding = 0, ride_start = 0, spot_start = 0, still_since = 0, last_check = 0;
  static int ridden = 0;
  if (!on || Rd32(kGameState) != 9) return;
  const uint32_t ped = Rd32(kPlayerPed), pool = Rd32(kVehiclePool), now = Rd32(kTimeMs);
  if (!ped || !pool || now - last_check < 500) return;
  last_check = now;
  Wr32(0x008CDEE4, 0);
  Wr32(0x008CDEE8, 0);
  Wr8(0x00B70153, 12);
  Wr8(0x00B70152, 0);
  const float full = 100.0f;
  uint32_t hp;
  std::memcpy(&hp, &full, 4);
  Wr32(ped + 0x540, hp);
  const uint32_t ecx = c.ecx;
  auto detach = [&] {
    if (!Rd32(ped + 0xFC)) return;
    c.ecx = ped;
    CallGuest(c, 0x005E7EC0, {});
    c.ecx = ecx;
  };
  auto go = [&](const Spot& s) {
    detach();
    Wr32(0x00B72914, 0);
    Wr8(ped + 0x2F, 0);
    CallGuest(c, 0x004094B0, {0});
    CallGuest(c, 0x0055FF20, {0});
    c.ecx = ped;
    CallGuest(c, 0x005E4110, {Bits(s.x), Bits(s.y), Bits(s.z), 0});
    c.ecx = ecx;
    std::fprintf(stderr, "npc tour: %s\n", s.name);
    spot_start = now;
    riding = 0;
  };
  if (!spot_start) {
    go(kSpots[0]);
    return;
  }
  const uint32_t objects = Rd32(pool), slots = Rd32(pool + 4), count = Rd32(pool + 8);
  if (!objects || !slots || !count || count > 4096) return;
  const uint32_t on_car = Rd32(ped + 0xFC);
  if (riding && on_car == riding) {
    const uint32_t driver = Rd32(riding + 0x460);
    const float speed = std::hypot(Float(riding + 0x44), Float(riding + 0x48)) * 50.0f;
    if (speed > 1.0f) still_since = now;
    const bool long_enough = now - ride_start > 240000;
    if (driver && driver != ped && now - still_since < 25000 && !long_enough) return;
    std::fprintf(stderr, "npc tour: off the car (%s)\n",
                 !driver ? "no driver" : long_enough ? "4 minutes" : "it stopped");
    detach();
    riding = 0;
    if (long_enough && ++ridden % 2 == 0) {
      spot = (spot + 1) % (sizeof kSpots / sizeof kSpots[0]);
      go(kSpots[spot]);
      return;
    }
  } else if (riding) {
    riding = 0;
  }
  const uint32_t m = Rd32(ped + 0x14);
  if (!m) return;
  const float px = Float(m + 0x30), py = Float(m + 0x34);
  uint32_t best = 0;
  float best_score = 0;
  for (uint32_t i = 0; i < count; i++) {
    if (Rd8(slots + i) & 0x80) continue;
    const uint32_t v = objects + i * kVehicleSize, vm = Rd32(v + 0x14);
    const uint32_t driver = Rd32(v + 0x460);
    if (!vm || !driver || driver == ped || Rd8(v + 0x4A4) != 1) continue;
    const float d = std::hypot(Float(vm + 0x30) - px, Float(vm + 0x34) - py);
    const float speed = std::hypot(Float(v + 0x44), Float(v + 0x48)) * 50.0f;
    if (d > 60 || speed < 2) continue;
    const float score = float(Priority(Rd32(v + 0x22) & 0xFFFF)) * 100.0f - d;
    if (score > best_score) best = v, best_score = score;
  }
  if (!best) {
    if (now - spot_start > 30000 && now - ride_start > 30000) {
      spot = (spot + 1) % (sizeof kSpots / sizeof kSpots[0]);
      go(kSpots[spot]);
    }
    return;
  }
  c.ecx = ped;
  CallGuest(c, 0x005E7CB0, {best, Bits(0.0f), Bits(0.0f), Bits(2.0f), 0, Bits(360.0f), 0});
  c.ecx = ecx;
  if (Rd32(ped + 0xFC) != best) return;
  riding = best;
  ride_start = still_since = now;
  std::fprintf(stderr, "npc tour: riding a %u\n", unsigned(Rd32(best + 0x22) & 0xFFFF));
}

}
