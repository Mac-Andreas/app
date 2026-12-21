#import <Accelerate/Accelerate.h>
#import <AppKit/AppKit.h>
#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <VideoToolbox/VideoToolbox.h>

#include <sys/clonefile.h>

#include "bc7enc.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace {

using Bytes = std::vector<uint8_t>;

constexpr uint32_t kDxt1 = 0x31545844, kDxt3 = 0x33545844, kDxt5 = 0x35545844;

[[noreturn]] void Die(const std::string& why) {
  std::fprintf(stderr, "hdart: %s\n", why.c_str());
  std::exit(1);
}

Bytes ReadFile(const std::string& path) {
  FILE* f = std::fopen(path.c_str(), "rb");
  if (!f) Die("can't read " + path);
  std::fseek(f, 0, SEEK_END);
  Bytes b(size_t(std::ftell(f)));
  std::fseek(f, 0, SEEK_SET);
  if (!b.empty() && std::fread(b.data(), 1, b.size(), f) != b.size()) Die("can't read " + path);
  std::fclose(f);
  return b;
}

void WriteFile(const std::string& path, const Bytes& b) {
  const std::string tmp = path + ".part";
  FILE* f = std::fopen(tmp.c_str(), "wb");
  if (!f || std::fwrite(b.data(), 1, b.size(), f) != b.size()) Die("can't write " + path);
  std::fclose(f);
  std::rename(tmp.c_str(), path.c_str());
}

uint32_t U32(const uint8_t* p) { uint32_t v; std::memcpy(&v, p, 4); return v; }
uint16_t U16(const uint8_t* p) { uint16_t v; std::memcpy(&v, p, 2); return v; }
void Put32(Bytes& b, uint32_t v) { b.insert(b.end(), reinterpret_cast<uint8_t*>(&v), reinterpret_cast<uint8_t*>(&v) + 4); }

struct Image {
  int w = 0, h = 0;
  Bytes rgba;
  bool HasAlpha() const {
    for (size_t i = 3; i < rgba.size(); i += 4)
      if (rgba[i] != 255) return true;
    return false;
  }
};

Image Resize(const Image& in, int w, int h) {
  Image out;
  out.w = w;
  out.h = h;
  out.rgba.assign(size_t(w) * h * 4, 0);
  vImage_Buffer s{const_cast<uint8_t*>(in.rgba.data()), vImagePixelCount(in.h), vImagePixelCount(in.w), size_t(in.w) * 4};
  vImage_Buffer d{out.rgba.data(), vImagePixelCount(h), vImagePixelCount(w), size_t(w) * 4};
  vImageScale_ARGB8888(&s, &d, nullptr, kvImageHighQualityResampling | kvImageEdgeExtend);
  return out;
}

CGImageRef ToCG(const Image& im) {
  Bytes pm(im.rgba);
  for (size_t i = 0; i < pm.size(); i += 4)
    for (int k = 0; k < 3; k++) pm[i + k] = uint8_t(pm[i + k] * pm[i + 3] / 255);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(pm.data(), im.w, im.h, 8, size_t(im.w) * 4, cs,
                                           uint32_t(kCGImageAlphaPremultipliedLast) | uint32_t(kCGBitmapByteOrderDefault));
  CGImageRef cg = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  CGColorSpaceRelease(cs);
  return cg;
}

bool SavePng(const std::string& path, CGImageRef cg) {
  NSURL* url = [NSURL fileURLWithPath:@(path.c_str())];
  CGImageDestinationRef dst =
      CGImageDestinationCreateWithURL((__bridge CFURLRef)url, (__bridge CFStringRef)UTTypePNG.identifier, 1, nullptr);
  if (!dst) return false;
  CGImageDestinationAddImage(dst, cg, nullptr);
  const bool ok = CGImageDestinationFinalize(dst);
  CFRelease(dst);
  return ok;
}

bool SavePng(const std::string& path, const Image& im) {
  CGImageRef cg = ToCG(im);
  const bool ok = SavePng(path, cg);
  CGImageRelease(cg);
  return ok;
}

bool LoadPng(const std::string& path, Image* im) {
  NSURL* url = [NSURL fileURLWithPath:@(path.c_str())];
  CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
  if (!src) return false;
  CGImageRef cg = CGImageSourceCreateImageAtIndex(src, 0, nullptr);
  CFRelease(src);
  if (!cg) return false;
  im->w = int(CGImageGetWidth(cg));
  im->h = int(CGImageGetHeight(cg));
  im->rgba.assign(size_t(im->w) * im->h * 4, 0);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(im->rgba.data(), im->w, im->h, 8, size_t(im->w) * 4, cs,
                                           uint32_t(kCGImageAlphaPremultipliedLast) | uint32_t(kCGBitmapByteOrderDefault));
  CGContextSetBlendMode(ctx, kCGBlendModeCopy);
  CGContextDrawImage(ctx, CGRectMake(0, 0, im->w, im->h), cg);
  CGContextRelease(ctx);
  CGColorSpaceRelease(cs);
  CGImageRelease(cg);
  for (size_t i = 0; i < im->rgba.size(); i += 4) {
    const int a = im->rgba[i + 3];
    if (a && a < 255)
      for (int k = 0; k < 3; k++) im->rgba[i + k] = uint8_t(std::min(255, im->rgba[i + k] * 255 / a));
  }
  return true;
}

std::string g_cache;

uint64_t Hash(const Image& im, int ow, int oh) {
  uint64_t h = 1469598103934665603ull;
  auto mix = [&](const void* p, size_t n) {
    for (size_t i = 0; i < n; i++) h = (h ^ static_cast<const uint8_t*>(p)[i]) * 1099511628211ull;
  };
  const int dims[5] = {im.w, im.h, ow, oh, 2};
  mix(dims, sizeof dims);
  mix(im.rgba.data(), im.rgba.size());
  return h;
}

#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
#define HDART_SUPER_RESOLUTION 1
class API_AVAILABLE(macos(26.0)) Scaler {
 public:
  bool Run(const Image& in, Image* out) {
    if (!VTSuperResolutionScalerConfiguration.isSupported || in.w < 64 || in.h < 64 || in.w > 1920 || in.h > 1920)
      return false;
    Session* s = Get(in.w, in.h);
    if (!s) return false;
    out->w = in.w * 4;
    out->h = in.h * 4;
    out->rgba.assign(size_t(out->w) * out->h * 4, 255);
    if (!Pass(*s, in, -1, out)) return false;
    return !in.HasAlpha() || Pass(*s, in, 3, out);
  }

