#pragma once

#include <cstdint>
#include <string>

#include "x86/runtime.h"

namespace macandreas {

void TextGet(recomp::Ctx& c, void (*lifted)(recomp::Ctx&));

uint32_t OwnText(recomp::Ctx& c, const char* key, uint32_t fallback);

uint32_t GxtKeyHash(const std::string& key);

}
