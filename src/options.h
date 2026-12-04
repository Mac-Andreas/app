#pragma once

namespace macandreas {

struct Options {
  int aspect = 0;
  int ps2sky = 0;
  int graphics = 1;
  int vsync = 1;
  int anisotropy = 4;
  int streamer = 0;
  int widescreen_default = 0;
  int trackpad_patch = 1;
  int trackpad_sprint = 1;
};

const Options& CurrentOptions();

void ApplyFrameLimit();

}