 private:
  struct Session {
    VTSuperResolutionScalerConfiguration* config = nil;
    VTFrameProcessor* processor = nil;
  };
  std::map<std::pair<int, int>, std::unique_ptr<Session>> sessions_;
  bool download_failed_ = false;

  Session* Get(int w, int h) {
    auto& slot = sessions_[{w, h}];
    if (slot) return slot->processor ? slot.get() : nullptr;
    slot = std::make_unique<Session>();
    auto* c = [[VTSuperResolutionScalerConfiguration alloc]
           initWithFrameWidth:w
                  frameHeight:h
                  scaleFactor:4
                    inputType:VTSuperResolutionScalerConfigurationInputTypeImage
           usePrecomputedFlow:NO
        qualityPrioritization:VTSuperResolutionScalerConfigurationQualityPrioritizationNormal
                     revision:VTSuperResolutionScalerConfiguration.defaultRevision];
    if (!c) return nullptr;
    for (int attempt = 0; c.configurationModelStatus != VTSuperResolutionScalerConfigurationModelStatusReady; attempt++) {
      if (download_failed_ || attempt == 3) return nullptr;
      std::fprintf(stderr, "hdart: macOS is downloading its super-resolution model...\n");
      dispatch_semaphore_t done = dispatch_semaphore_create(0);
      __block NSError* failed = nil;
      [c downloadConfigurationModelWithCompletionHandler:^(NSError* e) {
        failed = e;
        dispatch_semaphore_signal(done);
      }];
      dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
      if (failed) std::fprintf(stderr, "hdart: the download failed (%s)\n", failed.localizedDescription.UTF8String);
      if (failed && attempt == 2) download_failed_ = true;
    }
    VTFrameProcessor* p = [VTFrameProcessor new];
    NSError* err = nil;
    if (![p startSessionWithConfiguration:c error:&err]) return nullptr;
    slot->config = c;
    slot->processor = p;
    return slot.get();
  }

  static CVPixelBufferRef Buffer(NSDictionary* attrs, int w, int h) {
    NSMutableDictionary* a = [attrs mutableCopy];
    a[(id)kCVPixelBufferWidthKey] = @(w);
    a[(id)kCVPixelBufferHeightKey] = @(h);
    if (!a[(id)kCVPixelBufferIOSurfacePropertiesKey]) a[(id)kCVPixelBufferIOSurfacePropertiesKey] = @{};
    CVPixelBufferRef pb = nullptr;
    CVPixelBufferCreate(nullptr, w, h, kCVPixelFormatType_64RGBAHalf, (__bridge CFDictionaryRef)a, &pb);
    return pb;
  }

  static bool Pass(Session& s, const Image& in, int channel, Image* out) {
    CVPixelBufferRef sb = Buffer(s.config.sourcePixelBufferAttributes, in.w, in.h);
    CVPixelBufferRef db = Buffer(s.config.destinationPixelBufferAttributes, out->w, out->h);
    bool ok = sb && db;
    if (ok) {
      CVPixelBufferLockBaseAddress(sb, 0);
      auto* base = static_cast<uint8_t*>(CVPixelBufferGetBaseAddress(sb));
      const size_t pitch = CVPixelBufferGetBytesPerRow(sb);
      for (int y = 0; y < in.h; y++) {
        auto* row = reinterpret_cast<__fp16*>(base + pitch * y);
        for (int x = 0; x < in.w; x++) {
          const uint8_t* q = &in.rgba[(size_t(y) * in.w + x) * 4];
          for (int k = 0; k < 3; k++) row[x * 4 + k] = __fp16(float(channel < 0 ? q[k] : q[channel]) / 255.0f);
          row[x * 4 + 3] = __fp16(1.0f);
        }
      }
      CVPixelBufferUnlockBaseAddress(sb, 0);
      VTFrameProcessorFrame* sf = [[VTFrameProcessorFrame alloc] initWithBuffer:sb presentationTimeStamp:CMTimeMake(0, 1)];
      VTFrameProcessorFrame* df = [[VTFrameProcessorFrame alloc] initWithBuffer:db presentationTimeStamp:CMTimeMake(0, 1)];
      auto* params = [[VTSuperResolutionScalerParameters alloc]
          initWithSourceFrame:sf
                previousFrame:nil
          previousOutputFrame:nil
                  opticalFlow:nil
               submissionMode:VTSuperResolutionScalerParametersSubmissionModeRandom
             destinationFrame:df];
      NSError* err = nil;
      ok = params && [s.processor processWithParameters:params error:&err];
    }
    if (ok) {
      CVPixelBufferLockBaseAddress(db, kCVPixelBufferLock_ReadOnly);
      auto* base = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddress(db));
      const size_t pitch = CVPixelBufferGetBytesPerRow(db);
      for (int y = 0; y < out->h; y++) {
        auto* row = reinterpret_cast<const __fp16*>(base + pitch * y);
        for (int x = 0; x < out->w; x++) {
          uint8_t* q = &out->rgba[(size_t(y) * out->w + x) * 4];
          auto conv = [](float f) { return uint8_t(std::clamp(f, 0.0f, 1.0f) * 255.0f + 0.5f); };
          if (channel < 0)
            for (int k = 0; k < 3; k++) q[k] = conv(float(row[x * 4 + k]));
          else
            q[channel] = conv(float(row[x * 4]));
        }
      }
      CVPixelBufferUnlockBaseAddress(db, kCVPixelBufferLock_ReadOnly);
    }
    if (sb) CVPixelBufferRelease(sb);
    if (db) CVPixelBufferRelease(db);
    return ok;
  }
};

#endif

int g_sr = 0, g_lanczos = 0, g_cached = 0;

Image Upscale(const Image& in, int ow, int oh) {
  const uint64_t key = Hash(in, ow, oh);
  char name[32];
  std::snprintf(name, sizeof name, "/%016llx.png", (unsigned long long)key);
  Image out;
  if (!g_cache.empty() && LoadPng(g_cache + name, &out) && out.w == ow && out.h == oh) {
    g_cached++;
    return out;
  }
  Image big;
  bool sr = false;
#ifdef HDART_SUPER_RESOLUTION
  if (@available(macOS 26.0, *)) {
    static Scaler* scaler = new Scaler;
    sr = scaler->Run(in, &big);
  }
#endif
  if (sr) g_sr++; else g_lanczos++;
  if (!sr) big = in;
  out = (big.w == ow && big.h == oh) ? big : Resize(big, ow, oh);
  if (!g_cache.empty()) SavePng(g_cache + name, out);
  return out;
}

