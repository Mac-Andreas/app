#include "intro.h"

#include "options.h"

#include <SDL3/SDL.h>
#include <dirent.h>
#include <strings.h>
#include <sys/stat.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libswscale/swscale.h>
}

#ifdef __APPLE__
#include <CoreGraphics/CoreGraphics.h>
#include <CoreText/CoreText.h>
#endif

#include "runtime/audio/mixer.h"
#include "runtime/audio/source.h"
#include "runtime/display.h"
#include "runtime/gfx/device.h"
#include "win32/d3d9_host.h"
#include "win32/kernel32_state.h"
#include "win32/user32_window.h"
#include "win32/xinput.h"
#include "x86/present.h"
#include "x86/runtime.h"

namespace macandreas {
namespace {

namespace audio = recomp::audio;
namespace gfx = recomp::gfx;
using recomp::Rd32;
using recomp::Rd8;
using recomp::Wr32;
using Clock = std::chrono::steady_clock;

constexpr uint32_t kGameState = 0x00C8D4C0;
constexpr uint32_t kSkipMovies = 0x00C920CC;
constexpr uint32_t kTitleLanguage = 0x00BA67C4;
constexpr uint32_t kPsGlobal = 0x00C17054;
constexpr uint32_t kSplashShownAt = 0x00BAB340;

double Seconds(Clock::duration d) { return std::chrono::duration<double>(d).count(); }

float RdF(uint32_t va) {
  const uint32_t b = Rd32(va);
  float f;
  std::memcpy(&f, &b, 4);
  return f;
}
void WrF(uint32_t va, float f) {
  uint32_t b;
  std::memcpy(&b, &f, 4);
  Wr32(va, b);
}

enum Skip : int { kPlaying, kNext, kAll };
std::atomic<int> g_skip{kPlaying};
std::atomic<bool> g_away{false};

void Ask(int s) {
  int was = g_skip.load();
  while (was < s && !g_skip.compare_exchange_weak(was, s)) {
  }
}

bool Modifier(SDL_Scancode s) {
  return (s >= SDL_SCANCODE_LCTRL && s <= SDL_SCANCODE_RGUI) || s == SDL_SCANCODE_CAPSLOCK ||
         s == SDL_SCANCODE_MODE || s == SDL_SCANCODE_NUMLOCKCLEAR;
}

bool SDLCALL WatchInput(void*, SDL_Event* e) {
  switch (e->type) {
    case SDL_EVENT_KEY_DOWN:
      if (e->key.repeat) break;
      if (e->key.scancode == SDL_SCANCODE_ESCAPE)
        Ask(kAll);
      else if (!Modifier(e->key.scancode) && !(e->key.mod & SDL_KMOD_GUI))
        Ask(kNext);
      break;
    case SDL_EVENT_MOUSE_BUTTON_DOWN:
    case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
    case SDL_EVENT_JOYSTICK_BUTTON_DOWN:
      Ask(kNext);
      break;
    case SDL_EVENT_QUIT:
    case SDL_EVENT_WINDOW_CLOSE_REQUESTED:
      Ask(kAll);
      break;
    case SDL_EVENT_WINDOW_FOCUS_LOST:
      g_away = true;
      break;
    case SDL_EVENT_WINDOW_FOCUS_GAINED:
      g_away = false;
      break;
    default:
      break;
  }
  return true;
}

void PressKey(bool escape) {
  SDL_Window* win = recomp::SdlWindowFor(Rd32(Rd32(kPsGlobal)));
  SDL_Event e{};
  e.type = SDL_EVENT_KEY_DOWN;
  e.key.windowID = win ? SDL_GetWindowID(win) : 0;
  e.key.scancode = escape ? SDL_SCANCODE_ESCAPE : SDL_SCANCODE_SPACE;
  e.key.key = escape ? SDLK_ESCAPE : SDLK_SPACE;
  e.key.down = true;
  SDL_PushEvent(&e);
  e.type = SDL_EVENT_KEY_UP;
  e.key.down = false;
  SDL_PushEvent(&e);
  std::fprintf(stderr, "intro: test: %s pressed\n", escape ? "Escape" : "Space");
}

struct Label {
  int w = 0, h = 0;
  std::vector<uint32_t> px;
};

Label MakeLabel(const char* text, int size) {
  Label l;
#ifdef __APPLE__
  CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, CGFloat(size), nullptr);
  if (!font) return l;
  CFStringRef str = CFStringCreateWithCString(nullptr, text, kCFStringEncodingUTF8);
  const void* keys[] = {kCTFontAttributeName, kCTForegroundColorFromContextAttributeName};
  const void* values[] = {font, kCFBooleanTrue};
  CFDictionaryRef attrs = CFDictionaryCreate(nullptr, keys, values, 2, &kCFTypeDictionaryKeyCallBacks,
                                             &kCFTypeDictionaryValueCallBacks);
  CFAttributedStringRef as = CFAttributedStringCreate(nullptr, str, attrs);
  CTLineRef line = CTLineCreateWithAttributedString(as);
  CGFloat ascent = 0, descent = 0, leading = 0;
  const double width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
  const int pad = int(std::ceil(size * 0.6));
  l.w = int(std::ceil(width)) + 2 * pad;
  l.h = int(std::ceil(ascent + descent)) + 2 * pad;
  l.px.assign(size_t(l.w) * size_t(l.h), 0);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(l.px.data(), size_t(l.w), size_t(l.h), 8, size_t(l.w) * 4, cs,
                                           uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
  if (ctx) {
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.92);
    const struct {
      CGFloat blur, alpha;
    } shadows[] = {{size * 0.45, 0.65}, {size * 0.12, 0.55}};
    for (const auto& s : shadows) {
      const CGFloat black[] = {0, 0, 0, s.alpha};
      CGColorRef shadow = CGColorCreate(cs, black);
      CGContextSetShadowWithColor(ctx, CGSizeMake(0, -size * 0.05), s.blur, shadow);
      CGContextSetTextPosition(ctx, pad, pad + descent);
      CTLineDraw(line, ctx);
      CGColorRelease(shadow);
    }
    CGContextRelease(ctx);
  }
  CGColorSpaceRelease(cs);
  CFRelease(line);
  CFRelease(as);
  CFRelease(attrs);
  CFRelease(str);
  CFRelease(font);
  for (uint32_t& p : l.px) {
    const uint32_t a = p >> 24;
    if (a == 0 || a == 255) continue;
    auto straight = [&](int shift) {
      return std::min<uint32_t>(255, (((p >> shift) & 0xFF) * 255 + a / 2) / a) << shift;
    };
    p = a << 24 | straight(16) | straight(8) | straight(0);
  }
#else
  (void)text;
  (void)size;
#endif
  return l;
}

struct Picture {
  double t;
  std::vector<uint32_t> px;
};

AVCodecContext* OpenDecoder(const AVStream* st) {
  const AVCodec* codec = avcodec_find_decoder(st->codecpar->codec_id);
  if (!codec) return nullptr;
  AVCodecContext* c = avcodec_alloc_context3(codec);
  if (!c) return nullptr;
  if (avcodec_parameters_to_context(c, st->codecpar) < 0) {
    avcodec_free_context(&c);
    return nullptr;
  }
  c->pkt_timebase = st->time_base;
  if (avcodec_open2(c, codec, nullptr) < 0) avcodec_free_context(&c);
  return c;
}

struct Movie {
  AVFormatContext* fmt = nullptr;
  AVCodecContext* vdec = nullptr;
  AVCodecContext* adec = nullptr;
  int vs = -1, as = -1;
  AVPacket* pkt = nullptr;
  AVFrame* frame = nullptr;
  SwsContext* sws = nullptr;
  int w = 0, h = 0;
  double start = 0;
  double step = 1.0 / 30;
  double next_t = 0;
  bool read_all = false;
  std::deque<Picture> pictures;
  std::unique_ptr<audio::Voice> voice;
  audio::QueueSource* queue = nullptr;
  int channels = 0, rate = 0;
  int64_t queued = 0;
  int64_t heard = -1;
  double block = 0;
  double last_now = 0;
  Clock::time_point heard_at, began = Clock::now();
  bool paused = false;
  Clock::time_point paused_at;

