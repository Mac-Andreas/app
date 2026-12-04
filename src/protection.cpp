#include <cstdint>

#include "runtime/log.h"
#include "x86/hle.h"
#include "x86/lifted.h"
#include "x86/runtime.h"

namespace recomp::gen {

namespace {

uint32_t StackArg(const Ctx& c, int i) { return Rd32(c.esp + 4 + 4 * uint32_t(i)); }

}

void f_01141980(Ctx& c) {
  struct Api {
    uint32_t key;
    const char* name;
    int nargs;
  };
  static const Api kApis[] = {
      {0x00401005, "GetFileSize", 2},
      {0x00401009, "GetOverlappedResult", 4},
      {0x0040100D, "CreateFileA", 7},
      {0x00401011, "ReleaseSemaphore", 3},
      {0x00401015, "ReadFile", 5},
      {0x00401019, "SetFilePointer", 4},
      {0x0040101D, "ReadFile", 5},
  };
  const uint32_t key = StackArg(c, 0);
  for (const Api& a : kApis) {
    if (a.key != key) continue;
    uint64_t v[7] = {};
    for (int i = 0; i < a.nargs; i++) v[i] = StackArg(c, 1 + i);
    const gaddr fn = hle::ThunkFor("kernel32.dll", a.name);
    uint64_t r = 0;
    switch (a.nargs) {
      case 2: r = CallGuest(c, fn, {v[0], v[1]}); break;
      case 3: r = CallGuest(c, fn, {v[0], v[1], v[2]}); break;
      case 4: r = CallGuest(c, fn, {v[0], v[1], v[2], v[3]}); break;
      case 5: r = CallGuest(c, fn, {v[0], v[1], v[2], v[3], v[4]}); break;
      case 7: r = CallGuest(c, fn, {v[0], v[1], v[2], v[3], v[4], v[5], v[6]}); break;
    }
    c.eax = uint32_t(r);
    c.esp += 8 + 4 * uint32_t(a.nargs);
    return;
  }
  FatalF("The protection's API dispatcher (01141980): unknown key %08X", key);
}

void f_00CB73E0(Ctx& c) {
  const uint32_t key = StackArg(c, 0), regs = StackArg(c, 1);
  const uint32_t ecx = c.ecx, edx = c.edx, ebx = c.ebx, ebp = c.ebp, esi = c.esi,
                 edi = c.edi, flags = c.eflags;
  const uint32_t r = uint32_t(CallGuest(c, 0x01166B30, {key, regs}));
  c.ecx = ecx;
  c.edx = edx;
  c.ebx = ebx;
  c.ebp = ebp;
  c.esi = esi;
  c.edi = edi;
  c.eflags = flags;
  c.eax = r;
  c.esp += 12;
}

void f_0115B447(Ctx& c) {
  c.eax = uint32_t(CallGuest(c, 0x00824257, {StackArg(c, 0)}));
  c.esp += 4;
}

}