void Rgb565(uint16_t c, int* r, int* g, int* b) {
  *r = ((c >> 11) & 31) * 255 / 31;
  *g = ((c >> 5) & 63) * 255 / 63;
  *b = (c & 31) * 255 / 31;
}

uint16_t To565(float r, float g, float b) {
  auto q = [](float v, int max) { return int(std::lround(std::clamp(v, 0.0f, 255.0f) * max / 255.0f)); };
  return uint16_t(q(r, 31) << 11 | q(g, 63) << 5 | q(b, 31));
}

void DecodeColorBlock(const uint8_t* b, bool dxt1, uint8_t out[16][4]) {
  const uint16_t c0 = U16(b), c1 = U16(b + 2);
  const uint32_t idx = U32(b + 4);
  int p[4][4];
  Rgb565(c0, &p[0][0], &p[0][1], &p[0][2]);
  Rgb565(c1, &p[1][0], &p[1][1], &p[1][2]);
  p[0][3] = p[1][3] = p[2][3] = p[3][3] = 255;
  for (int k = 0; k < 3; k++) {
    if (c0 > c1 || !dxt1) {
      p[2][k] = (2 * p[0][k] + p[1][k]) / 3;
      p[3][k] = (p[0][k] + 2 * p[1][k]) / 3;
    } else {
      p[2][k] = (p[0][k] + p[1][k]) / 2;
      p[3][k] = 0;
    }
  }
  if (dxt1 && c0 <= c1) p[3][3] = 0;
  for (int i = 0; i < 16; i++)
    for (int k = 0; k < 4; k++) out[i][k] = uint8_t(p[(idx >> (2 * i)) & 3][k]);
}

Image DecodeDxt(const uint8_t* data, int w, int h, int kind) {
  Image im;
  im.w = w;
  im.h = h;
  im.rgba.assign(size_t(w) * h * 4, 255);
  const int bs = kind == 1 ? 8 : 16;
  const uint8_t* b = data;
  for (int by = 0; by < h; by += 4)
    for (int bx = 0; bx < w; bx += 4, b += bs) {
      uint8_t px[16][4];
      DecodeColorBlock(b + (kind == 1 ? 0 : 8), kind == 1, px);
      if (kind == 3) {
        for (int i = 0; i < 16; i++) px[i][3] = uint8_t(((b[i / 2] >> (4 * (i & 1))) & 15) * 17);
      } else if (kind == 5) {
        const int a0 = b[0], a1 = b[1];
        int pal[8] = {a0, a1};
        for (int i = 0; i < 6; i++)
          pal[2 + i] = a0 > a1 ? ((6 - i) * a0 + (i + 1) * a1) / 7 : i < 4 ? ((4 - i) * a0 + (i + 1) * a1) / 5 : i == 4 ? 0 : 255;
        uint64_t bits = 0;
        for (int i = 0; i < 6; i++) bits |= uint64_t(b[2 + i]) << (8 * i);
        for (int i = 0; i < 16; i++) px[i][3] = uint8_t(pal[(bits >> (3 * i)) & 7]);
      }
      for (int i = 0; i < 16; i++) {
        const int x = bx + i % 4, y = by + i / 4;
        if (x < w && y < h) std::memcpy(&im.rgba[(size_t(y) * w + x) * 4], px[i], 4);
      }
    }
  return im;
}

