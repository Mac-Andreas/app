#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "runtime/audio/mixer.h"
#include "runtime/audio/source.h"
#include "runtime/audio/spatializer.h"

#if __has_include("spatialsound.h")
#include "spatialsound.h"
#define MACANDREAS_SPATIALSOUND 1
#endif

namespace macandreas {

void StartSpatialSound();

namespace {

namespace audio = recomp::audio;

#ifdef MACANDREAS_SPATIALSOUND

bool Flag(const char* name) {
  const char* e = std::getenv(name);
  return e && *e && *e != '0';
}

ss_vec3 GameAxes(const audio::Vec3& ds, float scale) { return {ds.x * scale, ds.z * scale, -ds.y * scale}; }

bool FrontEnd(const audio::Vec3& p) {
  if (p.z != 0) return false;
  if (p.y == 0) return p.x == -1.0f || p.x == 1.0f;
  if (p.y == 1.0f || p.y == -1.0f) return p.x == 0 || p.x == 0.1f || p.x == -0.1f;
  return false;
}

bool Round(const audio::Vec3& p) {
  for (float v : {p.x, p.y, p.z})
    if (std::fabs(v * 10 - std::round(v * 10)) > 1e-4f || std::fabs(v) > 100) return false;
  return true;
}

void LibraryLog(void*, const char* line) { std::fprintf(stderr, "spatial: %s\n", line); }

class NoiseSource : public audio::Source {
 public:
  NoiseSource() {
    channels_ = 1;
    rate_ = 48000;
  }
  int Read(float* out, int n) override {
    for (int i = 0; i < n; i++) {
      seed_ = seed_ * 1664525u + 1013904223u;
      float w = float(int32_t(seed_) >> 8) / float(1 << 23);
      b_[0] = 0.99765f * b_[0] + w * 0.0990460f;
      b_[1] = 0.96300f * b_[1] + w * 0.2965164f;
      b_[2] = 0.57000f * b_[2] + w * 1.0526913f;
      out[i] = 0.05f * (b_[0] + b_[1] + b_[2] + w * 0.1848f);
    }
    return n;
  }
  bool Seek(int64_t) override { return true; }

 private:
  uint32_t seed_ = 77;
  float b_[3] = {};
};

class Glue : public audio::Spatializer {
 public:
  bool Prepare(int rate, int max_frames) override {
    rate_ = rate;
    ss_config c = {};
    c.sample_rate = float(rate);
    c.max_frames = uint32_t(max_frames);
    c.max_voices = 64;
    c.log = LibraryLog;
    const char* all = std::getenv("SA_SPATIAL");
    if (all && !std::strcmp(all, "all")) c.flags |= SS_SPEAKERS;
    if (const char* a = std::getenv("SA_SPATIAL_ALGORITHM"))
      c.algorithm = !std::strcmp(a, "hrtfhq") ? SS_ALGORITHM_HRTFHQ : !std::strcmp(a, "hrtf") ? SS_ALGORITHM_HRTF
                                                                                              : SS_ALGORITHM_AUTO;
    const char* h = std::getenv("SA_SPATIAL_HEAD");
    std::string head = h && *h ? h : "auto";
    if (head == "1") head = "auto";
    if (head == "0") head = "off";
    float yaw = 0, pitch = 0, roll = 0;
    if (head == "auto") {
      c.flags |= SS_HEAD_TRACKING;
    } else if (head == "yaw") {
      c.flags |= SS_HEAD_TRACKING | SS_HEAD_YAW_ONLY;
    } else if (head.rfind("sweep:", 0) == 0) {
      sweep_ = float(std::atof(head.c_str() + 6));
    } else if (head != "off" && std::sscanf(head.c_str(), "%f,%f,%f", &yaw, &pitch, &roll) >= 1) {
      held_ = true;
    }
    engine_ = ss_create(&c);
    if (!engine_) {
      std::fprintf(stderr, "spatial: SpatialSound didn't start: the 3D sound is the mixer's stereo, as before\n");
      return false;
    }
    if (held_) ss_head_override(engine_, yaw, pitch, roll);
    if (sweep_ != 0) ss_head_override(engine_, 0, 0, 0);
    ss_listener(engine_, {0, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, 0, 0});
    ids_.reserve(64);
    inputs_.reserve(64);
    log_ = Flag("SA_SPATIAL_LOG");
    std::fprintf(stderr, "spatial: SpatialSound on (%s; head %s)%s\n",
                 (c.flags & SS_SPEAKERS) ? "headphones and speakers" : "on headphones", head.c_str(),
                 ss_spatialising(engine_) ? "" : ": not on this output now, the mixer's stereo");
    return true;
  }

