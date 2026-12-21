#include <windows.h>

#include <cstdint>
#include <cstring>

#include "MinHook.h"

namespace {

#define B(x) __asm _emit x
#define WAY_BACK(to) __asm push to __asm ret

__declspec(naked) void Way_0046A000() {
  B(0xA0) B(0x88) B(0x30) B(0xA4) B(0x00)
  WAY_BACK(0x0046A005)
}
__declspec(naked) void Way_004A41E0() {
  B(0x81) B(0xEC) B(0x8C) B(0x00) B(0x00) B(0x00)
  WAY_BACK(0x004A41E6)
}
__declspec(naked) void Way_004AA440() {
  B(0x83) B(0xEC) B(0x08) B(0x56) B(0x57)
  WAY_BACK(0x004AA445)
}
__declspec(naked) void Way_00521500() {
  B(0xA0) B(0x10) B(0x01) B(0xB7) B(0x00)
  WAY_BACK(0x00521505)
}
__declspec(naked) void Way_0052B730() {
  B(0x81) B(0xEC) B(0xA0) B(0x00) B(0x00) B(0x00)
  WAY_BACK(0x0052B736)
}
__declspec(naked) void Way_00532B00() {
  B(0x8B) B(0x41) B(0x18) B(0x85) B(0xC0)
  WAY_BACK(0x00532B05)
}
__declspec(naked) void Way_00543E90() {
  B(0x83) B(0xEC) B(0x28) B(0x8B) B(0x44) B(0x24) B(0x3C)
  WAY_BACK(0x00543E97)
}
__declspec(naked) void Way_005485E0() {
  B(0x56) B(0x8B) B(0xF1) B(0x8A) B(0x46) B(0x36) B(0x8A) B(0xC8)
  WAY_BACK(0x005485E8)
}
__declspec(naked) void Way_0054DB10() {
  B(0x55) B(0x8B) B(0xEC) B(0x83) B(0xE4) B(0xF8)
  WAY_BACK(0x0054DB16)
}
__declspec(naked) void Way_0054DFB0() {
  B(0x6A) B(0xFF) B(0x64) B(0xA1) B(0x00) B(0x00) B(0x00) B(0x00)
  WAY_BACK(0x0054DFB8)
}
__declspec(naked) void Way_006B5A10() {
  B(0x6A) B(0xFF) B(0x68) B(0xD3) B(0x81) B(0x84) B(0x00)
  WAY_BACK(0x006B5A17)
}
__declspec(naked) void Way_006B9250() {
  B(0x6A) B(0xFF) B(0x68) B(0xEB) B(0x82) B(0x84) B(0x00)
  WAY_BACK(0x006B9257)
}
__declspec(naked) void Way_006BD090() {
  B(0x6A) B(0xFF) B(0x68) B(0x21) B(0x83) B(0x84) B(0x00)
  WAY_BACK(0x006BD097)
}
__declspec(naked) void Way_006BDE20() {
  B(0x51) B(0x56) B(0x8D) B(0x44) B(0x24) B(0x04)
  WAY_BACK(0x006BDE26)
}
__declspec(naked) void Way_006C0390() {
  B(0x83) B(0xEC) B(0x0C) B(0x56) B(0x8B) B(0x74) B(0x24) B(0x18)
  WAY_BACK(0x006C0398)
}

struct Way {
  uintptr_t at;
  uint32_t size;
  void (*way)();
};
const Way kWays[] = {
    {0x0046A000, 5, Way_0046A000}, {0x004A41E0, 6, Way_004A41E0}, {0x004AA440, 5, Way_004AA440},
    {0x00521500, 5, Way_00521500}, {0x0052B730, 6, Way_0052B730}, {0x00532B00, 5, Way_00532B00},
    {0x00543E90, 7, Way_00543E90}, {0x005485E0, 8, Way_005485E0}, {0x0054DB10, 6, Way_0054DB10},
    {0x0054DFB0, 8, Way_0054DFB0}, {0x006B5A10, 7, Way_006B5A10}, {0x006B9250, 7, Way_006B9250},
    {0x006BD090, 7, Way_006BD090}, {0x006BDE20, 6, Way_006BDE20}, {0x006C0390, 8, Way_006C0390},
};

const Way* Find(uintptr_t at) {
  for (const Way& w : kWays)
    if (w.at == at) return &w;
  return nullptr;
}

struct Hook {
  uint8_t* at;
  void* to;
  uint8_t was[8];
  uint32_t size;
  bool on;
};
Hook g_hooks[8];
int g_count;

Hook* Made(void* at) {
  for (int i = 0; i < g_count; i++)
    if (g_hooks[i].at == at) return &g_hooks[i];
  return nullptr;
}

void Write(uint8_t* at, const uint8_t* bytes, uint32_t n) {
  DWORD was;
  VirtualProtect(at, n, PAGE_EXECUTE_READWRITE, &was);
  std::memcpy(at, bytes, n);
  VirtualProtect(at, n, was, &was);
}

}

uint8_t* HffWayBack(uintptr_t at, size_t size) {
  const Way* w = Find(at);
  return w && w->size == size ? reinterpret_cast<uint8_t*>(w->way) : nullptr;
}

extern "C" {
MH_STATUS WINAPI MH_Initialize(void) { return MH_OK; }
MH_STATUS WINAPI MH_Uninitialize(void) { return MH_OK; }
MH_STATUS WINAPI MH_CreateHook(LPVOID target, LPVOID detour, LPVOID* original) {
  const Way* w = Find(reinterpret_cast<uintptr_t>(target));
  if (!w || g_count == int(sizeof g_hooks / sizeof g_hooks[0])) return MH_ERROR_UNSUPPORTED_FUNCTION;
  Hook& h = g_hooks[g_count++];
  h.at = static_cast<uint8_t*>(target);
  h.to = detour;
  h.size = w->size;
  h.on = false;
  std::memcpy(h.was, target, w->size);
  if (original) *original = reinterpret_cast<void*>(w->way);
  return MH_OK;
}
MH_STATUS WINAPI MH_EnableHook(LPVOID target) {
  Hook* h = Made(target);
  if (!h) return MH_ERROR_NOT_CREATED;
  uint8_t jump[8] = {0xE9, 0, 0, 0, 0, 0x90, 0x90, 0x90};
  const int32_t rel = int32_t(reinterpret_cast<uintptr_t>(h->to) - reinterpret_cast<uintptr_t>(h->at) - 5);
  std::memcpy(jump + 1, &rel, 4);
  Write(h->at, jump, h->size);
  h->on = true;
  return MH_OK;
}
MH_STATUS WINAPI MH_DisableHook(LPVOID target) {
  Hook* h = Made(target);
  if (!h) return MH_ERROR_NOT_CREATED;
  if (h->on) Write(h->at, h->was, h->size);
  h->on = false;
  return MH_OK;
}
MH_STATUS WINAPI MH_RemoveHook(LPVOID target) { return Made(target) ? MH_OK : MH_ERROR_NOT_CREATED; }
}