void EncodeColorBlock(const uint8_t px[16][4], bool dxt1, uint8_t* out) {
  bool punch = false;
  int n = 0;
  float mean[3] = {0, 0, 0};
  for (int i = 0; i < 16; i++) {
    if (dxt1 && px[i][3] < 128) { punch = true; continue; }
    for (int k = 0; k < 3; k++) mean[k] += px[i][k];
    n++;
  }
  if (n == 0) {
    const uint16_t z = 0;
    std::memcpy(out, &z, 2);
    std::memcpy(out + 2, &z, 2);
    const uint32_t all3 = 0xFFFFFFFFu;
    std::memcpy(out + 4, &all3, 4);
    return;
  }
  for (float& m : mean) m /= float(n);
  float cov[6] = {0, 0, 0, 0, 0, 0};
  for (int i = 0; i < 16; i++) {
    if (dxt1 && px[i][3] < 128) continue;
    const float d[3] = {px[i][0] - mean[0], px[i][1] - mean[1], px[i][2] - mean[2]};
    cov[0] += d[0] * d[0]; cov[1] += d[0] * d[1]; cov[2] += d[0] * d[2];
    cov[3] += d[1] * d[1]; cov[4] += d[1] * d[2]; cov[5] += d[2] * d[2];
  }
  float axis[3] = {1, 1, 1};
  for (int it = 0; it < 8; it++) {
    const float v[3] = {cov[0] * axis[0] + cov[1] * axis[1] + cov[2] * axis[2],
                        cov[1] * axis[0] + cov[3] * axis[1] + cov[4] * axis[2],
                        cov[2] * axis[0] + cov[4] * axis[1] + cov[5] * axis[2]};
    const float len = std::sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    if (len < 1e-6f) break;
    for (int k = 0; k < 3; k++) axis[k] = v[k] / len;
  }
  float tmin = 1e9f, tmax = -1e9f;
  for (int i = 0; i < 16; i++) {
    if (dxt1 && px[i][3] < 128) continue;
    const float t = (px[i][0] - mean[0]) * axis[0] + (px[i][1] - mean[1]) * axis[1] + (px[i][2] - mean[2]) * axis[2];
    tmin = std::min(tmin, t);
    tmax = std::max(tmax, t);
  }
  float e0[3], e1[3];
  for (int k = 0; k < 3; k++) {
    e0[k] = mean[k] + axis[k] * tmax;
    e1[k] = mean[k] + axis[k] * tmin;
  }
  const int colors = punch ? 3 : 4;
  auto palette = [&](uint16_t c0, uint16_t c1, int pal[4][3]) {
    Rgb565(c0, &pal[0][0], &pal[0][1], &pal[0][2]);
    Rgb565(c1, &pal[1][0], &pal[1][1], &pal[1][2]);
    for (int k = 0; k < 3; k++) {
      if (colors == 4) {
        pal[2][k] = (2 * pal[0][k] + pal[1][k]) / 3;
        pal[3][k] = (pal[0][k] + 2 * pal[1][k]) / 3;
      } else {
        pal[2][k] = (pal[0][k] + pal[1][k]) / 2;
        pal[3][k] = 0;
      }
    }
  };
  auto fit = [&](uint16_t c0, uint16_t c1, uint32_t* idx) {
    int pal[4][3];
    palette(c0, c1, pal);
    long err = 0;
    *idx = 0;
    for (int i = 0; i < 16; i++) {
      int best = 0;
      long bd = -1;
      if (punch && px[i][3] < 128) {
        best = 3;
      } else {
        for (int j = 0; j < colors; j++) {
          long d = 0;
          for (int k = 0; k < 3; k++) d += long(px[i][k] - pal[j][k]) * (px[i][k] - pal[j][k]);
          if (bd < 0 || d < bd) { bd = d; best = j; }
        }
        err += bd;
      }
      *idx |= uint32_t(best) << (2 * i);
    }
    return err;
  };
  auto order = [&](uint16_t* c0, uint16_t* c1) {
    if (!dxt1) return;
    if ((colors == 4 && *c0 < *c1) || (colors == 3 && *c0 > *c1)) std::swap(*c0, *c1);
  };
  uint16_t c0 = To565(e0[0], e0[1], e0[2]), c1 = To565(e1[0], e1[1], e1[2]);
  order(&c0, &c1);
  if (dxt1 && colors == 4 && c0 == c1) {
    const uint32_t z = 0;
    std::memcpy(out, &c0, 2);
    std::memcpy(out + 2, &c1, 2);
    std::memcpy(out + 4, &z, 4);
    return;
  }
  uint32_t idx;
  long err = fit(c0, c1, &idx);
  {
    static const float kW4[4] = {1, 0, 2.0f / 3, 1.0f / 3}, kW3[4] = {1, 0, 0.5f, 0};
    const float* wt = colors == 4 ? kW4 : kW3;
    float aa = 0, bb = 0, ab = 0, ax[3] = {0, 0, 0}, bx[3] = {0, 0, 0};
    for (int i = 0; i < 16; i++) {
      const int j = (idx >> (2 * i)) & 3;
      if (punch && j == 3) continue;
      const float a = wt[j], b = 1 - a;
      aa += a * a; bb += b * b; ab += a * b;
      for (int k = 0; k < 3; k++) { ax[k] += a * px[i][k]; bx[k] += b * px[i][k]; }
    }
    const float det = aa * bb - ab * ab;
    if (std::fabs(det) > 1e-6f) {
      float n0[3], n1[3];
      for (int k = 0; k < 3; k++) {
        n0[k] = (ax[k] * bb - bx[k] * ab) / det;
        n1[k] = (bx[k] * aa - ax[k] * ab) / det;
      }
      uint16_t d0 = To565(n0[0], n0[1], n0[2]), d1 = To565(n1[0], n1[1], n1[2]);
      order(&d0, &d1);
      if (!(dxt1 && colors == 4 && d0 == d1)) {
        uint32_t idx2;
        const long err2 = fit(d0, d1, &idx2);
        if (err2 < err) { c0 = d0; c1 = d1; idx = idx2; err = err2; }
      }
    }
  }
  std::memcpy(out, &c0, 2);
  std::memcpy(out + 2, &c1, 2);
  std::memcpy(out + 4, &idx, 4);
}

void EncodeAlphaBlock(const uint8_t px[16][4], uint8_t* out) {
  int a0 = 0, a1 = 255;
  for (int i = 0; i < 16; i++) {
    a0 = std::max(a0, int(px[i][3]));
    a1 = std::min(a1, int(px[i][3]));
  }
  int pal[8] = {a0, a1};
  for (int i = 0; i < 6; i++) pal[2 + i] = ((6 - i) * a0 + (i + 1) * a1) / 7;
  uint64_t bits = 0;
  for (int i = 0; i < 16; i++) {
    int best = 0, bd = 1 << 30;
    for (int j = 0; j < (a0 > a1 ? 8 : 1); j++) {
      const int d = std::abs(px[i][3] - pal[j]);
      if (d < bd) { bd = d; best = j; }
    }
    bits |= uint64_t(best) << (3 * i);
  }
  out[0] = uint8_t(a0);
  out[1] = uint8_t(a1);
  for (int i = 0; i < 6; i++) out[2 + i] = uint8_t(bits >> (8 * i));
}

Bytes EncodeDxt(const Image& im, int kind) {
  Bytes out;
  const int bs = kind == 1 ? 8 : 16;
  out.reserve(size_t((im.w + 3) / 4) * ((im.h + 3) / 4) * bs);
  for (int by = 0; by < im.h; by += 4)
    for (int bx = 0; bx < im.w; bx += 4) {
      uint8_t px[16][4];
      for (int i = 0; i < 16; i++) {
        const int x = std::min(bx + i % 4, im.w - 1), y = std::min(by + i / 4, im.h - 1);
        std::memcpy(px[i], &im.rgba[(size_t(y) * im.w + x) * 4], 4);
      }
      uint8_t blk[16];
      if (kind == 5) {
        EncodeAlphaBlock(px, blk);
        EncodeColorBlock(px, false, blk + 8);
      } else {
        EncodeColorBlock(px, true, blk);
      }
      out.insert(out.end(), blk, blk + bs);
    }
  return out;
}

struct Texture {
  uint32_t ver = 0;
  Bytes header;
  Bytes palette;
  std::vector<Bytes> levels;
  Bytes rest;
  Bytes orig;
  uint32_t struct_ver = 0;
  bool changed = false;
  std::string Name() const { return std::string(reinterpret_cast<const char*>(&header[8]), strnlen(reinterpret_cast<const char*>(&header[8]), 32)); }
  uint32_t RasterFormat() const { return U32(&header[72]); }
  uint32_t D3dFormat() const { return U32(&header[76]); }
  int W() const { return U16(&header[80]); }
  int H() const { return U16(&header[82]); }
  int Depth() const { return header[84]; }
};

struct Txd {
  uint32_t ver = 0, struct_ver = 0;
  uint16_t device = 0;
  std::vector<Texture> textures;
  Bytes tail;
};