  ~Movie() {
    if (voice) {
      std::lock_guard<std::mutex> l(audio::GetMixer().mu());
      audio::GetMixer().Remove(voice.get());
      voice.reset();
    }
    sws_freeContext(sws);
    av_frame_free(&frame);
    av_packet_free(&pkt);
    avcodec_free_context(&vdec);
    avcodec_free_context(&adec);
    avformat_close_input(&fmt);
  }

  bool Open(const std::string& path) {
    if (avformat_open_input(&fmt, path.c_str(), nullptr, nullptr) < 0 ||
        avformat_find_stream_info(fmt, nullptr) < 0)
      return false;
    vs = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (vs < 0 || !(vdec = OpenDecoder(fmt->streams[vs]))) return false;
    as = av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, vs, nullptr, 0);
    if (as >= 0 && audio::GetMixer().Open(48000)) adec = OpenDecoder(fmt->streams[as]);
    if (!adec) as = -1;
    if (fmt->start_time != AV_NOPTS_VALUE) start = double(fmt->start_time) / AV_TIME_BASE;
    const AVRational fr = av_guess_frame_rate(fmt, fmt->streams[vs], nullptr);
    if (fr.num > 0 && fr.den > 0) step = av_q2d(av_inv_q(fr));
    w = vdec->width;
    h = vdec->height;
    pkt = av_packet_alloc();
    frame = av_frame_alloc();
    return w > 0 && h > 0 && pkt && frame;
  }

