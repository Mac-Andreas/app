#include "options.h"

#if __has_include("asi.inc")
#include "asi.inc"
#else
constexpr struct {
  const char* name;
  uint32_t base;
  bool load;
} kAsiPlugins[] = {{nullptr, 0, false}};
constexpr bool kAsiUnion = false;
#endif
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "runtime/log.h"
#include "win32/process.h"

namespace macandreas {
void StartSpatialSound();
}

constexpr off_t kExeSize = 14383616;

std::string FindExe(const std::string& dir) {
  std::string best;
  off_t best_size = -1;
  if (DIR* d = opendir(dir.c_str())) {
    while (dirent* e = readdir(d)) {
      const std::string n = e->d_name;
      if (n.size() < 5 || strcasecmp(n.c_str() + n.size() - 4, ".exe") != 0) continue;
      struct stat st;
      const std::string p = dir + "/" + n;
      if (stat(p.c_str(), &st) != 0 || !S_ISREG(st.st_mode)) continue;
      const off_t size = st.st_size == kExeSize ? INT64_MAX : st.st_size;
      if (size > best_size) best = p, best_size = size;
    }
    closedir(d);
  }
  return best;
}

std::string UserFilesName(const std::string& exe) {
  FILE* f = std::fopen(exe.c_str(), "rb");
  if (!f) return "";
  std::string data;
  char buf[1 << 16];
  size_t n;
  while ((n = std::fread(buf, 1, sizeof buf, f)) > 0) data.append(buf, n);
  std::fclose(f);
  static const char kTail[] = " User Files";
  for (size_t at = data.find(kTail); at != std::string::npos; at = data.find(kTail, at + 1)) {
    if (at + sizeof kTail - 1 >= data.size() || data[at + sizeof kTail - 1] != '\0') continue;
    size_t start = at;
    while (start > 0 && data[start - 1] >= 0x20 && data[start - 1] < 0x7f && data[start - 1] != '\\') start--;
    if (start > 0 && data[start - 1] == '\\' && start < at) return data.substr(start, at + sizeof kTail - 1 - start);
  }
  return "";
}

void LinkDocuments(const std::string& exe) {
  const char* home = std::getenv("HOME");
  if (!home || !*home) return;
  const std::string docs = std::string(home) + "/Documents/MacAndreas";
  const std::string support = std::string(home) + "/Library/Application Support/SA";
  const std::string player = support + "/drive_c/Documents and Settings/Player";
  const std::string link = player + "/My Documents";
  const std::string name = UserFilesName(exe);
  for (const std::string& d : {docs, name.empty() ? docs : docs + "/" + name, support, support + "/drive_c",
                               support + "/drive_c/Documents and Settings", player})
    mkdir(d.c_str(), 0755);
  char to[4096];
  const ssize_t n = readlink(link.c_str(), to, sizeof to - 1);
  struct stat st;
  if (n >= 0 && std::string(to, size_t(n)) != docs) unlink(link.c_str());
  if (lstat(link.c_str(), &st) != 0) {
    if (symlink(docs.c_str(), link.c_str()) != 0) std::perror("game: My Documents link");
  }
  if (!name.empty()) setenv("SA_USER_FILES", (docs + "/" + name).c_str(), 1);
}

int main(int argc, char** argv) {
  std::string game_dir, game_args, exe;
  if (const char* e = std::getenv("SA_GAME_DIR")) game_dir = e;
  for (int i = 1; i < argc; i++) {
    if (!std::strcmp(argv[i], "--game-dir") && i + 1 < argc) {
      game_dir = argv[++i];
    } else if (!std::strcmp(argv[i], "--exe") && i + 1 < argc) {
      exe = argv[++i];
    } else if (!std::strcmp(argv[i], "--")) {
      for (i++; i < argc; i++) {
        if (!game_args.empty()) game_args += ' ';
        bool quote = std::strpbrk(argv[i], " \t");
        if (quote) game_args += '"';
        game_args += argv[i];
        if (quote) game_args += '"';
      }
    } else {
      std::fprintf(stderr, "usage: %s [--game-dir DIR] [--exe FILE] [-- GAME ARGS...]\n", argv[0]);
      return 2;
    }
  }
  if (game_dir.empty()) {
    std::fprintf(stderr, "game: pass --game-dir or set SA_GAME_DIR\n");
    return 2;
  }
  while (game_dir.size() > 1 && game_dir.back() == '/') game_dir.pop_back();
  if (const char* t = std::getenv("SA_TRACE")) recomp::g_trace = *t && *t != '0';

  if (exe.empty()) exe = FindExe(game_dir);
  struct stat st;
  if (exe.empty() || stat(exe.c_str(), &st) != 0) {
    std::fprintf(stderr, "game: no .exe %s\n", exe.empty() ? ("in " + game_dir).c_str() : ("at " + exe).c_str());
    return 2;
  }

  recomp::win32::GameConfig game;
  game.id = "SA";
  game.guest_dir = "C:\\Program Files\\SA";
  game.exe_name = exe.substr(exe.rfind('/') + 1);
  const std::string my_docs = "C:\\Documents and Settings\\Player\\My Documents";
  game.registry = {
      {"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Shell Folders", "Personal",
       my_docs},
  };
  LinkDocuments(exe);
  {
    macandreas::CurrentOptions();
    const char* art = std::getenv("SA_HD_DIR");
    const char* packs = std::getenv("SA_PACKS_DIR");
    std::string dirs;
    auto add = [&](const std::string& d) { dirs += (dirs.empty() ? "" : ":") + d; };
    if (packs && *packs) add(std::string(packs) + "/compat");
    if (packs && *packs) add(std::string(packs) + "/asi");
    if (art && *art) add(art);
    if (packs && *packs) add(std::string(packs) + "/textures");
    if (packs && *packs) add(std::string(packs) + "/sounds");
    if (packs && *packs) add(std::string(packs) + "/lang");
    if (const char* home = std::getenv("HOME")) add(std::string(home) + "/Library/Application Support/MacAndreas/overrides");
    setenv("SA_HD_DIR", dirs.c_str(), 1);
  }
  game.fullscreen = recomp::win32::GameConfig::Fullscreen::Desktop;
  game.resizable_window = true;
  game.free_pointer_absolute = true;
  game.video_memory_mb = 256;
  game.cpuid_mmx = false;
  game.lifted_dlls = {{"ogg.dll", 0x10000000}, {"vorbis.dll", 0x10200000}, {"vorbisFile.dll", 0x10400000}};
  {
    const char* packs = std::getenv("SA_PACKS_DIR");
    for (int i = 0; kAsiPlugins[i].name; i++) {
      struct stat st;
      if (kAsiUnion && packs && *packs &&
          stat((std::string(packs) + "/asi/" + kAsiPlugins[i].name).c_str(), &st) != 0)
        continue;
      game.lifted_dlls.push_back({kAsiPlugins[i].name, kAsiPlugins[i].base});
    }
  }
  {
    const std::string a = " " + game_args + " ";
    if (a.find(" -c ") != std::string::npos || a.find(" -h ") != std::string::npos) {
      setenv("SA_NO_INTRO", "1", 1);
      const char* mp = std::getenv("SA_RAIN_FIRE_MP");
      if (!(mp && *mp == '1')) setenv("SA_RAIN_FIRE", "0", 1);
      std::fprintf(stderr, "game: multiplayer: rain putting fires out %s\n", mp && *mp == '1' ? "on" : "off");
    }
  }
  macandreas::StartSpatialSound();
  return recomp::RunProcess(game, exe, game_dir, game_args);
}