Txd ParseTxd(const Bytes& d, bool* ok = nullptr) {
  Txd t;
  auto bad = [&](const char* why) {
    if (!ok) Die(why);
    *ok = false;
    return t;
  };
  if (ok) *ok = true;
  if (d.size() < 12 || U32(&d[0]) != 0x16) return bad("not a texture dictionary");
  t.ver = U32(&d[8]);
  const size_t end = std::min(d.size(), size_t(12) + U32(&d[4]));
  size_t o = 12;
  while (o + 12 <= end) {
    const uint32_t type = U32(&d[o]), size = U32(&d[o + 4]), ver = U32(&d[o + 8]);
    const size_t body = o + 12, next = body + size;
    if (next > end) return bad("a truncated texture dictionary");
    if (type == 1) {
      if (size < 4) return bad("a truncated texture dictionary");
      t.struct_ver = ver;
      t.device = U16(&d[body + 2]);
    } else if (type == 0x15) {
      Texture x;
      x.ver = ver;
      x.orig.assign(&d[o], &d[o] + 12 + size);
      if (size >= 16 && U32(&d[body]) == 1 && U32(&d[body + 12]) != 9) {
        t.textures.push_back(std::move(x));
        o = next;
        continue;
      }
      size_t p = body;
      while (p + 12 <= next) {
        const uint32_t ct = U32(&d[p]), cs = U32(&d[p + 4]), cv = U32(&d[p + 8]);
        if (p + 12 + cs > next) return bad("a truncated texture");
        if (ct == 1 && x.header.empty()) {
          if (cs < 88) return bad("a truncated texture");
          x.struct_ver = cv;
          const uint8_t* s = &d[p + 12];
          x.header.assign(s, s + 88);
          size_t q = 88;
          const uint32_t rf = x.RasterFormat();
          const size_t pal = rf & 0x2000 ? 1024 : rf & 0x4000 ? 64 : 0;
          if (q + pal > cs) return bad("a truncated texture");
          x.palette.assign(s + q, s + q + pal);
          q += pal;
          for (int l = 0; l < x.header[85]; l++) {
            if (q + 4 > cs || q + 4 + U32(s + q) > cs) return bad("a truncated texture");
            const uint32_t ls = U32(s + q);
            x.levels.emplace_back(s + q + 4, s + q + 4 + ls);
            q += 4 + ls;
          }
        } else {
          x.rest.insert(x.rest.end(), &d[p], &d[p] + 12 + cs);
        }
        p += 12 + cs;
      }
      t.textures.push_back(std::move(x));
    } else {
      t.tail.insert(t.tail.end(), &d[o], &d[o] + 12 + size);
    }
    o = next;
  }
  return t;
}

void PutChunk(Bytes& out, uint32_t type, uint32_t ver, const Bytes& body) {
  Put32(out, type);
  Put32(out, uint32_t(body.size()));
  Put32(out, ver);
  out.insert(out.end(), body.begin(), body.end());
}

Bytes WriteTxd(const Txd& t) {
  Bytes body;
  Bytes st;
  const uint16_t count = uint16_t(t.textures.size());
  st.insert(st.end(), reinterpret_cast<const uint8_t*>(&count), reinterpret_cast<const uint8_t*>(&count) + 2);
  st.insert(st.end(), reinterpret_cast<const uint8_t*>(&t.device), reinterpret_cast<const uint8_t*>(&t.device) + 2);
  PutChunk(body, 1, t.struct_ver, st);
  for (const Texture& x : t.textures) {
    if (!x.changed) {
      body.insert(body.end(), x.orig.begin(), x.orig.end());
      continue;
    }
    Bytes s(x.header);
    s.insert(s.end(), x.palette.begin(), x.palette.end());
    for (const Bytes& l : x.levels) {
      Put32(s, uint32_t(l.size()));
      s.insert(s.end(), l.begin(), l.end());
    }
    Bytes native;
    PutChunk(native, 1, x.struct_ver, s);
    native.insert(native.end(), x.rest.begin(), x.rest.end());
    PutChunk(body, 0x15, x.ver, native);
  }
  body.insert(body.end(), t.tail.begin(), t.tail.end());
  Bytes out;
  PutChunk(out, 0x16, t.ver, body);
  return out;
}

Image Decode(const Texture& x) {
  if (x.header.empty()) return Image();
  const int w = x.W(), h = x.H();
  const uint32_t f = x.D3dFormat();
  const Bytes& p = x.levels.empty() ? Bytes() : x.levels[0];
  Image im;
  if (f == kDxt1 || f == kDxt3 || f == kDxt5) {
    const int kind = f == kDxt1 ? 1 : f == kDxt3 ? 3 : 5;
    if (p.size() < size_t((w + 3) / 4) * ((h + 3) / 4) * (kind == 1 ? 8 : 16)) return im;
    return DecodeDxt(p.data(), w, h, kind);
  }
  im.w = w;
  im.h = h;
  im.rgba.assign(size_t(w) * h * 4, 255);
  if (!x.palette.empty() && x.Depth() == 8 && p.size() >= size_t(w) * h) {
    for (size_t i = 0; i < size_t(w) * h; i++) std::memcpy(&im.rgba[i * 4], &x.palette[p[i] * 4], 4);
    return im;
  }
  if (x.Depth() == 32 && p.size() >= size_t(w) * h * 4 && (f == 21 || f == 22)) {
    for (size_t i = 0; i < size_t(w) * h; i++) {
      im.rgba[i * 4] = p[i * 4 + 2];
      im.rgba[i * 4 + 1] = p[i * 4 + 1];
      im.rgba[i * 4 + 2] = p[i * 4];
      im.rgba[i * 4 + 3] = f == 22 ? 255 : p[i * 4 + 3];
    }
    return im;
  }
  return Image();
}