  double Time(const AVFrame* f, int stream, double none) const {
    const int64_t ts = f->best_effort_timestamp;
    return ts == AV_NOPTS_VALUE ? none : double(ts) * av_q2d(fmt->streams[stream]->time_base) - start;
  }

  void AddPicture(const AVFrame* f) {
    const double t = Time(f, vs, next_t);
    next_t = t + step;
    sws = sws_getCachedContext(sws, f->width, f->height, AVPixelFormat(f->format), w, h, AV_PIX_FMT_BGRA,
                               SWS_BILINEAR, nullptr, nullptr, nullptr);
    if (!sws) return;
    Picture p{t, std::vector<uint32_t>(size_t(w) * size_t(h))};
    uint8_t* dst[4] = {reinterpret_cast<uint8_t*>(p.px.data())};
    const int pitch[4] = {w * 4};
    sws_scale(sws, f->data, f->linesize, 0, f->height, dst, pitch);
    pictures.push_back(std::move(p));
  }

  void AddSound(const AVFrame* f) {
    const int ch = std::min(f->ch_layout.nb_channels, 2);
    if (ch <= 0 || f->sample_rate <= 0) return;
    if (!voice) {
      channels = ch;
      rate = f->sample_rate;
      auto q = std::make_unique<audio::QueueSource>(ch, rate);
      queue = q.get();
      const double t = Time(f, as, 0);
      if (t > 0) {
        const std::vector<float> silence(size_t(t * rate) * size_t(ch));
        q->Push(silence.data(), int(silence.size() / size_t(ch)));
        queued += int64_t(silence.size() / size_t(ch));
      }
      voice = std::make_unique<audio::Voice>();
      voice->src = std::move(q);
      voice->dsound = true;
      voice->pan = 0;
      std::lock_guard<std::mutex> l(audio::GetMixer().mu());
      voice->state = audio::Voice::State::Playing;
      audio::GetMixer().Add(voice.get());
    }
    if (ch != channels || f->sample_rate != rate) return;
    std::vector<float> buf(size_t(f->nb_samples) * size_t(ch));
    audio::ConvertFrame(f, ch, buf.data());
    queue->Push(buf.data(), f->nb_samples);
    queued += f->nb_samples;
  }

  void Decode(AVCodecContext* dec, const AVPacket* p, bool video) {
    if (avcodec_send_packet(dec, p) < 0) return;
    while (avcodec_receive_frame(dec, frame) == 0) {
      if (video)
        AddPicture(frame);
      else
        AddSound(frame);
      av_frame_unref(frame);
    }
  }

  void ReadPacket() {
    if (av_read_frame(fmt, pkt) < 0) {
      Decode(vdec, nullptr, true);
      if (adec) Decode(adec, nullptr, false);
      read_all = true;
      return;
    }
    if (pkt->stream_index == vs)
      Decode(vdec, pkt, true);
    else if (pkt->stream_index == as)
      Decode(adec, pkt, false);
    av_packet_unref(pkt);
  }