  bool Wants(const audio::Voice& v, const audio::SpatialVoice& sv, const audio::SpatialListener& l,
             float* pitch) override {
    if (!ss_spatialising(engine_)) {
      other_++;
      return false;
    }
    if (FrontEnd(v.pos)) {
      front_end_++;
      return false;
    }
    const float m = l.distance_factor > 0 ? l.distance_factor : 1.0f;
    const ss_vec3 p = GameAxes(sv.head, m);
    if (!ss_voice(engine_, sv.id, p, GameAxes(sv.vel, m), 1.0f)) {
      other_++;
      return false;
    }
    if (log_ && Seen(sv.id))
      std::fprintf(stderr, "spatial: new voice %u at %.2f right, %.2f ahead, %.2f up%s\n", sv.id, p.x, p.y, p.z,
                   Round(v.pos) ? " (a round place)" : "");
    *pitch = 1.0f;
    return true;
  }

  void Render(const audio::SpatialListener&, const audio::SpatialVoice* vs, int n, float* out, int frames) override {
    ids_.clear();
    inputs_.clear();
    for (int i = 0; i < n; i++) {
      ids_.push_back(vs[i].id);
      inputs_.push_back(vs[i].mono);
    }
    if (sweep_ != 0) {
      sweep_t_ += double(frames) / double(rate_);
      ss_head_override(engine_, sweep_ * float(std::sin(sweep_t_ * 2 * M_PI / 8)), 0, 0);
    }
    ss_mix(engine_, ids_.data(), inputs_.data(), uint32_t(n), out, uint32_t(frames));
    if (log_) Report(n);
  }

  void End(uint32_t id) override {
    ss_voice_end(engine_, id);
    if (log_) Forget(id);
  }

 private:
  bool Seen(uint32_t id) {
    for (uint32_t s : live_)
      if (s == id) return false;
    live_.push_back(id);
    return true;
  }
  void Forget(uint32_t id) {
    for (size_t i = 0; i < live_.size(); i++)
      if (live_[i] == id) {
        live_[i] = live_.back();
        live_.pop_back();
        return;
      }
  }
  void Report(int n) {
    auto now = std::chrono::steady_clock::now();
    if (now - last_report_ < std::chrono::seconds(1)) return;
    last_report_ = now;
    ss_statistics s;
    ss_stats(engine_, &s);
    std::fprintf(stderr,
                 "spatial: %d voices in 3D, %u to the menus' and HUD's sounds and %u otherwise to the mixer; "
                 "%.3f ms a mix (most %.3f); head %s %.0f/%.0f/%.0f; %s%s\n",
                 n, front_end_.exchange(0), other_.exchange(0), double(s.mix_ms_avg), double(s.mix_ms_max),
                 ss_head_state_name(s.head), double(s.head_yaw), double(s.head_pitch), double(s.head_roll),
                 ss_output_name(s.output), s.spatialising ? "" : " (not spatialising)");
  }

  ss_engine* engine_ = nullptr;
  int rate_ = 48000;
  bool log_ = false, held_ = false;
  float sweep_ = 0;
  double sweep_t_ = 0;
  std::vector<uint32_t> ids_, live_;
  std::vector<const float*> inputs_;
  std::atomic<uint32_t> front_end_{0}, other_{0};
  std::chrono::steady_clock::time_point last_report_{};
};

void StartTone() {
  static audio::Voice tone;
  tone.src = std::make_unique<NoiseSource>();
  tone.dsound = tone.ds3d = tone.positional = tone.head_relative = true;
  tone.volume = 1.0f;
  tone.state = audio::Voice::State::Playing;
  std::thread([] {
    for (int step = 0;; step = (step + 1) % 10) {
      float az = step < 8 ? float(step) * 45 : 0, el = step == 8 ? 45.0f : step == 9 ? -45.0f : 0.0f;
      float a = az * float(M_PI) / 180, e = el * float(M_PI) / 180, d = 3;
      float right = d * std::sin(a) * std::cos(e), ahead = d * std::cos(a) * std::cos(e), up = d * std::sin(e);
      {
        audio::Mixer& m = audio::GetMixer();
        std::lock_guard<std::mutex> l(m.mu());
        tone.pos = {right, -up, ahead};
        m.Add(&tone);
      }
      std::fprintf(stderr, "spatial: tone at %.0f degrees round, %.0f up\n", double(az), double(el));
      std::this_thread::sleep_for(std::chrono::seconds(1));
    }
  }).detach();
}

#endif

}

void StartSpatialSound() {
  const char* on = std::getenv("SA_SPATIAL");
  if (!on || !*on || !std::strcmp(on, "0")) return;
#ifdef MACANDREAS_SPATIALSOUND
  static Glue* glue = new Glue;
  audio::GetMixer().SetSpatializer(glue);
  if (Flag("SA_SPATIAL_TONE")) StartTone();
#else
  std::fprintf(stderr, "spatial: SpatialSound isn't in this build (scripts/build-spatialsound.sh)\n");
#endif
}

}