bool MakeHd(Texture& x, int max, float scale = 4.0f) {
  Image src = Decode(x);
  if (src.rgba.empty()) return false;
  const float f = std::min(scale, float(max) / float(std::max(src.w, src.h)));
  if (f <= 1.0f) return false;
  int ow = std::max(4, int(std::lround(src.w * f))), oh = std::max(4, int(std::lround(src.h * f)));
  ow = (ow + 3) & ~3;
  oh = (oh + 3) & ~3;
  const Image big = Upscale(src, ow, oh);
  const uint32_t fmt = x.D3dFormat();
  bool cutout = false, smooth = false;
  for (size_t i = 3; i < src.rgba.size(); i += 4) {
    if (src.rgba[i] == 0) cutout = true;
    else if (src.rgba[i] != 255) smooth = true;
  }
  const int kind = (fmt == kDxt1 || !smooth) ? 1 : 5;
  const bool alpha = kind == 5 || cutout;
  const int src_levels = std::max<int>(1, x.header[85]);
  int levels = 1;
  if (src_levels > 1)
    for (int s = std::max(ow, oh); s > 1 && levels < src_levels + 2; s >>= 1) levels++;
  std::vector<Bytes> out;
  Image lv = big;
  for (int l = 0; l < levels; l++) {
    if (l) lv = Resize(lv, std::max(1, lv.w / 2), std::max(1, lv.h / 2));
    Image pad = lv;
    if (lv.w < 4 || lv.h < 4) pad = Resize(lv, std::max(4, lv.w), std::max(4, lv.h));
    out.push_back(EncodeDxt(pad, kind));
  }
  const uint32_t d3d = kind == 1 ? kDxt1 : kDxt5;
  uint32_t rf = x.RasterFormat() & ~0x6F00u;
  rf |= kind == 5 ? 0x0300 : alpha ? 0x0100 : 0x0200;
  std::memcpy(&x.header[72], &rf, 4);
  std::memcpy(&x.header[76], &d3d, 4);
  const uint16_t w16 = uint16_t(ow), h16 = uint16_t(oh);
  std::memcpy(&x.header[80], &w16, 2);
  std::memcpy(&x.header[82], &h16, 2);
  x.header[84] = 16;
  x.header[85] = uint8_t(levels);
  x.header[87] = uint8_t((x.header[87] & ~0x09) | (alpha ? 1 : 0) | 8);
  x.palette.clear();
  x.levels = std::move(out);
  x.changed = true;
  return true;
}

Bytes HdTxd(const Bytes& in, int max, int* made, float scale = 4.0f) {
  Txd t = ParseTxd(in);
  for (Texture& x : t.textures)
    if (MakeHd(x, max, scale)) (*made)++;
  return WriteTxd(t);
}

void HdImg(const std::string& in, const std::string& out, const std::string& prefix, int max, float rest_scale = 0,
           int rest_max = 0) {
  const Bytes head = [&] {
    FILE* f = std::fopen(in.c_str(), "rb");
    if (!f) Die("can't read " + in);
    uint8_t h[8];
    if (std::fread(h, 1, 8, f) != 8 || std::memcmp(h, "VER2", 4)) Die(in + " isn't a version 2 IMG archive");
    Bytes dir(8 + size_t(U32(h + 4)) * 32);
    std::fseek(f, 0, SEEK_SET);
    if (std::fread(dir.data(), 1, dir.size(), f) != dir.size()) Die("can't read " + in);
    std::fclose(f);
    return dir;
  }();
  Bytes dir(head);
  const uint32_t n = U32(&dir[4]);
  std::remove(out.c_str());
  if (clonefile(in.c_str(), out.c_str(), 0) != 0) {
    std::fprintf(stderr, "hdart: copying %s (another volume: no clone)\n", in.c_str());
    if (![NSFileManager.defaultManager copyItemAtPath:@(in.c_str()) toPath:@(out.c_str()) error:nil]) Die("can't copy " + in);
  }
  FILE* src = std::fopen(in.c_str(), "rb");
  FILE* dst = std::fopen(out.c_str(), "r+b");
  if (!src || !dst) Die("can't open " + out);
  std::fseek(dst, 0, SEEK_END);
  long at = std::ftell(dst);
  int made = 0, files = 0;
  int total = 0, seen = 0;
  for (uint32_t i = 0; i < n; i++) {
    const uint8_t* e = &dir[8 + i * 32];
    std::string lower(reinterpret_cast<const char*>(e + 8), strnlen(reinterpret_cast<const char*>(e + 8), 24));
    for (char& c : lower) c = char(std::tolower(uint8_t(c)));
    if (lower.size() >= 4 && lower.substr(lower.size() - 4) == ".txd" && (lower.rfind(prefix, 0) == 0 || rest_scale > 1.0f))
      total++;
  }
  for (uint32_t i = 0; i < n; i++) {
    uint8_t* e = &dir[8 + i * 32];
    const std::string name(reinterpret_cast<char*>(e + 8), strnlen(reinterpret_cast<char*>(e + 8), 24));
    std::string lower(name);
    for (char& c : lower) c = char(std::tolower(uint8_t(c)));
    if (lower.size() < 4 || lower.substr(lower.size() - 4) != ".txd") continue;
    const bool ours = lower.rfind(prefix, 0) == 0;
    if (!ours && rest_scale <= 1.0f) continue;
    std::fprintf(stderr, "[%d/%d] files made HD: %s\n", ++seen, total, name.c_str());
    const uint32_t off = U32(e), sectors = U16(e + 4) ? U16(e + 4) : U16(e + 6);
    Bytes data(size_t(sectors) * 2048);
    std::fseek(src, long(off) * 2048, SEEK_SET);
    if (std::fread(data.data(), 1, data.size(), src) != data.size()) Die("can't read " + name);
    int m = 0;
    Bytes hd = ours ? HdTxd(data, max, &m) : HdTxd(data, rest_max, &m, rest_scale);
    if (!m) continue;
    made += m;
    ++files;
    hd.resize((hd.size() + 2047) & ~size_t(2047), 0);
    at = (at + 2047) & ~2047L;
    std::fseek(dst, at, SEEK_SET);
    std::fwrite(hd.data(), 1, hd.size(), dst);
    const uint32_t new_off = uint32_t(at / 2048);
    const uint16_t new_sec = uint16_t(hd.size() / 2048), zero = 0;
    std::memcpy(e, &new_off, 4);
    std::memcpy(e + 4, &new_sec, 2);
    std::memcpy(e + 6, &zero, 2);
    at += long(hd.size());
  }
  std::fseek(dst, 0, SEEK_SET);
  std::fwrite(dir.data(), 1, dir.size(), dst);
  std::fclose(dst);
  std::fclose(src);
  std::printf("%s: %d textures in %d files made HD\n", out.c_str(), made, files);
}

constexpr uint32_t kBc7 = 0x20374342;
constexpr uint32_t kA8R8G8B8 = 21, kX8R8G8B8 = 22;

uint64_t g_bc7_before = 0, g_bc7_after = 0;
int g_bc7_textures = 0;

const bc7enc_compress_block_params& Bc7Params() {
  static const bc7enc_compress_block_params p = [] {
    bc7enc_compress_block_init();
    bc7enc_compress_block_params q;
    bc7enc_compress_block_params_init(&q);
    q.m_uber_level = 1;
    return q;
  }();
  return p;
}

