#pragma once

namespace macandreas {

struct Options {
  int aspect = 0;
  int ps2sky = 0;
  int graphics = 0;
  int ultra_mod = 0;
  int vsync = 1;
  int anisotropy = 4;
  int streamer = 0;
  int limiter = -1;
  int widescreen_default = 0;
  int subtitles_default = 0;
  int intro_seen = 0;
  int trackpad_patch = 1;
  int trackpad_sprint = 1;
  int mac_keys = 0;
  int help_radio = 0, help_special = 0, help_fly = 0;
};

const Options& CurrentOptions();
void IntroSeen();

void ApplyFrameLimit();
void LimiterFrame();
void LimiterDefaults();
#ifdef __APPLE__
int ScreenRate();
#endif
void PauseGame();
bool AskQuit();
bool TakeQuitAsk();

}
