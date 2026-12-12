#pragma once
#include <cstdint>
#include <memory>
#include <injector/injector.hpp>

namespace injector {

struct reg_pack {
  uint32_t ef;
  uint32_t edi, esi, ebp, esp, ebx, edx, ecx, eax;
};

namespace injector_asm {

template <class T>
struct wrapper {
  static void __cdecl call(reg_pack* regs) {
    T fun;
    fun(*regs);
  }
};

template <class W>
__declspec(naked) void make_reg_pack_and_call() {
  __asm {
    pushad
    add dword ptr [esp + 12], 4
    pushfd
    push esp
    call W::call
    add esp, 4
    sub dword ptr [esp + 16], 4
    popfd
    popad
    ret
  }
}

}

template <class FuncT>
void MakeInline(memory_pointer_tr at) {
  typedef injector_asm::wrapper<FuncT> functor;
  if (false) functor::call(nullptr);
  MakeCALL(at, &injector_asm::make_reg_pack_and_call<functor>);
}

template <class FuncT>
void MakeInline(memory_pointer_tr at, memory_pointer_tr end) {
  MakeRangedNOP(at, end);
  MakeInline<FuncT>(at);
}

template <uintptr_t at, uintptr_t end, class FuncT>
void MakeInline(FuncT func) {
  static std::unique_ptr<FuncT> static_func;
  static_func.reset(new FuncT(std::move(func)));
  struct Caps {
    void operator()(reg_pack& regs) { (*static_func)(regs); }
  };
  MakeInline<Caps>(lazy_pointer<at>::get(), lazy_pointer<end>::get());
}

template <class FuncT>
void MakeInline(memory_pointer_tr at, memory_pointer_tr end, FuncT func) {
  static std::unique_ptr<FuncT> static_func;
  static_func.reset(new FuncT(std::move(func)));
  struct Caps {
    void operator()(reg_pack& regs) { (*static_func)(regs); }
  };
  MakeInline<Caps>(at, end);
}

template <uintptr_t at, class FuncT>
void MakeInline(FuncT func) {
  MakeNOP(at, 5);
  MakeInline<at, at + 5, FuncT>(func);
}

}