Bytes Bc7Level(const uint8_t* bgra, int w, int h, bool alpha) {
  const int bw = (w + 3) / 4, bh = (h + 3) / 4;
  Bytes out(size_t(bw) * bh * 16);
  uint8_t* dst = out.data();
  const bc7enc_compress_block_params* params = &Bc7Params();
  dispatch_apply(size_t(bh), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t by) {
    uint8_t px[16][4];
    for (int bx = 0; bx < bw; bx++) {
      for (int i = 0; i < 16; i++) {
        const int x = std::min(bx * 4 + i % 4, w - 1), y = std::min(int(by) * 4 + i / 4, h - 1);
        const uint8_t* t = bgra + (size_t(y) * w + x) * 4;
        px[i][0] = t[2];
        px[i][1] = t[1];
        px[i][2] = t[0];
        px[i][3] = alpha ? t[3] : 255;
      }
      bc7enc_compress_block(dst + (by * bw + bx) * 16, px, params);
    }
  });
  return out;
}

bool MakeBc7(Texture& x) {
  if (x.header.empty() || x.changed) return false;
  const uint32_t fmt = x.D3dFormat();
  const int w = x.W(), h = x.H(), n = x.header[85];
  if ((fmt != kA8R8G8B8 && fmt != kX8R8G8B8) || x.Depth() != 32 || !x.palette.empty() || (x.header[87] & 2) ||
      w < 4 || h < 4 || ((w | h) & 3) || n < 1 || int(x.levels.size()) != n)
    return false;
  for (int l = 0; l < n; l++)
    if (x.levels[l].size() < size_t(std::max(1, w >> l)) * size_t(std::max(1, h >> l)) * 4) return false;
  std::vector<Bytes> out;
  for (int l = 0; l < n; l++) {
    out.push_back(Bc7Level(x.levels[l].data(), std::max(1, w >> l), std::max(1, h >> l), fmt == kA8R8G8B8));
    g_bc7_before += x.levels[l].size();
    g_bc7_after += out.back().size();
  }
  std::memcpy(&x.header[76], &kBc7, 4);
  x.header[87] = uint8_t((x.header[87] & ~0x09) | (fmt == kA8R8G8B8 ? 1 : 0) | 8);
  x.levels = std::move(out);
  x.changed = true;
  g_bc7_textures++;
  return true;
}

Bytes Bc7Txd(const Bytes& in) {
  bool ok = false;
  Txd t = ParseTxd(in, &ok);
  if (!ok) return in;
  int made = 0;
  for (Texture& x : t.textures)
    if (MakeBc7(x)) made++;
  return made ? WriteTxd(t) : in;
}

void CloneFile(const std::string& in, const std::string& out) {
  std::remove(out.c_str());
  if (clonefile(in.c_str(), out.c_str(), 0) != 0 &&
      ![NSFileManager.defaultManager copyItemAtPath:@(in.c_str()) toPath:@(out.c_str()) error:nil])
    Die("can't copy " + in + " to " + out);
}

bool IsTxdName(std::string n) {
  for (char& c : n) c = char(std::tolower(uint8_t(c)));
  return n.size() > 4 && n.compare(n.size() - 4, 4, ".txd") == 0;
}

bool Bc7Img(const std::string& in, const std::string& out) {
  FILE* src = std::fopen(in.c_str(), "rb");
  if (!src) Die("can't read " + in);
  uint8_t h[8];
  if (std::fread(h, 1, 8, src) != 8 || std::memcmp(h, "VER2", 4)) Die(in + " isn't a version 2 IMG archive");
  const uint32_t n = U32(h + 4);
  Bytes dir(8 + size_t(n) * 32);
  std::fseek(src, 0, SEEK_SET);
  if (std::fread(dir.data(), 1, dir.size(), src) != dir.size()) Die("can't read " + in);
  const std::string part = out + ".part";
  FILE* dst = std::fopen(part.c_str(), "wb");
  if (!dst) Die("can't write " + out);
  const uint32_t first = uint32_t((dir.size() + 2047) / 2048);
  Bytes head(size_t(first) * 2048, 0);
  std::fwrite(head.data(), 1, head.size(), dst);
  uint32_t at = first;
  int changed = 0;
  for (uint32_t i = 0; i < n; i++) {
    uint8_t* e = &dir[8 + i * 32];
    const uint32_t off = U32(e), sectors = U16(e + 4) ? U16(e + 4) : U16(e + 6);
    Bytes data(size_t(sectors) * 2048, 0);
    std::fseek(src, long(off) * 2048, SEEK_SET);
    if (std::fread(data.data(), 1, data.size(), src) != data.size()) Die("can't read entry " + std::to_string(i) + " of " + in);
    if (IsTxdName(std::string(reinterpret_cast<char*>(e + 8), strnlen(reinterpret_cast<char*>(e + 8), 24)))) {
      Bytes bc7 = Bc7Txd(data);
      if (bc7 != data) {
        bc7.resize((bc7.size() + 2047) & ~size_t(2047), 0);
        data = std::move(bc7);
        const uint16_t sec = uint16_t(data.size() / 2048), zero = 0;
        std::memcpy(e + 4, &sec, 2);
        std::memcpy(e + 6, &zero, 2);
        changed++;
      }
    }
    std::memcpy(e, &at, 4);
    std::fwrite(data.data(), 1, data.size(), dst);
    at += uint32_t(data.size() / 2048);
  }
  std::fclose(src);
  std::fseek(dst, 0, SEEK_SET);
  std::fwrite(dir.data(), 1, dir.size(), dst);
  const bool ok = std::fclose(dst) == 0;
  if (!ok) Die("can't write " + out);
  if (!changed) {
    std::remove(part.c_str());
    return false;
  }
  std::rename(part.c_str(), out.c_str());
  return true;
}

void Bc7File(const std::string& in, const std::string& out) {
  if (IsTxdName(in)) {
    const Bytes d = ReadFile(in);
    const Bytes bc7 = Bc7Txd(d);
    if (bc7 != d) return WriteFile(out, bc7);
  } else {
    FILE* f = std::fopen(in.c_str(), "rb");
    char m[4] = {};
    const bool img = f && std::fread(m, 1, 4, f) == 4 && !std::memcmp(m, "VER2", 4);
    if (f) std::fclose(f);
    if (img && Bc7Img(in, out)) return;
  }
  CloneFile(in, out);
}

