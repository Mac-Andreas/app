#include <array>
#include <bit>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>

#include "x86/lifted.h"
#include "x86/runtime.h"

namespace recomp::gen {

void f_0060B460_lifted(Ctx& c);
void f_0061E3F0_lifted(Ctx& c);
void f_0061EB10_lifted(Ctx& c);
void f_0062A380_lifted(Ctx& c);
void f_006C0390_lifted(Ctx& c);

namespace {

constexpr uint32_t kPlayerPedAt = 0x00B7CD98;
constexpr uint32_t kTimeMs = 0x00B7CB84;
constexpr uint32_t kGetWeaponInfo = 0x00743C60;
constexpr uint32_t kGetAssociation = 0x004D68B0;
constexpr int kReloading = 2;

float RdF(uint32_t a) { return std::bit_cast<float>(Rd32(a)); }
void WrF(uint32_t a, float v) { Wr32(a, std::bit_cast<uint32_t>(v)); }
bool IsPlayer(uint32_t ped) { return ped && ped == Rd32(kPlayerPedAt); }
bool Crouched(uint32_t ped) { return Rd32(ped + 0x46C) >> 26 & 1; }
int Slot(uint32_t ped) { return int8_t(Rd8(ped + 0x718)); }
uint32_t Weapon(uint32_t ped, int slot) { return ped + 0x5A0 + uint32_t(slot) * 0x1C; }
bool Fixed(const char* name) {
  const char* e = std::getenv(name);
  return !e || *e != '0';
}
bool Logged() {
  static const bool on = std::getenv("SA_TEST_BUGS") != nullptr;
  return on;
}

struct Shot {
  uint32_t type = 0, at = 0;
  float loop = 0;
};
std::array<Shot, 13> g_shots;

}

void f_0061EB10(Ctx& c) {
  const uint32_t ped = Rd32(c.esp + 4), info = Rd32(c.ecx + 0x30);
  if (IsPlayer(ped) && info && !Rd8(c.esp + 8)) {
    const int slot = Slot(ped);
    if (slot >= 0 && slot < int(g_shots.size())) {
      Shot& s = g_shots[size_t(slot)];
      const uint32_t w = Weapon(ped, slot), now = Rd32(kTimeMs);
      if (Logged())
        std::fprintf(stderr, "game: bugs: shot at %u ms, %u after the last, weapon %u, %u in the clip%s\n", now,
                     s.type == Rd32(w) ? now - s.at : 0, Rd32(w), Rd32(w + 8), Crouched(ped) ? ", crouched" : "");
      const uint32_t at = info + (Crouched(ped) ? 0x4C : 0x40);
      s = {Rd32(w), now, RdF(at + 4) - RdF(at)};
    }
  }
  f_0061EB10_lifted(c);
}

void f_0062A380(Ctx& c) {
  static const bool fixed = Fixed("SA_FIX_CBUG");
  const uint32_t task = c.ecx, ped = Rd32(c.esp + 4);
  if (fixed && IsPlayer(ped)) {
    const uint8_t wanted = Rd8(task + 0x0F), doing = Rd8(task + 0x10);
    const int slot = Slot(ped);
    const uint32_t info = Rd32(task + 0x30);
    if ((wanted == 2 || wanted == 3) && doing < 2 && info && slot >= 0 && slot < int(g_shots.size())) {
      const Shot& s = g_shots[size_t(slot)];
      const uint32_t at = info + (Crouched(ped) ? 0x4C : 0x40);
      const float from = RdF(at), shot = RdF(at + 8);
      const float since = float(Rd32(kTimeMs) - s.at) * 0.001f;
      const bool aiming = Rd32(task + 0x2C) && doing == 1;
      if (s.at && s.type == Rd32(Weapon(ped, slot)) && since + (aiming ? shot - from : shot) < s.loop - 0.03f)
        Wr8(task + 0x0F, 1);
    }
  }
  f_0062A380_lifted(c);
}

void f_0060B460(Ctx& c) {
  static const bool fixed = Fixed("SA_FIX_QUICK_RELOAD");
  const uint32_t ped = c.ecx;
  const int was = Slot(ped);
  std::array<uint32_t, 13> clip;
  for (int i = 0; i < int(clip.size()); i++) clip[size_t(i)] = Rd32(Weapon(ped, i) + 8);
  f_0060B460_lifted(c);
  const int slot = Slot(ped);
  if (!IsPlayer(ped) || slot == was || slot < 0 || slot >= int(clip.size())) return;
  const uint32_t w = Weapon(ped, slot), type = Rd32(w), had = clip[size_t(slot)], now = Rd32(w + 8);
  if (Logged())
    std::fprintf(stderr, "game: bugs: weapon %u in hand, %u in the clip, the game makes it %u\n", type, had, now);
  if (!fixed || type < 22 || type > 36 || had >= now) return;
  const uint32_t eax = c.eax, ecx = c.ecx, edx = c.edx;
  Wr32(w + 8, had);
  if (had) {
    if (Rd32(w + 4) == kReloading) Wr32(w + 4, 0);
  } else {
    c.ecx = uint32_t(CallGuest(c, kGetWeaponInfo, {type, 1}));
    const uint32_t takes = uint32_t(CallGuest(c, 0x00743D70, {}));
    Wr32(w + 4, kReloading);
    Wr32(w + 0x10, Rd32(kTimeMs) + takes);
  }
  if (Logged())
    std::fprintf(stderr, "game: bugs: kept at %u in the clip%s\n", had, had ? "" : ", reloading");
  c.eax = eax;
  c.ecx = ecx;
  c.edx = edx;
}

void f_0061E3F0(Ctx& c) {
  static const bool fixed = Fixed("SA_FIX_SLIDE");
  const uint32_t task = c.ecx, ped = Rd32(c.esp + 4);
  const bool player = IsPlayer(ped);
  const bool moving = player && !Crouched(ped) && Rd8(task + 0x0A) &&
                      std::fabs(RdF(task + 0x14)) + std::fabs(RdF(task + 0x18)) >= 0.1f && Rd32(task + 0x30) &&
                      !(Rd32(Rd32(task + 0x30) + 0x18) >> 1 & 1);
  f_0061E3F0_lifted(c);
  if (!player) return;
  const uint32_t eax = c.eax, ecx = c.ecx, edx = c.edx;
  if (Logged()) {
    static uint32_t next = 0;
    static float x0 = 0, y0 = 0;
    static uint32_t t0 = 0;
    const uint32_t now = Rd32(kTimeMs), m = Rd32(ped + 0x14);
    if (now >= next && m) {
      const float x = RdF(m + 0x30), y = RdF(m + 0x34);
      if (t0 && now > t0 && now - t0 < 600)
        std::fprintf(stderr, "game: bugs: aiming at %u ms, %.2f m/s%s\n", now,
                     double(std::hypot(x - x0, y - y0)) * 1000 / (now - t0), Crouched(ped) ? ", crouched" : "");
      x0 = x, y0 = y, t0 = now, next = now + 200;
    }
  }
  if (moving)
    for (uint32_t animation : {0u, 1u, 2u}) {
      const uint32_t a = uint32_t(CallGuest(c, kGetAssociation, {Rd32(ped + 0x18), animation}));
      if (!a || !(RdF(a + 0x18) > 0) || RdF(a + 0x1C) < 0) continue;
      if (Logged()) std::fprintf(stderr, "game: bugs: animation %u still going under the aim\n", animation);
      if (fixed) WrF(a + 0x1C, -8.0f);
    }
  c.eax = eax;
  c.ecx = ecx;
  c.edx = edx;
}

void f_006C0390(Ctx& c) {
  static const bool fixed = Fixed("SA_FIX_HOP");
  static uint32_t last = 0, at = 0;
  const uint32_t bicycle = Rd32(c.esp + 8), now = Rd32(kTimeMs);
  const bool again = bicycle == last && now - at < 400;
  if (Logged())
    std::fprintf(stderr, "game: bugs: a hop at %u ms, %.2f up%s\n", now, double(RdF(bicycle + 0x4C)),
                 again ? fixed ? ", again: ignored" : ", again" : "");
  if (again && fixed) {
    c.esp += 4;
    return;
  }
  last = bicycle, at = now;
  f_006C0390_lifted(c);
}

}
