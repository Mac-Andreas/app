#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iterator>
#include <string>
#include <unordered_map>
#include <vector>

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreText/CoreText.h>

#include "textengine.h"
#include "x86/lifted.h"
#include "x86/runtime.h"

namespace macandreas {
namespace {

using recomp::Ctx;
using recomp::Rd8;
using recomp::Rd32;
using recomp::Wr8;
using recomp::Wr32;

constexpr uint32_t kCalloc = 0x0072F460;
constexpr uint32_t kScreenWidth = 0x00C17044, kScreenHeight = 0x00C17048;
constexpr uint32_t kUnitX = 0x00859520, kUnitY = 0x00859524;
constexpr uint32_t kColour = 0x00C71A60;
constexpr uint32_t kScaleX = 0x00C71A64, kScaleY = 0x00C71A68;
constexpr uint32_t kSlant = 0x00C71A6C, kSlantX = 0x00C71A70, kSlantY = 0x00C71A74;
constexpr uint32_t kJustify = 0x00C71A78, kCentre = 0x00C71A79, kRight = 0x00C71A7A;
constexpr uint32_t kWrapX = 0x00C71A88, kCentreSize = 0x00C71A8C, kRightWrap = 0x00C71A90;
constexpr uint32_t kFontTexture = 0x00C71A94, kFontSub = 0x00C71A95;
constexpr uint32_t kShadow = 0x00C71A96, kDropColour = 0x00C71A97, kEdge = 0x00C71A9B;
constexpr uint32_t kLetterSpacing = 0x00C71A9C;
constexpr uint32_t kHudColours = 0x00BAB22C;
constexpr uint32_t kMainTdat = 0x08, kMissionTdat = 0x18, kMissionLoaded = 0x23, kMissionName = 0x24;
constexpr uint32_t kNoText = 0x00C1AEB8;
constexpr uint32_t kControlsManager = 0x00B70198, kControlNames = 0x00B703BC;
constexpr int kControls = 0x3B;
constexpr uint32_t kControlKeyText = 0x005303D0;
constexpr uint32_t kRwEngine = 0x00C97B24;
constexpr uint32_t kRasterCreate = 0x007FB230;
constexpr uint32_t kRasterLock = 0x007FB2D0;
constexpr uint32_t kRasterUnlock = 0x007FAEC0;
constexpr uint32_t kRasterDestroy = 0x007FB020;
constexpr uint32_t kNearScreenZ = 0x00C80460, kRecipNearClip = 0x00C80464;

enum : uint32_t {
  kStateRaster = 1, kStateAddress = 2, kStateZTest = 6, kStateZWrite = 8, kStateFilter = 9,
  kStateSrcBlend = 10, kStateDestBlend = 11, kStateVertexAlpha = 12, kStateCull = 20,
};

float F(uint32_t va) {
  const uint32_t b = Rd32(va);
  float f;
  std::memcpy(&f, &b, 4);
  return f;
}
uint32_t Bits(float f) {
  uint32_t b;
  std::memcpy(&b, &f, 4);
  return b;
}
float Arg(Ctx& c, int i) { return F(c.esp + 4 + 4 * uint32_t(i)); }

constexpr size_t kBuffer = 400, kInlineMax = 127;

struct Json {
  enum Kind { kNull, kBool, kNumber, kString, kArray, kObject } kind = kNull;
  double number = 0;
  std::string str;
  std::vector<std::pair<std::string, Json>> members;
  std::vector<Json> items;
  const Json* Get(const char* name) const {
    for (const auto& m : members)
      if (m.first == name) return &m.second;
    return nullptr;
  }
};

struct JsonReader {
  const char* p;
  const char* end;
  std::string error;