void Bc7Tree(const std::string& in, const std::string& out) {
  NSFileManager* fm = NSFileManager.defaultManager;
  BOOL isDir = NO;
  if (![fm fileExistsAtPath:@(in.c_str()) isDirectory:&isDir]) Die("no " + in);
  if (!isDir) return Bc7File(in, out);
  [fm createDirectoryAtPath:@(out.c_str()) withIntermediateDirectories:YES attributes:nil error:nil];
  NSDirectoryEnumerator* e = [fm enumeratorAtPath:@(in.c_str())];
  for (NSString* rel in e) {
    const std::string from = in + "/" + rel.UTF8String, to = out + "/" + rel.UTF8String;
    if ([e.fileAttributes.fileType isEqualToString:NSFileTypeDirectory])
      [fm createDirectoryAtPath:@(to.c_str()) withIntermediateDirectories:YES attributes:nil error:nil];
    else
      Bc7File(from, to);
  }
}

CGImageRef IconAt(CGImageRef art, int px) {
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(nullptr, px, px, 8, 0, cs, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(cs);
  CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
  const CGFloat s = px, inset = s * 100 / 1024;
  const CGRect r = CGRectMake(inset, inset, s - 2 * inset, s - 2 * inset);
  CGPathRef shape = CGPathCreateWithRoundedRect(r, r.size.width * 0.225, r.size.width * 0.225, nullptr);
  CGContextSaveGState(ctx);
  CGContextSetShadowWithColor(ctx, CGSizeMake(0, -s * 10 / 1024), s * 20 / 1024,
                              CGColorCreateSRGB(0, 0, 0, 0.3));
  CGContextAddPath(ctx, shape);
  CGContextSetRGBFillColor(ctx, 0, 0, 0, 1);
  CGContextFillPath(ctx);
  CGContextRestoreGState(ctx);
  CGContextAddPath(ctx, shape);
  CGContextClip(ctx);
  CGContextDrawImage(ctx, r, art);
  CGPathRelease(shape);
  CGImageRef img = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return img;
}

void Icon(const std::string& txd, const std::string& tex, int x, int y, int w, int h, const std::string& out) {
  Txd t = ParseTxd(ReadFile(txd));
  for (const Texture& tx : t.textures) {
    if (tx.header.empty()) continue;
    std::string a(tx.Name()), b(tex);
    for (char& c : a) c = char(std::tolower(uint8_t(c)));
    for (char& c : b) c = char(std::tolower(uint8_t(c)));
    if (a != b) continue;
    const Image src = Decode(tx);
    if (src.rgba.empty() || x < 0 || y < 0 || x + w > src.w || y + h > src.h) Die("can't take that part of " + tex);
    Image crop;
    crop.w = w;
    crop.h = h;
    crop.rgba.resize(size_t(w) * h * 4);
    for (int r = 0; r < h; r++)
      std::memcpy(&crop.rgba[size_t(r) * w * 4], &src.rgba[(size_t(y + r) * src.w + x) * 4], size_t(w) * 4);
    const Image art = Upscale(crop, 1024, 1024);
    CGImageRef cg = ToCG(art);
    [NSFileManager.defaultManager createDirectoryAtPath:@(out.c_str()) withIntermediateDirectories:YES attributes:nil error:nil];
    for (int size : {16, 32, 128, 256, 512})
      for (int scale : {1, 2}) {
        CGImageRef icon = IconAt(cg, size * scale);
        char name[64];
        std::snprintf(name, sizeof name, "/icon_%dx%d%s.png", size, size, scale == 2 ? "@2x" : "");
        SavePng(out + name, icon);
        CGImageRelease(icon);
      }
    CGImageRelease(cg);
    std::printf("%s: from %s's %dx%d at %d,%d\n", out.c_str(), tex.c_str(), w, h, x, y);
    return;
  }
  Die("no texture " + tex + " in " + txd);
}

}

int main(int argc, char** argv) {
  @autoreleasepool {
    std::vector<std::string> args(argv + 1, argv + argc);
    int max = 2048, rest_max = 512;
    float rest_scale = 0;
    for (size_t i = 0; i + 1 < args.size();) {
      if (args[i] == "--max") { max = std::atoi(args[i + 1].c_str()); args.erase(args.begin() + long(i), args.begin() + long(i) + 2); }
      else if (args[i] == "--rest-scale") { rest_scale = float(std::atof(args[i + 1].c_str())); args.erase(args.begin() + long(i), args.begin() + long(i) + 2); }
      else if (args[i] == "--rest-max") { rest_max = std::atoi(args[i + 1].c_str()); args.erase(args.begin() + long(i), args.begin() + long(i) + 2); }
      else if (args[i] == "--cache") { g_cache = args[i + 1]; args.erase(args.begin() + long(i), args.begin() + long(i) + 2); }
      else i++;
    }
    if (!g_cache.empty())
      [NSFileManager.defaultManager createDirectoryAtPath:@(g_cache.c_str()) withIntermediateDirectories:YES attributes:nil error:nil];
    if (args.size() == 3 && args[0] == "txd") {
      int made = 0;
      const Bytes hd = HdTxd(ReadFile(args[1]), max, &made);
      if (made) WriteFile(args[2], hd);
      std::printf("%s: %d textures made HD\n", args[2].c_str(), made);
    } else if (args.size() == 4 && args[0] == "img") {
      HdImg(args[1], args[2], args[3], max, rest_scale, rest_max);
    } else if (args.size() == 3 && args[0] == "compress") {
      const auto start = std::chrono::steady_clock::now();
      Bc7Tree(args[1], args[2]);
      const double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
      std::printf("%s: %d textures as BC7, %.0f MB to %.0f MB, in %.0f s\n", args[2].c_str(), g_bc7_textures,
                  double(g_bc7_before) / 1e6, double(g_bc7_after) / 1e6, secs);
    } else if (args.size() == 8 && args[0] == "icon") {
      Icon(args[1], args[2], std::atoi(args[3].c_str()), std::atoi(args[4].c_str()), std::atoi(args[5].c_str()),
           std::atoi(args[6].c_str()), args[7]);
    } else {
      std::fprintf(stderr,
                   "usage: hdart txd IN.txd OUT.txd [--max N] [--cache DIR]\n"
                   "       hdart img IN.img OUT.img PREFIX [--max N] [--rest-scale S --rest-max M] [--cache DIR]\n"
                   "       hdart icon IN.txd TEXTURE X Y W H OUT.iconset [--cache DIR]\n"
                   "       hdart compress IN OUT\n");
      return 2;
    }
    if (g_sr + g_lanczos + g_cached)
      std::fprintf(stderr, "hdart: %d by super-resolution, %d by Lanczos, %d from the cache\n", g_sr, g_lanczos, g_cached);
  }
  return 0;
}