  void ReadAhead() {
    while (!read_all && pictures.size() < 24) {
      const bool sound = as < 0 || (queue && queued - queue->Consumed() > rate / 4);
      if (pictures.size() >= 2 && sound) break;
      ReadPacket();
    }
  }

  double Now() {
    const Clock::time_point now = Clock::now();
    if (!queue) return Seconds(now - began);
    const int64_t taken = queue->Consumed();
    if (taken != heard) {
      if (heard >= 0 && taken > heard) block = std::min(0.1, double(taken - heard) / rate);
      heard = taken;
      heard_at = now;
    }
    const double idle = Seconds(now - heard_at);
    double t = double(taken) / rate;
    if ((read_all && taken >= queued) || idle > 1.5)
      t += idle;
    else
      t += std::min(idle, block);
    t = std::max(t, last_now);
    last_now = t;
    return t;
  }

  void Pause(bool on) {
    if (on == paused) return;
    paused = on;
    const Clock::time_point now = Clock::now();
    if (on) {
      paused_at = now;
    } else {
      began += now - paused_at;
      heard_at += now - paused_at;
    }
    if (voice) {
      std::lock_guard<std::mutex> l(audio::GetMixer().mu());
      voice->state = on ? audio::Voice::State::Paused : audio::Voice::State::Playing;
    }
  }

  bool Over() {
    if (!read_all || !pictures.empty()) return false;
    if (!queue) return true;
    Now();
    return heard >= queued || Seconds(Clock::now() - heard_at) > 1.5;
  }
};

bool Play(gfx::Device& dev, int bw, int bh, const std::string& path, const Label& label, double test_at,
          bool test_esc) {
  Movie m;
  if (!m.Open(path)) {
    std::fprintf(stderr, "intro: %s can't be played\n", path.c_str());
    return false;
  }
  const char* name = std::strrchr(path.c_str(), '/');
  name = name ? name + 1 : path.c_str();
  const gfx::Rect where = gfx::FitRect(m.w, m.h, bw, bh);
  const int margin = std::max(8, int(std::lround(bh * 0.03)));
  const gfx::Rect corner{bw - margin - label.w, bh - margin - label.h, bw - margin, bh - margin};
  std::fprintf(stderr, "intro: %s, %dx%d at %.2f fps%s, shown %dx%d\n", name, m.w, m.h, 1 / m.step,
               m.as >= 0 ? " with sound" : "", where.right - where.left, where.bottom - where.top);
  m.ReadAhead();
  m.began = Clock::now();
  bool tested = false;
  int shown = 0, dropped = 0;
  double t = 0;
  const double refresh = 1.0 / std::max(30, recomp::DesktopRefreshRate());
  const Clock::duration pace =
      std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(refresh / 2));
  Clock::time_point next = Clock::now();
  Picture current{0, {}};
  while (g_skip.load() == kPlaying && !m.Over()) {
    m.Pause(g_away.load());
    if (m.paused) {
      recomp::PumpHostEvents();
      std::this_thread::sleep_for(std::chrono::milliseconds(10));
      next = Clock::now();
      continue;
    }
    m.ReadAhead();
    t = m.Now();
    if (test_at > 0 && !tested && t >= test_at) {
      tested = true;
      PressKey(test_esc);
      continue;
    }
    while (m.pictures.size() >= 2 && m.pictures[1].t <= t) {
      m.pictures.pop_front();
      dropped++;
    }
    if (!m.pictures.empty() && m.pictures.front().t <= t) {
      current = std::move(m.pictures.front());
      m.pictures.pop_front();
      shown++;
    }
    if (!current.px.empty()) {
      dev.Clear(0, nullptr, 1 , 0xFF000000u, 1.0f, 0);
      dev.Blit(current.px.data(), uint32_t(m.w) * 4, gfx::Format::X8R8G8B8, {0, 0, m.w, m.h}, where, false, 0);
      if (!label.px.empty())
        dev.BlitBlend(label.px.data(), uint32_t(label.w) * 4, {0, 0, label.w, label.h}, corner);
      recomp::hle::PresentFrame(dev, bw, bh);
    } else {
      recomp::PumpHostEvents();
    }
    next += pace;
    const Clock::time_point now = Clock::now();
    if (next < now) next = now;
    std::this_thread::sleep_until(next);
  }
  const int skip = g_skip.load();
  std::fprintf(stderr, "intro: %s %s at %.1f s (%d pictures shown, %d dropped)\n", name,
               skip == kPlaying ? "ended" : skip == kNext ? "skipped" : "skipped, and the rest", t, shown,
               dropped);
  return true;
}

}