  void Space() {
    while (p < end && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')) p++;
  }
  bool Fail(const char* what) {
    if (error.empty()) error = what;
    return false;
  }
  static void Put(std::string& out, uint32_t cp) {
    if (cp < 0x80) {
      out += char(cp);
    } else if (cp < 0x800) {
      out += char(0xC0 | cp >> 6);
      out += char(0x80 | (cp & 0x3F));
    } else if (cp < 0x10000) {
      out += char(0xE0 | cp >> 12);
      out += char(0x80 | (cp >> 6 & 0x3F));
      out += char(0x80 | (cp & 0x3F));
    } else {
      out += char(0xF0 | cp >> 18);
      out += char(0x80 | (cp >> 12 & 0x3F));
      out += char(0x80 | (cp >> 6 & 0x3F));
      out += char(0x80 | (cp & 0x3F));
    }
  }
  bool Hex4(uint32_t& v) {
    if (end - p < 4) return Fail("a short \\u escape");
    v = 0;
    for (int i = 0; i < 4; i++) {
      const char h = *p++;
      v <<= 4;
      if (h >= '0' && h <= '9') v |= uint32_t(h - '0');
      else if (h >= 'a' && h <= 'f') v |= uint32_t(h - 'a' + 10);
      else if (h >= 'A' && h <= 'F') v |= uint32_t(h - 'A' + 10);
      else return Fail("a bad \\u escape");
    }
    return true;
  }
  bool String(std::string& out) {
    if (p >= end || *p != '"') return Fail("a string expected");
    p++;
    while (p < end && *p != '"') {
      if (*p != '\\') {
        out += *p++;
        continue;
      }
      if (++p >= end) break;
      const char e = *p++;
      switch (e) {
        case '"': out += '"'; break;
        case '\\': out += '\\'; break;
        case '/': out += '/'; break;
        case 'b': out += '\b'; break;
        case 'f': out += '\f'; break;
        case 'n': out += '\n'; break;
        case 'r': out += '\r'; break;
        case 't': out += '\t'; break;
        case 'u': {
          uint32_t cp;
          if (!Hex4(cp)) return false;
          if (cp >= 0xD800 && cp < 0xDC00 && end - p >= 6 && p[0] == '\\' && p[1] == 'u') {
            p += 2;
            uint32_t lo;
            if (!Hex4(lo)) return false;
            if (lo >= 0xDC00 && lo < 0xE000) cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
          }
          Put(out, cp);
          break;
        }
        default: return Fail("a bad escape");
      }
    }
    if (p >= end) return Fail("an unterminated string");
    p++;
    return true;
  }
  bool Value(Json& v, int depth) {
    if (depth > 64) return Fail("nested too deep");
    Space();
    if (p >= end) return Fail("a value expected");
    if (*p == '{') {
      v.kind = Json::kObject;
      p++;
      Space();
      if (p < end && *p == '}') return ++p, true;
      for (;;) {
        Space();
        std::string name;
        if (!String(name)) return false;
        Space();
        if (p >= end || *p != ':') return Fail("a colon expected");
        p++;
        v.members.emplace_back(std::move(name), Json{});
        if (!Value(v.members.back().second, depth + 1)) return false;
        Space();
        if (p < end && *p == ',') { p++; continue; }
        if (p < end && *p == '}') return ++p, true;
        return Fail("a comma or } expected");
      }
    }
    if (*p == '[') {
      v.kind = Json::kArray;
      p++;
      Space();
      if (p < end && *p == ']') return ++p, true;
      for (;;) {
        v.items.emplace_back();
        if (!Value(v.items.back(), depth + 1)) return false;
        Space();
        if (p < end && *p == ',') { p++; continue; }
        if (p < end && *p == ']') return ++p, true;
        return Fail("a comma or ] expected");
      }
    }
    if (*p == '"') {
      v.kind = Json::kString;
      return String(v.str);
    }
    auto word = [&](const char* w) {
      const size_t n = std::strlen(w);
      if (size_t(end - p) >= n && !std::memcmp(p, w, n)) return p += n, true;
      return false;
    };
    if (word("true")) return v.kind = Json::kBool, v.number = 1, true;
    if (word("false")) return v.kind = Json::kBool, v.number = 0, true;
    if (word("null")) return v.kind = Json::kNull, true;
    char* stop = nullptr;
    const std::string num(p, size_t(std::min<ptrdiff_t>(end - p, 64)));
    v.number = std::strtod(num.c_str(), &stop);
    if (stop == num.c_str()) return Fail("a value expected");
    v.kind = Json::kNumber;
    p += stop - num.c_str();
    return true;
  }
};

uint32_t KeyHash(const std::string& name) {
  static uint32_t table[256];
  static const bool made = [] {
    for (uint32_t i = 0; i < 256; i++) {
      uint32_t c = i;
      for (int k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
      table[i] = c;
    }
    return true;
  }();
  (void)made;
  uint32_t h = 0xFFFFFFFFu;
  for (unsigned char ch : name) {
    if (ch >= 'a' && ch <= 'z') ch = uint8_t(ch - 32);
    h = (h >> 8) ^ table[(h ^ ch) & 0xFF];
  }
  return h;
}

std::string Upper(std::string s) {
  for (char& ch : s)
    if (ch >= 'a' && ch <= 'z') ch = char(ch - 32);
  return s;
}

uint32_t EntryHash(const std::string& key) {
  std::string k = key;
  if (k.size() == 10 && k[0] == '0' && (k[1] == 'x' || k[1] == 'X')) k = k.substr(2);
  if (k.size() == 8 && k.find_first_not_of("0123456789abcdefABCDEF") == std::string::npos)
    return uint32_t(std::strtoul(k.c_str(), nullptr, 16));
  return KeyHash(key);
}

std::string CleanUtf8(const std::string& s) {
  std::string out;
  out.reserve(s.size());
  for (size_t i = 0; i < s.size();) {
    const uint8_t b = uint8_t(s[i]);
    int n = b < 0x80 ? 1 : (b & 0xE0) == 0xC0 ? 2 : (b & 0xF0) == 0xE0 ? 3 : (b & 0xF8) == 0xF0 ? 4 : 0;
    bool ok = n > 0 && b != 0 && i + size_t(n) <= s.size();
    for (int k = 1; ok && k < n; k++) ok = (uint8_t(s[i + size_t(k)]) & 0xC0) == 0x80;
    if (ok) out.append(s, i, size_t(n));
    i += ok ? size_t(n) : 1;
  }
  return out;
}

size_t SafeCut(const std::string& s, size_t max) {
  if (s.size() <= max) return s.size();
  size_t i = 0, ok = 0;
  while (i < s.size()) {
    const uint8_t b = uint8_t(s[i]);
    size_t n = 1;
    if (b == 0x01 || (b & 0xF8) == 0xF0) n = 4;
    else if ((b & 0xF0) == 0xE0) n = 3;
    else if ((b & 0xE0) == 0xC0) n = 2;
    if (i + n > max) break;
    i += n;
    ok = i;
  }
  return ok;
}

struct Language {
  bool on = false;
  std::string code, name;
  double font_scale = 1;
  std::string fonts[4];
  std::string lang_tag;
  std::unordered_map<std::string, std::unordered_map<uint32_t, std::string>> tables;
  bool placed = false;
  std::unordered_map<std::string, std::unordered_map<uint32_t, uint32_t>> guest;
  std::vector<std::string> runs;
};
Language g_lang;

std::string LanguagePath(const std::string& v) {
  if (v.find('/') != std::string::npos) return v;
  const char* home = std::getenv("HOME");
  return std::string(home ? home : "") + "/Library/Application Support/MacAndreas/game-languages/" + v + ".json";
}

bool LoadLanguage() {
  const char* e = std::getenv("MACANDREAS_GAME_LANGUAGE");
  if (!e || !*e) return false;
  const std::string path = LanguagePath(e);
  FILE* f = std::fopen(path.c_str(), "rb");
  if (!f) {
    std::fprintf(stderr, "text: no language file %s: the game's own text\n", path.c_str());
    return false;
  }
  std::string data;
  char buf[1 << 16];
  size_t n;
  while ((n = std::fread(buf, 1, sizeof buf, f)) > 0) data.append(buf, n);
  std::fclose(f);
  if (data.size() >= 3 && !std::memcmp(data.data(), "\xEF\xBB\xBF", 3)) data.erase(0, 3);
  Json root;
  JsonReader r{data.data(), data.data() + data.size(), {}};
  if (!r.Value(root, 0) || root.kind != Json::kObject) {
    std::fprintf(stderr, "text: %s isn't a language file (%s, at byte %ld): the game's own text\n", path.c_str(),
                 r.error.empty() ? "not an object" : r.error.c_str(), long(r.p - data.data()));
    return false;
  }
  Language& L = g_lang;
  const std::string file = path.substr(path.rfind('/') + 1);
  L.code = file.substr(0, file.rfind('.'));
  if (const Json* v = root.Get("language"); v && v->kind == Json::kString && !v->str.empty()) L.code = v->str;
  if (const Json* v = root.Get("name"); v && v->kind == Json::kString) L.name = v->str;
  if (const Json* v = root.Get("fontScale"); v && v->kind == Json::kNumber && v->number > 0.25 && v->number < 4)
    L.font_scale = v->number;
  if (const Json* v = root.Get("fonts"); v && v->kind == Json::kObject) {
    static const char* const kNames[4] = {"gothic", "subtitles", "menu", "pricedown"};
    for (int i = 0; i < 4; i++)
      if (const Json* fn = v->Get(kNames[i]); fn && fn->kind == Json::kString) L.fonts[i] = fn->str;
  }
  L.lang_tag = L.code;
  const Json* tables = root.Get("tables");
  if (!tables || tables->kind != Json::kObject) {
    std::fprintf(stderr, "text: %s has no \"tables\": the game's own text\n", path.c_str());
    return false;
  }
  size_t count = 0, dropped = 0;
  for (const auto& [table, entries] : tables->members) {
    if (entries.kind != Json::kObject) continue;
    auto& t = L.tables[Upper(table)];
    for (const auto& [key, text] : entries.members) {
      if (text.kind != Json::kString) {
        dropped++;
        continue;
      }
      std::string v;
      for (char ch : text.str)
        if (ch == '\n') v += "~n~";
        else if (ch != '\r') v += ch == '\t' ? ' ' : ch;
      t[EntryHash(key)] = CleanUtf8(v);
      count++;
    }
  }
  L.on = true;
  std::fprintf(stderr, "text: language %s%s%s: %zu texts in %zu tables, drawn with CoreText%s\n", L.code.c_str(),
               L.name.empty() ? "" : " (", L.name.empty() ? "" : (L.name + ")").c_str(), count, L.tables.size(),
               dropped ? " (entries that aren't text left out)" : "");
  return true;
}

bool On() {
  static const bool on = LoadLanguage();
  return on;
}

std::string ForGame(const std::string& utf8, bool* referenced) {
  *referenced = false;
  if (utf8.size() <= kInlineMax) return utf8;
  std::string out;
  for (size_t i = 0; i < utf8.size();) {
    if (utf8[i] == '~') {
      const size_t close = utf8.find('~', i + 1);
      const size_t end = close == std::string::npos ? utf8.size() : close + 1;
      out.append(utf8, i, end - i);
      i = end;
      continue;
    }
    size_t end = utf8.find('~', i);
    if (end == std::string::npos) end = utf8.size();
    const std::string run = utf8.substr(i, end - i);
    const bool ascii = std::all_of(run.begin(), run.end(), [](char ch) { return uint8_t(ch) < 0x80; });
    if (ascii || g_lang.runs.size() >= (1u << 21)) {
      out += run;
    } else {
      const uint32_t id = uint32_t(g_lang.runs.size());
      g_lang.runs.push_back(run);
      out += char(0x01);
      out += char(0x80 | (id >> 14 & 0x7F));
      out += char(0x80 | (id >> 7 & 0x7F));
      out += char(0x80 | (id & 0x7F));
      *referenced = true;
    }
    i = end;
  }
  out.resize(SafeCut(out, kBuffer - 1));
  return out;
}

std::string Expand(const std::string& s) {
  if (s.find('\x01') == std::string::npos) return s;
  std::string out;
  for (size_t i = 0; i < s.size(); i++) {
    if (s[i] != 0x01) {
      out += s[i];
      continue;
    }
    if (i + 3 >= s.size()) break;
    const uint32_t id = uint32_t(uint8_t(s[i + 1]) & 0x7F) << 14 | uint32_t(uint8_t(s[i + 2]) & 0x7F) << 7 |
                        uint32_t(uint8_t(s[i + 3]) & 0x7F);
    if (id < g_lang.runs.size()) out += g_lang.runs[id];
    i += 3;
  }
  return out;
}

void Place(Ctx& c) {
  Language& L = g_lang;
  if (L.placed) return;
  L.placed = true;
  std::vector<std::pair<std::pair<std::string, uint32_t>, std::string>> all;
  size_t total = 0, referenced = 0;
  for (const auto& [table, entries] : L.tables)
    for (const auto& [hash, text] : entries) {
      bool ref = false;
      std::string g = ForGame(text, &ref);
      referenced += ref;
      total += g.size() + 1;
      all.push_back({{table, hash}, std::move(g)});
    }
  if (all.empty()) return;
  const uint32_t ecx = c.ecx;
  const uint32_t block = uint32_t(recomp::CallGuest(c, kCalloc, {uint32_t(total), 1, 0}));
  c.ecx = ecx;
  if (!block) {
    std::fprintf(stderr, "text: no memory in the game for %zu bytes of text: the game's own text\n", total);
    return;
  }
  uint32_t at = block;
  for (const auto& [where, text] : all) {
    std::memcpy(recomp::GPtr(at), text.c_str(), text.size() + 1);
    L.guest[where.first][where.second] = at;
    at += uint32_t(text.size() + 1);
  }
  std::fprintf(stderr, "text: %zu bytes in the game's memory (%zu long texts carried as references)\n", total,
               referenced);
}

uint32_t Lookup(const std::string& table, uint32_t hash) {
  const auto t = g_lang.guest.find(table);
  if (t == g_lang.guest.end()) return 0;
  const auto e = t->second.find(hash);
  return e == t->second.end() ? 0 : e->second;
}

constexpr char16_t kGameLetters[0x30] = {
    u'À', u'Á', u'Â', u'Ä', u'Æ', u'Ç', u'È', u'É', u'Ê', u'Ë', u'Ì', u'Í', u'Î', u'Ï', u'Ò', u'Ó',
    u'Ô', u'Ö', u'Ù', u'Ú', u'Û', u'Ü', u'ß', u'à', u'á', u'â', u'ä', u'æ', u'ç', u'è', u'é', u'ê',
    u'ë', u'ì', u'í', u'î', u'ï', u'ò', u'ó', u'ô', u'ö', u'ù', u'ú', u'û', u'ü', u'Ñ', u'ñ', u'¿'};

void PutU16(std::u16string& out, uint32_t cp) {
  if (cp >= 0x10000) {
    cp -= 0x10000;
    out += char16_t(0xD800 + (cp >> 10));
    out += char16_t(0xDC00 + (cp & 0x3FF));
  } else {
    out += char16_t(cp);
  }
}

std::u16string Decode(const std::string& s) {
  std::u16string out;
  for (size_t i = 0; i < s.size();) {
    const uint8_t b = uint8_t(s[i]);
    if (b < 0x80) {
      out += char16_t(b);
      i++;
      continue;
    }
    int n = (b & 0xE0) == 0xC0 ? 2 : (b & 0xF0) == 0xE0 ? 3 : (b & 0xF8) == 0xF0 ? 4 : 0;
    uint32_t cp = n == 2 ? b & 0x1F : n == 3 ? b & 0x0F : b & 0x07;
    bool ok = n > 0 && i + size_t(n) <= s.size();
    for (int k = 1; ok && k < n; k++) {
      const uint8_t t = uint8_t(s[i + size_t(k)]);
      ok = (t & 0xC0) == 0x80;
      cp = cp << 6 | (t & 0x3F);
    }
    if (ok && ((n == 2 && cp < 0x80) || (n == 3 && cp < 0x800) || (n == 4 && (cp < 0x10000 || cp > 0x10FFFF)) ||
               (cp >= 0xD800 && cp < 0xE000)))
      ok = false;
    if (ok) {
      PutU16(out, cp);
      i += size_t(n);
    } else {
      out += b < 0xB0 ? kGameLetters[b - 0x80] : char16_t(0xFFFD);
      i++;
    }
  }
  return out;
}

struct Run {
  std::u16string text;
  uint32_t rgb;
};
struct Rich {
  std::vector<std::vector<Run>> paragraphs;
};

uint32_t Hud(int index) {
  const uint32_t at = kHudColours + uint32_t(index) * 4;
  return uint32_t(Rd8(at)) << 16 | uint32_t(Rd8(at + 1)) << 8 | Rd8(at + 2);
}

Rich Parse(const std::string& bytes, uint32_t rgb) {
  Rich r;
  r.paragraphs.emplace_back();
  std::string pending;
  uint32_t colour = rgb;
  auto flush = [&] {
    if (pending.empty()) return;
    auto& p = r.paragraphs.back();
    std::u16string t = Decode(pending);
    if (!p.empty() && p.back().rgb == colour) p.back().text += t;
    else p.push_back({std::move(t), colour});
    pending.clear();
  };
  auto symbol = [&](char16_t ch) {
    flush();
    r.paragraphs.back().push_back({std::u16string(1, ch), 0xFFFFFF});
  };
  for (size_t i = 0; i < bytes.size();) {
    if (bytes[i] != '~') {
      pending += bytes[i++];
      continue;
    }
    const char t = i + 1 < bytes.size() ? bytes[i + 1] : 0;
    size_t close = bytes.find('~', i + 1);
    const size_t next = close == std::string::npos ? bytes.size() : close + 1;
    switch (t) {
      case 'n': case 'N': flush(); r.paragraphs.emplace_back(); break;
      case 'r': case 'R': flush(); colour = Hud(0); break;
      case 'g': case 'G': flush(); colour = Hud(1); break;
      case 'b': case 'B': flush(); colour = Hud(2); break;
      case 'w': case 'W': case 's': case 'S': flush(); colour = Hud(4); break;
      case 'l': flush(); colour = Hud(5); break;
      case 'p': case 'P': flush(); colour = Hud(7); break;
      case 'y': case 'Y': flush(); colour = Hud(11); break;
      case 'h': case 'H': {
        flush();
        uint32_t c = 0;
        for (int sh = 16; sh >= 0; sh -= 8) c |= uint32_t(std::min(255.0, ((colour >> sh) & 0xFF) * 1.5)) << sh;
        colour = c;
        break;
      }
      case '<': symbol(u'◀'); break;
      case '>': symbol(u'▶'); break;
      case 'u': case 'U': symbol(u'▲'); break;
      case 'd': case 'D': symbol(u'▼'); break;
      case 'x': case 'X': symbol(u'✕'); break;
      case 'o': case 'O': symbol(u'○'); break;
      case 'q': case 'Q': symbol(u'□'); break;
      case 't': case 'T': symbol(u'△'); break;
      default: break;
    }
    i = next;
  }
  flush();
  if (r.paragraphs.size() > 1 && r.paragraphs.back().empty()) r.paragraphs.pop_back();
  return r;
}

bool Ours(const std::string& s) {
  for (size_t i = 0; i < s.size(); i++) {
    const uint8_t b = uint8_t(s[i]);
    if (b == '~') {
      const size_t close = s.find('~', i + 1);
      if (close == std::string::npos) break;
      i = close;
      continue;
    }
    if (b >= 0x80 || b == 0x01 || (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z')) return true;
  }
  return false;
}

struct Style {
  int font = 1;
  float sx = 1, sy = 1;
  uint8_t r = 255, g = 255, b = 255, a = 255;
  int align = 0;
  bool justify = false;
  float wrap = 0, centre = 0, right_wrap = 0;
  int shadow = 0, edge = 0, spacing = 0;
  uint8_t dr = 0, dg = 0, db = 0, da = 255;
  int screen_w = 640, screen_h = 448;
  float unit_x = 1, unit_y = 1;
};

Style ReadStyle() {
  Style s;
  const int tex = Rd8(kFontTexture), sub = Rd8(kFontSub);
  s.font = sub == 2 ? 2 : sub == 1 ? 3 : tex == 0 ? 0 : 1;
  s.sx = F(kScaleX);
  s.sy = F(kScaleY);
  s.r = Rd8(kColour), s.g = Rd8(kColour + 1), s.b = Rd8(kColour + 2), s.a = Rd8(kColour + 3);
  s.align = Rd8(kCentre) ? 1 : Rd8(kRight) ? 2 : 0;
  s.justify = Rd8(kJustify) != 0;
  s.wrap = F(kWrapX);
  s.centre = F(kCentreSize);
  s.right_wrap = F(kRightWrap);
  s.shadow = int8_t(Rd8(kShadow));
  s.edge = int8_t(Rd8(kEdge));
  s.spacing = int8_t(Rd8(kLetterSpacing));
  s.dr = Rd8(kDropColour), s.dg = Rd8(kDropColour + 1), s.db = Rd8(kDropColour + 2), s.da = Rd8(kDropColour + 3);
  s.screen_w = int(Rd32(kScreenWidth));
  s.screen_h = int(Rd32(kScreenHeight));
  s.unit_x = float(s.screen_w) * F(kUnitX);
  s.unit_y = float(s.screen_h) * F(kUnitY);
  return s;
}

struct Look {
  double size, baseline, stretch, weight;
};
const Look kLooks[4] = {
    {18.0, 17.5, 0.66, 0.56},
    {14.9, 15.3, 1.22, 0.40},
    {13.5, 15.0, 1.25, 0.56},
    {17.0, 16.0, 0.82, 0.62},
};

struct Tune {
  double size = 1, baseline = 1, stretch = 1;
  bool compare = false, log = false;
};
const Tune& GetTune() {
  static const Tune t = [] {
    Tune t;
    if (const char* e = std::getenv("MACANDREAS_TEXT_TUNE"))
      std::sscanf(e, "%lf:%lf:%lf", &t.size, &t.baseline, &t.stretch);
    const char* c = std::getenv("MACANDREAS_TEXT_COMPARE");
    t.compare = c && *c == '1';
    const char* l = std::getenv("MACANDREAS_TEXT_LOG");
    t.log = l && *l == '1';
    return t;
  }();
  return t;
}

double FontSize(const Style& s) {
  return std::max(1.0, kLooks[s.font].size * s.sy * g_lang.font_scale * GetTune().size);
}
double Baseline(const Style& s) { return kLooks[s.font].baseline * s.sy * GetTune().baseline; }
double LineStep(const Style& s) { return 18.0 * s.sy; }
double Stretch(const Style& s, bool wide) {
  const double r = s.sy > 0 ? 2.0 * s.sx / s.sy : 1.0;
  return std::clamp(r * kLooks[s.font].stretch * GetTune().stretch, 0.6, wide ? 3.0 : 1.4);
}

bool Alphabetic(const Rich& rich) {
  for (const auto& p : rich.paragraphs)
    for (const Run& r : p)
      for (char16_t ch : r.text)
        if (ch >= 0x0530 && !(ch >= 0x1D00 && ch < 0x2C00) && !(ch >= 0xA640 && ch < 0xA6A0) &&
            !(ch >= 0x2000 && ch < 0x2BFF))
          return false;
  return true;
}

CTFontRef MakeFont(int font, double size) {
  struct Key {
    int font;
    int size;
    bool operator==(const Key& o) const { return font == o.font && size == o.size; }
  };
  struct KeyHasher {
    size_t operator()(const Key& k) const { return size_t(k.font) * 1000003u ^ size_t(k.size); }
  };
  static std::unordered_map<Key, CTFontRef, KeyHasher> fonts;
  const Key key{font, int(std::lround(size * 8))};
  if (auto it = fonts.find(key); it != fonts.end()) return it->second;
  if (fonts.size() > 512) {
    for (auto& [k, f] : fonts) CFRelease(f);
    fonts.clear();
  }
  const CGAffineTransform* m = nullptr;
  CTFontRef f = nullptr;
  if (!g_lang.fonts[font].empty()) {
    CFStringRef name = CFStringCreateWithCString(nullptr, g_lang.fonts[font].c_str(), kCFStringEncodingUTF8);
    if (name) {
      f = CTFontCreateWithName(name, size, m);
      CFRelease(name);
    }
  }
  if (!f) {
    CFStringRef lang = CFStringCreateWithCString(nullptr, g_lang.lang_tag.c_str(), kCFStringEncodingUTF8);
    CTFontRef base = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, size, lang);
    if (lang) CFRelease(lang);
    if (base) {
      CTFontDescriptorRef d = CTFontCopyFontDescriptor(base);
      const double w = kLooks[font].weight;
      CFNumberRef weight = CFNumberCreate(nullptr, kCFNumberDoubleType, &w);
      const void* tk[] = {kCTFontWeightTrait};
      const void* tv[] = {weight};
      CFDictionaryRef traits = CFDictionaryCreate(nullptr, tk, tv, 1, &kCFTypeDictionaryKeyCallBacks,
                                                  &kCFTypeDictionaryValueCallBacks);
      const void* ak[] = {kCTFontTraitsAttribute};
      const void* av[] = {traits};
      CFDictionaryRef attrs = CFDictionaryCreate(nullptr, ak, av, 1, &kCFTypeDictionaryKeyCallBacks,
                                                 &kCFTypeDictionaryValueCallBacks);
      CTFontDescriptorRef heavy = CTFontDescriptorCreateCopyWithAttributes(d, attrs);
      f = CTFontCreateWithFontDescriptor(heavy, size, m);
      CFRelease(heavy);
      CFRelease(attrs);
      CFRelease(traits);
      CFRelease(weight);
      CFRelease(d);
      CFRelease(base);
    }
  }
  if (f) fonts.emplace(key, f);
  return f;
}

CFLocaleRef Locale() {
  static CFLocaleRef locale = [] {
    CFStringRef id = CFStringCreateWithCString(nullptr, g_lang.lang_tag.c_str(), kCFStringEncodingUTF8);
    CFLocaleRef l = id ? CFLocaleCreate(nullptr, id) : nullptr;
    if (id) CFRelease(id);
    return l;
  }();
  return locale;
}

CFAttributedStringRef Paragraph(const std::vector<Run>& runs, const Style& s, CTFontRef font, double stretch,
                                bool mono) {
  const bool capitals = s.font >= 2;
  CFMutableAttributedStringRef as = CFAttributedStringCreateMutable(nullptr, 0);
  CFAttributedStringBeginEditing(as);
  CFStringRef lang = CFStringCreateWithCString(nullptr, g_lang.lang_tag.c_str(), kCFStringEncodingUTF8);
  const double kern = s.spacing * s.sx / stretch;
  CFNumberRef kern_n = kern != 0 ? CFNumberCreate(nullptr, kCFNumberDoubleType, &kern) : nullptr;
  for (const Run& r : runs) {
    if (r.text.empty()) continue;
    CFStringRef str = CFStringCreateWithCharacters(nullptr, reinterpret_cast<const UniChar*>(r.text.data()),
                                                   CFIndex(r.text.size()));
    if (capitals) {
      CFMutableStringRef upper = CFStringCreateMutableCopy(nullptr, 0, str);
      CFStringUppercase(upper, Locale());
      CFRelease(str);
      str = upper;
    }
    const CFIndex at = CFAttributedStringGetLength(as);
    CFAttributedStringReplaceString(as, CFRangeMake(at, 0), str);
    const CFRange range = CFRangeMake(at, CFStringGetLength(str));
    CFAttributedStringSetAttribute(as, range, kCTFontAttributeName, font);
    if (mono) {
      CFAttributedStringSetAttribute(as, range, kCTForegroundColorFromContextAttributeName, kCFBooleanTrue);
    } else {
      CGColorRef colour = CGColorCreateSRGB(((r.rgb >> 16) & 0xFF) / 255.0, ((r.rgb >> 8) & 0xFF) / 255.0,
                                            (r.rgb & 0xFF) / 255.0, 1);
      CFAttributedStringSetAttribute(as, range, kCTForegroundColorAttributeName, colour);
      CGColorRelease(colour);
    }
    if (lang) CFAttributedStringSetAttribute(as, range, kCTLanguageAttributeName, lang);
    if (kern_n) CFAttributedStringSetAttribute(as, range, kCTKernAttributeName, kern_n);
    CFRelease(str);
  }
  CFAttributedStringEndEditing(as);
  if (kern_n) CFRelease(kern_n);
  if (lang) CFRelease(lang);
  return as;
}

bool RightToLeft(const std::vector<Run>& runs) {
  for (const Run& r : runs)
    for (char16_t ch : r.text) {
      if ((ch >= 0x0590 && ch <= 0x08FF) || (ch >= 0xFB1D && ch <= 0xFDFF) || (ch >= 0xFE70 && ch <= 0xFEFF))
        return true;
      if ((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= 0x00C0 && ch < 0x0590) || ch >= 0x0900)
        return false;
    }
  return false;
}

struct Line {
  CTLineRef line = nullptr;
  CTLineRef mono = nullptr;
  double x = 0, width = 0;
  int index = 0;
  double ascent = 0, descent = 0;
};

struct Layout {
  std::vector<Line> lines;
  int count = 0;
  double font_size = 0;
  double stretch = 1;
  void Clear() {
    for (Line& l : lines) {
      if (l.line) CFRelease(l.line);
      if (l.mono) CFRelease(l.mono);
    }
    lines.clear();
    count = 0;
  }
  ~Layout() { Clear(); }
};

void LayOutStretched(const Rich& rich, const Style& s, float x, Layout& out, bool drawing, double stretch) {
  const double size = FontSize(s);
  out.font_size = size;
  out.stretch = stretch;
  CTFontRef font = MakeFont(s.font, size);
  if (!font) return;
  double width = s.align == 1 ? s.centre : s.align == 2 ? x - s.right_wrap : s.wrap - x;
  if (!(width > 1)) width = 1;
  const double font_width = width / stretch;
  int index = 0;
  for (const auto& para : rich.paragraphs) {
    const bool rtl = RightToLeft(para);
    CFAttributedStringRef as = Paragraph(para, s, font, stretch, false);
    const CFIndex len = CFAttributedStringGetLength(as);
    if (len == 0) {
      Line empty;
      empty.index = index++;
      out.lines.push_back(empty);
      CFRelease(as);
      continue;
    }
    CTTypesetterRef ts = CTTypesetterCreateWithAttributedString(as);
    CFAttributedStringRef as_mono = drawing ? Paragraph(para, s, font, stretch, true) : nullptr;
    CTTypesetterRef ts_mono = as_mono ? CTTypesetterCreateWithAttributedString(as_mono) : nullptr;
    std::vector<Line> lines;
    for (CFIndex start = 0; start < len;) {
      CFIndex n = CTTypesetterSuggestLineBreak(ts, start, font_width);
      if (n <= 0) n = len - start;
      Line l;
      l.line = CTTypesetterCreateLine(ts, CFRangeMake(start, n));
      if (ts_mono) l.mono = CTTypesetterCreateLine(ts_mono, CFRangeMake(start, n));
      l.index = index++;
      CGFloat a = 0, d = 0, lead = 0;
      const double w = CTLineGetTypographicBounds(l.line, &a, &d, &lead);
      l.width = std::max(0.0, w - CTLineGetTrailingWhitespaceWidth(l.line)) * stretch;
      l.ascent = a, l.descent = d;
      lines.push_back(l);
      start += n;
    }
    if (s.justify && s.align == 0)
      for (size_t i = 0; i + 1 < lines.size(); i++)
        if (CTLineRef j = CTLineCreateJustifiedLine(lines[i].line, 1.0, font_width)) {
          CFRelease(lines[i].line);
          lines[i].line = j;
          lines[i].width = width;
          if (lines[i].mono)
            if (CTLineRef jm = CTLineCreateJustifiedLine(lines[i].mono, 1.0, font_width)) {
              CFRelease(lines[i].mono);
              lines[i].mono = jm;
            }
        }
    for (Line& l : lines) {
      if (s.align == 1) l.x = -l.width / 2;
      else if (s.align == 2) l.x = -l.width;
      else if (rtl && lines.size() > 1) l.x = width - l.width;
      else l.x = 0;
      out.lines.push_back(l);
    }
    CFRelease(ts);
    CFRelease(as);
    if (ts_mono) CFRelease(ts_mono);
    if (as_mono) CFRelease(as_mono);
  }
  out.count = index;
}

void LayOut(const Rich& rich, const Style& s, float x, Layout& out, bool drawing = false, bool fit = false) {
  const double stretch = Stretch(s, Alphabetic(rich));
  LayOutStretched(rich, s, x, out, drawing, stretch);
  if (!fit || out.count != 1 || s.screen_w <= 0) return;
  double width = 0;
  for (const Line& l : out.lines) width = std::max(width, l.width);
  const double room = s.align == 1 ? 2 * std::min<double>(x, s.screen_w - x) : s.align == 2 ? x : s.screen_w - x;
  if (room <= 0 || width <= room) return;
  const double narrower = std::max(0.6, stretch * room / width * 0.98);
  if (narrower >= stretch - 1e-3) return;
  out.Clear();
  LayOutStretched(rich, s, x, out, drawing, narrower);
}

struct Bitmap {
  int w = 0, h = 0;
  double ox = 0, oy = 0;
  std::vector<uint32_t> px;
};

Bitmap Render(const Layout& lay, const Style& s) {
  Bitmap bm;
  const double step = LineStep(s), base = Baseline(s);
  const double sx = s.unit_x, sy = s.unit_y;
  const double edge = s.shadow == 0 && s.edge > 0 ? s.edge * (sx + sy) / 2 : 0;
  const double shx = s.shadow > 0 ? s.shadow * sx : 0, shy = s.shadow > 0 ? s.shadow * sy : 0;
  const double pad = std::ceil(edge + 2 + lay.font_size * 0.15);
  double x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
  for (const Line& l : lay.lines) {
    if (!l.line) continue;
    const double bl = l.index * step + base;
    const double a = std::max(l.ascent, lay.font_size * 0.95), d = std::max(l.descent, lay.font_size * 0.3);
    x0 = std::min(x0, l.x);
    x1 = std::max(x1, l.x + std::max(l.width, CTLineGetTypographicBounds(l.line, nullptr, nullptr, nullptr) *
                                                 lay.stretch));
    y0 = std::min(y0, bl - a);
    y1 = std::max(y1, bl + d);
  }
  if (x0 > x1) return bm;
  x0 = std::floor(x0 - pad);
  y0 = std::floor(y0 - pad);
  x1 = std::ceil(x1 + pad + shx);
  y1 = std::ceil(y1 + pad + shy);
  bm.w = int(x1 - x0);
  bm.h = int(y1 - y0);
  if (bm.w <= 0 || bm.h <= 0 || bm.w > 4096 || bm.h > 4096) return Bitmap{};
  bm.ox = x0;
  bm.oy = y0;
  bm.px.assign(size_t(bm.w) * size_t(bm.h), 0);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(bm.px.data(), size_t(bm.w), size_t(bm.h), 8, size_t(bm.w) * 4, cs,
                                           uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(cs);
  if (!ctx) return Bitmap{};
  CGContextTranslateCTM(ctx, 0, bm.h);
  CGContextScaleCTM(ctx, 1, -1);
  CGContextSetTextMatrix(ctx, CGAffineTransformMakeScale(1, -1));
  CGContextSetShouldSmoothFonts(ctx, false);
  CGContextSetShouldAntialias(ctx, true);
  CGContextSetShouldSubpixelPositionFonts(ctx, true);
  CGContextSetAllowsFontSubpixelPositioning(ctx, true);
  const double drop_alpha = s.a ? std::min(1.0, double(s.da) / s.a) : 1.0;
  const CGFloat drop[4] = {s.dr / 255.0, s.dg / 255.0, s.db / 255.0, drop_alpha};
  for (const Line& l : lay.lines) {
    if (!l.line) continue;
    const double x = l.x - x0, y = l.index * step + base - y0;
    auto draw = [&](CTLineRef line, double at_x, double at_y) {
      CGContextSaveGState(ctx);
      CGContextTranslateCTM(ctx, at_x, at_y);
      CGContextScaleCTM(ctx, lay.stretch, 1);
      CGContextSetTextPosition(ctx, 0, 0);
      CTLineDraw(line, ctx);
      CGContextRestoreGState(ctx);
    };
    CGContextSetRGBFillColor(ctx, drop[0], drop[1], drop[2], drop[3]);
    CGContextSetRGBStrokeColor(ctx, drop[0], drop[1], drop[2], drop[3]);
    if (l.mono && (shx > 0 || shy > 0)) {
      CGContextSetTextDrawingMode(ctx, kCGTextFill);
      draw(l.mono, x + shx, y + shy);
    } else if (l.mono && edge > 0) {
      CGContextSetTextDrawingMode(ctx, kCGTextFillStroke);
      CGContextSetLineWidth(ctx, edge * 2 / ((1 + lay.stretch) / 2));
      CGContextSetLineJoin(ctx, kCGLineJoinRound);
      draw(l.mono, x, y);
    }
    CGContextSetTextDrawingMode(ctx, kCGTextFill);
    if (GetTune().compare && l.mono) {
      CGContextSetRGBFillColor(ctx, 1, 0, 1, 1);
      draw(l.mono, x, y);
    } else {
      draw(l.line, x, y);
    }
  }
  CGContextRelease(ctx);
  for (uint32_t& p : bm.px) {
    const uint32_t a = p >> 24;
    if (a == 0 || a == 255) continue;
    auto straight = [&](int shift) {
      return std::min<uint32_t>(255, (((p >> shift) & 0xFF) * 255 + a / 2) / a) << shift;
    };
    p = a << 24 | straight(16) | straight(8) | straight(0);
  }
  return bm;
}

uint32_t Pow2(int v) {
  uint32_t p = 1;
  while (p < uint32_t(v)) p <<= 1;
  return std::max<uint32_t>(p, 8);
}

struct Texture {
  uint32_t raster = 0;
  int w = 0, h = 0;
  uint32_t pw = 0, ph = 0;
  double ox = 0, oy = 0;
  uint64_t used = 0;
};

std::unordered_map<std::string, Texture> g_textures;
size_t g_texture_bytes = 0;
uint64_t g_clock = 0;
constexpr size_t kTextureBudget = 32u << 20;

uint32_t MakeRaster(Ctx& c, const Bitmap& bm, Texture& t) {
  t.pw = Pow2(bm.w);
  t.ph = Pow2(bm.h);
  const uint32_t ecx = c.ecx;
  const uint32_t raster = uint32_t(recomp::CallGuest(c, kRasterCreate, {t.pw, t.ph, 32, 0x0504}));
  if (!raster) {
    c.ecx = ecx;
    return 0;
  }
  const uint32_t pixels = uint32_t(recomp::CallGuest(c, kRasterLock, {raster, 0, 1}));
  if (pixels) {
    const uint32_t stride = std::max<uint32_t>(Rd32(raster + 0x18), t.pw * 4);
    for (uint32_t y = 0; y < t.ph; y++) {
      uint8_t* row = recomp::GPtr(pixels + y * stride);
      if (y < uint32_t(bm.h)) {
        std::memcpy(row, bm.px.data() + size_t(y) * size_t(bm.w), size_t(bm.w) * 4);
        std::memset(row + size_t(bm.w) * 4, 0, size_t(t.pw - uint32_t(bm.w)) * 4);
      } else {
        std::memset(row, 0, size_t(t.pw) * 4);
      }
    }
    recomp::CallGuest(c, kRasterUnlock, {raster});
  }
  c.ecx = ecx;
  if (!pixels) {
    recomp::CallGuest(c, kRasterDestroy, {raster});
    c.ecx = ecx;
    return 0;
  }
  return raster;
}

void Evict(Ctx& c) {
  if (g_texture_bytes <= kTextureBudget && g_textures.size() <= 1024) return;
  std::vector<std::pair<uint64_t, std::string>> order;
  order.reserve(g_textures.size());
  for (const auto& [k, t] : g_textures) order.push_back({t.used, k});
  std::sort(order.begin(), order.end());
  const uint32_t ecx = c.ecx;
  for (const auto& [used, k] : order) {
    if (g_texture_bytes <= kTextureBudget * 3 / 4 && g_textures.size() <= 768) break;
    Texture& t = g_textures[k];
    if (t.raster) {
      recomp::CallGuest(c, kRasterDestroy, {t.raster});
      g_texture_bytes -= size_t(t.pw) * t.ph * 4;
    }
    g_textures.erase(k);
  }
  c.ecx = ecx;
}

struct Quad {
  uint32_t raster;
  float xs[4], ys[4];
  float u1, v1;
  uint8_t alpha;
};
std::vector<Quad> g_queue;

void KeyAppend(std::string& k, const void* p, size_t n) { k.append(static_cast<const char*>(p), n); }

std::string StyleKey(const Style& s, bool colours) {
  std::string k;
  KeyAppend(k, &s.font, sizeof s.font);
  KeyAppend(k, &s.sx, sizeof s.sx);
  KeyAppend(k, &s.sy, sizeof s.sy);
  KeyAppend(k, &s.align, sizeof s.align);
  KeyAppend(k, &s.justify, sizeof s.justify);
  KeyAppend(k, &s.spacing, sizeof s.spacing);
  if (colours) {
    const uint8_t c[4] = {s.r, s.g, s.b, uint8_t(s.a ? std::min(255, s.da * 255 / s.a) : 255)};
    KeyAppend(k, c, 4);
    const uint8_t d[3] = {s.dr, s.dg, s.db};
    KeyAppend(k, d, 3);
    KeyAppend(k, &s.shadow, sizeof s.shadow);
    KeyAppend(k, &s.edge, sizeof s.edge);
    KeyAppend(k, &s.screen_w, sizeof s.screen_w);
    KeyAppend(k, &s.screen_h, sizeof s.screen_h);
    KeyAppend(k, &s.unit_x, sizeof s.unit_x);
    KeyAppend(k, &s.unit_y, sizeof s.unit_y);
  }
  return k;
}

float WrapWidth(const Style& s, float x) {
  return s.align == 1 ? s.centre : s.align == 2 ? x - s.right_wrap : s.wrap - x;
}

std::unordered_map<std::string, int> g_line_counts;
std::unordered_map<std::string, float> g_widths;

int CountLines(const std::string& text, const Style& s, float x) {
  std::string k = StyleKey(s, false);
  const float w = WrapWidth(s, x), at = std::round(x);
  KeyAppend(k, &w, sizeof w);
  KeyAppend(k, &at, sizeof at);
  k += text;
  if (auto it = g_line_counts.find(k); it != g_line_counts.end()) return it->second;
  if (g_line_counts.size() > 8192) g_line_counts.clear();
  Layout lay;
  LayOut(Parse(Expand(text), 0xFFFFFF), s, x, lay, false, true);
  g_line_counts[k] = lay.count;
  return lay.count;
}

int Print(Ctx& c, const std::string& text, const Style& s, float x, float y) {
  std::string k = StyleKey(s, true);
  const float w = WrapWidth(s, x), at = std::round(x);
  KeyAppend(k, &w, sizeof w);
  KeyAppend(k, &at, sizeof at);
  k += text;
  auto it = g_textures.find(k);
  int lines = 0;
  if (it == g_textures.end()) {
    Layout lay;
    LayOut(Parse(Expand(text), uint32_t(s.r) << 16 | uint32_t(s.g) << 8 | s.b), s, x, lay, true, true);
    lines = lay.count;
    Texture t;
    const Bitmap bm = Render(lay, s);
    if (GetTune().log)
      std::fprintf(stderr,
                   "text: draw \"%s\" font %d (texture %d, sub %d) scale %.3f x %.3f align %d wrap %.0f "
                   "edge %d shadow %d at %.0f,%.0f: %d lines, %dx%d stretch %.2f\n",
                   text.c_str(), s.font, Rd8(kFontTexture), Rd8(kFontSub), s.sx, s.sy, s.align, w, s.edge,
                   s.shadow, x, y, lay.count, bm.w, bm.h, lay.stretch);
    if (!bm.px.empty() && (t.raster = MakeRaster(c, bm, t))) {
      t.w = bm.w, t.h = bm.h, t.ox = bm.ox, t.oy = bm.oy;
      g_texture_bytes += size_t(t.pw) * t.ph * 4;
    }
    it = g_textures.emplace(k, t).first;
    std::string ck = StyleKey(s, false);
    KeyAppend(ck, &w, sizeof w);
    KeyAppend(ck, &at, sizeof at);
    ck += text;
    g_line_counts[ck] = lines;
  } else {
    lines = CountLines(text, s, x);
  }
  Texture& t = it->second;
  t.used = ++g_clock;
  if (t.raster && s.a) {
    const float qx = std::floor(float(x + t.ox) + 0.5f) - 0.25f, qy = std::floor(float(y + t.oy) + 0.5f) - 0.25f;
    Quad q{t.raster, {qx, qx + float(t.w), qx + float(t.w), qx}, {qy, qy, qy + float(t.h), qy + float(t.h)},
           float(t.w) / float(t.pw), float(t.h) / float(t.ph), s.a};
    if (const float slant = F(kSlant); slant != 0) {
      const float rx = F(kSlantX), ry = F(kSlantY);
      for (int v = 0; v < 4; v++) q.ys[v] += ry + (rx - q.xs[v]) * slant - y;
    }
    g_queue.push_back(q);
  }
  return lines;
}

void Flush(Ctx& c) {
  if (g_queue.empty()) return;
  static uint32_t scratch = 0;
  const uint32_t ecx = c.ecx;
  if (!scratch) scratch = uint32_t(recomp::CallGuest(c, kCalloc, {256, 1, 0}));
  if (!scratch) {
    g_queue.clear();
    return;
  }
  const uint32_t rw = Rd32(kRwEngine);
  const uint32_t set = Rd32(rw + 0x20), get = Rd32(rw + 0x24), prim = Rd32(rw + 0x30);
  static const uint32_t kStates[] = {kStateRaster,  kStateAddress,   kStateZTest,       kStateZWrite, kStateFilter,
                                     kStateSrcBlend, kStateDestBlend, kStateVertexAlpha, kStateCull};
  uint32_t saved[std::size(kStates)];
  bool known[std::size(kStates)];
  for (size_t i = 0; i < std::size(kStates); i++) {
    Wr32(scratch + 128, 0);
    known[i] = uint32_t(recomp::CallGuest(c, get, {kStates[i], scratch + 128})) != 0;
    saved[i] = Rd32(scratch + 128);
  }
  recomp::CallGuest(c, set, {kStateZTest, 0});
  recomp::CallGuest(c, set, {kStateZWrite, 0});
  recomp::CallGuest(c, set, {kStateVertexAlpha, 1});
  recomp::CallGuest(c, set, {kStateSrcBlend, 5});
  recomp::CallGuest(c, set, {kStateDestBlend, 6});
  recomp::CallGuest(c, set, {kStateFilter, 1});
  recomp::CallGuest(c, set, {kStateAddress, 3});
  recomp::CallGuest(c, set, {kStateCull, 1});
  const uint32_t z = Rd32(kNearScreenZ), rhw = Rd32(kRecipNearClip);
  for (const Quad& q : g_queue) {
    const float us[4] = {0, q.u1, q.u1, 0}, vs[4] = {0, 0, q.v1, q.v1};
    for (uint32_t v = 0; v < 4; v++) {
      const uint32_t at = scratch + v * 28;
      Wr32(at, Bits(q.xs[v]));
      Wr32(at + 4, Bits(q.ys[v]));
      Wr32(at + 8, z);
      Wr32(at + 12, rhw);
      Wr32(at + 16, uint32_t(q.alpha) << 24 | 0xFFFFFF);
      Wr32(at + 20, Bits(us[v]));
      Wr32(at + 24, Bits(vs[v]));
    }
    recomp::CallGuest(c, set, {kStateRaster, q.raster});
    recomp::CallGuest(c, prim, {5 , scratch, 4});
  }
  for (size_t i = 0; i < std::size(kStates); i++)
    if (known[i]) recomp::CallGuest(c, set, {kStates[i], saved[i]});
  g_queue.clear();
  c.ecx = ecx;
  Evict(c);
}

uint32_t Scratch(Ctx& c, int which) {
  static uint32_t block = 0;
  if (!block) {
    const uint32_t ecx = c.ecx;
    block = uint32_t(recomp::CallGuest(c, kCalloc, {8192, 1, 0}));
    c.ecx = ecx;
  }
  return block ? block + uint32_t(which) * 4096 : 0;
}

void PutBuffer(uint32_t to, const std::string& s) {
  const size_t n = SafeCut(s, kBuffer - 1);
  uint8_t* p = recomp::GPtr(to);
  std::memcpy(p, s.data(), n);
  std::memset(p + n, 0, kBuffer - n);
}

}

void TextGet(Ctx& c, void (*lifted)(Ctx&)) {
  if (!On()) {
    lifted(c);
    return;
  }
  const uint32_t self = c.ecx;
  const std::string key = recomp::GStr(Rd32(c.esp + 4));
  Place(c);
  c.ecx = self;
  lifted(c);
  const uint32_t english = c.eax;
  std::string table;
  const uint32_t main = Rd32(self + kMainTdat), main_n = Rd32(self + kMainTdat + 4);
  const uint32_t mission = Rd32(self + kMissionTdat), mission_n = Rd32(self + kMissionTdat + 4);
  const std::string mission_name = Upper(recomp::GStr(self + kMissionName).substr(0, 8));
  const uint32_t hash = KeyHash(key);
  uint32_t t = 0;
  if (english - main < main_n) {
    t = Lookup("MAIN", hash);
  } else if (english - mission < mission_n) {
    t = Lookup(mission_name, hash);
  } else if (english == kNoText) {
    t = Lookup("MAIN", hash);
    if (!t && Rd8(self + kMissionLoaded)) t = Lookup(mission_name, hash);
  }
  if (t) c.eax = t;
}

uint32_t GxtKeyHash(const std::string& key) { return KeyHash(key); }

uint32_t OwnText(Ctx& c, const char* key, uint32_t fallback) {
  if (!On()) return fallback;
  const uint32_t ecx = c.ecx;
  Place(c);
  c.ecx = ecx;
  const uint32_t t = Lookup("MAIN", KeyHash(key));
  return t ? t : fallback;
}

}

namespace recomp::gen {

void f_004016B9_lifted(Ctx& c);
void f_0071A220_lifted(Ctx& c);
void f_00719840_lifted(Ctx& c);
void f_0069DE90_lifted(Ctx& c);
void f_0069E040_lifted(Ctx& c);
void f_0069E160_lifted(Ctx& c);

using namespace macandreas;

void f_004016B9(Ctx& c) {
  if (!On()) {
    f_004016B9_lifted(c);
    return;
  }
  const std::string text = GStr(Rd32(c.esp + 4));
  if (!Ours(text)) {
    f_004016B9_lifted(c);
    return;
  }
  const bool whole = Rd8(c.esp + 8) != 0;
  std::string part = text;
  if (!whole) {
    bool letters = false;
    size_t i = 0;
    while (i < text.size()) {
      if (text[i] == ' ') break;
      if (text[i] == '~') {
        if (letters) break;
        const size_t close = text.find('~', i + 1);
        i = close == std::string::npos ? text.size() : close + 1;
        continue;
      }
      letters = true;
      i++;
    }
    part = text.substr(0, i);
  }
  const macandreas::Style s = ReadStyle();
  std::string k = StyleKey(s, false);
  k += whole ? 'W' : 'P';
  k += part;
  float width = 0;
  if (auto it = g_widths.find(k); it != g_widths.end()) {
    width = it->second;
  } else {
    macandreas::Style one = s;
    one.align = 0;
    one.wrap = 1e7f;
    one.justify = false;
    Rich rich = Parse(Expand(part), 0xFFFFFF);
    Rich flat;
    flat.paragraphs.emplace_back();
    for (auto& p : rich.paragraphs)
      for (auto& r : p) flat.paragraphs[0].push_back(r);
    Layout lay;
    LayOut(flat, one, 0, lay);
    for (const Line& l : lay.lines) width += float(l.width);
    if (g_widths.size() > 8192) g_widths.clear();
    g_widths[k] = width;
  }
  x87::LoadF32(c.fpu, Bits(width));
  c.esp += 4;
}

void f_0071A220(Ctx& c) {
  if (!On()) {
    f_0071A220_lifted(c);
    return;
  }
  const uint32_t ptr = Rd32(c.esp + 16);
  const std::string text = GStr(ptr);
  if (!ptr || !Ours(text)) {
    f_0071A220_lifted(c);
    return;
  }
  const bool print = Rd8(c.esp + 4) != 0;
  const float x = Arg(c, 1), y = Arg(c, 2);
  const macandreas::Style s = ReadStyle();
  int lines = 0;
  if (print) {
    if (GetTune().compare) {
      const uint32_t esp = c.esp;
      f_0071A220_lifted(c);
      c.esp = esp;
    }
    lines = s.a ? Print(c, text, s, x, y) : CountLines(text, s, x);
  } else {
    lines = CountLines(text, s, x);
  }
  c.eax = uint32_t(lines);
  c.esp += 4;
}

namespace {
void TestText(Ctx& c) {
  static int state = -1;
  static std::string spec;
  static uint32_t since = 0;
  if (state == -1) {
    const char* e = std::getenv("SA_TEST_TEXT");
    state = e && *e ? 0 : 1;
    if (e) spec = e;
  }
  if (state != 0) return;
  if (Rd32(0x00C8D4C0) != 9 || !Rd32(0x00B7CD98) || Rd8(0x00BA67A4)) {
    since = 0;
    return;
  }
  const uint32_t now = Rd32(0x00B7CB84);
  if (!since) since = now ? now : 1;
  if (now - since < 8000) return;
  state = 1;
  static uint32_t keys = 0;
  if (!keys) keys = uint32_t(CallGuest(c, kCalloc, {64, 1, 0}));
  const uint32_t esp = c.esp, ecx = c.ecx;
  for (size_t at = 0; at < spec.size();) {
    size_t end = spec.find(';', at);
    if (end == std::string::npos) end = spec.size();
    const std::string item = spec.substr(at, end - at);
    at = end + 1;
    const size_t colon = item.find(':');
    if (colon == std::string::npos) continue;
    const std::string kind = item.substr(0, colon);
    std::string key = item.substr(colon + 1);
    int style = 1;
    if (const size_t c2 = key.find(':'); c2 != std::string::npos) {
      style = std::atoi(key.c_str() + c2 + 1);
      key.resize(c2);
    }
    PutStr(keys, key.substr(0, 7));
    c.ecx = 0x00C1B340;
    const uint32_t text = uint32_t(CallGuest(c, 0x006A0050, {keys}));
    if (kind == "help") CallGuest(c, 0x00588BE0, {text, 0, 1, 0});
    else if (kind == "sub")
      CallGuest(c, 0x0069E360, {text, 15000, 0, 1234, 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu,
                                0xFFFFFFFFu, 1});
    else if (kind == "big") CallGuest(c, 0x0069F2B0, {text, 15000, uint32_t(style)});
    std::fprintf(stderr, "text: test %s %s (game time %u ms)\n", kind.c_str(), key.c_str(), now);
  }
  c.esp = esp;
  c.ecx = ecx;
}
}

void f_00719840(Ctx& c) {
  f_00719840_lifted(c);
  if (!g_queue.empty()) Flush(c);
  if (On()) TestText(c);
}

void f_0069DE90(Ctx& c) {
  if (!On()) {
    f_0069DE90_lifted(c);
    return;
  }
  const uint32_t esp = c.esp, out = Rd32(esp + 32);
  const uint32_t buf = Scratch(c, 0);
  if (!buf || !out) {
    f_0069DE90_lifted(c);
    return;
  }
  Wr8(buf, 0);
  Wr32(esp + 32, buf);
  f_0069DE90_lifted(c);
  Wr32(esp + 32, out);
  const std::string s = GStr(buf);
  const size_t n = SafeCut(s, kBuffer - 1);
  std::memcpy(GPtr(out), s.data(), n);
  Wr8(out + uint32_t(n), 0);
}

void f_0069E040(Ctx& c) {
  if (!On()) {
    f_0069E040_lifted(c);
    return;
  }
  const uint32_t text = Rd32(c.esp + 4), insert = Rd32(c.esp + 8);
  if (text && insert) {
    const std::string t = GStr(text), ins = GStr(insert);
    std::string out;
    for (size_t i = 0; i < t.size();) {
      if (t.compare(i, 3, "~a~") == 0) {
        out += ins;
        i += 3;
      } else {
        out += t[i++];
      }
    }
    PutBuffer(text, out);
  }
  c.esp += 4;
}

void f_0069E160(Ctx& c) {
  if (!On()) {
    f_0069E160_lifted(c);
    return;
  }
  const uint32_t text = Rd32(c.esp + 4);
  if (text) {
    const std::string t = GStr(text);
    if (t.find("~k~") != std::string::npos) {
      const uint32_t keybuf = Scratch(c, 1);
      std::string out;
      for (size_t i = 0; i < t.size();) {
        if (t.compare(i, 3, "~k~") != 0) {
          out += t[i++];
          continue;
        }
        i += 4;
        for (int a = 0; a < kControls && keybuf && i < t.size(); a++) {
          const std::string name = GStr(kControlNames + uint32_t(a) * 0x28);
          if (name.empty() || t.compare(i, name.size(), name) != 0 || i + name.size() >= t.size() ||
              t[i + name.size()] != '~')
            continue;
          Wr8(keybuf, 0);
          const uint32_t ecx = c.ecx;
          c.ecx = kControlsManager;
          CallGuest(c, kControlKeyText, {uint32_t(a), keybuf, uint32_t(kBuffer)});
          c.ecx = ecx;
          out += GStr(keybuf);
          i += name.size() + 1;
          break;
        }
      }
      PutBuffer(text, out);
    }
  }
  c.esp += 4;
}

}