void PlayIntro() {
  static bool once = false;
  if (once) return;
  once = true;
  if (Rd32(kGameState) != 5) return;
  const char* off = Rd8(kSkipMovies)                       ? "the game's skip flag (automated run)"
                    : std::getenv("SA_TEST_LOAD")       ? "SA_TEST_LOAD"
                    : std::getenv("SA_TEST_INPUT")      ? "SA_TEST_INPUT"
                    : std::getenv("SA_ASI_LEARN")       ? "SA_ASI_LEARN"
                    : nullptr;
  auto set = [](const char* name) {
    const char* e = std::getenv(name);
    return e && *e && *e != '0';
  };
  if (!off && set("SA_BACKGROUND")) off = "SA_BACKGROUND";
  if (!off && set("SA_NO_INTRO")) off = "SA_NO_INTRO";
  if (!off && macandreas::CurrentOptions().intro_seen && !set("SA_INTRO")) off = "played before";
  if (off) {
    std::fprintf(stderr, "intro: off (%s)\n", off);
    return;
  }
  const std::string dir = recomp::GuestGameDir() + "\\movies\\";
  std::vector<std::string> files;
  auto add = [&](const char* name) {
    const std::string host = recomp::HostPath(dir + name);
    struct stat st;
    if (stat(host.c_str(), &st) != 0 || !S_ISREG(st.st_mode)) return false;
    files.push_back(host);
    return true;
  };
  add("Logo.mpg");
  auto titles = [&](const char* tail) {
    const size_t n = std::strlen(tail);
    bool found = false;
    if (DIR* d = opendir(recomp::HostPath(dir).c_str())) {
      while (dirent* e = readdir(d)) {
        const size_t len = std::strlen(e->d_name);
        if (len > n && strcasecmp(e->d_name + len - n, tail) == 0 && add(e->d_name)) {
          found = true;
          break;
        }
      }
      closedir(d);
    }
    return found;
  };
  const uint32_t language = Rd32(kTitleLanguage);
  if (!((language == 7 || language == 12) && titles("titlesger.mpg"))) titles("titles.mpg");
  if (files.empty()) {
    std::fprintf(stderr, "intro: no movies in the game's folder\n");
    return;
  }
  struct TestKey {
    double at = 0;
    bool escape = false;
  };
  std::vector<TestKey> tests;
  if (const char* e = std::getenv("SA_TEST_SKIP_INTRO_AT")) {
    for (const char* p = e; *p;) {
      const char* end = std::strchr(p, ',');
      const std::string one(p, end ? size_t(end - p) : std::strlen(p));
      tests.push_back({std::atof(one.c_str()), one.find("esc") != std::string::npos});
      if (!end) break;
      p = end + 1;
    }
  }
  av_log_set_level(AV_LOG_ERROR);
  recomp::hle::XInputPads();
  g_skip = kPlaying;
  g_away = false;
  SDL_AddEventWatch(WatchInput, nullptr);
  const Clock::time_point began = Clock::now();
  const bool drawn = recomp::d3d9::DrawOwnFrames([&](gfx::Device& dev, int bw, int bh) {
    const Label label = MakeLabel("Press any key to skip", std::max(12, int(std::lround(bh * 0.02))));
    for (size_t i = 0; i < files.size(); i++) {
      if (g_skip.load() == kAll) break;
      g_skip = kPlaying;
      const TestKey test = tests.size() == 1 ? tests[0] : i < tests.size() ? tests[i] : TestKey{};
      Play(dev, bw, bh, files[i], label, test.at, test.escape);
    }
    dev.Clear(0, nullptr, 1, 0xFF000000u, 1.0f, 0);
    recomp::hle::PresentFrame(dev, bw, bh);
  });
  SDL_RemoveEventWatch(WatchInput, nullptr);
  if (!drawn) {
    std::fprintf(stderr, "intro: no Direct3D device to show it on\n");
    return;
  }
  IntroSeen();
  WrF(kSplashShownAt, RdF(kSplashShownAt) + float(Seconds(Clock::now() - began)));
}

}
