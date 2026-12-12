#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <objc/runtime.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <CommonCrypto/CommonDigest.h>
#include <CommonCrypto/CommonHMAC.h>
#include <signal.h>
#include <sys/stat.h>

#include <algorithm>
#include <chrono>
#include <string>
#include <iterator>
#include <cstdio>
#include <cstring>
#include <map>
#include <vector>

NSString* ShownLanguage();
NSString* NumberSystem(NSString* code);
NSString* LocalDigits(NSString* s);
NSString* Tr(NSString* s);

@interface MacAndreasLink : NSButton
@property(nonatomic) BOOL hovered;
@property(strong) NSURL* url;
+ (instancetype)linkTo:(NSURL*)url site:(NSString*)site;
@end

namespace {

NSString* const kExeSHA256 = @"a5112e9cbbb0d06f271399697abe2a4e76aa8ea94568f51dfea19117518d7521";
NSString* const kBrew = @"/opt/homebrew/bin";
NSArray<NSString*>* Packages() {
  return @[ @"cmake", @"ninja", @"sdl3", @"freetype", @"fontconfig", @"llvm@22", @"lld", @"xwin", @"sevenzip", @"unar", @"glslang",
            @"spirv-cross", @"pkg-config", @"ffmpeg", @"ghidra" ];
}

NSString* const kGameDirKey = @"gameDir";
NSString* const kExeKey = @"exePath";
NSString* const kWorkspaceKey = @"workspace";
NSString* const kWindowKey = @"Window";
NSString* const kVsyncKey = @"Vsync";
NSString* const kHudKey = @"Hud";
NSString* const kCloudKey = @"NoCloudSaves";
NSString* const kNoAutoUpdateKey = @"NoAutoUpdate";
NSString* const kNoAutoUpdateModsKey = @"NoAutoUpdateMods";
NSString* const kNoAutoRecompileKey = @"NoAutoRecompileMods";
NSString* const kNoAutoEnableKey = @"NoAutoEnableMods";
NSString* const kWaitingTip = @"Download it (↗): once it is in your Downloads folder, MacAndreas installs it into the game.";
NSString* const kLiveMaxKey = @"LiveUpscaleMax";
NSString* const kAutoUpdateToolsKey = @"AutoUpdateTools";
NSString* const kSkipKey = @"SkipLauncher";
NSString* const kAppearanceKey = @"Appearance";

void ApplyAppearance() {
  const NSInteger a = [NSUserDefaults.standardUserDefaults integerForKey:kAppearanceKey];
  NSApp.appearance = a == 1 ? [NSAppearance appearanceNamed:NSAppearanceNameAqua]
                   : a == 2 ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
                            : nil;
}

constexpr CGFloat kWindowWidth = 860;
constexpr CGFloat kPopupWidth = 170;
constexpr NSInteger kBuildTab = 0, kGeneralTab = 4;

struct Extra {
  NSString* title;
  NSString* credit;
  NSString* about;
  NSString* key;
  NSString* env;
  NSString* pack;
  bool optional;
  NSString* parent = nil;
  NSString* missing = nil;
  NSString* follow = nil;
  NSString* note = nil;
  NSString* ident = nil;
  NSString* version = nil;
  bool isNew = false;
  NSString* added = nil;
  NSArray<NSString*>* needs = nil;
  NSArray<NSString*>* without = nil;
  NSArray<NSString*>* covers = nil;
  NSArray<NSDictionary*>* duplicates = nil;
  NSArray<NSString*>* kept = nil;
  NSArray<NSString*>* images = nil;
};
const Extra kMacHD[] = {
    {@"Artwork Upscaling", @"MacAndreas, with Apple's AI super-resolution",
     @"Menus, loading screens, fonts, the HUD, radar and map: upscaled once, apart from compiling.",
     @"NoHDArtwork", @"SA_HD", nil, false},
    {@"World Texture Upscaling", @"MacAndreas, with Apple's AI super-resolution",
     @"Roads, buildings, vehicles and people at twice the detail: once, about 45 min the first time.",
     @"HDWorld", nil, nil, true},
    {@"Live Upscaling", @"MacAndreas, with Apple's AI super-resolution",
     @"Every other texture, your mods' too, upscaled as you play (the Neural Engine busy then), and kept.",
     @"HDLive", @"SA_HD_LIVE", nil, true},
};
const Extra kTranslation[] = {
    {@"Translations", @"MacAndreas",
     @"The game's text in your language, translated on your Mac.",
     @"NoGameTranslations", nil, nil, false},
};
const Extra kGitHubMods[] = {
    {@"Project 2DFX", @"ThirteenAG and TJGM; recompiled for MacAndreas",
     @"The city's lights seen from far away at night.", @"PackGH2DFX", nil, @"gh2dfx", true, nil, nil,
     @"ThirteenAG/III.VC.SA.IV.Project2DFX"},
    {@"NPC Skin Model Variations", @"ViperJohnGR; recompiled for MacAndreas",
     @"Variety for the city's people, vehicles and weapons.", @"PackGHVariations", nil, @"ghvariations", true, nil,
     nil, @"ViperJohnGR/ModelVariations"},
    {@"Extended Gang Wars", @"Silent; recompiled for MacAndreas",
     @"Gang wars that spread further, with more gangs taking part.", @"PackGHGangWars", nil, @"ghgangwars", true,
     nil, nil, @"CookiePLMonster/ExGangWars"},
    {@"Blood Stains", @"Ahmed Hazem; recompiled for MacAndreas",
     @"Blood where people are hit: wounds by weapon, that spread and dry, on CJ too.", @"NoGHBlood", nil, @"ghblood",
     false, nil, nil, @"qhmedhazem/BloodStains"},
    {@"SA-MixSets", @"Junior_Djjr; recompiled for MacAndreas",
     @"Dozens of the game's settings and fixes in one place, as MacAndreas's MixSets.ini sets them.", @"PackMixSets",
     nil, @"mixsets", true, nil, nil, nil, nil},
    {@"PedFuncs", @"Junior_Djjr; recompiled for MacAndreas",
     @"What people's models made for it do: random textures, extras, and more.", @"PackPedFuncs", nil, @"pedfuncs",
     true, nil, nil, nil, nil},
    {@"VehFuncs", @"Junior_Djjr; recompiled for MacAndreas",
     @"What vehicles' models made for it do: moving parts, random extras and colours, and more.", @"PackVehFuncs",
     nil, @"vehfuncs", true, nil, nil, nil, nil},
    {@"Real Traffic Fix", @"Junior_Djjr; recompiled for MacAndreas",
     @"Traffic drives as in life: its own speeds, slowing for turns, trucks on the right.", @"PackRealTraffic", nil,
     @"realtraffic", true, nil, nil, nil, nil},
    {@"Wheel Detach", @"Junior_Djjr; recompiled for MacAndreas", @"Wheels come off in crashes.", @"PackWheelDetach", nil,
     @"wheeldetach", true, nil, nil, nil, nil},
};
struct Tier {
  NSString* title;
  NSString* subtitle;
  NSString* symbol;
  NSString* prefix;
  const Extra* rows = nullptr;
  size_t count = 0;
};
Tier kTiers[] = {
    {@"Visuals & Textures", @"HD models, textures and effects.",
     @"sparkles", @"VT"},
    {@"Interface & Controls", @"Menus, the HUD, the map, controllers and the game's language.", @"gamecontroller", @"IC"},
    {@"Audio", @"What the game sounds like.", @"speaker.wave.3", @"AU"},
    {@"Enhanced CJ", @"How CJ moves, looks and aims.", @"figure.walk", @"CJ"},
    {@"Vehicle Enhancements", @"Vehicles and the roads.", @"car.side", @"VE"},
    {@"Enhanced NPCs", @"The city's people.", @"person.3", @"NP"},
    {@"World", @"The map, its places and what moves in it.", @"map", @"WO"},
    {@"Quality of Life", @"The city's lights, small moving things and details, and small fixes.", @"moon.stars", @"QL"},
    {@"Gameplay & Rules", @"The police, the law and how you play.", @"shield.lefthalf.filled", @"GR"},
    {@"Combat & Effects", @"Guns, hits and explosions.", @"flame", @"CE"},
    {@"Additional Stories", @"More missions to play.", @"book", @"AS"},
};

std::vector<Extra> gCatalogRows[std::size(kTiers)];
NSDictionary<NSString*, NSDictionary*>* gCatalogSources;
NSDictionary<NSString*, NSString*>* gCatalogVersions;
int gCatalogGeneration = 0;
NSString* KitCatalog() {
  if (const char* e = getenv("MACANDREAS_CATALOG")) return @(e);
  NSString* kit = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"project/catalog/mods"];
  NSString* ws = [NSUserDefaults.standardUserDefaults boolForKey:@"DevWorkspace"]
                     ? [NSUserDefaults.standardUserDefaults stringForKey:@"workspace"]
                     : nil;
  return [NSFileManager.defaultManager fileExistsAtPath:kit] || !ws.length
             ? kit
             : [ws.stringByExpandingTildeInPath stringByAppendingPathComponent:@"catalog/mods"];
}
NSString* FetchedCatalog() {
  NSString* support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
  return [[[support stringByAppendingPathComponent:@"MacAndreas"] stringByAppendingPathComponent:@"catalog"]
      stringByAppendingPathComponent:@"mods"];
}
NSDictionary<NSString*, NSDictionary*>* ReadCatalog(NSString* dir) {
  NSMutableDictionary* out = [NSMutableDictionary new];
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
    if (![f hasSuffix:@".json"]) continue;
    NSData* data = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:f]];
    NSDictionary* m = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![m isKindOfClass:NSDictionary.class] || ![m[@"id"] isKindOfClass:NSString.class] ||
        ![m[@"title"] isKindOfClass:NSString.class] || ![m[@"title"] length])
      continue;
    NSString* ident = m[@"id"];
    if ([ident rangeOfString:@"^[A-Z]{2}-[0-9]{3}$" options:NSRegularExpressionSearch].location == NSNotFound) continue;
    out[ident] = m;
  }
  return out;
}
void LoadCatalog() {
  NSDictionary* own = ReadCatalog(KitCatalog());
  NSDictionary* fetched = ReadCatalog(FetchedCatalog());
  NSMutableDictionary* all = [fetched.count ? fetched : own mutableCopy];
  NSMutableDictionary *sources = [NSMutableDictionary new], *versions = [NSMutableDictionary new];
  for (auto& rows : gCatalogRows) rows.clear();
  NSArray* ids = [all.allKeys sortedArrayUsingSelector:@selector(compare:)];
  for (int pass = 0; pass < 2; pass++)
    for (NSString* ident in ids) {
      const BOOL isNew = own[ident] == nil;
      if (isNew != (pass == 1)) continue;
      NSDictionary* m = all[ident];
      auto text = [&](NSString* k) -> NSString* {
        id v = m[k];
        return [v isKindOfClass:NSString.class] && [v length] ? v : nil;
      };
      size_t tier = 7;
      for (size_t i = 0; i < std::size(kTiers); i++)
        if ([ident hasPrefix:kTiers[i].prefix]) tier = i;
      NSDictionary* dl = [m[@"download"] isKindOfClass:NSDictionary.class] ? m[@"download"] : nil;
      NSString* pack = text(@"pack") ?: text(@"link") || dl ? ident.lowercaseString : nil;
      Extra x{text(@"title"), text(@"author"), text(@"about") ?: @"", text(@"key"), text(@"env"), pack,
              !text(@"pack") || ![m[@"default"] isEqual:@YES]};
      x.parent = text(@"parent");
      x.missing = text(@"missing");
      x.follow = text(@"follow");
      x.note = text(@"status");
      x.ident = ident;
      x.version = text(@"version");
      x.added = text(@"added");
      x.isNew = isNew;
      auto packs = [&](NSString* k) -> NSArray* {
        NSMutableArray* out = [NSMutableArray new];
        if ([m[k] isKindOfClass:NSArray.class])
          for (id v in m[k])
            if ([v isKindOfClass:NSString.class] && [v length]) [out addObject:v];
        return out.count ? out : nil;
      };
      x.needs = packs(@"needs");
      x.without = packs(@"without");
      x.covers = packs(@"covers");
      x.kept = packs(@"kept");
      NSMutableArray* pics = [NSMutableArray new];
      for (NSString* u in packs(@"images"))
        if ([u hasPrefix:@"https://"] && pics.count < 4) [pics addObject:u];
      x.images = pics.count ? pics : nil;
      if ([m[@"duplicates"] isKindOfClass:NSArray.class]) {
        NSMutableArray* dups = [NSMutableArray new];
        for (NSDictionary* dd in m[@"duplicates"])
          if ([dd isKindOfClass:NSDictionary.class] && [dd[@"pack"] isKindOfClass:NSString.class] &&
              [dd[@"text"] isKindOfClass:NSString.class])
            [dups addObject:@{@"pack" : dd[@"pack"], @"text" : dd[@"text"]}];
        x.duplicates = dups.count ? dups : nil;
      }
      gCatalogRows[tier].push_back(x);
      NSMutableDictionary* src = [NSMutableDictionary new];
      if (text(@"link")) src[@"page"] = text(@"link");
      if (text(@"link2")) src[@"page2"] = text(@"link2");
      if ([dl[@"cache"] isKindOfClass:NSString.class] && [dl[@"cache"] length]) src[@"cache"] = dl[@"cache"];
      if (src.count && x.pack) {
        src[@"title"] = x.title;
        sources[x.pack] = src;
      }
      if (x.version && x.pack) versions[x.pack] = x.version;
    }
  for (size_t i = 0; i < std::size(kTiers); i++) {
    kTiers[i].rows = gCatalogRows[i].data();
    kTiers[i].count = gCatalogRows[i].size();
  }
  gCatalogSources = sources;
  gCatalogVersions = versions;
  gCatalogGeneration++;
}
const Extra kModLoader[] = {
    {@"CLEO", @"the CLEO team; recompiled for MacAndreas",
     @"Runs the CLEO mods in your Mods folder.",
     @"NoPackCLEO", nil, @"cleo", false, nil, nil, @"cleolibrary/CLEO5"},
    {@"CLEO+", @"Junior_Djjr; recompiled for MacAndreas",
     @"The plugin many CLEO mods need: it comes with them, even switched off.",
     @"NoPackCLEOPlus", nil, @"cleoplus", false, @"NoPackCLEO", nil, @"JuniorDjjr/CLEOPlus"},
};
const Extra kPatches[] = {
    {@"Mac Essentials Patch", @"MacAndreas", @"What MacAndreas changes in the game for your Mac, always on.",
     nil, @"SA_TRACKPAD_PATCH", nil, false},
    {@"Stop aiming when you sprint", @"MacAndreas", @"Sprinting lets go of an aim.",
     @"NoTrackpadSprint", @"SA_TRACKPAD_SPRINT", nil, false, @"NoTrackpadPatch"},
    {@"Rain puts fires out in multiplayer", @"MacAndreas",
     @"Off: in multiplayer, fires burn as they do in other players' games. Theirs don't put fires out in the rain, "
     @"so yours would be out of step with them, and a server could take it for cheating.",
     @"RainFireMultiplayer", @"SA_RAIN_FIRE_MP", nil, true, @"NoTrackpadPatch"},
    {@"Silent Patch", @"Silent; recompiled for MacAndreas",
     @"All of SilentPatch's fixes, from its newest release.", @"NoPackSilentPatch", nil, @"silentpatch", false,
     nil, nil, @"CookiePLMonster/SilentPatch"},
};
const Extra kGraphics[] = {
    {@"FPS Counter", @"Apple (Metal performance HUD)",
     @"Frame rate, frame times, GPU time and memory in the corner while playing.", @"NoFpsCounter",
     @"MTL_HUD_ENABLED", nil, false},
};
const Extra kNightSky[] = {
    {@"Night Sky", @"Xyranaut; stars from the Yale Bright Star Catalogue",
     @"The real sky over where you are, at the game's time and date: stars, planets, the Milky Way and the moon.",
     @"NoNightSky", nil, @"nightsky", false, nil, nil, nil, nil},
};
NSString* const kNightSkyStyleKey = @"NightSky.Style";
const Extra kPhotoCamera[] = {
    {@"Enhanced Photo Camera", @"Xyranaut",
     @"The photo camera as a 1992 pro SLR: shutter, aperture, film speed and exposure.", @"NoPhotoCamera", nil,
     @"photocamera", false, nil, nil, nil, nil},
};
const Extra kBirds3D[] = {
    {@"3D Birds", @"Xyranaut",
     @"The birds in 3D, wings beating and folding, and steering clear of buildings and objects.", @"NoBirds3D", nil,
     @"birds3d", false, nil, nil, nil, nil},
};
const Extra kRainFX[] = {
    {@"RainFX", @"Xyranaut; after TrushinVlad's and ArtemQa146's rain mods",
     @"Puddles and drops on the screen in the rain.", @"NoRainFX", nil, @"rainfx", false, nil,
     nil, nil, nil},
    {@"Puddles", nil, @"On roads and pavements while it rains, drying over a few minutes after.",
     @"NoRainFX.puddles", nil, nil, false, @"NoRainFX"},
    {@"Ripples", nil, @"Rings where the rain falls in the puddles.", @"NoRainFX.ripples", nil, nil, false,
     @"NoRainFX"},
};
const Extra kScreenDrops[] = {
    {@"Drops on Screen", @"Xyranaut (RainFX)", @"Blood and water on the camera, as a lens would catch them.",
     @"ScreenDrops", nil, nil, true, nil, nil, nil, nil},
    {@"Blood drops", nil, @"When someone is shot or cut close to you, you too: they run down and fade.",
     @"NoScreenDrops.blood", nil, nil, false, @"ScreenDrops"},
    {@"Water drops", nil,
     @"When the rain reaches you: more on a bike or in an open-top car, none in a closed car or under a roof.",
     @"NoScreenDrops.water", nil, nil, false, @"ScreenDrops"},
};
const Extra kSkyGfx[] = {
    {@"SkyGfx", @"aap; recompiled for MacAndreas",
     @"The PS2 version's look on the Mac.", @"PackSkyGfx", nil, @"skygfx", true, nil,
     nil, @"aap/skygfx", nil, nil, nil, false, nil, nil, @[ @"skygfxext" ]},
    {@"PS2 colour modulation", nil, @"Textures lit as on the PS2 (brighter where the PS2 was).",
     @"NoSkyGfx.ps2Modulate", nil, nil, false, @"PackSkyGfx"},
    {@"PS2 alpha test", nil, @"Two passes for see-through textures, as the PS2 drew them (trees, fences).",
     @"NoSkyGfx.dualPass", nil, nil, false, @"PackSkyGfx"},
    {@"Radiosity", nil, @"The PS2's soft glow over the picture.", @"NoSkyGfx.doRadiosity", nil, nil, false,
     @"PackSkyGfx"},
    {@"PS2 grass", nil, @"Grass lit by the time of day, where the PS2 placed it.", @"NoSkyGfx.grassAddAmbient", nil,
     nil, false, @"PackSkyGfx"},
    {@"Ped shadows", nil, @"Real shadows under people.", @"SkyGfx.pedShadows", nil, nil, true, @"PackSkyGfx"},
    {@"Stencil shadows", nil, @"Real shadows of vehicles and poles.", @"SkyGfx.stencilShadows", nil, nil, true,
     @"PackSkyGfx"},
    {@"Sun glare on cars", nil, @"The sun glinting on cars, as in Vice City.", @"SkyGfx.sunGlare", nil, nil, true,
     @"PackSkyGfx"},
    {@"No far clouds", nil, @"The clouds on the horizon left out, as they were (bugged) on the PS2.",
     @"SkyGfx.disableClouds", nil, nil, true, @"PackSkyGfx"},
    {@"Lightning lights the world", nil, @"Flashes light the city too, not only the sky.",
     @"SkyGfx.lightningIlluminatesWorld", nil, nil, true, @"PackSkyGfx"},
};
struct SkyChoice {
  NSString* title;
  NSString* about;
  NSString* key;
  NSArray<NSString*>* values;
  NSInteger def;
};
NSArray<NSString*>* const kCarPipes = @[ @"PS2", @"PC", @"Xbox", @"Spec", @"Neo", @"Leeds", @"Mobile", @"Env" ];
const SkyChoice kSkyChoices[] = {
    {@"Colour filter", @"The tint over the picture.", @"colorFilter",
     @[ @"PS2", @"PC", @"Mobile", @"III", @"VC", @"None" ], 0},
    {@"Vehicles", @"How vehicles are lit and reflect.", @"vehiclePipe", kCarPipes, 0},
    {@"Buildings", @"How reflective buildings are drawn.", @"buildingPipe", @[ @"PS2", @"Xbox" ], 0},
};
struct SkySlider {
  NSString* title;
  NSString* about;
  NSString* key;
  double lo, hi, def;
  int places = 2;
};
const SkySlider kSkySliders[] = {
    {@"Reflections (Leeds)", @"How much cars reflect (Vehicles: Leeds, the Stories look).",
     @"leedsShininessMult", 0, 2, 1},
    {@"Reflections (Neo)", @"How much cars reflect the city with Vehicles on Neo.", @"neoShininessMult", 0, 2, 1},
    {@"Specular light (Neo)", @"How bright the sun's highlights on cars are (Vehicles: Neo).",
     @"neoSpecularityMult", 0, 2, 1},
    {@"Reflections (Env)", @"How much cars reflect the sky with Vehicles on Env.", @"envShininessMult", 0, 2, 1},
    {@"Specular light (Env)", @"How bright the sun's highlights on cars are (Vehicles: Env).",
     @"envSpecularityMult", 0, 2, 1},
    {@"Fresnel (Env)", @"How much more cars reflect at an angle (Vehicles: Env).", @"envFresnel", 0,
     1, 0.7},
};
const SkySlider kRainSliders[] = {
    {@"Puddles at once", @"The most puddles around you.", @"count", 0, 120, 60, 0},
    {@"Puddle reflection", @"How much of the sky they show: never a mirror.", @"reflection", 0, 1, 0.6},
    {@"Drop amount", @"How many drops reach the screen.", @"amount", 0, 4, 1},
    {@"Drop size", @"How big the drops are.", @"size", 0.25, 3, 1},
};
const SkySlider* SliderFor(NSString* identifier) {
  for (const SkySlider& sl : kSkySliders)
    if ([identifier isEqualToString:[@"SkyGfx." stringByAppendingString:sl.key]]) return &sl;
  for (const SkySlider& sl : kRainSliders)
    if ([identifier isEqualToString:[@"RainFX." stringByAppendingString:sl.key]]) return &sl;
  return nullptr;
}

template <class F>
void ForEachExtra(F f) {
  for (const Extra& x : kMacHD) f(x);
  for (const Extra& x : kTranslation) f(x);
  for (const Extra& x : kNightSky) f(x);
  for (const Extra& x : kPhotoCamera) f(x);
  for (const Extra& x : kBirds3D) f(x);
  for (const Extra& x : kRainFX) f(x);
  for (const Extra& x : kScreenDrops) f(x);
  for (const Extra& x : kGitHubMods) f(x);
  for (const Tier& t : kTiers)
    for (size_t i = 0; i < t.count; i++) f(t.rows[i]);
  for (const Extra& x : kModLoader) f(x);
  for (const Extra& x : kPatches) f(x);
  for (const Extra& x : kGraphics) f(x);
  for (const Extra& x : kSkyGfx) f(x);
}

BOOL FoundDownload(NSString* pack);
BOOL ModDownloaded(NSString* pack);
NSString* InstalledRelease(NSString* prefix);
BOOL ModWasInstalled(NSUserDefaults* d, NSString* pack) {
  return pack && [[d stringArrayForKey:@"ModsInstalled"] containsObject:pack];
}
BOOL ExtraOn(NSUserDefaults* d, const Extra& x) {
  if (x.missing) return NO;
  if (!x.key) return YES;
  if (x.optional && x.pack && ![d objectForKey:x.key] && FoundDownload(x.pack) && ModWasInstalled(d, x.pack)) return YES;
  return x.optional ? [d boolForKey:x.key] : ![d boolForKey:x.key];
}

BOOL ComesWithMods(NSString* pack) {
  return [pack isEqualToString:@"cleo"] || [pack isEqualToString:@"cleoplus"];
}
NSString* const kSkyGfxExtPack = @"skygfxext";
BOOL BuiltHere(NSString* pack) { return [pack isEqualToString:kSkyGfxExtPack]; }
BOOL NeedMet(NSString* need, BOOL (^on)(NSString* pack)) {
  return on(need) || ([need isEqualToString:@"skygfx"] && on(kSkyGfxExtPack));
}
NSString* PackTitle(NSString* pack) {
  if ([pack isEqualToString:@"rosa"]) return @"RoSA";
  if ([pack isEqualToString:kSkyGfxExtPack]) return @"SkyGfx Extended";
  NSString* title = nil;
  ForEachExtra([&](const Extra& x) {
    if (!title && x.title && [x.pack isEqualToString:pack]) title = x.title;
  });
  return title ?: pack;
}
NSString* NamesText(NSString* one, NSString* two, NSArray<NSString*>* names) {
  if (names.count < 2) return [NSString stringWithFormat:one, names.firstObject ?: @""];
  return [NSString stringWithFormat:two, [[names subarrayWithRange:NSMakeRange(0, names.count - 1)] componentsJoinedByString:@", "],
                                    names.lastObject];
}
NSString* NeedsText(const Extra& x) {
  NSMutableArray* parts = [NSMutableArray new];
  NSMutableArray* names = [NSMutableArray new];
  for (NSString* p in x.needs) [names addObject:PackTitle(p)];
  if (names.count) [parts addObject:NamesText(@"Needs %@", @"Needs %@ and %@", names)];
  [names removeAllObjects];
  for (NSString* p in x.without) [names addObject:PackTitle(p)];
  if (names.count) [parts addObject:NamesText(@"Not with %@", @"Not with %@ and %@", names)];
  return parts.count ? [parts componentsJoinedByString:@" · "] : nil;
}
BOOL OneOrTheOther(const Extra& x, NSString* pack) {
  BOOL both = NO;
  ForEachExtra([&](const Extra& y) {
    if ([y.pack isEqualToString:pack] && [y.without containsObject:x.pack ?: @""]) both = YES;
  });
  return both;
}
NSString* HeldWhy(const Extra& x, BOOL (^on)(NSString* pack)) {
  NSMutableArray* off = [NSMutableArray new];
  for (NSString* p in x.needs)
    if (!ComesWithMods(p) && !NeedMet(p, on)) [off addObject:PackTitle(p)];
  if (off.count) return NamesText(@"Turn %@ on first.", @"Turn %@ and %@ on first.", off);
  for (NSString* p in x.without)
    if (!OneOrTheOther(x, p) && on(p)) return [NSString stringWithFormat:@"Left out while %@ is on.", PackTitle(p)];
  return nil;
}

NSString* const kAspectKey = @"AspectRatio";
NSString* const kMsaaKey = @"Antialiasing";
NSString* const kRenderScaleKey = @"RenderScale";
NSArray<NSString*>* const kRenderScales = @[ @"1", @"0.85", @"0.75", @"0.67", @"0.5" ];
NSString* const kNpuKey = @"NeuralEngine";
NSString* const kStreamKey = @"StreamMB";
NSString* const kLanguageKey = @"Language";
NSArray<NSString*>* const kLanguageFiles = @[
  @"american", @"french", @"german", @"italian", @"spanish", @"portuguese", @"polish", @"russian", @"ukrainian",
  @"turkish", @"indonesian"
];
NSArray<NSString*>* const kLanguages = @[
  @"English", @"Français", @"Deutsch", @"Italiano", @"Español", @"Português", @"Polski", @"Русский",
  @"Українська", @"Türkçe", @"Bahasa Indonesia"
];
NSArray<NSString*>* const kLanguageCodes = @[ @"en", @"fr", @"de", @"it", @"es", @"pt", @"pl", @"ru", @"uk", @"tr", @"id" ];
constexpr int kStreamMinMB = 256, kStreamMaxMB = 1280, kStreamIniMaxMB = 1920;

NSString* const kCoresKey = @"CompileCores";
NSString* const kThreadsKey = @"CompileThreads";
NSString* const kMemoryGBKey = @"CompileMemoryGB";
NSString* const kWholeMacGpuKey = @"GpuWholeMac";
NSString* const kRegionKey = @"Region";
NSString* const kDateFormatKey = @"DateFormat";
NSString* const kDateJoinKey = @"DateTimeJoin";
NSString* const kClockKey = @"Clock";
NSArray<NSString*>* const kDateFormats = @[
  @"d MMM yyyy", @"d MMMM yyyy", @"MMM d, yyyy", @"MMMM d, yyyy", @"dd/MM/yyyy", @"MM/dd/yyyy", @"dd-MM-yyyy",
  @"dd.MM.yyyy", @"yyyy-MM-dd", @"region"
];
NSLocale* RegionLocale() {
  NSString* cc = [NSUserDefaults.standardUserDefaults stringForKey:kRegionKey];
  if (!cc.length) cc = NSLocale.currentLocale.countryCode ?: @"US";
  NSString* shown = ::ShownLanguage();
  NSString* lang = shown.length ? [shown stringByReplacingOccurrencesOfString:@"-" withString:@"_"] : @"en";
  if ([lang hasPrefix:@"en_"]) lang = @"en";
  NSString* id = [lang containsString:@"_"] ? lang : [NSString stringWithFormat:@"%@_%@", lang, cc];
  if (NSString* ns = ::NumberSystem(shown)) id = [id stringByAppendingFormat:@"@numbers=%@", ns];
  return [NSLocale localeWithLocaleIdentifier:id];
}
NSString* RegionDateFormat(NSLocale* l) {
  return [NSDateFormatter dateFormatFromTemplate:@"ddMMyyyy" options:0 locale:l] ?: @"dd/MM/yyyy";
}
NSString* DateFormat() {
  NSString* f = [NSUserDefaults.standardUserDefaults stringForKey:kDateFormatKey];
  return [f isEqualToString:@"region"] ? RegionDateFormat(RegionLocale()) : f.length ? f : kDateFormats[0];
}
NSDateFormatter* Formatter(NSString* pattern, NSTimeZone* zone = nil) {
  NSDateFormatter* f = [NSDateFormatter new];
  f.locale = RegionLocale();
  f.timeZone = zone ?: NSTimeZone.localTimeZone;
  if (!::ShownLanguage().length || [::ShownLanguage() hasPrefix:@"en"]) {
    f.AMSymbol = @"AM";
    f.PMSymbol = @"PM";
  }
  f.dateFormat = pattern;
  return f;
}
NSString* DateText(NSDate* d, NSTimeZone* zone = nil) {
  return [Formatter(DateFormat(), zone) stringFromDate:d];
}
NSString* DateTimeText(NSDate* d) {
  NSUserDefaults* u = NSUserDefaults.standardUserDefaults;
  NSString* clock = [u integerForKey:kClockKey] == 24 ? @"HH:mm" : @"h:mma";
  NSString* time = [Formatter(clock) stringFromDate:d];
  if ([[u stringForKey:kDateJoinKey] isEqualToString:@"@"]) return [NSString stringWithFormat:@"%@ @ %@", DateText(d), time];
  return [NSString stringWithFormat:@"%@ at %@", DateText(d), time];
}
NSString* VersionText(NSString* v) {
  if (![v rangeOfString:@"^[0-9]{4}-[0-9]{2}-[0-9]{2}$" options:NSRegularExpressionSearch].length) return v;
  NSDateFormatter* p = [NSDateFormatter new];
  p.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  p.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  p.dateFormat = @"yyyy-MM-dd";
  NSDate* d = [p dateFromString:v];
  return d ? DateText(d, p.timeZone) : v;
}

int DefaultStreamMB() {
  return kStreamMaxMB;
}
int StreamCars(int mb) {
  return std::max(12, std::min(22, 12 + (mb - 1024) / 256));
}
int StreamMB(NSUserDefaults* d) {
  const NSInteger v = [d integerForKey:kStreamKey];
  return v ? int(std::max<NSInteger>(kStreamMinMB, std::min<NSInteger>(kStreamMaxMB, v))) : DefaultStreamMB();
}

NSColor* ChangeColor(double v, double def) {
  if (std::fabs(v - def) < 0.005) return NSColor.labelColor;
  return v > def ? NSColor.systemGreenColor : NSColor.systemRedColor;
}

NSString* UserModsDir() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/Mods"];
}

NSDictionary<NSString*, NSDictionary*>* ModSources();
BOOL OptInPack(NSString* pack) {
  return pack && (ModSources()[pack] != nil || [pack hasPrefix:@"interface_"]);
}
BOOL MultilanguagesFound();
NSArray<NSString*>* CompressiblePacks() { return @[ @"interface", @"rosa", @"vegmix" ]; }
NSArray<NSString*>* ReducedPacks() { return @[ @"rosa" ]; }
NSString* UncompressedKey(NSString* pack) { return [@"Uncompressed." stringByAppendingString:pack]; }
NSArray<NSString*>* HDTexturePacks() { return @[ @"interface", @"rosa" ]; }
BOOL SmallMemoryMac() {
  const NSInteger test = [NSUserDefaults.standardUserDefaults integerForKey:@"TestMemoryGB"];
  const double gb = test > 0 ? double(test) : double(NSProcessInfo.processInfo.physicalMemory) / 1073741824.0;
  return gb < 12;
}
NSInteger MsaaChoice(NSUserDefaults* d) {
  const NSInteger v = [d integerForKey:kMsaaKey];
  return v >= 1 && v <= 3 ? v : SmallMemoryMac() ? 1 : 2;
}
NSString* PackChoice(NSUserDefaults* d);
BOOL PackOnNow(NSString* pack) {
  for (NSString* part in [PackChoice(NSUserDefaults.standardUserDefaults) componentsSeparatedByString:@";"])
    if ([part hasPrefix:@"on="])
      return [[[part substringFromIndex:3] componentsSeparatedByString:@","] containsObject:pack];
  return NO;
}
NSString* PackChoice(NSUserDefaults* d) {
  NSMutableArray* off = [NSMutableArray new];
  NSMutableArray* on = [NSMutableArray new];
  NSMutableSet* recommended = [NSMutableSet new];
  for (const Tier& t : kTiers)
    for (size_t i = 0; i < t.count; i++)
      if (t.rows[i].pack && !t.rows[i].key) {
        [recommended addObject:t.rows[i].pack];
        if (!t.rows[i].optional && ![off containsObject:t.rows[i].pack]) [off addObject:t.rows[i].pack];
      }
  ForEachExtra([&](const Extra& x) {
    if (!x.pack || [recommended containsObject:x.pack]) return;
    const BOOL want = ExtraOn(d, x);
    if (x.optional && want) [on addObject:x.pack];
    if (!x.optional && want && OptInPack(x.pack) &&
        FoundDownload([x.pack hasPrefix:@"interface_"] ? @"interface" : x.pack))
      [on addObject:x.pack];
    if (!x.optional && !want) [off addObject:x.pack];
  });
  BOOL (^chosen)(NSString*) = ^BOOL(NSString* pack) {
    BOOL optional = YES;
    ForEachExtra([&](const Extra& y) {
      if ([y.pack isEqualToString:pack]) optional = y.optional;
    });
    return ([on containsObject:pack] || (!optional && ![off containsObject:pack])) && ModDownloaded(pack) &&
           (![pack isEqualToString:@"skygfx"] || InstalledRelease(@"skygfx-"));
  };
  NSMutableArray* held = [NSMutableArray new];
  ForEachExtra([&](const Extra& x) {
    if (x.pack && (x.needs.count || x.without.count) && chosen(x.pack) && HeldWhy(x, chosen)) [held addObject:x.pack];
  });
  for (NSString* pack in held) {
    [on removeObject:pack];
    if (![off containsObject:pack]) [off addObject:pack];
  }
  NSString* choice = [NSString stringWithFormat:@"off=%@;on=%@", [off componentsJoinedByString:@","],
                                                 [on componentsJoinedByString:@","]];
  const NSInteger lang = [d integerForKey:kLanguageKey];
  if (lang > 0 && lang < NSInteger(kLanguageFiles.count) && MultilanguagesFound())
    choice = [choice stringByAppendingFormat:@";lang=%@", kLanguageFiles[lang]];
  {
    NSString* dir = UserModsDir();
    NSMutableString* all = [NSMutableString new];
    NSDirectoryEnumerator* e = [NSFileManager.defaultManager enumeratorAtPath:dir];
    for (NSString* rel in e) {
      NSDictionary* a = e.fileAttributes;
      [all appendFormat:@"%@:%llu:%.0f;", rel, [a fileSize], [a.fileModificationDate timeIntervalSince1970]];
    }
    if (all.length) {
      unsigned char h[CC_SHA256_DIGEST_LENGTH];
      NSData* bytes = [all dataUsingEncoding:NSUTF8StringEncoding];
      CC_SHA256(bytes.bytes, CC_LONG(bytes.length), h);
      choice = [choice stringByAppendingFormat:@";mods=%02x%02x%02x%02x%02x%02x%02x%02x", h[0], h[1], h[2], h[3], h[4],
                                               h[5], h[6], h[7]];
    }
  }
  NSMutableArray* raw = [NSMutableArray new];
  for (NSString* pack in CompressiblePacks())
    if (!SmallMemoryMac() && [on containsObject:pack] && [d boolForKey:UncompressedKey(pack)]) [raw addObject:pack];
  if (raw.count) choice = [choice stringByAppendingFormat:@";raw=%@", [raw componentsJoinedByString:@","]];
  return choice;
}

BOOL ChoiceHas(NSString* choice, const Extra& x) {
  if (!x.pack) return NO;
  NSArray *on = @[], *off = @[];
  for (NSString* part in [choice componentsSeparatedByString:@";"]) {
    if ([part hasPrefix:@"on="]) on = [[part substringFromIndex:3] componentsSeparatedByString:@","];
    if ([part hasPrefix:@"off="]) off = [[part substringFromIndex:4] componentsSeparatedByString:@","];
  }
  if (x.optional || OptInPack(x.pack)) return [on containsObject:x.pack];
  return ![off containsObject:x.pack];
}
BOOL ChoiceRaw(NSString* choice, NSString* pack) {
  for (NSString* part in [choice componentsSeparatedByString:@";"])
    if ([part hasPrefix:@"raw="]) return [[[part substringFromIndex:4] componentsSeparatedByString:@","] containsObject:pack];
  return NO;
}

NSString* ChoiceChanges(NSString* had, NSString* now) {
  auto parts = [](NSString* c) {
    NSMutableDictionary<NSString*, NSSet*>* p = [NSMutableDictionary new];
    for (NSString* part in [c componentsSeparatedByString:@";"]) {
      const NSRange eq = [part rangeOfString:@"="];
      if (eq.location == NSNotFound) continue;
      NSMutableSet* items = [NSMutableSet setWithArray:[[part substringFromIndex:NSMaxRange(eq)] componentsSeparatedByString:@","]];
      [items removeObject:@""];
      p[[part substringToIndex:eq.location]] = items;
    }
    return p;
  };
  NSDictionary *a = parts(had), *b = parts(now);
  NSMutableDictionary<NSString*, NSString*>* titles = [NSMutableDictionary new];
  ForEachExtra([&](const Extra& x) {
    if (x.pack && !titles[x.pack]) titles[x.pack] = x.title;
  });
  NSMutableArray *turnedOn = [NSMutableArray new], *turnedOff = [NSMutableArray new];
  auto note = [&](NSSet* from, NSSet* to, NSMutableArray* into) {
    for (NSString* pack in to)
      if (![from containsObject:pack] && titles[pack] && ![into containsObject:titles[pack]]) [into addObject:titles[pack]];
  };
  note(a[@"off"], b[@"off"], turnedOff);
  note(b[@"off"], a[@"off"], turnedOn);
  note(a[@"on"], b[@"on"], turnedOn);
  note(b[@"on"], a[@"on"], turnedOff);
  NSMutableArray* said = [NSMutableArray new];
  if (turnedOn.count) [said addObject:[NSString stringWithFormat:@"Turned on: %@.", [turnedOn componentsJoinedByString:@", "]]];
  if (turnedOff.count) [said addObject:[NSString stringWithFormat:@"Turned off: %@.", [turnedOff componentsJoinedByString:@", "]]];
  if (![a[@"mods"] isEqualToSet:b[@"mods"] ?: [NSSet set]] && (a[@"mods"] || b[@"mods"]))
    [said addObject:@"Your Mods folder changed."];
  if (![a[@"lang"] isEqualToSet:b[@"lang"] ?: [NSSet set]] && (a[@"lang"] || b[@"lang"]))
    [said addObject:@"The game's language changed."];
  if (![a[@"raw"] isEqualToSet:b[@"raw"] ?: [NSSet set]] && (a[@"raw"] || b[@"raw"]))
    [said addObject:@"A mod's texture compression changed."];
  return [said componentsJoinedByString:@" "];
}

struct Followed {
  NSString* name;
  NSString* repo;
  NSString* tagMatch;
  NSString* asset = nil;
};
BOOL RepoById(NSString* repo) {
  return repo.length && [repo rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
}
NSString* GitHubAPI(NSString* repo) {
  return [(RepoById(repo) ? @"https://api.github.com/repositories/" : @"https://api.github.com/repos/") stringByAppendingString:repo];
}
NSString* GitHubPage(NSString* repo) {
  NSString* author = @{@"183475525" : @"JuniorDjjr"}[repo];
  return [@"https://github.com/" stringByAppendingString:author ?: repo];
}
const Followed kFollowed[] = {
    {@"SilentPatch", @"CookiePLMonster/SilentPatch", @"-SA"},
    {@"FramerateVigilante", @"183475525", nil},
    {@"SkyGfx", @"aap/skygfx", @""},
    {@"CLEO", @"cleolibrary/CLEO5", @""},
    {@"CLEO+", @"JuniorDjjr/CLEOPlus", @""},
    {@"Project 2DFX", @"ThirteenAG/III.VC.SA.IV.Project2DFX", @"sa$", @"^SA\\.Project2DFX\\.zip$"},
    {@"Model Variations", @"ViperJohnGR/ModelVariations", @"", @"^ModelVariations.*\\.zip$"},
    {@"Extended Gang Wars", @"CookiePLMonster/ExGangWars", @"", @"^ExGangWars\\.zip$"},
    {@"Blood Stains", @"qhmedhazem/BloodStains", @"", @"^BloodStains.*\\.zip$"},
};

NSString* Bare(NSString* v) {
  return [v hasPrefix:@"v"] ? [v substringFromIndex:1] : v;
}
NSString* QuoteVersion(NSString* v) {
  if (!v.length) return @"";
  NSString* shown = VersionText(v);
  if (shown != v) return shown;
  const BOOL plain = [v rangeOfString:@"^v?[0-9]+(\\.[0-9]+)*[a-z]{0,2}$" options:NSRegularExpressionSearch].location != NSNotFound;
  return plain ? v : [NSString stringWithFormat:@"\"%@\"", v];
}
BOOL IsDateVersion(NSString* v) {
  return v.length && [v rangeOfString:@"^[0-9]{4}-[0-9]{2}-[0-9]{2}$" options:NSRegularExpressionSearch].location != NSNotFound;
}
BOOL NewerVersion(NSString* latest, NSString* have) {
  if (!latest.length || !have.length) return NO;
  if ([Bare(latest) isEqualToString:Bare(have)] || [latest hasPrefix:have]) return NO;
  if (IsDateVersion(latest) != IsDateVersion(have)) return NO;
  const BOOL numbers = [Bare(latest) rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location == 0 &&
                       [Bare(have) rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location == 0;
  if (numbers || IsDateVersion(latest)) return [Bare(latest) compare:Bare(have) options:NSNumericSearch] == NSOrderedDescending;
  return YES;
}

NSDictionary* NewestShipped(NSArray* releases, NSString* tagRe, NSString* assetRe) {
  auto first = ^NSString*(NSString* pattern, NSString* in, BOOL whole) {
    NSRegularExpression* re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult* m = [re firstMatchInString:in options:0 range:NSMakeRange(0, in.length)];
    if (!m || (whole && m.range.length != in.length)) return nil;
    return m.numberOfRanges > 1 ? [in substringWithRange:[m rangeAtIndex:1]] : in;
  };
  NSString* best = nil, *page = nil;
  NSNumber* size = @0;
  for (NSDictionary* r in releases) {
    if (![r isKindOfClass:NSDictionary.class] || [r[@"draft"] boolValue] || [r[@"prerelease"] boolValue]) continue;
    NSString* tag = r[@"tag_name"];
    if (![tag isKindOfClass:NSString.class] || (tagRe.length && !first(tagRe, tag, NO))) continue;
    for (NSDictionary* a in r[@"assets"]) {
      NSString* name = [a isKindOfClass:NSDictionary.class] ? a[@"name"] : nil;
      if (![name isKindOfClass:NSString.class] || !first(assetRe, name, NO)) continue;
      NSString* date = a[@"updated_at"];
      NSString* ver = first(@"v?([0-9]+(?:\\.[0-9]+)+)", name, NO) ?: first(@"v?([0-9]+(?:\\.[0-9]+)*)", tag, YES)
                          ?: ([date isKindOfClass:NSString.class] && date.length >= 10 ? [date substringToIndex:10] : nil);
      if (ver && (!best || [ver compare:best options:NSNumericSearch] == NSOrderedDescending)) {
        best = ver;
        page = [r[@"html_url"] isKindOfClass:NSString.class] ? r[@"html_url"] : @"";
        size = [a[@"size"] isKindOfClass:NSNumber.class] ? a[@"size"] : @0;
      }
    }
  }
  return best ? @{@"tag" : best, @"url" : page, @"size" : size} : nil;
}

NSString* PacksCache() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas/packs"];
}
BOOL MultilanguagesFound() {
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:PacksCache() error:nil])
    if ([f.lowercaseString hasPrefix:@"multilanguages-project-"]) return YES;
  return NO;
}
NSDictionary<NSString*, NSDictionary*>* ModSources() {
  static NSDictionary* base = [] {
    NSMutableDictionary* m = [NSMutableDictionary new];
    NSString* kit = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"project/packaging/mod-sources.tsv"];
    NSString* ws = [NSUserDefaults.standardUserDefaults boolForKey:@"DevWorkspace"]
                       ? [NSUserDefaults.standardUserDefaults stringForKey:@"workspace"]
                       : nil;
    NSString* path = [NSFileManager.defaultManager fileExistsAtPath:kit] || !ws.length
                         ? kit
                         : [ws.stringByExpandingTildeInPath stringByAppendingPathComponent:@"packaging/mod-sources.tsv"];
    NSString* text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
    for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
      if (!line.length || [line hasPrefix:@"#"]) continue;
      NSArray* c = [line componentsSeparatedByString:@"\t"];
      if (c.count < 5) continue;
      m[c[0]] = @{@"cache" : c[1], @"page" : c[3], @"title" : c[4]};
    }
    NSDictionary* more = @{
      @"ladders" : @{@"cache" : @"cleo-ladders", @"page" : @"https://www.mixmods.com.br/2022/11/ladders-mod-subir-escadas/",
                     @"title" : @"Ladders Mod"},
      @"gangrider" : @{@"cache" : @"cleo-gang-rider", @"page" : @"https://www.mixmods.com.br/2020/08/gang-rider-v2-carregar-mais-gangue/",
                       @"page2" : @"https://libertycity.net/files/file111597.html",
                       @"title" : @"Gang Rider"},
      @"surrender" : @{@"cache" : @"cleo-surrender",
                       @"page" : @"https://libertycity.net/files/file203320.html",
                       @"title" : @"Surrender"},
      @"birds" : @{@"cache" : @"plugin-birds-update", @"page" : @"https://www.mixmods.com.br/2017/10/the-birds-update-passaros-realistas/",
                   @"page2" : @"https://libertycity.net/files/file112105.html",
                   @"title" : @"The Birds Update"},
      @"redlight" : @{@"cache" : @"cleo-star-for-red",
                      @"page" : @"https://www.mixmods.com.br/2018/11/star-for-red-receber-estrela-ao-passar-no-sinal-vermelho/",
                      @"title" : @"Wanted Star for Crossing Red Light"},
      @"pedsrun" : @{@"cache" : @"sa-peds-run-fix", @"page" : @"https://www.mixmods.com.br/2022/01/sa-sade-ped-run-fix-corrigir-velhinhas-correndo/",
                     @"title" : @"Ped Run Fix"},
      @"animfix" : @{@"cache" : @"animation-fix", @"page" : @"https://libertycity.net/files/file113076.html",
                     @"title" : @"Animation Fix 1.5"},
    };
    for (NSString* k in more) {
      if (!m[k]) m[k] = more[k];
      else {
        NSMutableDictionary* e = [m[k] mutableCopy];
        if (![e[@"page"] length] && [more[k][@"page"] length]) e[@"page"] = more[k][@"page"];
        if (![e[@"page2"] length] && [more[k][@"page2"] length]) e[@"page2"] = more[k][@"page2"];
        m[k] = e;
      }
    }
    return m;
  }();
  static NSDictionary* sources;
  static int generation = -1;
  if (generation != gCatalogGeneration) {
    NSMutableDictionary* m = [base mutableCopy];
    for (NSString* pack in gCatalogSources) {
      NSMutableDictionary* e = [m[pack] mutableCopy] ?: [@{@"cache" : @"", @"page" : @""} mutableCopy];
      [e addEntriesFromDictionary:gCatalogSources[pack]];
      m[pack] = e;
    }
    sources = m;
    generation = gCatalogGeneration;
  }
  return sources;
}
NSURL* RepoURL(const Extra& x) {
  NSString* repo = [x.follow isEqualToString:@"183475525"] ? @"GTAmodding/FramerateVigilante" : x.follow;
  if (!repo.length && x.pack)
    repo = @{@"mixsets" : @"JuniorDjjr/SA-MixSets", @"pedfuncs" : @"JuniorDjjr/PedFuncs",
             @"vehfuncs" : @"JuniorDjjr/VehFuncs", @"realtraffic" : @"JuniorDjjr/real-traffic-fix",
             @"wheeldetach" : @"JuniorDjjr/wheel-detach", @"nightsky" : @"xyranaut/NightSky-SA", @"rainfx" : @"xyranaut/RainFX-SA",
             @"photocamera" : @"xyranaut/EnhancedPhotoCamera", @"birds3d" : @"xyranaut/3DBirds-SA"}[x.pack];
  return [repo containsString:@"/"] ? [NSURL URLWithString:[@"https://github.com/" stringByAppendingString:repo]] : nil;
}
NSURL* ModPage2(NSString* pack) {
  NSString* p = ModSources()[pack][@"page2"];
  return p.length ? [NSURL URLWithString:p] : nil;
}
NSURL* ModPage(NSString* pack) {
  NSDictionary* s = ModSources()[pack];
  if (!s) return nil;
  if ([s[@"page"] length]) return [NSURL URLWithString:s[@"page"]];
  NSString* q = [[s[@"title"] stringByAppendingString:@" SA mod"]
      stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
  return [NSURL URLWithString:[@"https://duckduckgo.com/?q=" stringByAppendingString:q]];
}
NSString* InstalledRelease(NSString* prefix);
NSString* InstalledCleoPlus() {
  NSString* newest = nil;
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:PacksCache() error:nil]) {
    if (![f hasPrefix:@"cleoplus-"] || ![f hasSuffix:@".cleo"]) continue;
    NSString* tag = [[f substringFromIndex:9] stringByDeletingPathExtension];
    if (!newest || [tag compare:newest options:NSNumericSearch] == NSOrderedDescending) newest = tag;
  }
  return newest;
}
NSString* AddedOn(const Extra& x) {
  if (x.added.length) return x.added;
  static NSDictionary* own = @{
    @"Night Sky" : @"2026-12-05", @"Project 2DFX" : @"2026-11-30",
    @"CLEO" : @"2026-12-01", @"CLEO+" : @"2026-12-02",
    @"NPC Skin Model Variations" : @"2026-12-02", @"Extended Gang Wars" : @"2026-12-02", @"SA-MixSets" : @"2026-12-02",
    @"PedFuncs" : @"2026-12-02", @"VehFuncs" : @"2026-12-02", @"Real Traffic Fix" : @"2026-12-02",
    @"Blood Stains" : @"2026-12-05", @"Wheel Detach" : @"2026-12-04",
  };
  return own[x.title] ?: @"2026-11-30";
}

double ModMatch(NSDictionary* m, NSString* query) {
  const NSStringCompareOptions o = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
  double score = 0;
  for (NSString* w in [query componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
    if (!w.length) continue;
    NSString* title = m[@"title"];
    const NSRange r = [title rangeOfString:w options:o];
    double best = 0;
    if (r.location == 0)
      best = 10;
    else if (r.location != NSNotFound)
      best = [NSCharacterSet.alphanumericCharacterSet characterIsMember:[title characterAtIndex:r.location - 1]] ? 5 : 7;
    else if ([m[@"author"] rangeOfString:w options:o].location != NSNotFound)
      best = 3;
    else if ([m[@"sites"] rangeOfString:w options:o].location != NSNotFound)
      best = 2;
    if (!best) return 0;
    score += best;
  }
  return score;
}
NSComparisonResult NameOrder(NSString* a, NSString* b, int how) {
  auto letter = [](NSString* s) {
    return s.length && [NSCharacterSet.letterCharacterSet characterIsMember:[s characterAtIndex:0]];
  };
  const BOOL la = letter(a), lb = letter(b);
  if (la != lb) return (how == 2 ? !la : la) ? NSOrderedAscending : NSOrderedDescending;
  const NSComparisonResult r = [a localizedStandardCompare:b];
  return how == 1 ? NSComparisonResult(-r) : r;
}

NSString* ModVersion(const Extra& x, NSString* workspace) {
  NSString* v = nil;
  if ([x.follow isEqualToString:@"CookiePLMonster/SilentPatch"]) v = InstalledRelease(@"silentpatchsa-");
  else if ([x.follow isEqualToString:@"cleolibrary/CLEO5"]) v = InstalledRelease(@"cleo-");
  else if ([x.follow isEqualToString:@"JuniorDjjr/CLEOPlus"]) v = InstalledCleoPlus();
  else if (x.follow && [x.pack hasPrefix:@"gh"]) v = InstalledRelease([NSString stringWithFormat:@"github-%@-", x.pack]);
  else if ([x.pack isEqualToString:@"skygfx"]) v = InstalledRelease(@"skygfx-");
  else if ([x.follow isEqualToString:@"183475525"]) {
    NSString* c = [NSString stringWithContentsOfFile:[workspace stringByAppendingPathComponent:@"work/asi/built/.fv-commit"]
                                            encoding:NSUTF8StringEncoding
                                               error:nil];
    v = c.length >= 7 ? [c substringToIndex:7] : nil;
  } else if (NSString* page = @{
               @"gangrider" : @"v2",
             }[x.pack ?: @""]) {
    v = page;
  } else if (x.pack) {
    static NSDictionary* versions = nil;
    static NSDate* read = nil;
    if (!read || -read.timeIntervalSinceNow > 5) {
      NSData* data = [NSData dataWithContentsOfFile:[PacksCache() stringByAppendingPathComponent:@"versions.json"]];
      versions = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
      read = [NSDate date];
    }
    v = [versions isKindOfClass:NSDictionary.class] ? versions[x.pack][@"version"] : nil;
  }
  if (v.length && [v rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location == NSNotFound) return nil;
  if (!v.length) return nil;
  if (IsDateVersion(v)) return v;
  if ([v hasSuffix:@"-SA"]) v = [v substringToIndex:v.length - 3];
  return [v hasPrefix:@"v"] || [v rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == 0 ? v
                                                                                                          : [@"v" stringByAppendingString:v];
}

NSString* KnownVersion(NSString* pack) {
  static NSDictionary<NSString*, NSString*>* known = @{
    @"rules" : @"v1.2", @"fairpolice" : @"v2.0.2", @"surrender" : @"v1.1", @"sidemissions" : @"2024-09-06",
    @"immerse" : @"v0.3", @"church" : @"2022-03-14",
  };
  return pack ? gCatalogVersions[pack] ?: known[pack] : nil;
}

NSString* SiteName(NSURL* url) {
  NSString* host = url.host.lowercaseString ?: @"";
  if ([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
  NSDictionary<NSString*, NSString*>* names = @{
    @"libertycity.net" : @"LibertyCity", @"libertycity.ru" : @"LibertyCity", @"mixmods.com.br" : @"MixMods",
    @"forum.mixmods.com.br" : @"MixMods", @"github.com" : @"GitHub", @"patreon.com" : @"Patreon",
    @"moddb.com" : @"ModDB", @"gtainside.com" : @"GTAinside",
    @"nexusmods.com" : @"Nexus Mods", @"gamemodding.com" : @"GameModding", @"youtube.com" : @"YouTube",
    @"mega.nz" : @"MEGA", @"drive.google.com" : @"Google Drive",
  };
  if (NSString* n = names[host]) return n;
  if ([host containsString:@"duckduckgo"] || [host containsString:@"google."]) return nil;
  NSArray<NSString*>* parts = [host componentsSeparatedByString:@"."];
  NSString* n = parts.count >= 2 ? parts[parts.count - 2] : host;
  return n.length ? [[n substringToIndex:1].uppercaseString stringByAppendingString:[n substringFromIndex:1]] : nil;
}

BOOL Recompilable(NSString* pack) {
  return [@[ @"fairpolice", @"rules" ] containsObject:pack ?: @""];
}
BOOL ModRecompiled(NSString* pack) {
  NSString* prefix = [NSString stringWithFormat:@"gist-%@-", pack];
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:PacksCache() error:nil])
    if ([f hasPrefix:prefix] && [f hasSuffix:@".cs"]) return YES;
  return NO;
}
NSString* CompiledGistRevision(NSString* pack) {
  NSString* prefix = [NSString stringWithFormat:@"gist-%@-", pack];
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:PacksCache() error:nil])
    if ([f hasPrefix:prefix] && [f hasSuffix:@".cs"])
      return [[f substringFromIndex:prefix.length] stringByDeletingPathExtension];
  return nil;
}
NSString* PinnedGistRevision(NSString* kit, NSString* pack) {
  NSString* script = [NSString stringWithContentsOfFile:[kit stringByAppendingPathComponent:@"scripts/gist-mods.sh"]
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
  for (NSString* line in [script componentsSeparatedByString:@"\n"]) {
    NSArray* f = [line componentsSeparatedByString:@"|"];
    if (f.count >= 3 && [f[0] isEqualToString:pack] && [f[2] length] >= 7) return [f[2] substringToIndex:7];
  }
  return nil;
}
BOOL ModDownloaded(NSString* pack);
BOOL FoundDownload(NSString* pack) {
  static NSMutableDictionary<NSString*, NSNumber*>* seen;
  static NSTimeInterval at = 0;
  const NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
  if (!seen || now - at > 2) {
    seen = [NSMutableDictionary new];
    at = now;
  }
  if (NSNumber* n = seen[pack]) return n.boolValue;
  const BOOL found = [ModSources()[pack][@"cache"] length] && ModDownloaded(pack);
  seen[pack] = @(found);
  return found;
}
BOOL ModDownloaded(NSString* pack) {
  NSString* name = ModSources()[pack][@"cache"];
  if (!name.length) return YES;
  if (ModRecompiled(pack)) return YES;
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:PacksCache() error:nil])
    if ([f.lowercaseString hasPrefix:name] &&
        ([f hasSuffix:@".zip"] || [f hasSuffix:@".7z"] || [f hasSuffix:@".rar"]))
      return YES;
  return NO;
}

NSString* DownloadedFile(NSString* pack) {
  NSString* name = ModSources()[pack][@"cache"];
  if (!name.length) return nil;
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
  NSString* state = [[support stringByAppendingPathComponent:@"MacAndreas"] stringByAppendingPathComponent:@"downloads.json"];
  NSData* data = [NSData dataWithContentsOfFile:state];
  NSDictionary* seen = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  NSString* best = nil;
  NSInteger bestWhen = -1;
  if ([seen isKindOfClass:NSDictionary.class])
    for (NSString* path in seen) {
      NSDictionary* e = seen[path];
      if (![e isKindOfClass:NSDictionary.class] || ![e[@"pack"] isEqual:pack] || ![fm fileExistsAtPath:path]) continue;
      if ([e[@"mtime"] integerValue] > bestWhen) {
        best = path;
        bestWhen = [e[@"mtime"] integerValue];
      }
    }
  if (best) return best;
  NSString* cache = PacksCache();
  NSDate* newest = nil;
  for (NSString* f in [fm contentsOfDirectoryAtPath:cache error:nil]) {
    if (![f.lowercaseString hasPrefix:name] ||
        !([f hasSuffix:@".zip"] || [f hasSuffix:@".7z"] || [f hasSuffix:@".rar"] || [f hasSuffix:@".cs"]))
      continue;
    NSString* p = [cache stringByAppendingPathComponent:f];
    NSDate* when = [fm attributesOfItemAtPath:p error:nil].fileModificationDate;
    if (!newest || [when compare:newest] == NSOrderedDescending) {
      newest = when;
      best = p;
    }
  }
  return best;
}

NSString* InstalledRelease(NSString* prefix) {
  NSString* cache = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas/packs"];
  NSString* carried = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"mods"];
  NSString* newest = nil;
  for (NSString* dir in @[ cache, carried ])
    for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
      if (![f hasPrefix:prefix] || ![f hasSuffix:@".zip"]) continue;
      NSString* tag = [[f substringFromIndex:prefix.length] stringByDeletingPathExtension];
      if (!newest || [tag compare:newest options:NSNumericSearch] == NSOrderedDescending) newest = tag;
    }
  return newest;
}

NSString* PlayEnvPath() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/play.env"];
}

NSTextField* Note(NSString* s, CGFloat width);
NSAttributedString* TitleLine(NSString* title, NSString* version, NSString* credit, NSArray<NSArray*>* links = nil) {
  NSMutableAttributedString* line = [[NSMutableAttributedString alloc]
      initWithString:title
          attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightSemibold],
                       NSForegroundColorAttributeName : NSColor.labelColor}];
  if (version.length)
    [line appendAttributedString:[[NSAttributedString alloc]
                                     initWithString:[@"  " stringByAppendingString:VersionText(version)]
                                         attributes:@{NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium],
                                                      NSForegroundColorAttributeName : NSColor.tertiaryLabelColor}]];
  if (credit.length) {
    NSFont* small = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    NSFont* italic = [NSFontManager.sharedFontManager convertFont:small toHaveTrait:NSItalicFontMask];
    [line appendAttributedString:[[NSAttributedString alloc]
                                     initWithString:[NSString stringWithFormat:links.count ? @"  by %@ on" : @"  by %@", credit]
                                         attributes:@{NSFontAttributeName : italic,
                                                      NSForegroundColorAttributeName : NSColor.secondaryLabelColor}]];
  }
  if (links.count && !credit.length) {
    NSFont* small = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    NSFont* italic = [NSFontManager.sharedFontManager convertFont:small toHaveTrait:NSItalicFontMask];
    [line appendAttributedString:[[NSAttributedString alloc]
                                     initWithString:@"  on"
                                         attributes:@{NSFontAttributeName : italic,
                                                      NSForegroundColorAttributeName : NSColor.secondaryLabelColor}]];
  }
  return line;
}

NSView* SiteLinks(NSArray<NSArray*>* links) {
  NSMutableArray<NSView*>* views = [NSMutableArray new];
  for (NSArray* l in links) {
    if (views.count) {
      NSTextField* dot = [NSTextField labelWithString:@"·"];
      dot.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
      dot.textColor = NSColor.secondaryLabelColor;
      [views addObject:dot];
    }
    [views addObject:[MacAndreasLink linkTo:l[1] site:l[0]]];
  }
  NSStackView* row = [NSStackView stackViewWithViews:views];
  row.spacing = 4;
  row.alignment = NSLayoutAttributeFirstBaseline;
  [row setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
  return row;
}

NSData* CatalogBytes(NSString* dir) {
  NSMutableData* all = [NSMutableData new];
  NSArray* names = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]
      sortedArrayUsingSelector:@selector(compare:)];
  for (NSString* f in names) {
    [all appendData:[f dataUsingEncoding:NSUTF8StringEncoding]];
    if (NSData* d = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:f]]) [all appendData:d];
  }
  return all;
}
void FetchCatalog(void (^done)(BOOL changed)) {
  NSURL* url = [NSURL URLWithString:@"https://codeload.github.com/Mac-Andreas/mods/tar.gz/refs/heads/main"];
  NSURLRequest* req = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                   timeoutInterval:15];
  [[NSURLSession.sharedSession downloadTaskWithRequest:req
                                     completionHandler:^(NSURL* file, NSURLResponse* r, NSError* e) {
    BOOL changed = NO;
    if (file && !e && [r isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse*)r).statusCode == 200) {
      NSFileManager* fm = NSFileManager.defaultManager;
      NSString* tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
      [fm createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];
      NSTask* t = [NSTask new];
      t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/tar"];
      t.arguments = @[ @"-xzf", file.path, @"-C", tmp, @"--include", @"*/mods/*.json" ];
      t.standardError = [NSFileHandle fileHandleWithNullDevice];
      if ([t launchAndReturnError:nil]) {
        [t waitUntilExit];
        NSString* top = [fm contentsOfDirectoryAtPath:tmp error:nil].firstObject;
        NSString* mods = top ? [[tmp stringByAppendingPathComponent:top] stringByAppendingPathComponent:@"mods"] : nil;
        NSString* dest = FetchedCatalog();
        if (mods && t.terminationStatus == 0 && ReadCatalog(mods).count &&
            ![CatalogBytes(mods) isEqualToData:CatalogBytes(dest)]) {
          [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil
                              error:nil];
          [fm removeItemAtPath:dest error:nil];
          changed = [fm moveItemAtPath:mods toPath:dest error:nil];
        }
      }
      [fm removeItemAtPath:tmp error:nil];
    }
    dispatch_async(dispatch_get_main_queue(), ^{ done(changed); });
  }] resume];
}

NSTextField* OneLine(NSTextField* t) {
  t.maximumNumberOfLines = 1;
  t.lineBreakMode = NSLineBreakByTruncatingTail;
  t.toolTip = t.stringValue.length ? t.stringValue : nil;
  return t;
}
CGFloat gLayoutWidth = 0;
NSMapTable<id, NSNumber*>* FluidTable() {
  static NSMapTable* t = [NSMapTable weakToStrongObjectsMapTable];
  return t;
}
NSLayoutConstraint* FluidC(NSView* v, CGFloat w) {
  NSLayoutConstraint* c = [v.widthAnchor constraintEqualToConstant:w];
  c.active = YES;
  if (gLayoutWidth > 0) [FluidTable() setObject:@(w - gLayoutWidth) forKey:c];
  return c;
}
void FluidWrap(NSTextField* t, CGFloat w) {
  t.preferredMaxLayoutWidth = w;
  if (gLayoutWidth > 0) [FluidTable() setObject:@(w - gLayoutWidth) forKey:t];
}
void FluidTo(CGFloat w) {
  for (id k in FluidTable().keyEnumerator.allObjects) {
    const CGFloat v = std::max<CGFloat>(40, w + [[FluidTable() objectForKey:k] doubleValue]);
    if ([k isKindOfClass:NSLayoutConstraint.class]) ((NSLayoutConstraint*)k).constant = v;
    else if ([k isKindOfClass:NSTextField.class]) ((NSTextField*)k).preferredMaxLayoutWidth = v;
  }
  gLayoutWidth = w;
}

NSTextField* Note(NSString* s, CGFloat width) {
  NSTextField* t = [NSTextField wrappingLabelWithString:s];
  t.selectable = NO;
  t.textColor = NSColor.secondaryLabelColor;
  t.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  FluidWrap(t, width);
  return t;
}

NSString* Hex(const unsigned char* md, size_t n) {
  NSMutableString* s = [NSMutableString string];
  for (size_t i = 0; i < n; i++) [s appendFormat:@"%02x", md[i]];
  return s;
}

NSString* Sha256(NSString* path) {
  NSData* data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
  if (!data) return nil;
  unsigned char md[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(data.bytes, CC_LONG(data.length), md);
  return Hex(md, sizeof md);
}

BOOL KitDocument(NSString* rel) {
  NSString* name = rel.lastPathComponent;
  return [name.pathExtension.lowercaseString isEqualToString:@"md"] || [name isEqualToString:@"LICENSE"] ||
         [rel hasPrefix:@"languages/"];
}
BOOL NotTheGame(NSString* rel) {
  if (KitDocument(rel)) return YES;
  for (NSString* own in @[ @"scripts/launcher-strings.py", @"scripts/make-dmg.sh", @"scripts/upscale.sh",
                           @"scripts/make-hd.sh", @"scripts/downgrade.py", @"scripts/gist-mods.sh",
                           @"packaging/mod-sources.tsv", @"scripts/scan-downloads.py", @"scripts/catalog-pull.sh",
                           @"scripts/gxt.py", @"scripts/translator.py", @"scripts/game-language.sh",
                           @"scripts/app-language.sh" ])
    if ([rel isEqualToString:own]) return YES;
  return [rel hasPrefix:@"tools/hd/"] || [rel hasPrefix:@"tools/npc/"] || [rel hasPrefix:@"catalog/"] ||
         [rel hasPrefix:@"tools/translate/"] || [rel hasPrefix:@"tools/madlad/"];
}

NSString* KitHashOf(NSString* kit, BOOL (*skip)(NSString*)) {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSMutableArray<NSString*>* files = [NSMutableArray new];
  for (NSString* rel in [fm enumeratorAtPath:kit]) {
    BOOL dir = NO;
    if ([fm fileExistsAtPath:[kit stringByAppendingPathComponent:rel] isDirectory:&dir] && !dir && !skip(rel))
      [files addObject:rel];
  }
  [files sortUsingSelector:@selector(compare:)];
  CC_SHA256_CTX ctx;
  CC_SHA256_Init(&ctx);
  for (NSString* rel in files) {
    const char* r = rel.UTF8String;
    CC_SHA256_Update(&ctx, r, CC_LONG(std::strlen(r) + 1));
    NSData* d = [NSData dataWithContentsOfFile:[kit stringByAppendingPathComponent:rel]];
    if (d) CC_SHA256_Update(&ctx, d.bytes, CC_LONG(d.length));
  }
  unsigned char md[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256_Final(md, &ctx);
  return Hex(md, sizeof md);
}
NSString* KitHash(NSString* kit) { return KitHashOf(kit, NotTheGame); }

BOOL SameGameKit(NSString* made, NSString* kitHash) {
  static NSMutableDictionary<NSString*, NSNumber*>* known = [NSMutableDictionary new];
  NSString* key = [NSString stringWithFormat:@"%@>%@", made, kitHash];
  @synchronized(known) {
    if (NSNumber* k = known[key]) return k.boolValue;
  }
  BOOL same = NO;
  NSString* backups =
      [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/app-backups"];
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:backups error:nil]) {
    if (![f hasSuffix:@".app"]) continue;
    NSString* kit = [backups stringByAppendingPathComponent:[f stringByAppendingPathComponent:@"Contents/Resources/project"]];
    NSString* game = KitHashOf(kit, NotTheGame);
    if ([game isEqualToString:made] || [KitHashOf(kit, KitDocument) isEqualToString:made]) {
      same = [game isEqualToString:kitHash];
      break;
    }
  }
  @synchronized(known) {
    known[key] = @(same);
  }
  return same;
}

NSString* StampKeyPath() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/stamp.key"];
}

NSString* StampKey(BOOL make) {
  NSString* k = [[NSString stringWithContentsOfFile:StampKeyPath() encoding:NSUTF8StringEncoding error:nil]
      stringByReplacingOccurrencesOfString:@"\n" withString:@""];
  if (k.length >= 32 || !make) return k.length >= 32 ? k : nil;
  [NSFileManager.defaultManager createDirectoryAtPath:StampKeyPath().stringByDeletingLastPathComponent
                          withIntermediateDirectories:YES attributes:nil error:nil];
  unsigned char r[32];
  arc4random_buf(r, sizeof r);
  NSString* made = [Hex(r, sizeof r) stringByAppendingString:@"\n"];
  const int fd = open(StampKeyPath().fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
  if (fd >= 0) {
    const char* s = made.UTF8String;
    const ssize_t n = write(fd, s, std::strlen(s));
    close(fd);
    if (n != ssize_t(std::strlen(s))) return nil;
  }
  return StampKey(NO);
}

NSImage* AlertImage(CGFloat size) {
  NSImageSymbolConfiguration* c = [[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightSemibold]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[
        NSColor.whiteColor, NSColor.systemOrangeColor
      ]]];
  return [[NSImage imageWithSystemSymbolName:@"exclamationmark.circle.fill" accessibilityDescription:@"Build again"]
      imageWithSymbolConfiguration:c];
}

NSString* DownloadText(int64_t done, int64_t total) {
  const double unit = total >= (1LL << 30) ? double(1LL << 30) : total >= (1 << 20) ? double(1 << 20) : 1024.0;
  NSString* name = total >= (1LL << 30) ? @"GB" : total >= (1 << 20) ? @"MB" : @"kB";
  done = std::min(done, total);
  return [NSString localizedStringWithFormat:@"%.1f %@ / %.1f %@ · %d%%", double(done) / unit, name,
                                             double(total) / unit, name,
                                             total > 0 ? int(100.0 * double(done) / double(total)) : 0];
}

NSString* Plural(long n, NSString* one) {
  static NSDictionary<NSString*, NSArray<NSString*>*>* forms = @{
    @"hour" : @[ @"%ld hour", @"%ld hours" ], @"minute" : @[ @"%ld minute", @"%ld minutes" ],
    @"thread" : @[ @"%ld thread", @"%ld threads" ], @"file" : @[ @"%ld file", @"%ld files" ],
  };
  if (NSArray* f = forms[one]) return [NSString stringWithFormat:f[n == 1 ? 0 : 1], n];
  return [NSString stringWithFormat:@"%ld %@%@", n, one, n == 1 ? @"" : @"s"];
}
NSString* Elapsed(double seconds) {
  const long t = std::max(0L, long(seconds)), h = t / 3600, m = t / 60 % 60, s = t % 60;
  NSString* clock;
  if (t >= 60 && s == 0)
    clock = h ? (m ? [NSString stringWithFormat:@"%@ %ld min", Plural(h, @"hour"), m] : Plural(h, @"hour"))
              : [NSString stringWithFormat:@"%ld min", m];
  else
    clock = h ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", h, m, s] : [NSString stringWithFormat:@"%ld:%02ld", m, s];
  return [NSString stringWithFormat:@"Elapsed: %@", clock];
}

NSString* TimeLeft(double seconds) {
  if (seconds < 60) return @"Estimated: < 1 minute";
  long minutes = lround(seconds / 60);
  if (minutes > 10) minutes = (minutes + 4) / 5 * 5;
  if (minutes < 60) return [NSString stringWithFormat:@"Estimated: %@", Plural(minutes, @"minute")];
  const long h = minutes / 60, m = minutes % 60;
  return m ? [NSString stringWithFormat:@"Estimated: %@ %@", Plural(h, @"hour"), Plural(m, @"minute")]
           : [NSString stringWithFormat:@"Estimated: %@", Plural(h, @"hour")];
}

NSArray<NSString*>* const kDowngraderCredit = @[ @"Downgrader", @"Ivan Potiienko", @"xxanqw" ];
NSArray<NSString*>* const kSwarcCredit = @[ @"SwARc", @"JTM-rootstorm", @"JTM-rootstorm/SwARc" ];
NSArray<NSString*>* const kGhidraCredit = @[ @"Ghidra", @"the NSA", @"NationalSecurityAgency/ghidra" ];

NSImage* GitHubMark() {
  static NSImage* mark = [] {
    NSString* svg =
        @"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 16 16\" width=\"16\" height=\"16\"><path "
        @"fill=\"#000\" d=\"M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-"
        @"1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 "
        @"1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02"
        @".08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 "
        @"1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 "
        @".21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z\"/></svg>";
    NSImage* im = [[NSImage alloc] initWithData:[svg dataUsingEncoding:NSUTF8StringEncoding]];
    if (!im) im = [NSImage imageWithSystemSymbolName:@"chevron.left.forwardslash.chevron.right" accessibilityDescription:nil];
    im.size = NSMakeSize(15, 15);
    [im setTemplate:YES];
    im.accessibilityDescription = @"GitHub";
    return im;
  }();
  return mark;
}

NSString* HmacSha256(NSString* key, NSData* data) {
  NSData* k = [key dataUsingEncoding:NSUTF8StringEncoding];
  unsigned char md[CC_SHA256_DIGEST_LENGTH];
  CCHmac(kCCHmacAlgSHA256, k.bytes, k.length, data.bytes, data.length, md);
  return Hex(md, sizeof md);
}

NSDictionary<NSString*, NSString*>* ReadStamp(NSString* dir) {
  NSString* text = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"build.stamp"]
                                             encoding:NSUTF8StringEncoding
                                                error:nil];
  const NSRange sig = [text rangeOfString:@"\nsig=" options:NSBackwardsSearch];
  NSString* key = StampKey(NO);
  if (!text || sig.location == NSNotFound || !key) return nil;
  NSString* body = [text substringToIndex:sig.location + 1];
  NSString* given = [[text substringFromIndex:NSMaxRange(sig)]
      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (![HmacSha256(key, [body dataUsingEncoding:NSUTF8StringEncoding]) isEqualToString:given]) return nil;
  NSMutableDictionary* m = [NSMutableDictionary new];
  for (NSString* line in [body componentsSeparatedByString:@"\n"]) {
    const NSRange eq = [line rangeOfString:@"="];
    if ([line hasPrefix:@"#"] || eq.location == NSNotFound) continue;
    m[[line substringToIndex:eq.location]] = [line substringFromIndex:NSMaxRange(eq)];
  }
  if (![m[@"game"] length] || ![Sha256([dir stringByAppendingPathComponent:@"sources.sha256"]) isEqualToString:m[@"sources"]])
    return nil;
  return m;
}

NSString* Md5(NSString* path) {
  NSData* data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
  if (!data) return nil;
  unsigned char md[CC_MD5_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  CC_MD5(data.bytes, CC_LONG(data.length), md);
#pragma clang diagnostic pop
  return Hex(md, sizeof md);
}

NSString* CachedDigest(NSString* path, BOOL hash, BOOL md5);
NSString* CachedSha256(NSString* path, BOOL hash) {
  return CachedDigest(path, hash, NO);
}
NSString* CachedMd5(NSString* path) {
  return CachedDigest(path, YES, YES);
}
NSString* CachedDigest(NSString* path, BOOL hash, BOOL md5) {
  NSString* key = md5 ? @"GameMD5s" : @"GameHashes";
  struct stat st;
  if (stat(path.fileSystemRepresentation, &st) != 0) return nil;
  NSString* now = [NSString stringWithFormat:@"%d:%llu:%lld:%ld.%09ld:%ld.%09ld", st.st_dev, (unsigned long long)st.st_ino,
                                             (long long)st.st_size, (long)st.st_mtimespec.tv_sec,
                                             st.st_mtimespec.tv_nsec, (long)st.st_ctimespec.tv_sec,
                                             st.st_ctimespec.tv_nsec];
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSArray* kept = [d dictionaryForKey:key][path];
  if ([kept isKindOfClass:NSArray.class] && kept.count == 2 && [kept[0] isEqual:now]) return kept[1];
  if (!hash) return nil;
  NSString* sha = md5 ? Md5(path) : Sha256(path);
  if (!sha) return nil;
  NSMutableDictionary* all = [[d dictionaryForKey:key] mutableCopy] ?: [NSMutableDictionary new];
  for (NSString* p in all.allKeys)
    if (![NSFileManager.defaultManager fileExistsAtPath:p]) [all removeObjectForKey:p];
  all[path] = @[ now, sha ];
  [d setObject:all forKey:key];
  return sha;
}

NSArray<NSString*>* const kSourcePaths =
    @[ @"src", @"manifest", @"patches", @"scripts", @"tools", @"CMakeLists.txt", @"swarc.pin", @"packaging" ];

NSArray<NSString*>* SourceLines(NSString* ws) {
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/git"];
  NSMutableArray* args = [@[ @"-C", ws, @"ls-files", @"-co", @"--exclude-standard", @"-z", @"--" ] mutableCopy];
  [args addObjectsFromArray:kSourcePaths];
  t.arguments = args;
  NSPipe* out = [NSPipe pipe];
  t.standardOutput = out;
  t.standardError = [NSFileHandle fileHandleWithNullDevice];
  if (![t launchAndReturnError:nil]) return nil;
  NSData* data = [out.fileHandleForReading readDataToEndOfFile];
  [t waitUntilExit];
  if (t.terminationStatus != 0) return nil;
  NSMutableSet<NSString*>* seen = [NSMutableSet new];
  const char* p = (const char*)data.bytes;
  for (size_t i = 0, start = 0; i < data.length; i++)
    if (!p[i]) {
      if (i > start) [seen addObject:[[NSString alloc] initWithBytes:p + start length:i - start encoding:NSUTF8StringEncoding] ?: @""];
      start = i + 1;
    }
  [seen removeObject:@""];
  NSArray* paths = [seen.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
    const int c = std::strcmp(a.UTF8String, b.UTF8String);
    return c < 0 ? NSOrderedAscending : c > 0 ? NSOrderedDescending : NSOrderedSame;
  }];
  NSMutableArray* lines = [NSMutableArray new];
  for (NSString* rel in paths) {
    NSString* full = [ws stringByAppendingPathComponent:rel];
    struct stat st;
    if (stat(full.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode)) continue;
    NSString* sha = Sha256(full);
    if (!sha) continue;
    if ([rel containsString:@"\\"] || [rel containsString:@"\n"]) {
      NSString* esc = [[rel stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
          stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
      [lines addObject:[NSString stringWithFormat:@"\\%@  %@", sha, esc]];
    } else {
      [lines addObject:[NSString stringWithFormat:@"%@  %@", sha, rel]];
    }
  }
  return lines;
}

NSDictionary<NSString*, NSString*>* SourceHashes(NSArray<NSString*>* lines) {
  NSMutableDictionary* m = [NSMutableDictionary new];
  for (NSString* l in lines) {
    const NSRange gap = [l rangeOfString:@"  "];
    if (gap.location != NSNotFound) m[[l substringFromIndex:NSMaxRange(gap)]] = [l substringToIndex:gap.location];
  }
  return m;
}

struct GameCheck {
  bool exists = false;
  bool stamped = false;
  bool hashed = false;
  bool same = false;
  NSDictionary<NSString*, NSString*>* stamp = nil;
  bool changed = false;
  NSArray<NSString*>* files = nil;
  bool unknown = false;
};

GameCheck CheckGame(NSString* app, NSString* ws, NSString* kitHash, BOOL dev, BOOL git, BOOL hash) {
  GameCheck g;
  g.exists = [NSFileManager.defaultManager fileExistsAtPath:app];
  if (!g.exists) return g;
  NSString* dir = [app stringByAppendingPathComponent:@"Contents/Resources/MacAndreas"];
  g.stamp = ReadStamp(dir);
  g.stamped = g.stamp != nil;
  if (!g.stamped) return g;
  NSString* game = CachedSha256([app stringByAppendingPathComponent:@"Contents/MacOS/game"], hash);
  g.hashed = game != nil || hash;
  g.same = [game isEqualToString:g.stamp[@"game"]] &&
           [Sha256([app stringByAppendingPathComponent:@"Contents/MacOS/SA"]) isEqualToString:g.stamp[@"script"]];
  if (dev) {
    NSArray* now = git ? SourceLines(ws) : nil;
    if (!now) {
      g.unknown = true;
      return g;
    }
    NSString* list = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"sources.sha256"]
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
    NSDictionary* then = SourceHashes([list componentsSeparatedByString:@"\n"]), *current = SourceHashes(now);
    NSMutableSet* files = [NSMutableSet new];
    for (NSString* f in then)
      if (![current[f] isEqualToString:then[f]] && !NotTheGame(f)) [files addObject:f];
    for (NSString* f in current)
      if (!then[f] && !NotTheGame(f)) [files addObject:f];
    g.files = [files.allObjects sortedArrayUsingSelector:@selector(compare:)];
    g.changed = g.files.count > 0;
  } else {
    NSString* made = g.stamp[@"kit"];
    if (![made length])
      made = [NSString stringWithContentsOfFile:[ws stringByAppendingPathComponent:@"dist/kit.sha"]
                                       encoding:NSUTF8StringEncoding
                                          error:nil];
    g.changed = ![made isEqualToString:kitHash] && !([made length] && SameGameKit(made, kitHash));
  }
  return g;
}

namespace smc {
struct Vers { char major, minor, build, reserved; uint16_t release; };
struct PLimit { uint16_t version, length; uint32_t cpu, gpu, mem; };
struct KeyInfo { uint32_t dataSize, dataType; char dataAttributes; };
struct KeyData {
  uint32_t key;
  Vers vers;
  PLimit pLimit;
  KeyInfo keyInfo;
  char result, status, data8;
  uint32_t data32;
  unsigned char bytes[32];
};
static_assert(sizeof(KeyData) == 80, "AppleSMC's key data");
constexpr char kReadInfo = 9, kReadBytes = 5;
constexpr unsigned char kKeyNotFound = 0x84;
}

int SmcFanCount() {
  void* io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
  if (!io) return -1;
  auto matching = (CFMutableDictionaryRef(*)(const char*))dlsym(io, "IOServiceMatching");
  auto service = (mach_port_t(*)(mach_port_t, CFDictionaryRef))dlsym(io, "IOServiceGetMatchingService");
  auto open = (kern_return_t(*)(mach_port_t, task_port_t, uint32_t, mach_port_t*))dlsym(io, "IOServiceOpen");
  auto close = (kern_return_t(*)(mach_port_t))dlsym(io, "IOServiceClose");
  auto release = (kern_return_t(*)(mach_port_t))dlsym(io, "IOObjectRelease");
  auto call = (kern_return_t(*)(mach_port_t, uint32_t, const void*, size_t, void*, size_t*))dlsym(
      io, "IOConnectCallStructMethod");
  if (!matching || !service || !open || !close || !release || !call) return -1;
  const mach_port_t svc = service(0, matching("AppleSMC"));
  if (!svc) return -1;
  mach_port_t conn = 0;
  if (open(svc, mach_task_self(), 0, &conn) != KERN_SUCCESS) {
    release(svc);
    return -1;
  }
  auto read = [&](const char* k, unsigned char* out) -> int {
    smc::KeyData in{}, info{}, val{};
    in.key = (uint32_t(uint8_t(k[0])) << 24) | (uint32_t(uint8_t(k[1])) << 16) | (uint32_t(uint8_t(k[2])) << 8) |
             uint32_t(uint8_t(k[3]));
    in.data8 = smc::kReadInfo;
    size_t n = sizeof info;
    if (call(conn, 2, &in, sizeof in, &info, &n) != KERN_SUCCESS) return -1;
    if ((unsigned char)info.result == smc::kKeyNotFound) return 1;
    if (info.result || !info.keyInfo.dataSize) return -1;
    in.keyInfo.dataSize = info.keyInfo.dataSize;
    in.data8 = smc::kReadBytes;
    n = sizeof val;
    if (call(conn, 2, &in, sizeof in, &val, &n) != KERN_SUCCESS || val.result) return -1;
    std::memcpy(out, val.bytes, 4);
    return 0;
  };
  unsigned char keys[4] = {}, fans[4] = {};
  int count = -1;
  if (read("#KEY", keys) == 0) {
    const int r = read("FNum", fans);
    count = r == 0 ? fans[0] : r == 1 ? 0 : -1;
  }
  close(conn);
  release(svc);
  return count;
}

NSString* MacModel() {
  char model[64] = {};
  size_t n = sizeof model - 1;
  return sysctlbyname("hw.model", model, &n, nullptr, 0) == 0 ? @(model) : @"";
}

BOOL HasFan() {
  static int fans = [] {
    NSString* test = [NSUserDefaults.standardUserDefaults stringForKey:@"TestFans"];
    if (test.length) return test.intValue;
    const int n = SmcFanCount();
    if (n >= 0) return n;
    NSString* m = MacModel();
    NSSet* airs = [NSSet setWithArray:@[ @"Mac14,2", @"Mac14,15", @"Mac15,12", @"Mac15,13", @"Mac16,12", @"Mac16,13" ]];
    return [m hasPrefix:@"MacBookAir"] || [airs containsObject:m] ? 0 : 1;
  }();
  return fans > 0;
}

constexpr long long kExeSize = 14383616;

NSString* const kCommon10SHA256 = @"a559aa772fd136379155efa71f00c47aad34bbfeae6196b0fe1047d0645cbd26";
NSString* const kCommon10Label = @"1.0 US (MacAndreas adds its skip-intro patch)";

BOOL IsOurExe(NSString* path) {
  NSDictionary* a = path.length ? [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] : nil;
  return a && (long long)a.fileSize == kExeSize && [CachedSha256(path, YES) isEqualToString:kExeSHA256];
}
BOOL IsCommon10Exe(NSString* path) {
  NSDictionary* a = path.length ? [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] : nil;
  return a && (long long)a.fileSize == kExeSize && [CachedSha256(path, YES) isEqualToString:kCommon10SHA256];
}
BOOL IsExe10(NSString* path) {
  return IsOurExe(path) || IsCommon10Exe(path);
}

BOOL KnownEditionExe(NSString* path);
NSString* ExeIn(NSString* dir, BOOL any) {
  if (!dir.length) return nil;
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString *best = nil, *sized = nil, *largest = nil;
  int rank = 3;
  unsigned long long most = 0;
  for (NSString* f in [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
    if ([f.pathExtension caseInsensitiveCompare:@"exe"] != NSOrderedSame) continue;
    NSString* p = [dir stringByAppendingPathComponent:f];
    NSDictionary* a = [fm attributesOfItemAtPath:p error:nil];
    if (![a.fileType isEqualToString:NSFileTypeRegular]) continue;
    const int r = IsOurExe(p) ? 0 : IsCommon10Exe(p) ? 1 : KnownEditionExe(p) ? 2 : 3;
    if (r < rank) best = p, rank = r;
    if ((long long)a.fileSize == kExeSize && !sized) sized = p;
    if (a.fileSize > most) most = a.fileSize, largest = p;
  }
  return best ?: sized ?: (any ? largest : nil);
}
NSString* GameExeIn(NSString* dir) {
  return ExeIn(dir, YES);
}

NSString* FileIn(NSString* dir, NSString* name) {
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil])
    if ([f caseInsensitiveCompare:name] == NSOrderedSame) return [dir stringByAppendingPathComponent:f];
  return nil;
}

NSString* GameVorbisFile(NSString* dir) {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* dll = FileIn(dir, @"vorbisFile.dll");
  if (dll && [fm attributesOfItemAtPath:dll error:nil].fileSize >= 20000) return dll;
  NSString* orig = FileIn(dir, @"vorbisFile_o.dll");
  if (orig && [fm attributesOfItemAtPath:orig error:nil].fileSize >= 20000) return orig;
  return nil;
}

struct Install {
  NSString* path;
  NSString* label;
};

std::vector<Install> FindInstalls(NSString* root) {
  NSFileManager* fm = NSFileManager.defaultManager;
  std::vector<Install> launcher, steam;
  auto add = [&](std::vector<Install>& to, NSString* path, NSString* kind, NSString* bottle) {
    path = path.stringByStandardizingPath;
    for (NSString* d in @[ @"models", @"data", @"audio", @"anim", @"text" ])
      if (![fm fileExistsAtPath:[path stringByAppendingPathComponent:d]]) return;
    if (!ExeIn(path, NO)) return;
    for (const Install& i : launcher) if ([i.path isEqualToString:path]) return;
    for (const Install& i : steam) if ([i.path isEqualToString:path]) return;
    to.push_back({path, [NSString stringWithFormat:@"SA (CrossOver - %@)%@", kind, bottle]});
  };
  NSArray* bottles = [[fm contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(compare:)];
  for (NSString* b in bottles) {
    if ([b hasPrefix:@"."]) continue;
    NSString* drive = [[root stringByAppendingPathComponent:b] stringByAppendingPathComponent:@"drive_c"];
    for (NSString* pf in @[ @"Program Files", @"Program Files (x86)" ]) {
      NSString* programs = [drive stringByAppendingPathComponent:pf];
      for (NSString* maker in [[fm contentsOfDirectoryAtPath:programs error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
        if ([maker isEqualToString:@"Steam"]) continue;
        NSString* m = [programs stringByAppendingPathComponent:maker];
        for (NSString* g in [[fm contentsOfDirectoryAtPath:m error:nil] sortedArrayUsingSelector:@selector(compare:)])
          add(launcher, [m stringByAppendingPathComponent:g], @"Launcher", b);
      }
      NSString* st = [drive stringByAppendingPathComponent:[pf stringByAppendingPathComponent:@"Steam"]];
      NSMutableArray* libraries = [NSMutableArray arrayWithObject:st];
      NSString* vdf = [NSString stringWithContentsOfFile:[st stringByAppendingPathComponent:@"steamapps/libraryfolders.vdf"]
                                                encoding:NSUTF8StringEncoding error:nil];
      for (NSString* line in [vdf componentsSeparatedByString:@"\n"]) {
        NSArray* q = [line componentsSeparatedByString:@"\""];
        if (q.count < 4 || ![q[1] isEqualToString:@"path"]) continue;
        NSString* win = [q[3] stringByReplacingOccurrencesOfString:@"\\\\" withString:@"\\"];
        if (win.length < 2 || [win characterAtIndex:1] != ':') continue;
        NSString* letter = [win substringToIndex:1].lowercaseString;
        NSString* base = [letter isEqualToString:@"c"]
                             ? drive
                             : [[root stringByAppendingPathComponent:b]
                                   stringByAppendingPathComponent:[@"dosdevices" stringByAppendingPathComponent:
                                                                       [letter stringByAppendingString:@":"]]];
        NSString* rest = [[win substringFromIndex:2] stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
        [libraries addObject:[base stringByAppendingPathComponent:rest]];
      }
      for (NSString* lib in libraries) {
        NSString* common = [lib stringByAppendingPathComponent:@"steamapps/common"];
        for (NSString* g in [[fm contentsOfDirectoryAtPath:common error:nil] sortedArrayUsingSelector:@selector(compare:)])
          add(steam, [common stringByAppendingPathComponent:g], @"Steam", b);
      }
    }
  }
  std::vector<Install> all = launcher;
  all.insert(all.end(), steam.begin(), steam.end());
  std::vector<Install> named = all;
  for (Install& i : named) {
    const NSRange r = [i.label rangeOfString:@")"];
    NSString *label = [i.label substringToIndex:NSMaxRange(r)], *bottle = [i.label substringFromIndex:NSMaxRange(r)];
    int same = 0;
    for (const Install& j : all) same += [j.label hasPrefix:label];
    i.label = same > 1 ? [NSString stringWithFormat:@"%@, bottle %@)", [label substringToIndex:label.length - 1], bottle]
                       : label;
  }
  return named;
}

NSString* const kDowngraderPage = @"https://github.com/xxanqw";
NSString* const kPatchesURL = @"https://files.xxanqw.me/s/ARC9NX3rm5";
NSString* const kPatchesSHA256 = @"bb974902ba4c8e188c38e25009112299b52ef63df5493c41ab6592971947e243";
NSString* const kPatchesRelease = @"steam-r2-global-german-v2-complete";
constexpr long long kPatchesBytes = 879452453;
NSString* const kExeMD5 = @"9369501599574d19ac93de41547c4ec1";
NSString* const kCommon10MD5 = @"170b3a9108687b26da2d8901c6948a18";
NSString* const kLauncherSHA256 = @"73b4195d442f5e0ff82bbd27bc21c60c14acc215d4121fd19718a308785d273e";
NSDictionary<NSString*, NSString*>* SteamEditions() {
  return @{
    @"5bfd4dd83989a8264de4b8e771f237fd" : @"Steam",
    @"d9cb35c898d3298ca904a63e10ee18d7" : @"Steam, German",
    @"d9cb35c898d3298ca904a63e10ee18d9" : @"Steam, German",
  };
}

BOOL KnownEditionExe(NSString* path) {
  NSString* md5 = CachedMd5(path);
  return SteamEditions()[md5] || [md5 isEqualToString:kCommon10MD5] || [md5 isEqualToString:@"2b5066bd4097ac2944ce6a9cf8fe5677"] ||
         [CachedSha256(path, YES) isEqualToString:kLauncherSHA256];
}

NSString* DowngraderDir() {
  NSString* t = [NSUserDefaults.standardUserDefaults stringForKey:@"DowngraderDir"];
  return t.length ? t.stringByExpandingTildeInPath
                  : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas/downgrader"];
}
NSString* PatchesDir() {
  return [DowngraderDir() stringByAppendingPathComponent:@"Patches"];
}

NSDictionary* PatchesManifest() {
  NSData* data = [NSData dataWithContentsOfFile:[PatchesDir() stringByAppendingPathComponent:@"manifest.json"]];
  NSDictionary* m = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![m isKindOfClass:NSDictionary.class] || ![m[@"version"] isEqual:@"2.1"] ||
      ![m[@"release_id"] isEqual:kPatchesRelease] || ![m[@"files"] isKindOfClass:NSArray.class])
    return nil;
  NSMutableSet* ids = [NSMutableSet new];
  for (NSDictionary* v in m[@"source_versions"]) [ids addObject:v[@"id"] ?: @""];
  if (![ids containsObject:@"steam_r2_global"] || ![ids containsObject:@"steam_r2_german"]) return nil;
  NSFileManager* fm = NSFileManager.defaultManager;
  for (NSDictionary* f in m[@"files"]) {
    NSMutableArray* assets = [NSMutableArray new];
    if ([f[@"action"] isEqual:@"copy"]) [assets addObject:f[@"payload"] ?: f[@"path"] ?: @""];
    for (NSDictionary* src in f[@"sources"])
      if ([src[@"patch"] length]) [assets addObject:src[@"patch"]];
    for (NSString* a in assets)
      if ([a containsString:@".."] || ![fm fileExistsAtPath:[PatchesDir() stringByAppendingPathComponent:a]]) return nil;
  }
  return m;
}

NSString* DowngradeExeMD5(NSDictionary* manifest) {
  for (NSDictionary* f in manifest[@"files"])
    if ([f[@"action"] isEqual:@"copy"]) return [f[@"target_hash"] lowercaseString];
  return kCommon10MD5;
}

NSString* GameCopyDir() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas/game"];
}
NSString* GameExeHash(NSString* dir);
NSString* CopyMark(NSString* gameDir) {
  NSString* build = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"0";
  return [NSString stringWithFormat:@"source=%@\nexe=%@\nbuild=%@\n", gameDir.stringByStandardizingPath,
                                    GameExeHash(gameDir) ?: @"", build];
}

struct Edition {
  NSString* name = nil;
  NSString* store = nil, *version = nil;
  bool steam = false;
  bool launcher = false;
  bool downgradable = false;
  bool ours = false;
};
Edition EditionOf(NSString* dir) {
  Edition e;
  NSString* test = [NSUserDefaults.standardUserDefaults stringForKey:@"TestSteamMD5"];
  NSDictionary* steam = SteamEditions();
  if (NSString* exe = GameExeIn(dir)) {
    if (IsOurExe(exe)) {
      e.name = @"1.0 US", e.ours = true;
      return e;
    }
    NSString* md5 = CachedMd5(exe);
    if (steam[md5] || (test.length && [md5 isEqualToString:test.lowercaseString])) {
      e.store = @"Steam", e.version = steam[md5] ?: @"Steam";
      e.name = e.version, e.steam = true;
      e.downgradable = true;
      return e;
    }
    if ([md5 isEqualToString:kCommon10MD5]) {
      e.name = kCommon10Label;
      return e;
    }
    if ([CachedSha256(exe, YES) isEqualToString:kLauncherSHA256]) {
      e.store = @"Launcher", e.version = @"Launcher";
      e.name = e.store, e.launcher = true;
      e.downgradable = true;
      return e;
    }
    if (!e.name) e.name = @"Unknown version";
  }
  return e;
}

NSString* GameExeHash(NSString* dir) {
  NSString* exe = GameExeIn(dir);
  return exe ? CachedSha256(exe, YES) : nil;
}

NSString* ReadyCopy(NSString* gameDir) {
  if (!gameDir.length) return nil;
  NSString* d = GameCopyDir();
  NSString* mark = [NSString stringWithContentsOfFile:[d stringByAppendingPathComponent:@".macandreas-copy"]
                                             encoding:NSUTF8StringEncoding
                                                error:nil];
  if (![mark isEqualToString:CopyMark(gameDir)]) return nil;
  return EditionOf(gameDir).downgradable && !IsOurExe(GameExeIn(d)) ? nil : d;
}

NSString* EditionText(NSString* dir, BOOL row) {
  const Edition ed = EditionOf(dir);
  if (!ed.name) return @"";
  if (!ed.downgradable || !ed.store || !ReadyCopy(dir)) return ed.name;
  return row ? [NSString stringWithFormat:@"%@ · downgraded", ed.store] : [NSString stringWithFormat:@"%@, downgraded", ed.store];
}

NSString* const kMakeCopy = @
    "set -u\n"
    "copy=$1 game=$2 mark=$3 patches=$4 need=$5; shift 5\n"
    "if [ -f \"$copy/.macandreas-copy\" ] && [ \"$(cat \"$copy/.macandreas-copy\")\" = \"$(printf '%s' \"$mark\")\" ]; then\n"
    "  echo \"== Using MacAndreas's copy of your game (made before; your folder is only read)\"\n"
    "else\n"
    "  new=\"$copy.new\"\n"
    "  echo \"== Copying your game for the build (MacAndreas's own copy: your folder is only read)\"\n"
    "  mkdir -p \"$(dirname \"$copy\")\" && rm -rf \"$new\"\n"
    "  cp -c -R \"$game\" \"$new\" 2> /dev/null || { rm -rf \"$new\"; cp -R \"$game\" \"$new\"; } || {\n"
    "    rm -rf \"$new\"; echo \"Couldn't copy $game.\" >&2; exit 1; }\n"
    "  chmod -R u+w \"$new\" 2> /dev/null\n"
    "  v=$(find \"$new\" -maxdepth 1 -iname vorbisFile.dll | head -1)\n"
    "  o=$(find \"$new\" -maxdepth 1 -iname vorbisFile_o.dll | head -1)\n"
    "  if [ -n \"$v\" ] && [ -n \"$o\" ] && [ \"$(stat -f %z \"$v\")\" -lt 20000 ] && [ \"$(stat -f %z \"$o\")\" -ge 20000 ]; then\n"
    "    echo \"vorbisFile.dll there is a launcher's loader: the game's own (vorbisFile_o.dll) is used.\"\n"
    "    rm -f \"$v\" && { cp -c \"$o\" \"$new/vorbisFile.dll\" 2> /dev/null || cp \"$o\" \"$new/vorbisFile.dll\"; }\n"
    "  fi\n"
    "  if [ -n \"$patches\" ]; then\n"
    "    echo \"== Downgrading MacAndreas's copy of your game to 1.0\"\n"
    "    /usr/bin/python3 -I scripts/downgrade.py \"$new\" \"$patches\" --need-exe \"$need\" || { rm -rf \"$new\"; exit 1; }\n"
    "  fi\n"
    "  rm -rf \"$copy\" \"$copy-exe\" && mv \"$new\" \"$copy\" && printf '%s' \"$mark\" > \"$copy/.macandreas-copy\" || exit 1\n"
    "  rm -rf \"$(dirname \"$copy\")/downgraded\"\n"
    "  echo \"MacAndreas's copy of your game is ready: kept in its caches for the next builds.\"\n"
    "fi\n"
    "[ $# -eq 0 ] || exec \"$@\"\n";

NSString* CachesDir() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas"];
}

NSString* const kGetSkyGfx = @
    "set -u\n"
    "CACHE=\"$HOME/Library/Caches/MacAndreas/packs\"; mkdir -p \"$CACHE\"\n"
    "list=$(/usr/bin/curl -fsSL -H 'User-Agent: MacAndreas' \"https://api.github.com/repos/aap/skygfx/releases?per_page=10\") || {\n"
    "  echo \"GitHub didn't answer (offline, or its limit for now): try again later.\" >&2; exit 1; }\n"
    "sg=$(printf '%s' \"$list\" | /usr/bin/python3 -I -c 'import json,sys\n"
    "for r in json.load(sys.stdin):\n"
    "    if r[\"draft\"] or r[\"prerelease\"]: continue\n"
    "    for a in r[\"assets\"]:\n"
    "        if \"SA\" in a[\"name\"] and a[\"name\"].endswith(\".zip\"):\n"
    "            print(r[\"tag_name\"], a[\"browser_download_url\"]); sys.exit()' 2> /dev/null)\n"
    "[ -n \"$sg\" ] || { echo \"No SkyGfx release for SA found on GitHub.\" >&2; exit 1; }\n"
    "tag=${sg%% *}; url=${sg#* }\n"
    "[ -f \"$CACHE/skygfx-$tag.zip\" ] && exit 0\n"
    "/usr/bin/curl -fsSL -o \"$CACHE/.skygfx.zip\" \"$url\" || {\n"
    "  rm -f \"$CACHE/.skygfx.zip\"; echo \"SkyGfx's download failed (offline?): try again.\" >&2; exit 1; }\n"
    "rm -f \"$CACHE\"/skygfx-*.zip && mv \"$CACHE/.skygfx.zip\" \"$CACHE/skygfx-$tag.zip\"\n";

void RemoveCopy(NSString* copy) {
  if (![copy.lastPathComponent hasPrefix:@"game-"] || ![copy hasPrefix:CachesDir()]) return;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    [NSFileManager.defaultManager removeItemAtPath:copy error:nil];
    [NSFileManager.defaultManager removeItemAtPath:[copy stringByAppendingString:@"-exe"] error:nil];
  });
}


NSString* const kNormaliseExe = @
    "src=$1 dst=$2; shift 2\n"
    "echo \"== Your .exe is the common 1.0 US exe: MacAndreas adds its intro-skip patch to a copy\"\n"
    "mkdir -p \"$(dirname \"$dst\")\" && /usr/bin/python3 -I scripts/exe-normalise.py \"$src\" \"$dst\" || exit 1\n"
    "exec \"$@\"\n";

static BOOL BuildRunning() {
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/pgrep"];
  t.arguments = @[ @"-f", @"scripts/(build|make-app|prepare-play|make-packs|asi-learn|lift)\\.sh" ];
  t.standardOutput = NSFileHandle.fileHandleWithNullDevice;
  t.standardError = NSFileHandle.fileHandleWithNullDevice;
  if (![t launchAndReturnError:nil]) return YES;
  [t waitUntilExit];
  return t.terminationStatus != 1;
}
void RemoveOldLeftovers() {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSFileManager* fm = NSFileManager.defaultManager;
    NSString* support = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas"];
    for (NSString* n in @[ @"Patches", @"DowngradeRepo", @"packs" ])
      [fm removeItemAtPath:[support stringByAppendingPathComponent:n] error:nil];
    NSRegularExpression* retired = [NSRegularExpression
        regularExpressionWithPattern:@"^(github-ghrain-|sa-hd-movies|remastered-cj-|electrica-|restored-mailboxes|"
                                     @"wind-project|round-wheels|quality-objects|proper-vehicles-retex|rastitelnost-|"
                                     @"starry-skies|moving-moon|original-peds-vary)"
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
    NSRegularExpression* built = [NSRegularExpression
        regularExpressionWithPattern:@"^(nightsky|rainfx|photocamera|birds3d|frameratevigilante)-([0-9a-f]{7})\\.[a-z]+$"
                             options:0
                               error:nil];
    NSRegularExpression* release = [NSRegularExpression regularExpressionWithPattern:@"^(github-[a-z0-9]+)-.+\\.zip$"
                                                                             options:0
                                                                               error:nil];
    NSString* packs = [CachesDir() stringByAppendingPathComponent:@"packs"];
    NSArray<NSString*>* names = [fm contentsOfDirectoryAtPath:packs error:nil] ?: @[];
    auto when = [&](NSString* n) {
      return [[fm attributesOfItemAtPath:[packs stringByAppendingPathComponent:n] error:nil] fileModificationDate] ?:
             NSDate.distantPast;
    };
    NSMutableSet<NSString*>* held = [NSMutableSet new];
    NSString* heldList = [NSString
        stringWithContentsOfFile:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"project/packaging/held-mods.txt"]
                        encoding:NSUTF8StringEncoding
                           error:nil];
    for (NSString* line in [heldList componentsSeparatedByString:@"\n"]) {
      NSArray<NSString*>* w = [line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
      if (w.count >= 2 && w[0].length && ![w[0] hasPrefix:@"#"] && w[1].length)
        [held addObject:[NSString stringWithFormat:@"github-%@-%@.zip", w[0], w[1]]];
    }
    NSMutableDictionary<NSString*, NSString*>* newest = [NSMutableDictionary new];
    for (NSString* n in names) {
      const NSRange all = NSMakeRange(0, n.length);
      if (NSTextCheckingResult* m = [built firstMatchInString:n options:0 range:all]; m && [n hasSuffix:@".asi"]) {
        NSString* k = [n substringWithRange:[m rangeAtIndex:1]];
        NSString* was = newest[k];
        if (!was || [when(n) compare:when([NSString stringWithFormat:@"%@-%@.asi", k, was])] == NSOrderedDescending)
          newest[k] = [n substringWithRange:[m rangeAtIndex:2]];
      } else if (NSTextCheckingResult* r = [release firstMatchInString:n options:0 range:all]) {
        NSString* k = [n substringWithRange:[r rangeAtIndex:1]];
        if (!newest[k] || [n compare:newest[k] options:NSNumericSearch] == NSOrderedDescending) newest[k] = n;
      }
    }
    for (NSString* n in names) {
      const NSRange all = NSMakeRange(0, n.length);
      BOOL old = [retired firstMatchInString:n options:0 range:all] != nil;
      if (NSTextCheckingResult* m = [built firstMatchInString:n options:0 range:all]) {
        NSString* keep = newest[[n substringWithRange:[m rangeAtIndex:1]]];
        old = old || (keep && ![[n substringWithRange:[m rangeAtIndex:2]] isEqualToString:keep]);
      } else if (NSTextCheckingResult* r = [release firstMatchInString:n options:0 range:all]) {
        old = old || (![newest[[n substringWithRange:[r rangeAtIndex:1]]] isEqualToString:n] && ![held containsObject:n]);
      }
      if (old) [fm removeItemAtPath:[packs stringByAppendingPathComponent:n] error:nil];
    }
    NSString* previous = [CachesDir() stringByAppendingPathComponent:@"previous"];
    for (NSString* n in [fm contentsOfDirectoryAtPath:previous error:nil])
      if ([retired firstMatchInString:n options:0 range:NSMakeRange(0, n.length)])
        [fm removeItemAtPath:[previous stringByAppendingPathComponent:n] error:nil];
    NSArray<NSString*>* apps = @[ @"/Applications", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"] ];
    BOOL installed = NO;
    for (NSString* d in apps) installed = installed || [fm fileExistsAtPath:[d stringByAppendingPathComponent:@"SA.app"]];
    if (installed && !BuildRunning()) {
      for (NSString* w in @[ [support stringByAppendingPathComponent:@"build"], [CachesDir() stringByAppendingPathComponent:@"build"] ])
        [fm removeItemAtPath:[w stringByAppendingPathComponent:@"dist/SA.app"] error:nil];
      for (NSString* d in apps) [fm removeItemAtPath:[d stringByAppendingPathComponent:@".MacAndreas-install"] error:nil];
    }
  });
}

void RemoveLeftCopies() {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSFileManager* fm = NSFileManager.defaultManager;
    for (NSString* n in [fm contentsOfDirectoryAtPath:CachesDir() error:nil]) {
      NSArray* parts = [n componentsSeparatedByString:@"-"];
      if (parts.count < 3 || ![parts[0] isEqualToString:@"game"]) continue;
      const pid_t pid = [parts[1] intValue];
      if (pid > 0 && (kill(pid, 0) == 0 || errno != ESRCH)) continue;
      [fm removeItemAtPath:[CachesDir() stringByAppendingPathComponent:n] error:nil];
    }
  });
}

NSString* UserFilesName(NSString* exe) {
  NSData* data = exe.length ? [NSData dataWithContentsOfFile:exe options:NSDataReadingMappedIfSafe error:nil] : nil;
  if (!data.length) return nil;
  const char* bytes = (const char*)data.bytes;
  NSData* tail = [@" User Files" dataUsingEncoding:NSASCIIStringEncoding];
  NSRange r = NSMakeRange(0, data.length);
  for (NSRange at; (at = [data rangeOfData:tail options:0 range:r]).location != NSNotFound;
       r = NSMakeRange(NSMaxRange(at), data.length - NSMaxRange(at))) {
    if (NSMaxRange(at) >= data.length || bytes[NSMaxRange(at)] != 0) continue;
    NSUInteger start = at.location;
    while (start > 0 && bytes[start - 1] >= 0x20 && bytes[start - 1] < 0x7f && bytes[start - 1] != '\\') start--;
    if (start > 0 && bytes[start - 1] == '\\' && start < at.location)
      return [[NSString alloc] initWithBytes:bytes + start length:NSMaxRange(at) - start encoding:NSASCIIStringEncoding];
  }
  return nil;
}

NSString* const kUserFilesKey = @"UserFilesName";
NSString* SavesDir() {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSString* name = [d stringForKey:kUserFilesKey];
  if (!name.length) {
    NSMutableArray* dirs = [NSMutableArray new];
    for (NSString* app in @[ @"/Applications/SA.app", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/SA.app"] ])
      [dirs addObject:[app stringByAppendingPathComponent:@"Contents/Resources/game"]];
    if (NSString* g = [d stringForKey:kGameDirKey]) [dirs addObject:g];
    for (NSString* dir in dirs)
      if ((name = UserFilesName(GameExeIn(dir))).length) {
        [d setObject:name forKey:kUserFilesKey];
        break;
      }
  }
  NSString* docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/MacAndreas"];
  return name.length ? [docs stringByAppendingPathComponent:name] : docs;
}

NSString* CloudSaves() {
  NSString* drive = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Mobile Documents/com~apple~CloudDocs"];
  BOOL dir = NO;
  if (![NSFileManager.defaultManager fileExistsAtPath:drive isDirectory:&dir] || !dir) return nil;
  return [drive stringByAppendingPathComponent:@"MacAndreas/Saves"];
}

BOOL IsSave(NSString* name) {
  return [name rangeOfString:@"^[A-Za-z]*sf[0-9]+\\.b$" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch]
             .location != NSNotFound;
}

double MTime(NSString* path) {
  struct stat st;
  if (stat(path.fileSystemRepresentation, &st) != 0) return 0;
  return double(st.st_mtimespec.tv_sec) + double(st.st_mtimespec.tv_nsec) / 1e9;
}

void SetMTime(NSString* path, double t) {
  [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate : [NSDate dateWithTimeIntervalSince1970:t]}
                                 ofItemAtPath:path
                                        error:nil];
}

BOOL CopyOver(NSString* src, NSString* dst) {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* tmp = [dst stringByAppendingString:@".macandreas-tmp"];
  [fm removeItemAtPath:tmp error:nil];
  if (![fm copyItemAtPath:src toPath:tmp error:nil]) return NO;
  [fm removeItemAtPath:dst error:nil];
  return [fm moveItemAtPath:tmp toPath:dst error:nil];
}

int SyncSaves(BOOL up) {
  NSString* cloud = CloudSaves();
  if (!cloud) {
    std::fprintf(stderr, "saves: iCloud Drive is off: nothing synced\n");
    return 0;
  }
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* local = SavesDir();
  [fm createDirectoryAtPath:cloud withIntermediateDirectories:YES attributes:nil error:nil];
  [fm createDirectoryAtPath:local withIntermediateDirectories:YES attributes:nil error:nil];
  NSString* device = NSHost.currentHost.localizedName ?: @"Mac";
  NSDateFormatter* f = [NSDateFormatter new];
  f.dateFormat = @"yyyy-MM-dd HH.mm.ss";
  NSString* backups = [[cloud stringByAppendingPathComponent:@"Backups"]
      stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@", [f stringFromDate:NSDate.date], device]];
  auto backup = ^(NSString* path) {
    if (![fm fileExistsAtPath:path]) return;
    [fm createDirectoryAtPath:backups withIntermediateDirectories:YES attributes:nil error:nil];
    [fm copyItemAtPath:path toPath:[backups stringByAppendingPathComponent:path.lastPathComponent] error:nil];
  };
  auto sidecar = ^NSDictionary*(NSString* name) {
    NSData* d = [NSData dataWithContentsOfFile:[cloud stringByAppendingPathComponent:[name stringByAppendingString:@".json"]]];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [j isKindOfClass:NSDictionary.class] ? j : nil;
  };
  int moved = 0;
  if (!up) {
    for (NSString* n in [fm contentsOfDirectoryAtPath:cloud error:nil]) {
      if (!IsSave(n)) continue;
      NSDictionary* s = sidecar(n);
      if (!s) continue;
      NSString* c = [cloud stringByAppendingPathComponent:n];
      NSString* l = [local stringByAppendingPathComponent:n];
      const double t = [s[@"time"] doubleValue];
      if ([fm fileExistsAtPath:l] && MTime(l) >= t - 1) continue;
      [fm startDownloadingUbiquitousItemAtURL:[NSURL fileURLWithPath:c] error:nil];
      if (![Sha256(c) isEqualToString:s[@"sha256"]]) continue;
      backup(l);
      if (CopyOver(c, l)) {
        SetMTime(l, t);
        moved++;
      }
    }
  } else {
    for (NSString* n in [fm contentsOfDirectoryAtPath:local error:nil]) {
      if (!IsSave(n)) continue;
      NSString* l = [local stringByAppendingPathComponent:n];
      NSString* c = [cloud stringByAppendingPathComponent:n];
      const double t = MTime(l);
      NSDictionary* s = sidecar(n);
      if (s && [s[@"time"] doubleValue] >= t - 1) continue;
      backup(c);
      if (!CopyOver(l, c)) continue;
      NSDictionary* j = @{@"time" : @(t), @"sha256" : Sha256(l) ?: @"", @"device" : device};
      [[NSJSONSerialization dataWithJSONObject:j options:NSJSONWritingPrettyPrinted error:nil]
          writeToFile:[c stringByAppendingString:@".json"]
           atomically:YES];
      moved++;
    }
  }
  std::fprintf(stderr, "saves: %d %s iCloud Drive\n", moved, up ? "copied to" : "copied from");
  return 0;
}

}

NSString* const kAppLanguageKey = @"AppLanguage";
static NSDictionary<NSString*, NSString*>* gWords;
static NSDictionary<NSString*, NSString*>* gTrimmedWords;
static NSArray<NSArray*>* gPatterns;
static NSCache<NSString*, NSString*>* gTranslated;

NSString* UserLanguagesDir() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/languages"];
}
NSArray<NSString*>* LanguageFolders() {
  NSMutableArray* dirs = [NSMutableArray new];
  NSString* res = NSBundle.mainBundle.resourcePath;
  [dirs addObject:[res stringByAppendingPathComponent:@"project/languages"]];
  [dirs addObject:[res stringByAppendingPathComponent:@"languages"]];
  NSString* ws = [NSUserDefaults.standardUserDefaults stringForKey:@"workspace"];
  if (ws.length) [dirs addObject:[ws stringByAppendingPathComponent:@"languages"]];
  [dirs addObject:UserLanguagesDir()];
  return dirs;
}
NSDictionary<NSString*, NSString*>* Languages() {
  static NSDictionary* found = [] {
    NSMutableDictionary* out = [NSMutableDictionary new];
    for (NSString* dir in LanguageFolders())
      for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        if (![f hasSuffix:@".json"] || [f hasPrefix:@"_"] || out[f.stringByDeletingPathExtension]) continue;
        NSData* data = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:f]];
        NSDictionary* j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([j isKindOfClass:NSDictionary.class] && [j[@"language"] isKindOfClass:NSString.class])
          out[f.stringByDeletingPathExtension] = j[@"language"];
      }
    return [out copy];
  }();
  return found;
}
NSString* ShownLanguage() {
  NSString* chosen = [NSUserDefaults.standardUserDefaults stringForKey:kAppLanguageKey];
  if ([chosen isEqualToString:@"en"]) return nil;
  if (chosen.length) return Languages()[chosen] ? chosen : nil;
  for (NSString* l in NSLocale.preferredLanguages) {
    NSMutableArray* parts = [[l componentsSeparatedByString:@"-"] mutableCopy];
    if ([[parts.firstObject lowercaseString] isEqualToString:@"en"]) {
      if (parts.count < 2) return nil;
      NSString* code = [@"en-" stringByAppendingString:parts.lastObject];
      for (NSString* have in Languages())
        if ([have caseInsensitiveCompare:code] == NSOrderedSame) return have;
      return nil;
    }
    while (parts.count) {
      NSString* code = [parts componentsJoinedByString:@"-"];
      for (NSString* have in Languages())
        if ([have caseInsensitiveCompare:code] == NSOrderedSame) return have;
      [parts removeLastObject];
    }
  }
  return nil;
}
NSDictionary<NSString*, NSString*>* TranslatableLanguage(NSString* code);
NSString* MacLanguage() {
  NSString* l = NSLocale.preferredLanguages.firstObject;
  if (!l.length || [[l componentsSeparatedByString:@"-"].firstObject caseInsensitiveCompare:@"en"] == NSOrderedSame)
    return nil;
  NSMutableArray* parts = [[l componentsSeparatedByString:@"-"] mutableCopy];
  NSDictionary* same = @{@"zh-Hans" : @"zh", @"nb" : @"no"};
  while (parts.count) {
    NSString* code = [parts componentsJoinedByString:@"-"];
    if (TranslatableLanguage(same[code] ?: code)) return same[code] ?: code;
    [parts removeLastObject];
  }
  return nil;
}
NSString* StringIn(NSString* code, NSString* english) {
  for (NSString* dir in LanguageFolders()) {
    NSData* data = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:[code stringByAppendingString:@".json"]]];
    NSDictionary* j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([j isKindOfClass:NSDictionary.class] && [j[@"strings"] isKindOfClass:NSDictionary.class]) {
      NSString* t = j[@"strings"][english];
      return [t isKindOfClass:NSString.class] && t.length ? t : english;
    }
  }
  return english;
}
void LoadTranslation(NSString* code) {
  for (NSString* dir in LanguageFolders()) {
    NSData* data = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:[code stringByAppendingString:@".json"]]];
    NSDictionary* j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![j isKindOfClass:NSDictionary.class] || ![j[@"strings"] isKindOfClass:NSDictionary.class]) continue;
    NSMutableDictionary* words = [NSMutableDictionary new];
    NSMutableArray* patterns = [NSMutableArray new];
    NSRegularExpression* slot = [NSRegularExpression regularExpressionWithPattern:@"\\{(\\d+)\\}" options:0 error:nil];
    NSCharacterSet* spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    [j[@"strings"] enumerateKeysAndObjectsUsingBlock:^(NSString* en, NSString* tr, BOOL*) {
      if (![en isKindOfClass:NSString.class] || ![tr isKindOfClass:NSString.class] || !tr.length) return;
      if ([slot firstMatchInString:en options:0 range:NSMakeRange(0, en.length)]) {
        en = [en stringByTrimmingCharactersInSet:spaces];
        tr = [tr stringByTrimmingCharactersInSet:spaces];
        NSMutableString* re = [NSMutableString stringWithString:@"^"];
        __block NSUInteger at = 0;
        [slot enumerateMatchesInString:en options:0 range:NSMakeRange(0, en.length)
                            usingBlock:^(NSTextCheckingResult* m, NSMatchingFlags, BOOL*) {
          [re appendString:[NSRegularExpression escapedPatternForString:[en substringWithRange:NSMakeRange(at, m.range.location - at)]]];
          [re appendString:@"(.+?)"];
          at = NSMaxRange(m.range);
        }];
        [re appendString:[NSRegularExpression escapedPatternForString:[en substringFromIndex:at]]];
        [re appendString:@"$"];
        NSRegularExpression* r = [NSRegularExpression regularExpressionWithPattern:re options:NSRegularExpressionDotMatchesLineSeparators error:nil];
        if (r) [patterns addObject:@[ r, tr, en ]];
      } else {
        words[en] = tr;
      }
    }];
    [patterns sortUsingComparator:^NSComparisonResult(NSArray* a, NSArray* b) {
      return [@([b[2] length]) compare:@([a[2] length])];
    }];
    gWords = words;
    NSMutableDictionary* trimmed = [NSMutableDictionary new];
    NSCharacterSet* space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    [words enumerateKeysAndObjectsUsingBlock:^(NSString* en, NSString* tr, BOOL*) {
      trimmed[[en stringByTrimmingCharactersInSet:space]] = [tr stringByTrimmingCharactersInSet:space];
    }];
    gTrimmedWords = trimmed;
    gPatterns = patterns;
    gTranslated = [NSCache new];
    return;
  }
}
NSString* Tr(NSString* s);
static NSString* TrPiece(NSString* s) {
  if (NSString* w = gWords[s] ?: gTrimmedWords[s]) return w;
  if (s.length > 2 && [@".:" containsString:[s substringFromIndex:s.length - 1]]) {
    NSString* stop = [s substringFromIndex:s.length - 1];
    if (NSString* w = gWords[[s substringToIndex:s.length - 1]]) return [w hasSuffix:stop] ? w : [w stringByAppendingString:stop];
  } else if (NSString* w = gWords[[s stringByAppendingString:@"."]]) {
    return [w hasSuffix:@"."] || [w hasSuffix:@"।"] || [w hasSuffix:@"。"] ? [w substringToIndex:w.length - 1] : w;
  }
  for (NSArray* p : gPatterns) {
    NSTextCheckingResult* m = [(NSRegularExpression*)p[0] firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
    if (!m) continue;
    NSMutableString* out = [p[1] mutableCopy];
    for (NSUInteger g = m.numberOfRanges - 1; g >= 1; g--)
      [out replaceOccurrencesOfString:[NSString stringWithFormat:@"{%lu}", (unsigned long)g]
                           withString:Tr([s substringWithRange:[m rangeAtIndex:g]])
                              options:0
                                range:NSMakeRange(0, out.length)];
    return out;
  }
  return nil;
}
NSString* Tr(NSString* s) {
  if (!gWords || ![s isKindOfClass:NSString.class] || !s.length) return s;
  if (NSString* done = [gTranslated objectForKey:s]) return done;
  NSString* out = nil;
  NSRange core = [s rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet.invertedSet];
  if (core.location != NSNotFound) {
    const NSUInteger first = core.location;
    const NSUInteger last = [s rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet.invertedSet
                                               options:NSBackwardsSearch].location;
    NSString* words = [s substringWithRange:NSMakeRange(first, last - first + 1)];
    NSString* t = TrPiece(words);
    if (!t) {
      NSRegularExpression* cut = [NSRegularExpression regularExpressionWithPattern:@"(?<=[.:;!?])\\s+|\\s+·\\s+" options:0 error:nil];
      NSMutableString* joined = [NSMutableString new];
      __block NSUInteger at = 0;
      __block BOOL any = NO;
      void (^piece)(NSString*) = ^(NSString* part) {
        NSString* tp = part.length ? TrPiece(part) : nil;
        if (tp) any = YES;
        [joined appendString:tp ?: part];
      };
      [cut enumerateMatchesInString:words options:0 range:NSMakeRange(0, words.length)
                         usingBlock:^(NSTextCheckingResult* m, NSMatchingFlags, BOOL*) {
        piece([words substringWithRange:NSMakeRange(at, m.range.location - at)]);
        [joined appendString:[words substringWithRange:m.range]];
        at = NSMaxRange(m.range);
      }];
      if (at > 0) {
        piece([words substringFromIndex:at]);
        if (any) t = joined;
      }
    }
    if (t) out = [NSString stringWithFormat:@"%@%@%@", [s substringToIndex:first], t, [s substringFromIndex:last + 1]];
  }
  out = LocalDigits(out ?: s);
  [gTranslated setObject:out forKey:s];
  return out;
}
NSAttributedString* TrAttributed(NSAttributedString* a) {
  if (!gWords || ![a isKindOfClass:NSAttributedString.class] || !a.length) return a;
  NSMutableAttributedString* out = [NSMutableAttributedString new];
  [a enumerateAttributesInRange:NSMakeRange(0, a.length) options:0
                     usingBlock:^(NSDictionary* attrs, NSRange r, BOOL*) {
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:Tr([a.string substringWithRange:r]) attributes:attrs]];
  }];
  return out;
}

NSAttributedString* NewPill() {
  NSString* word = Tr(@"New Mod");
  NSDictionary* attrs = @{NSFontAttributeName : [NSFont systemFontOfSize:9 weight:NSFontWeightBold],
                          NSForegroundColorAttributeName : NSColor.whiteColor};
  const NSSize text = [word sizeWithAttributes:attrs];
  const NSSize size = NSMakeSize(std::ceil(text.width) + 10, 14);
  NSImage* pill = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect r) {
    [NSColor.systemBlueColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:NSHeight(r) / 2 yRadius:NSHeight(r) / 2] fill];
    [word drawAtPoint:NSMakePoint((NSWidth(r) - text.width) / 2, (NSHeight(r) - text.height) / 2) withAttributes:attrs];
    return YES;
  }];
  NSTextAttachment* a = [NSTextAttachment new];
  a.image = pill;
  a.bounds = NSMakeRect(0, -2.5, size.width, size.height);
  NSMutableAttributedString* out = [[NSMutableAttributedString alloc] initWithString:@"  "];
  [out appendAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
  return out;
}

template <typename Make>
static void Hook(Class cls, SEL sel, Make make) {
  Method m = class_getInstanceMethod(cls, sel);
  if (!m) return;
  IMP was = method_getImplementation(m);
  IMP now = imp_implementationWithBlock(make(was, sel));
  if (!class_addMethod(cls, sel, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
}
using SetString = void (*)(id, SEL, NSString*);
using SetAttributed = void (*)(id, SEL, NSAttributedString*);
static void HookString(Class cls, SEL sel, BOOL labelsOnly = NO) {
  Hook(cls, sel, [labelsOnly](IMP was, SEL sel) {
    return ^(id me, NSString* s) {
      if (!labelsOnly || ![me isKindOfClass:NSTextField.class] || !((NSTextField*)me).editable) s = Tr(s);
      ((SetString)was)(me, sel, s);
    };
  });
}
static void HookAttributed(Class cls, SEL sel) {
  Hook(cls, sel, [](IMP was, SEL sel) {
    return ^(id me, NSAttributedString* s) { ((SetAttributed)was)(me, sel, TrAttributed(s)); };
  });
}
static const char kWantedTip = 0;
static IMP gSetTip = nil;
static void ShowTipAsItIs(NSView* v) {
  NSString* tip = objc_getAssociatedObject(v, &kWantedTip);
  const BOOL control = [v isKindOfClass:NSButton.class] || [v isKindOfClass:NSClassFromString(@"MacAndreasToggle")];
  ((SetString)gSetTip)(v, @selector(setToolTip:), control && !((NSControl*)v).enabled ? tip : nil);
}
void InstallTipRule() {
  Method set = class_getInstanceMethod(NSView.class, @selector(setToolTip:));
  gSetTip = method_getImplementation(set);
  method_setImplementation(set, imp_implementationWithBlock(^(NSView* me, NSString* s) {
    objc_setAssociatedObject(me, &kWantedTip, s, OBJC_ASSOCIATION_COPY_NONATOMIC);
    ShowTipAsItIs(me);
  }));
  Method get = class_getInstanceMethod(NSView.class, @selector(toolTip));
  IMP getWas = method_getImplementation(get);
  method_setImplementation(get, imp_implementationWithBlock(^NSString*(NSView* me) {
    NSString* tip = objc_getAssociatedObject(me, &kWantedTip);
    return tip ?: ((NSString * (*)(id, SEL)) getWas)(me, @selector(toolTip));
  }));
  using SetBool = void (*)(id, SEL, BOOL);
  for (Class cls : {NSControl.class, NSButton.class})
    Hook(cls, @selector(setEnabled:), [](IMP was, SEL sel) {
      return ^(NSControl* me, BOOL on) {
        ((SetBool)was)(me, sel, on);
        if (objc_getAssociatedObject(me, &kWantedTip)) ShowTipAsItIs(me);
      };
    });
}

NSString* NumberSystem(NSString* code) {
  NSString* base = [code componentsSeparatedByString:@"-"].firstObject.lowercaseString;
  if (!base.length) return nil;
  return @{@"hi" : @"deva", @"mr" : @"deva", @"ne" : @"deva", @"bn" : @"beng", @"gu" : @"gujr", @"pa" : @"guru",
           @"or" : @"orya", @"ta" : @"tamldec", @"te" : @"telu", @"kn" : @"knda", @"ml" : @"mlym", @"th" : @"thai",
           @"ar" : @"arab", @"ur" : @"arabext", @"fa" : @"arabext"}[base];
}
static unichar gDigitZero = 0;
NSString* LocalDigits(NSString* s) {
  if (!gDigitZero || !s.length || [s rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location == NSNotFound)
    return s;
  NSMutableString* out = [s mutableCopy];
  for (NSUInteger i = 0; i < out.length; i++) {
    const unichar c = [out characterAtIndex:i];
    if (c >= '0' && c <= '9') {
      const unichar n = gDigitZero + (c - '0');
      [out replaceCharactersInRange:NSMakeRange(i, 1) withString:[NSString stringWithCharacters:&n length:1]];
    }
  }
  return out;
}
void InstallTranslation() {
  NSString* code = ShownLanguage();
  if (!code) return;
  if (NSString* ns = NumberSystem(code)) {
    NSNumberFormatter* f = [NSNumberFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:[NSString stringWithFormat:@"%@@numbers=%@", code, ns]];
    NSString* zero = [f stringFromNumber:@0];
    if (zero.length == 1 && [zero characterAtIndex:0] != '0') gDigitZero = [zero characterAtIndex:0];
  }
  LoadTranslation(code);
  if (!gWords) return;
  HookString(NSControl.class, @selector(setStringValue:), YES);
  HookString(NSTextField.class, @selector(setStringValue:), YES);
  HookString(NSTextField.class, @selector(setPlaceholderString:));
  HookAttributed(NSControl.class, @selector(setAttributedStringValue:));
  HookAttributed(NSTextField.class, @selector(setAttributedStringValue:));
  HookString(NSButton.class, @selector(setTitle:));
  HookAttributed(NSButton.class, @selector(setAttributedTitle:));
  HookString(NSView.class, @selector(setToolTip:));
  HookString(NSMenuItem.class, @selector(setTitle:));
  HookString(NSAlert.class, @selector(setMessageText:));
  HookString(NSAlert.class, @selector(setInformativeText:));
  HookString(NSPopUpButton.class, @selector(addItemWithTitle:));
  HookString(NSMenu.class, @selector(setTitle:));
  Class tf = object_getClass(NSTextField.class), bt = object_getClass(NSButton.class);
  using MakeLabel = id (*)(id, SEL, NSString*);
  for (SEL sel : {@selector(labelWithString:), @selector(wrappingLabelWithString:)})
    Hook(tf, sel, [](IMP was, SEL sel) { return ^id(id me, NSString* s) { return ((MakeLabel)was)(me, sel, Tr(s)); }; });
  using MakeAttributed = id (*)(id, SEL, NSAttributedString*);
  Hook(tf, @selector(labelWithAttributedString:), [](IMP was, SEL sel) {
    return ^id(id me, NSAttributedString* s) { return ((MakeAttributed)was)(me, sel, TrAttributed(s)); };
  });
  using MakeButton = id (*)(id, SEL, NSString*, id, SEL);
  for (SEL sel : {@selector(buttonWithTitle:target:action:), @selector(checkboxWithTitle:target:action:),
                  @selector(radioButtonWithTitle:target:action:)})
    Hook(bt, sel, [](IMP was, SEL sel) {
      return ^id(id me, NSString* s, id target, SEL action) { return ((MakeButton)was)(me, sel, Tr(s), target, action); };
    });
  using MakeItem = id (*)(id, SEL, NSString*, SEL, NSString*);
  Hook(NSMenuItem.class, @selector(initWithTitle:action:keyEquivalent:), [](IMP was, SEL sel) {
    return ^id(id me, NSString* s, SEL action, NSString* key) { return ((MakeItem)was)(me, sel, Tr(s), action, key); };
  });
  using AddButton = id (*)(id, SEL, NSString*);
  Hook(NSAlert.class, @selector(addButtonWithTitle:), [](IMP was, SEL sel) {
    return ^id(id me, NSString* s) { return ((AddButton)was)(me, sel, Tr(s)); };
  });
}

NSString* const kGameLanguageKey = @"GameLanguage";
NSString* GameLanguagesDir() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/game-languages"];
}
NSString* HFTokenFile() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/huggingface-token"];
}
NSString* HFToken() {
  NSString* t = [[NSString stringWithContentsOfFile:HFTokenFile() encoding:NSUTF8StringEncoding error:nil]
      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  return t.length ? t : nil;
}
BOOL SaveHFToken(NSString* token) {
  NSString* f = HFTokenFile();
  if (!token.length) {
    [NSFileManager.defaultManager removeItemAtPath:f error:nil];
    return YES;
  }
  [NSFileManager.defaultManager createDirectoryAtPath:f.stringByDeletingLastPathComponent withIntermediateDirectories:YES
                                           attributes:nil error:nil];
  const int fd = open(f.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) return NO;
  fchmod(fd, 0600);
  NSData* data = [token dataUsingEncoding:NSUTF8StringEncoding];
  const BOOL ok = write(fd, data.bytes, data.length) == ssize_t(data.length);
  close(fd);
  return ok;
}
NSString* GameLanguageFile(NSString* code) {
  return [GameLanguagesDir() stringByAppendingPathComponent:[code stringByAppendingString:@".json"]];
}
BOOL GameLanguageReady(NSString* code) {
  return code.length && [NSFileManager.defaultManager fileExistsAtPath:GameLanguageFile(code)];
}
BOOL GameOwnLanguage(NSString* code) {
  return [@[ @"en", @"fr", @"de", @"it", @"es" ] containsObject:code ?: @""];
}
NSArray<NSDictionary<NSString*, NSString*>*>* TranslatableLanguages() {
  static NSArray* list = [] {
    NSMutableArray* out = [NSMutableArray new];
    NSString* kit = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"project"];
    NSString* ws = [NSUserDefaults.standardUserDefaults stringForKey:@"workspace"];
    for (NSString* root in ws.length ? @[ kit, ws ] : @[ kit ]) {
      NSData* data = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"tools/madlad/languages.json"]];
      NSArray* j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
      if (![j isKindOfClass:NSArray.class]) continue;
      for (NSDictionary* l in j)
        if ([l isKindOfClass:NSDictionary.class] && [l[@"code"] isKindOfClass:NSString.class] &&
            [l[@"name"] isKindOfClass:NSString.class])
          [out addObject:@{@"code" : l[@"code"], @"name" : l[@"name"]}];
      if (out.count) break;
    }
    if (!out.count)
      for (NSArray* l in @[ @[ @"en", @"English" ], @[ @"fr", @"French" ], @[ @"de", @"German" ], @[ @"it", @"Italian" ],
                            @[ @"es", @"Spanish" ] ])
        [out addObject:@{@"code" : l[0], @"name" : l[1]}];
    [out sortUsingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
      return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    return [out copy];
  }();
  return list;
}
NSDictionary<NSString*, NSString*>* TranslatableLanguage(NSString* code) {
  static NSDictionary* by = [] {
    NSMutableDictionary* out = [NSMutableDictionary new];
    for (NSDictionary* l in TranslatableLanguages()) out[l[@"code"]] = l;
    return [out copy];
  }();
  return code ? by[code] : nil;
}
NSString* GameLanguageFor(NSString* shown) {
  if (!shown.length) return @"en";
  if (TranslatableLanguage(shown)) return shown;
  if (NSString* same = @{@"zh-Hans" : @"zh", @"nb" : @"no", @"pt-PT" : @"pt"}[shown]) return same;
  NSString* base = [shown componentsSeparatedByString:@"-"].firstObject;
  return TranslatableLanguage(base) ? base : @"en";
}
NSString* GameLanguageChosen() {
  NSString* chosen = [NSUserDefaults.standardUserDefaults stringForKey:kGameLanguageKey];
  return chosen.length ? chosen : GameLanguageFor(ShownLanguage());
}
NSString* AppLanguageCode(NSString* code) {
  return @{@"zh" : @"zh-Hans", @"no" : @"nb"}[code] ?: code;
}
BOOL AppHasLanguage(NSString* code) {
  NSString* app = AppLanguageCode(code);
  return [app isEqualToString:@"en"] || Languages()[app] != nil ||
         [NSFileManager.defaultManager fileExistsAtPath:[UserLanguagesDir() stringByAppendingPathComponent:
                                                            [app stringByAppendingString:@".json"]]];
}
NSString* CommaName(NSString* n) {
  const NSRange open = [n rangeOfString:@" ("];
  if (open.location == NSNotFound || ![n hasSuffix:@")"]) return n;
  return [NSString stringWithFormat:@"%@, %@", [n substringToIndex:open.location],
                                    [n substringWithRange:NSMakeRange(NSMaxRange(open), n.length - NSMaxRange(open) - 1)]];
}
NSString* NativeName(NSString* code) {
  NSLocale* own = [NSLocale localeWithLocaleIdentifier:code];
  NSString* n = [own localizedStringForLocaleIdentifier:code];
  NSString* english = TranslatableLanguage(code)[@"name"] ?: @"";
  if (!n.length || [n isEqualToString:code] || [n caseInsensitiveCompare:english] == NSOrderedSame) return nil;
  const NSRange first = [n rangeOfComposedCharacterSequenceAtIndex:0];
  return [[[n substringWithRange:first] uppercaseStringWithLocale:own]
      stringByAppendingString:[n substringFromIndex:NSMaxRange(first)]];
}
NSString* ListName(NSString* code) {
  NSString* en = TranslatableLanguage(code)[@"name"]
                     ?: [[NSLocale localeWithLocaleIdentifier:@"en_GB"] localizedStringForLocaleIdentifier:code] ?: code;
  NSString* own = NativeName(code);
  return own.length ? [NSString stringWithFormat:@"%@ (%@)", CommaName(en), CommaName(own)] : en;
}
NSString* LanguageName(NSString* code) {
  NSString* shown = ShownLanguage();
  if (shown.length && ![shown hasPrefix:@"en"])
    if (NSString* n = [[NSLocale localeWithLocaleIdentifier:shown] localizedStringForLocaleIdentifier:code]; n.length)
      return n;
  return TranslatableLanguage(code)[@"name"] ?: code;
}

NSDictionary<NSString*, NSString*>* ComponentFormulae() {
  return @{
    @"Ghidra" : @"ghidra", @"LLVM and clang" : @"llvm@22", @"SDL 3" : @"sdl3", @"glslang" : @"glslang",
    @"SPIRV-Cross" : @"spirv-cross", @"FFmpeg" : @"ffmpeg", @"FreeType" : @"freetype", @"Fontconfig" : @"fontconfig",
    @"xwin" : @"xwin", @"CMake" : @"cmake", @"Ninja" : @"ninja", @"xdelta" : @"xdelta",
    @"The Unarchiver (unar)" : @"unar", @"7-Zip" : @"sevenzip",
  };
}
NSString* BrewVersion(NSString* formula) {
  NSString* opt = [[kBrew stringByDeletingLastPathComponent] stringByAppendingPathComponent:[@"opt" stringByAppendingPathComponent:formula]];
  NSString* to = [NSFileManager.defaultManager destinationOfSymbolicLinkAtPath:opt error:nil];
  return to.length ? to.lastPathComponent : nil;
}
NSString* SwarcPin(NSString* kit) {
  NSString* pin = [NSString stringWithContentsOfFile:[kit stringByAppendingPathComponent:@"swarc.pin"] encoding:NSUTF8StringEncoding error:nil];
  NSArray* parts = [pin componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSString* commit = parts.count > 1 ? parts[1] : nil;
  return commit.length >= 7 ? [commit substringToIndex:7] : nil;
}

static void PointerOver(NSControl* c) {
  if (c.enabled && !c.hiddenOrHasHiddenAncestor && c.window.contentView && [c isDescendantOf:c.window.contentView])
    [c addCursorRect:c.visibleRect cursor:NSCursor.pointingHandCursor];
}
@implementation NSButton (MacAndreasPointer)
- (void)resetCursorRects {
  [super resetCursorRects];
  PointerOver(self);
}
@end
static NSControl* PressableAt(NSWindow* w, NSPoint inWindow) {
  NSView* content = w.contentView;
  if (!content || !NSPointInRect([content convertPoint:inWindow fromView:nil], content.bounds)) return nil;
  for (NSView* v = [content hitTest:[content.superview convertPoint:inWindow fromView:nil]]; v; v = v.superview) {
    if ([v isKindOfClass:NSButton.class] || [v isKindOfClass:NSSegmentedControl.class] ||
        [v isKindOfClass:NSClassFromString(@"MacAndreasToggle")])
      return ((NSControl*)v).enabled && !v.hiddenOrHasHiddenAncestor ? (NSControl*)v : nil;
    if ([v isKindOfClass:NSScrollView.class] || v == content) return nil;
  }
  return nil;
}
static void ShowHover(NSControl* c, BOOL on) {
  if (!c) return;
  if ([c isKindOfClass:NSClassFromString(@"MacAndreasButton")] ||
      [c isKindOfClass:NSClassFromString(@"MacAndreasLink")]) {
    [c setValue:@(on) forKey:@"hovered"];
    return;
  }
  c.wantsLayer = YES;
  c.layerUsesCoreImageFilters = YES;
  if (!on) {
    c.contentFilters = @[];
    return;
  }
  const BOOL dark = [c.effectiveAppearance bestMatchFromAppearancesWithNames:@[
    NSAppearanceNameAqua, NSAppearanceNameDarkAqua
  ]] == NSAppearanceNameDarkAqua;
  CIFilter* f = [CIFilter filterWithName:@"CIColorControls"];
  [f setDefaults];
  [f setValue:@(dark ? 0.08 : -0.05) forKey:kCIInputBrightnessKey];
  c.contentFilters = @[ f ];
}
static char TitleBarDoubleClick() {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSString* a = [d stringForKey:@"AppleActionOnDoubleClick"];
  if ([a isEqualToString:@"Minimize"]) return 'm';
  if ([a isEqualToString:@"None"]) return 0;
  if (!a && [d boolForKey:@"AppleMiniaturizeOnDoubleClick"]) return 'm';
  return 'z';
}
static void WatchPointer() {
  static __weak NSControl* hovered = nil;
  [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved | NSEventMaskScrollWheel | NSEventMaskLeftMouseUp |
                                                NSEventMaskLeftMouseDragged
                                        handler:^NSEvent*(NSEvent* e) {
    NSControl* c = e.window ? PressableAt(e.window, e.locationInWindow) : nil;
    if (c != hovered) {
      ShowHover(hovered, NO);
      ShowHover(c, YES);
      hovered = c;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (c) [NSCursor.pointingHandCursor set];
      else if (NSCursor.currentCursor == NSCursor.pointingHandCursor) [NSCursor.arrowCursor set];
    });
    return e;
  }];
}
static void RefreshPointers(NSView* v) {
  if (!v.window) return;
  if ([v isKindOfClass:NSControl.class]) [v.window invalidateCursorRectsForView:v];
  for (NSView* sub in v.subviews) RefreshPointers(sub);
}

@interface MacAndreasToggle : NSControl
@property(nonatomic) NSControlStateValue state;
@property(nonatomic) BOOL needsDownload;
@property BOOL awaitingInstall;
@property(nonatomic) NSInteger lock;
@property(strong) NSTrackingArea* hover;
@property(copy) void (^mirror)(MacAndreasToggle*);
@end

static void ShowWhy(NSView* v, NSString* why) {
  NSTextField* t = [NSTextField wrappingLabelWithString:why];
  t.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  const NSRect fit = [t.attributedStringValue boundingRectWithSize:NSMakeSize(260, CGFLOAT_MAX)
                                                           options:NSStringDrawingUsesLineFragmentOrigin];
  const NSSize text = NSMakeSize(std::ceil(NSWidth(fit)) + 4, std::ceil(NSHeight(fit)) + 2);
  t.preferredMaxLayoutWidth = text.width;
  NSView* box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, text.width + 24, text.height + 18)];
  t.frame = NSMakeRect(12, 9, text.width, text.height);
  [box addSubview:t];
  NSViewController* c = [NSViewController new];
  c.view = box;
  c.preferredContentSize = box.frame.size;
  NSPopover* p = [NSPopover new];
  p.contentViewController = c;
  p.behavior = NSPopoverBehaviorTransient;
  [p showRelativeToRect:v.bounds ofView:v preferredEdge:NSRectEdgeMinY];
}

@interface MacAndreasSearchPopUp : NSPopUpButton <NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property(strong) NSPopover* picker;
@property(strong) NSSearchField* search;
@property(strong) NSTableView* table;
@property(strong) NSArray<NSMenuItem*>* shown;
- (void)openPicker:(NSString*)text;
@end

@implementation MacAndreasSearchPopUp
- (void)mouseDown:(NSEvent*)e {
  if (self.enabled) [self openPicker:@""];
}
- (void)openPicker:(NSString*)text {
  const CGFloat w = 320, h = 360;
  NSView* box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
  self.search = [[NSSearchField alloc] initWithFrame:NSMakeRect(10, h - 38, w - 20, 28)];
  self.search.placeholderString = @"Search in English or its own name";
  self.search.delegate = self;
  self.search.stringValue = text ?: @"";
  [box addSubview:self.search];
  self.table = [NSTableView new];
  NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:@"name"];
  col.width = w - 24;
  [self.table addTableColumn:col];
  self.table.headerView = nil;
  self.table.rowHeight = 24;
  self.table.style = NSTableViewStylePlain;
  self.table.backgroundColor = NSColor.clearColor;
  self.table.dataSource = self;
  self.table.delegate = self;
  self.table.target = self;
  self.table.action = @selector(pickClicked:);
  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 6, w, h - 50)];
  scroll.documentView = self.table;
  scroll.hasVerticalScroller = YES;
  scroll.drawsBackground = NO;
  [box addSubview:scroll];
  NSViewController* c = [NSViewController new];
  c.view = box;
  c.preferredContentSize = box.frame.size;
  self.picker = [NSPopover new];
  self.picker.contentViewController = c;
  self.picker.behavior = NSPopoverBehaviorTransient;
  [self filter];
  [self.picker showRelativeToRect:self.bounds ofView:self preferredEdge:NSRectEdgeMinY];
  [box.window makeFirstResponder:self.search];
}
- (void)filter {
  NSString* q = [self.search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  NSMutableArray* out = [NSMutableArray new];
  for (NSMenuItem* i in self.itemArray) {
    if (i.isSeparatorItem || i.hidden) continue;
    NSString* name = i.attributedTitle.string.length ? i.attributedTitle.string : i.title;
    NSString* code = [i.representedObject isKindOfClass:NSString.class] ? i.representedObject : @"";
    if (!q.length || [name rangeOfString:q options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound ||
        (code.length && [code caseInsensitiveCompare:q] == NSOrderedSame))
      [out addObject:i];
  }
  self.shown = out;
  [self.table reloadData];
  const NSInteger row = q.length ? (out.count ? 0 : -1) : NSInteger([out indexOfObject:self.selectedItem]);
  if (row >= 0 && row < NSInteger(out.count)) {
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [self.table scrollRowToVisible:row];
  }
}
- (void)controlTextDidChange:(NSNotification*)n {
  [self filter];
}
- (BOOL)control:(NSControl*)c textView:(NSTextView*)tv doCommandBySelector:(SEL)cmd {
  if (cmd == @selector(insertNewline:)) {
    [self pickRow:self.table.selectedRow];
    return YES;
  }
  if (cmd == @selector(moveDown:) || cmd == @selector(moveUp:)) {
    const NSInteger row = self.table.selectedRow + (cmd == @selector(moveDown:) ? 1 : -1);
    if (row >= 0 && row < NSInteger(self.shown.count)) {
      [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
      [self.table scrollRowToVisible:row];
    }
    return YES;
  }
  if (cmd == @selector(cancelOperation:)) {
    [self.picker close];
    return YES;
  }
  return NO;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView*)t {
  return self.shown.count;
}
- (NSView*)tableView:(NSTableView*)t viewForTableColumn:(NSTableColumn*)col row:(NSInteger)row {
  NSTableCellView* cell = [t makeViewWithIdentifier:@"cell" owner:self];
  if (!cell) {
    cell = [NSTableCellView new];
    cell.identifier = @"cell";
    NSTextField* l = [NSTextField labelWithString:@""];
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:l];
    cell.textField = l;
    [NSLayoutConstraint activateConstraints:@[
      [l.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6],
      [l.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-6],
      [l.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
  }
  NSMenuItem* i = self.shown[row];
  NSString* name = i.attributedTitle.string.length ? i.attributedTitle.string : i.title;
  const BOOL chosen = i == self.selectedItem;
  cell.textField.attributedStringValue = [[NSAttributedString alloc]
      initWithString:name
          attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.systemFontSize
                                                                weight:chosen ? NSFontWeightSemibold : NSFontWeightRegular]}];
  return cell;
}
- (void)pickClicked:(id)sender {
  if (self.table.clickedRow >= 0) [self pickRow:self.table.clickedRow];
}
- (void)pickRow:(NSInteger)row {
  if (row < 0 || row >= NSInteger(self.shown.count)) return;
  NSMenuItem* i = self.shown[row];
  [self.picker close];
  [self selectItem:i];
  [self sendAction:self.action to:self.target];
}
@end

@implementation MacAndreasLink
+ (instancetype)linkTo:(NSURL*)url site:(NSString*)site {
  MacAndreasLink* b = [MacAndreasLink buttonWithTitle:site target:nil action:@selector(openPage:)];
  b.target = b;
  b.bordered = NO;
  b.url = url;
  b.toolTip = url.absoluteString;
  NSImageSymbolConfiguration* cfg = [[NSImageSymbolConfiguration configurationWithPointSize:NSFont.smallSystemFontSize - 1
                                                                                     weight:NSFontWeightMedium]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:NSColor.linkColor]];
  b.image = [[NSImage imageWithSystemSymbolName:@"arrow.up.right.square" accessibilityDescription:@"Opens in your browser"]
      imageWithSymbolConfiguration:cfg];
  b.imagePosition = NSImageTrailing;
  b.imageHugsTitle = YES;
  [b setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
  [b showTitle];
  return b;
}
- (void)showTitle {
  NSMutableDictionary* a = [@{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.smallSystemFontSize],
                              NSForegroundColorAttributeName : NSColor.linkColor} mutableCopy];
  if (self.hovered) a[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
  self.attributedTitle = [[NSAttributedString alloc] initWithString:self.title attributes:a];
}
- (void)setHovered:(BOOL)hovered {
  _hovered = hovered;
  [self showTitle];
  self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)r {
  if (self.hovered) {
    [[NSColor.linkColor colorWithAlphaComponent:0.16] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0, 0.5) xRadius:4 yRadius:4] fill];
  }
  [super drawRect:r];
}
- (void)openPage:(id)sender {
  if (self.url) [NSWorkspace.sharedWorkspace openURL:self.url];
}
@end

@implementation MacAndreasToggle
- (NSSize)intrinsicContentSize {
  return NSMakeSize(42, 24);
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (self.hover) return;
  self.hover = [[NSTrackingArea alloc]
      initWithRect:NSZeroRect
           options:NSTrackingCursorUpdate | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:self.hover];
}
- (void)cursorUpdate:(NSEvent*)e {
  [self showPointer];
}
- (void)showPointer {
  [(self.enabled ? NSCursor.pointingHandCursor : NSCursor.arrowCursor) set];
}
- (void)pointerNow {
  if (!self.window || self.hiddenOrHasHiddenAncestor) return;
  const NSPoint at = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
  if (NSPointInRect(at, self.visibleRect)) [self showPointer];
}
- (void)setState:(NSControlStateValue)state {
  _state = state;
  self.needsDisplay = YES;
  if (self.mirror) self.mirror(self);
}
- (void)setLock:(NSInteger)lock {
  _lock = lock;
  self.needsDisplay = YES;
  if (self.mirror) self.mirror(self);
}
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  self.needsDisplay = YES;
  [self pointerNow];
  if (self.mirror) self.mirror(self);
}
- (BOOL)acceptsFirstMouse:(NSEvent*)e {
  return YES;
}
- (void)mouseDown:(NSEvent*)e {
  if (!self.enabled) {
    if (self.toolTip.length) ShowWhy(self, self.toolTip);
    return;
  }
  self.state = self.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
  [self sendAction:self.action to:self.target];
}
- (void)drawRect:(NSRect)r {
  const NSRect b = NSInsetRect(self.bounds, 1, 1);
  const BOOL on = self.state == NSControlStateValueOn && !(!self.enabled && (self.lock == 1 || self.lock == 3));
  NSColor* track = on ? NSColor.systemGreenColor : NSColor.systemRedColor;
  if (!self.enabled) {
    track = self.lock == 2 ? [track colorWithAlphaComponent:0.4]
                           : [NSColor.systemGrayColor colorWithAlphaComponent:on ? 0.6 : 0.35];
  }
  [track setFill];
  [[NSBezierPath bezierPathWithRoundedRect:b xRadius:b.size.height / 2 yRadius:b.size.height / 2] fill];
  const CGFloat d = b.size.height - 4;
  const NSRect knob = NSMakeRect(on ? NSMaxX(b) - d - 2 : NSMinX(b) + 2, NSMinY(b) + 2, d, d);
  NSShadow* sh = [NSShadow new];
  sh.shadowBlurRadius = 2;
  sh.shadowOffset = NSMakeSize(0, -1);
  sh.shadowColor = [NSColor colorWithWhite:0 alpha:0.3];
  [NSGraphicsContext saveGraphicsState];
  [sh set];
  [NSColor.whiteColor setFill];
  [[NSBezierPath bezierPathWithOvalInRect:knob] fill];
  [NSGraphicsContext restoreGraphicsState];
}
@end

@interface MacAndreasBlockTarget : NSObject
@property(copy) void (^block)(void);
+ (instancetype)with:(void (^)(void))block;
- (void)fire:(id)sender;
@end
@implementation MacAndreasBlockTarget
+ (instancetype)with:(void (^)(void))block {
  MacAndreasBlockTarget* t = [self new];
  t.block = block;
  return t;
}
- (void)fire:(id)sender {
  if (self.block) self.block();
}
@end

@interface MacAndreasMark : NSView
@end
@implementation MacAndreasMark
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
@end

@interface MacAndreasCard : NSView
@property(strong) NSColor* tint;
@property CGFloat radius;
@end
@implementation MacAndreasCard
- (BOOL)wantsUpdateLayer {
  return YES;
}
- (void)updateLayer {
  const BOOL dark = [self.effectiveAppearance bestMatchFromAppearancesWithNames:@[
    NSAppearanceNameAqua, NSAppearanceNameDarkAqua
  ]] == NSAppearanceNameDarkAqua;
  self.layer.cornerRadius = self.radius ?: 12;
  self.layer.borderWidth = 1;
  __block CGColorRef fill = nil, border = nil;
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    if (self.tint) {
      fill = [self.tint colorWithAlphaComponent:dark ? 0.16 : 0.12].CGColor;
      border = [self.tint colorWithAlphaComponent:0.45].CGColor;
    } else {
      fill = (dark ? [NSColor colorWithWhite:1 alpha:0.05] : [NSColor colorWithWhite:0 alpha:0.03]).CGColor;
      border = (dark ? [NSColor colorWithWhite:1 alpha:0.10] : [NSColor colorWithWhite:0 alpha:0.10]).CGColor;
    }
    self.layer.backgroundColor = fill;
    self.layer.borderColor = border;
  }];
}
@end

NSDictionary<NSString*, NSArray<NSDictionary*>*>* ReplacedByPack(NSString* workspace) {
  static NSDictionary* cache = nil;
  static NSDate* read = nil;
  NSString* path = [workspace stringByAppendingPathComponent:@"dist/packs/replaced.tsv"];
  NSDate* at = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileModificationDate;
  if (!at) return @{};
  if (cache && [read isEqualToDate:at]) return cache;
  NSString* text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
  NSMutableDictionary<NSString*, NSMutableArray*>* by = [NSMutableDictionary new];
  for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
    NSArray<NSString*>* c = [line componentsSeparatedByString:@"\t"];
    if (c.count < 4) continue;
    NSMutableArray<NSDictionary*>* givers = [NSMutableArray new];
    for (NSUInteger i = 2; i + 1 < c.count; i += 2) {
      NSDictionary* g = @{@"pack" : c[i], @"size" : @([c[i + 1] longLongValue])};
      for (NSUInteger k = 0; k < givers.count; k++)
        if ([givers[k][@"pack"] isEqualToString:c[i]]) {
          [givers removeObjectAtIndex:k];
          break;
        }
      [givers addObject:g];
    }
    NSString* kept = givers.lastObject[@"pack"];
    id game = [c[1] isEqualToString:@"-"] ? NSNull.null : @([c[1] longLongValue]);
    for (NSDictionary* g in givers) {
      NSMutableArray* others = [NSMutableArray new];
      for (NSDictionary* o in givers)
        if (o != g) [others addObject:o];
      NSMutableArray* rows = by[g[@"pack"]] ?: (by[g[@"pack"]] = [NSMutableArray new]);
      [rows addObject:@{@"path" : c[0], @"game" : game, @"mine" : g[@"size"], @"others" : others, @"kept" : kept}];
    }
  }
  cache = by;
  read = at;
  return cache;
}

NSString* BytesText(long long b) {
  return [NSByteCountFormatter stringFromByteCount:b countStyle:NSByteCountFormatterCountStyleFile];
}
NSString* ReplacedPlace(NSString* path) {
  NSRange r = [path.lowercaseString rangeOfString:@".img/"];
  if (r.location == NSNotFound) return path;
  return [NSString stringWithFormat:@"%@ › %@", [path substringToIndex:r.location + 4].lastPathComponent,
                                    [path substringFromIndex:NSMaxRange(r)]];
}

@interface MacAndreasFileBar : NSView
@property(copy) NSArray<NSNumber*>* parts;
@end
@implementation MacAndreasFileBar
+ (NSArray<NSColor*>*)colors {
  return @[ NSColor.systemGreenColor, NSColor.systemBlueColor, NSColor.systemOrangeColor ];
}
- (NSSize)intrinsicContentSize {
  return NSMakeSize(NSViewNoIntrinsicMetric, 10);
}
- (void)drawRect:(NSRect)dirty {
  double total = 0;
  for (NSNumber* n in self.parts) total += std::max(0.0, n.doubleValue);
  NSRect r = self.bounds;
  NSBezierPath* track = [NSBezierPath bezierPathWithRoundedRect:r xRadius:NSHeight(r) / 2 yRadius:NSHeight(r) / 2];
  [[NSColor.labelColor colorWithAlphaComponent:0.08] setFill];
  [track fill];
  if (total <= 0) return;
  [NSGraphicsContext saveGraphicsState];
  [track addClip];
  CGFloat x = NSMinX(r);
  NSArray* colors = MacAndreasFileBar.colors;
  for (NSUInteger i = 0; i < self.parts.count && i < colors.count; i++) {
    const double v = std::max(0.0, self.parts[i].doubleValue);
    if (v <= 0) continue;
    const CGFloat w = std::max<CGFloat>(2, NSWidth(r) * CGFloat(v / total));
    [(NSColor*)colors[i] setFill];
    NSRectFill(NSMakeRect(x, NSMinY(r), w, NSHeight(r)));
    x += w;
  }
  [NSGraphicsContext restoreGraphicsState];
}
@end

@interface MacAndreasCompare : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property(copy) NSString* pack;
@property(copy) NSArray<NSDictionary*>* all;
@property(copy) NSArray<NSDictionary*>* rows;
@property BOOL sharedOnly;
@property(weak) NSTableView* table;
- (void)refilter;
@end
@implementation MacAndreasCompare
- (void)refilter {
  NSMutableArray* out = [NSMutableArray new];
  for (NSDictionary* r in self.all)
    if (!self.sharedOnly || [(NSArray*)r[@"others"] count]) [out addObject:r];
  NSArray<NSSortDescriptor*>* by = self.table.sortDescriptors.count
                                       ? self.table.sortDescriptors
                                       : @[ [NSSortDescriptor sortDescriptorWithKey:@"mine" ascending:NO] ];
  self.rows = [out sortedArrayUsingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
    for (NSSortDescriptor* d in by) {
      id x = [self value:d.key of:a], y = [self value:d.key of:b];
      NSComparisonResult c = [x isKindOfClass:NSString.class] ? [(NSString*)x localizedStandardCompare:y]
                                                               : [(NSNumber*)x compare:y];
      if (c != NSOrderedSame) return d.ascending ? c : (NSComparisonResult)-c;
    }
    return NSOrderedSame;
  }];
  [self.table reloadData];
}
- (id)value:(NSString*)key of:(NSDictionary*)r {
  if ([key isEqualToString:@"path"]) return ReplacedPlace(r[@"path"]);
  if ([key isEqualToString:@"kept"]) return PackTitle(r[@"kept"]) ?: r[@"kept"];
  if ([key isEqualToString:@"others"]) return @([(NSArray*)r[@"others"] count]);
  if ([key isEqualToString:@"game"]) return r[@"game"] == NSNull.null ? @(-1) : r[@"game"];
  return r[key] ?: @0;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView*)t {
  return NSInteger(self.rows.count);
}
- (void)tableView:(NSTableView*)t sortDescriptorsDidChange:(NSArray<NSSortDescriptor*>*)old {
  [self refilter];
}
- (NSView*)tableView:(NSTableView*)t viewForTableColumn:(NSTableColumn*)col row:(NSInteger)row {
  NSTableCellView* cell = [t makeViewWithIdentifier:col.identifier owner:self];
  if (!cell) {
    cell = [NSTableCellView new];
    cell.identifier = col.identifier;
    NSTextField* f = [NSTextField labelWithString:@""];
    f.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    f.lineBreakMode = NSLineBreakByTruncatingMiddle;
    f.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:f];
    cell.textField = f;
    [NSLayoutConstraint activateConstraints:@[
      [f.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
      [f.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
      [f.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
  }
  NSDictionary* r = self.rows[NSUInteger(row)];
  NSString* k = col.identifier;
  NSTextField* f = cell.textField;
  f.textColor = NSColor.labelColor;
  f.toolTip = nil;
  if ([k isEqualToString:@"path"]) {
    f.stringValue = ReplacedPlace(r[@"path"]);
    f.toolTip = r[@"path"];
  } else if ([k isEqualToString:@"mine"]) {
    f.stringValue = BytesText([r[@"mine"] longLongValue]);
  } else if ([k isEqualToString:@"others"]) {
    NSMutableArray* parts = [NSMutableArray new];
    for (NSDictionary* o in r[@"others"])
      [parts addObject:[NSString stringWithFormat:@"%@ (%@)", PackTitle(o[@"pack"]) ?: o[@"pack"],
                                                  BytesText([o[@"size"] longLongValue])]];
    f.stringValue = parts.count ? [parts componentsJoinedByString:@", "] : @"—";
    f.toolTip = parts.count ? f.stringValue : nil;
    f.textColor = parts.count ? NSColor.labelColor : NSColor.tertiaryLabelColor;
  } else if ([k isEqualToString:@"kept"]) {
    const BOOL mine = [r[@"kept"] isEqualToString:self.pack];
    f.stringValue = mine ? @"This mod's" : (PackTitle(r[@"kept"]) ?: r[@"kept"]);
    f.textColor = mine ? NSColor.systemGreenColor : NSColor.systemOrangeColor;
  } else if ([k isEqualToString:@"game"]) {
    f.stringValue = r[@"game"] == NSNull.null ? @"New" : BytesText([r[@"game"] longLongValue]);
    f.textColor = NSColor.secondaryLabelColor;
  }
  return cell;
}
@end

NSColor* LookColor(CGFloat light, CGFloat dark, CGFloat alpha = 1) {
  return [NSColor colorWithName:nil dynamicProvider:^NSColor*(NSAppearance* a) {
    const BOOL d = [a bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] ==
                   NSAppearanceNameDarkAqua;
    const CGFloat w = d ? dark : light;
    return [NSColor colorWithSRGBRed:w green:w blue:d ? w + 0.01 : w alpha:alpha];
  }];
}
NSColor* WindowColor() { return LookColor(1.0, 0.145); }
NSColor* TrackColor() { return LookColor(0.915, 0.215); }

@interface MacAndreasPanel : NSView
@end
@implementation MacAndreasPanel
- (void)drawRect:(NSRect)dirty {
  const CGFloat px = 1 / (self.window.backingScaleFactor ?: 2);
  const BOOL dark = [self.effectiveAppearance bestMatchFromAppearancesWithNames:@[
    NSAppearanceNameAqua, NSAppearanceNameDarkAqua
  ]] == NSAppearanceNameDarkAqua;
  NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, px / 2, px / 2) xRadius:5 yRadius:5];
  [(dark ? [NSColor colorWithWhite:1 alpha:0.03] : [NSColor colorWithWhite:0 alpha:0.03]) setFill];
  [p fill];
  [(dark ? [NSColor colorWithWhite:1 alpha:0.14] : [NSColor colorWithWhite:0 alpha:0.075]) setStroke];
  p.lineWidth = px;
  [p stroke];
}
@end

@interface MacAndreasTabBar : NSView
@property(nonatomic) NSInteger selectedSegment;
@property(weak) id target;
@property SEL action;
@property(strong) NSArray<NSButton*>* segments;
- (instancetype)initWithLabels:(NSArray<NSString*>*)labels target:(id)target action:(SEL)action;
- (void)setImage:(NSImage*)image forSegment:(NSInteger)i;
@end
@interface MacAndreasTabSegment : NSButton
@property BOOL selected;
@end
@implementation MacAndreasTabSegment
static const CGFloat kTabPad = 11, kTabHeight = 24, kTabRadius = 7, kTabImageGap = 4;
- (NSFont*)tabFont {
  return [NSFont systemFontOfSize:NSFont.systemFontSize];
}
- (NSSize)intrinsicContentSize {
  CGFloat w = [self.title sizeWithAttributes:@{NSFontAttributeName : self.tabFont}].width;
  if (self.image) w += self.image.size.width + kTabImageGap;
  return NSMakeSize(std::ceil(w) + 2 * kTabPad, kTabHeight);
}
- (NSEdgeInsets)alignmentRectInsets {
  return NSEdgeInsetsZero;
}
- (void)setImage:(NSImage*)image {
  [super setImage:image];
  [self invalidateIntrinsicContentSize];
  self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
  NSBezierPath* shape = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:kTabRadius yRadius:kTabRadius];
  if (self.selected) {
    [(self.cell.isHighlighted ? [NSColor.controlAccentColor blendedColorWithFraction:0.2 ofColor:NSColor.blackColor]
                              : NSColor.controlAccentColor) setFill];
    [shape fill];
  } else if (self.cell.isHighlighted) {
    [[NSColor.labelColor colorWithAlphaComponent:0.08] setFill];
    [shape fill];
  }
  NSAttributedString* t = [[NSAttributedString alloc]
      initWithString:self.title
          attributes:@{
            NSFontAttributeName : self.tabFont,
            NSForegroundColorAttributeName : self.selected ? NSColor.whiteColor : NSColor.labelColor
          }];
  const NSSize ts = t.size;
  const NSSize is = self.image ? self.image.size : NSZeroSize;
  const CGFloat w = ts.width + (self.image ? is.width + kTabImageGap : 0);
  CGFloat x = std::round((NSWidth(self.bounds) - w) / 2);
  if (self.image) {
    [self.image drawInRect:NSMakeRect(x, std::round((NSHeight(self.bounds) - is.height) / 2), is.width, is.height)];
    x += is.width + kTabImageGap;
  }
  [t drawAtPoint:NSMakePoint(x, std::round((NSHeight(self.bounds) - ts.height) / 2))];
}
@end
@implementation MacAndreasTabBar
- (instancetype)initWithLabels:(NSArray<NSString*>*)labels target:(id)target action:(SEL)action {
  if (!(self = [super initWithFrame:NSZeroRect])) return nil;
  self.target = target;
  self.action = action;
  NSMutableArray* segments = [NSMutableArray new];
  for (NSUInteger i = 0; i < labels.count; i++) {
    MacAndreasTabSegment* b = [MacAndreasTabSegment buttonWithTitle:labels[i] target:self action:@selector(pick:)];
    b.bordered = NO;
    b.tag = (NSInteger)i;
    b.accessibilityRole = NSAccessibilityRadioButtonRole;
    [segments addObject:b];
  }
  self.segments = segments;
  NSStackView* row = [NSStackView stackViewWithViews:segments];
  row.spacing = 0;
  row.translatesAutoresizingMaskIntoConstraints = NO;
  [self addSubview:row];
  [NSLayoutConstraint activateConstraints:@[
    [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
    [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
    [row.topAnchor constraintEqualToAnchor:self.topAnchor],
    [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    [self.heightAnchor constraintEqualToConstant:kTabHeight],
  ]];
  self.accessibilityRole = NSAccessibilityTabGroupRole;
  self.selectedSegment = 0;
  return self;
}
- (void)setSelectedSegment:(NSInteger)i {
  _selectedSegment = i;
  for (MacAndreasTabSegment* b in self.segments) {
    b.selected = b.tag == i;
    b.accessibilityValue = @(b.selected);
    b.needsDisplay = YES;
  }
  self.needsDisplay = YES;
}
- (void)setImage:(NSImage*)image forSegment:(NSInteger)i {
  if (i >= 0 && i < (NSInteger)self.segments.count) self.segments[i].image = image;
}
- (void)pick:(NSButton*)sender {
  self.selectedSegment = sender.tag;
  if (self.action) [NSApp sendAction:self.action to:self.target from:self];
}
- (void)drawRect:(NSRect)dirty {
  [TrackColor() setFill];
  [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:kTabRadius yRadius:kTabRadius] fill];
  [[NSColor.labelColor colorWithAlphaComponent:0.16] setFill];
  for (NSInteger i = 1; i < (NSInteger)self.segments.count; i++) {
    if (i == self.selectedSegment || i - 1 == self.selectedSegment) continue;
    const CGFloat x = NSMinX([self convertRect:self.segments[i].bounds fromView:self.segments[i]]);
    [NSBezierPath fillRect:NSMakeRect(std::round(x) - 0.5, (kTabHeight - 14) / 2, 1, 14)];
  }
}
@end

@interface MacAndreasAlert : MacAndreasCard
@property(strong) NSTextField* label;
- (instancetype)initWithWidth:(CGFloat)width color:(NSColor*)color;
- (instancetype)initWithWidth:(CGFloat)width color:(NSColor*)color symbol:(NSString*)symbol;
- (void)setMessage:(NSString*)message;
@end
@implementation MacAndreasAlert
- (instancetype)initWithWidth:(CGFloat)width color:(NSColor*)color {
  return [self initWithWidth:width color:color symbol:@"exclamationmark.triangle.fill"];
}
- (instancetype)initWithWidth:(CGFloat)width color:(NSColor*)color symbol:(NSString*)symbol {
  if (!(self = [super initWithFrame:NSZeroRect])) return nil;
  self.tint = color;
  self.radius = 8;
  self.wantsLayer = YES;
  NSImageSymbolConfiguration* c = [[NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightSemibold]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[
        NSColor.whiteColor, color
      ]]];
  NSImageView* icon = [NSImageView imageViewWithImage:[[NSImage imageWithSystemSymbolName:symbol
                                                                 accessibilityDescription:nil]
                                                           imageWithSymbolConfiguration:c]];
  constexpr CGFloat kPadX = 12, kPadY = 10, kIcon = 18, kGap = 9;
  self.label = [NSTextField wrappingLabelWithString:@""];
  FluidWrap(self.label, width - 2 * kPadX - kIcon - kGap);
  self.label.selectable = NO;
  NSLayoutManager* lm = [NSLayoutManager new];
  const CGFloat line = lm ? [lm defaultLineHeightForFont:self.label.font] : 16;
  icon.translatesAutoresizingMaskIntoConstraints = NO;
  self.label.translatesAutoresizingMaskIntoConstraints = NO;
  self.translatesAutoresizingMaskIntoConstraints = NO;
  [self addSubview:icon];
  [self addSubview:self.label];
  [NSLayoutConstraint activateConstraints:@[
    [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kPadX],
    [icon.widthAnchor constraintEqualToConstant:kIcon],
    [icon.heightAnchor constraintEqualToConstant:kIcon],
    [icon.centerYAnchor constraintEqualToAnchor:self.label.topAnchor constant:line / 2],
    [self.label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:kGap],
    [self.label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-kPadX],
    [self.label.topAnchor constraintEqualToAnchor:self.topAnchor constant:kPadY],
    [self.label.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-kPadY],
    FluidC(self, width),
  ]];
  self.hidden = YES;
  return self;
}
- (void)setMessage:(NSString*)message {
  self.label.stringValue = message ?: @"";
  self.hidden = !message.length;
}
@end


@interface MacAndreasPill : MacAndreasCard
@property(strong) NSTextField* label;
- (instancetype)initWithMaxWidth:(CGFloat)width;
- (void)setNewer:(NSString*)latest current:(NSString*)have;
@end
NSColor* DarkerColor(NSColor* c, CGFloat by);
@implementation MacAndreasPill
- (instancetype)initWithMaxWidth:(CGFloat)width {
  if (!(self = [super initWithFrame:NSZeroRect])) return nil;
  self.tint = NSColor.systemOrangeColor;
  self.radius = 6;
  self.wantsLayer = YES;
  NSImageSymbolConfiguration* c = [[NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightSemibold]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[
        NSColor.whiteColor, NSColor.systemOrangeColor
      ]]];
  NSImageView* icon = [NSImageView imageViewWithImage:[[NSImage imageWithSystemSymbolName:@"info.circle.fill"
                                                                 accessibilityDescription:nil]
                                                           imageWithSymbolConfiguration:c]];
  self.label = [NSTextField labelWithString:@""];
  self.label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  self.label.lineBreakMode = NSLineBreakByTruncatingTail;
  [self.label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
  for (NSView* v in @[ icon, self.label ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:v];
  }
  self.translatesAutoresizingMaskIntoConstraints = NO;
  [NSLayoutConstraint activateConstraints:@[
    [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:7],
    [icon.widthAnchor constraintEqualToConstant:13],
    [icon.heightAnchor constraintEqualToConstant:13],
    [icon.centerYAnchor constraintEqualToAnchor:self.label.centerYAnchor],
    [self.label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:4],
    [self.label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
    [self.label.topAnchor constraintEqualToAnchor:self.topAnchor constant:3],
    [self.label.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-3],
    [self.widthAnchor constraintLessThanOrEqualToConstant:width],
  ]];
  self.hidden = YES;
  return self;
}
- (void)setNewer:(NSString*)latest current:(NSString*)have {
  self.hidden = !latest.length;
  if (!latest.length) return;
  NSDictionary* plain = @{NSFontAttributeName : self.label.font, NSForegroundColorAttributeName : NSColor.labelColor};
  NSMutableAttributedString* t = [NSMutableAttributedString new];
  auto add = ^(NSString* s, NSColor* colour) {
    NSMutableDictionary* a = [plain mutableCopy];
    if (colour) {
      a[NSForegroundColorAttributeName] = colour;
      a[NSFontAttributeName] = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold];
    }
    [t appendAttributedString:[[NSAttributedString alloc] initWithString:s attributes:a]];
  };
  add(@"Update available: ", nil);
  add(QuoteVersion(latest), DarkerColor(NSColor.systemGreenColor, 0.25));
  if (have.length) {
    add(@". Current version: ", nil);
    add(QuoteVersion(have), DarkerColor(NSColor.systemOrangeColor, 0.2));
  }
  add(@".", nil);
  self.label.attributedStringValue = t;
  self.label.toolTip = t.string;
}
@end

NSColor* CompileGreenColor();

@interface MacAndreasButton : NSButton
@property(strong, nonatomic) NSColor* fill;
@property(nonatomic) BOOL busy;
@property(strong) NSProgressIndicator* spinner;
@property(strong) NSImage* sign;
@property(nonatomic) BOOL fillWhenOff;
@property(nonatomic) BOOL hovered;
@property CGFloat padX, height, radius, symbolSize;
@property(nonatomic) CGFloat menuRoom;
@property(copy, nonatomic) NSString* symbolName;
@property(copy, nonatomic) NSString* subtitle;
+ (instancetype)buttonWithTitle:(NSString*)title symbol:(NSString*)symbol large:(BOOL)large target:(id)t action:(SEL)a;
- (void)setHeightTo:(CGFloat)height;
@end
@implementation MacAndreasButton
+ (instancetype)buttonWithTitle:(NSString*)title symbol:(NSString*)symbol large:(BOOL)large target:(id)t action:(SEL)a {
  MacAndreasButton* b = [self buttonWithTitle:title target:t action:a];
  b.bordered = NO;
  b.font = large ? [NSFont systemFontOfSize:NSFont.systemFontSize + 1 weight:NSFontWeightSemibold]
                 : [NSFont systemFontOfSize:NSFont.systemFontSize];
  b.symbolSize = large ? 13 : 10;
  if (symbol) b.symbolName = symbol;
  b.imagePosition = title.length ? NSImageLeading : NSImageOnly;
  b.imageHugsTitle = YES;
  b.title = title;
  b.padX = large ? 16 : 10;
  b.height = large ? 36 : 24;
  b.radius = large ? 9 : 6;
  [b.heightAnchor constraintEqualToConstant:b.height].active = YES;
  return b;
}
- (void)setHeightTo:(CGFloat)height {
  self.height = height;
  for (NSLayoutConstraint* c in self.constraints)
    if (c.firstItem == self && c.firstAttribute == NSLayoutAttributeHeight && !c.secondItem) c.constant = height;
  [self invalidateIntrinsicContentSize];
}
NSDictionary* SubtitleAttributes(NSColor* colour) {
  return @{
    NSFontAttributeName : [NSFont systemFontOfSize:NSFont.smallSystemFontSize - 0.5 weight:NSFontWeightMedium],
    NSForegroundColorAttributeName : colour
  };
}
- (void)setSubtitle:(NSString*)subtitle {
  if ([subtitle isEqualToString:_subtitle] || (!subtitle.length && !_subtitle.length)) return;
  _subtitle = [subtitle copy];
  [self invalidateIntrinsicContentSize];
  self.needsDisplay = YES;
}
- (NSSize)intrinsicContentSize {
  NSSize s = [super intrinsicContentSize];
  CGFloat w = s.width + 2 * self.padX + self.menuRoom;
  if (self.subtitle.length)
    w = std::max(w, std::ceil([Tr(self.subtitle) sizeWithAttributes:SubtitleAttributes(NSColor.whiteColor)].width) +
                        2 * self.padX);
  return NSMakeSize(w, self.height);
}
- (void)setMenuRoom:(CGFloat)room {
  if (_menuRoom == room) return;
  _menuRoom = room;
  [self invalidateIntrinsicContentSize];
  self.needsDisplay = YES;
}
- (NSEdgeInsets)alignmentRectInsets {
  return NSEdgeInsetsZero;
}
- (void)setFill:(NSColor*)fill {
  _fill = fill;
  self.needsDisplay = YES;
}
- (void)setHovered:(BOOL)hovered {
  _hovered = hovered;
  self.needsDisplay = YES;
}
- (void)setSymbolName:(NSString*)name {
  if (_symbolName == name || [_symbolName isEqualToString:name]) return;
  _symbolName = [name copy];
  NSImage* sign = name ? [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]
                            imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                             configurationWithPointSize:self.symbolSize
                                                                                 weight:NSFontWeightSemibold]]
                       : nil;
  if (sign && [name hasPrefix:@"arrow.down.circle"]) {
    NSImage* drawn = sign;
    const NSSize sz = drawn.size;
    sign = [NSImage imageWithSize:NSMakeSize(sz.width, sz.height + 3) flipped:NO drawingHandler:^BOOL(NSRect) {
      [drawn drawInRect:NSMakeRect(0, 3, sz.width, sz.height)];
      return YES;
    }];
    [sign setTemplate:YES];
  }
  if (self.busy) {
    self.sign = sign;
    return;
  }
  self.image = sign;
  self.imagePosition = !sign ? NSNoImage : self.title.length ? NSImageLeading : NSImageOnly;
  self.title = self.title;
}
- (void)setBusy:(BOOL)busy {
  if (_busy == busy) return;
  _busy = busy;
  NSString* text = [self.title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (busy) {
    self.sign = self.image;
    self.image = nil;
    self.imagePosition = NSNoImage;
    if (!self.spinner) {
      self.spinner = [NSProgressIndicator new];
      self.spinner.style = NSProgressIndicatorStyleSpinning;
      self.spinner.controlSize = NSControlSizeSmall;
      self.spinner.displayedWhenStopped = NO;
      [self addSubview:self.spinner];
    }
    [self.spinner startAnimation:nil];
  } else {
    self.image = self.sign;
    self.imagePosition = self.sign ? NSImageLeading : NSNoImage;
    [self.spinner stopAnimation:nil];
  }
  self.title = text;
  self.needsLayout = YES;
}
- (void)layout {
  [super layout];
  if (self.spinner && self.busy) {
    const CGFloat w = [self.attributedTitle size].width;
    const CGFloat x = std::round((NSWidth(self.bounds) - w) / 2);
    self.spinner.frame = NSMakeRect(x, std::round(NSMidY(self.bounds) - 8), 16, 16);
  }
}
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  self.needsDisplay = YES;
}
- (void)setTitle:(NSString*)title {
  title = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (self.busy && title.length) title = [@"\u2003\u2002" stringByAppendingString:title];
  else if (self.image && title.length) title = [@" " stringByAppendingString:title];
  [super setTitle:title];
  [self invalidateIntrinsicContentSize];
  self.needsLayout = YES;
}
- (void)drawRect:(NSRect)dirty {
  const BOOL on = self.enabled, pressed = self.cell.isHighlighted, filled = self.fill && (on || self.fillWhenOff);
  NSColor* bg = filled ? self.fill : [NSColor.controlColor blendedColorWithFraction:0.06 ofColor:NSColor.labelColor];
  if (!on) bg = filled ? [bg colorWithAlphaComponent:0.75] : [NSColor.labelColor colorWithAlphaComponent:0.06];
  if (pressed) bg = [bg blendedColorWithFraction:0.2 ofColor:NSColor.blackColor];
  else if (on && self.hovered) bg = [bg blendedColorWithFraction:0.12 ofColor:NSColor.labelColor];
  [bg setFill];
  [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:self.radius yRadius:self.radius] fill];
  if (!filled) {
    NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                      xRadius:self.radius - 0.5
                                                      yRadius:self.radius - 0.5];
    [[NSColor.labelColor colorWithAlphaComponent:0.14] setStroke];
    p.lineWidth = 1;
    [p stroke];
  }
  NSColor* fg = filled ? (on ? NSColor.whiteColor : [NSColor.whiteColor colorWithAlphaComponent:0.85])
               : on   ? NSColor.labelColor
                      : NSColor.tertiaryLabelColor;
  self.contentTintColor = fg;
  NSMutableAttributedString* t = [[NSMutableAttributedString alloc] initWithString:self.title ?: @""
                                                                         attributes:@{
                                                                           NSFontAttributeName : self.font,
                                                                           NSForegroundColorAttributeName : fg
                                                                         }];
  if (![self.attributedTitle isEqualToAttributedString:t]) self.attributedTitle = t;
  if (self.subtitle.length) {
    const CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds), line = 14;
    [self.cell drawInteriorWithFrame:self.isFlipped ? NSMakeRect(0, 2, w, h - line - 2) : NSMakeRect(0, line, w, h - line - 2)
                              inView:self];
    NSString* sub = Tr(self.subtitle);
    NSDictionary* a = SubtitleAttributes([fg colorWithAlphaComponent:0.85]);
    const NSSize ss = [sub sizeWithAttributes:a];
    [sub drawAtPoint:NSMakePoint(std::round((w - ss.width) / 2), self.isFlipped ? h - ss.height - 6 : 6) withAttributes:a];
    return;
  }
  if (self.menuRoom > 0) {
    const CGFloat x = NSWidth(self.bounds) - self.menuRoom;
    [[fg colorWithAlphaComponent:0.35] setFill];
    NSRectFill(NSMakeRect(x, 8, 1, NSHeight(self.bounds) - 16));
    [self.cell drawInteriorWithFrame:NSMakeRect(0, 0, x, NSHeight(self.bounds)) inView:self];
    return;
  }
  [super drawRect:dirty];
}
@end

@interface MacAndreasProgress : NSView
@property(nonatomic) double doubleValue;
@property(nonatomic) BOOL indeterminate;
@property(weak) MacAndreasProgress* mirror;
@property(weak) NSTextField* percent;
@property(copy) void (^eased)(double);
@property(strong) CALayer* track;
@property(strong) CALayer* fill;
@property(strong) CAGradientLayer* shimmer;
@property(strong) CALayer* sweep;
@property(strong) CALayer* glow;
@property double shown;
@property double percentShown;
@property(strong) NSTimer* easing;
@property double easedAt;
@property BOOL hurry;
@property BOOL completing;
@property double pending;
@property CGFloat movingWidth;
@property long pulsedPercent;
@property double pulsedAt;
@property BOOL pulseDue;
@property BOOL movingUnknown;
- (void)startAnimation:(id)sender;
- (void)finish;
@end
@interface MacAndreasAutoLabel : NSTextField
@end
@implementation MacAndreasAutoLabel
- (void)setStringValue:(NSString*)text {
  [super setStringValue:text ?: @""];
  self.hidden = !text.length;
}
@end

@interface MacAndreasStepBox : MacAndreasCard
@property(strong) NSTextField* step;
@property(strong) NSTextField* count;
@property(strong) NSTextField* sub;
@property(strong) NSTextField* nowLine;
@property(strong) NSTextField* eta;
@property(strong) NSView* creditLine;
@property(strong) NSTextField* creditBy;
@property(strong) NSButton* creditPage;
@property(copy) NSString* creditURL;
@property(strong) MacAndreasProgress* bar;
@property(strong) NSTextField* speed;
@property(strong) NSTextField* barPercent;
@property(strong) NSTextField* elapsedLabel;
- (instancetype)initWithWidth:(CGFloat)width;
- (void)setSubline:(NSString*)text;
- (void)setNow:(NSString*)text;
- (void)setEstimate:(NSString*)text;
- (void)setElapsed:(NSString*)text;
- (void)setCredit:(NSString*)name by:(NSString*)author repo:(NSString*)repo;
@end
@implementation MacAndreasStepBox
- (instancetype)initWithWidth:(CGFloat)width {
  if (!(self = [super initWithFrame:NSZeroRect])) return nil;
  self.tint = CompileGreenColor();
  self.radius = 8;
  self.wantsLayer = YES;
  NSImageSymbolConfiguration* c = [[NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightSemibold]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[
        NSColor.whiteColor, CompileGreenColor()
      ]]];
  NSImageView* icon = [NSImageView imageViewWithImage:[[NSImage imageWithSystemSymbolName:@"info.circle.fill"
                                                                 accessibilityDescription:nil]
                                                           imageWithSymbolConfiguration:c]];
  constexpr CGFloat kPadX = 12, kPadY = 10, kIcon = 18, kGap = 9;
  self.step = [NSTextField labelWithString:@""];
  self.step.lineBreakMode = NSLineBreakByTruncatingTail;
  [self.step setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.count = [MacAndreasAutoLabel labelWithString:@""];
  self.count.hidden = YES;
  self.count.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.systemFontSize weight:NSFontWeightMedium];
  self.count.textColor = NSColor.secondaryLabelColor;
  self.count.alignment = NSTextAlignmentRight;
  [self.count setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.sub = [NSTextField labelWithString:@""];
  self.sub.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  self.sub.textColor = NSColor.secondaryLabelColor;
  self.sub.lineBreakMode = NSLineBreakByTruncatingTail;
  self.nowLine = [NSTextField labelWithString:@""];
  self.nowLine.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  self.nowLine.textColor = NSColor.secondaryLabelColor;
  self.nowLine.lineBreakMode = NSLineBreakByTruncatingTail;
  [self.nowLine setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.eta = [NSTextField labelWithString:@""];
  self.eta.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
  self.eta.textColor = NSColor.secondaryLabelColor;
  self.eta.alignment = NSTextAlignmentRight;
  NSImageView* mark = [NSImageView imageViewWithImage:GitHubMark()];
  mark.contentTintColor = NSColor.secondaryLabelColor;
  [mark.widthAnchor constraintEqualToConstant:12].active = YES;
  [mark.heightAnchor constraintEqualToConstant:12].active = YES;
  self.creditBy = [NSTextField labelWithString:@""];
  self.creditBy.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  self.creditBy.textColor = NSColor.secondaryLabelColor;
  self.creditPage = [NSButton buttonWithTitle:@"" target:self action:@selector(openCredit:)];
  self.creditPage.bordered = NO;
  NSStackView* credit = [NSStackView stackViewWithViews:@[ mark, self.creditBy, self.creditPage ]];
  credit.alignment = NSLayoutAttributeCenterY;
  credit.spacing = 4;
  self.creditLine = credit;
  NSStackView* left = [NSStackView stackViewWithViews:@[ self.step, self.nowLine, credit, self.sub ]];
  left.orientation = NSUserInterfaceLayoutOrientationVertical;
  left.alignment = NSLayoutAttributeLeading;
  left.spacing = 3;
  self.bar = [MacAndreasProgress new];
  [self.bar.widthAnchor constraintEqualToConstant:150].active = YES;
  [self.bar.heightAnchor constraintEqualToConstant:5].active = YES;
  self.bar.hidden = YES;
  self.speed = [MacAndreasAutoLabel labelWithString:@""];
  self.speed.hidden = YES;
  self.speed.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
  self.speed.textColor = NSColor.secondaryLabelColor;
  self.barPercent = [MacAndreasAutoLabel labelWithString:@""];
  self.barPercent.hidden = YES;
  self.barPercent.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
  self.barPercent.textColor = NSColor.secondaryLabelColor;
  self.bar.percent = self.barPercent;
  for (NSTextField* t in @[ self.barPercent, self.speed ])
    [t setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* barLine = [NSStackView stackViewWithViews:@[ self.barPercent, self.bar, self.speed ]];
  barLine.spacing = 8;
  barLine.alignment = NSLayoutAttributeCenterY;
  self.elapsedLabel = [MacAndreasAutoLabel labelWithString:@""];
  self.elapsedLabel.hidden = YES;
  self.elapsedLabel.font = self.eta.font;
  self.elapsedLabel.textColor = NSColor.secondaryLabelColor;
  NSView* apart = [NSView new];
  [apart setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* timeLine = [NSStackView stackViewWithViews:@[ self.eta, apart, self.elapsedLabel ]];
  timeLine.spacing = 12;
  NSStackView* right = [NSStackView stackViewWithViews:@[ self.count, barLine, timeLine ]];
  NSLayoutConstraint* wide = [timeLine.widthAnchor constraintGreaterThanOrEqualToAnchor:barLine.widthAnchor];
  [NSLayoutConstraint activateConstraints:@[ wide ]];
  right.orientation = NSUserInterfaceLayoutOrientationVertical;
  right.alignment = NSLayoutAttributeTrailing;
  right.spacing = 5;
  for (NSView* v in @[ icon, left, right ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:v];
  }
  self.translatesAutoresizingMaskIntoConstraints = NO;
  [NSLayoutConstraint activateConstraints:@[
    [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kPadX],
    [icon.widthAnchor constraintEqualToConstant:kIcon],
    [icon.heightAnchor constraintEqualToConstant:kIcon],
    [icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    [left.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:kGap],
    [left.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    [left.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor constant:kPadY],
    [self.bottomAnchor constraintGreaterThanOrEqualToAnchor:left.bottomAnchor constant:kPadY],
    [left.trailingAnchor constraintLessThanOrEqualToAnchor:right.leadingAnchor constant:-12],
    [right.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-kPadX],
    [right.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    [right.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor constant:kPadY],
    [self.bottomAnchor constraintGreaterThanOrEqualToAnchor:right.bottomAnchor constant:kPadY],
    FluidC(self, width),
  ]];
  NSLayoutConstraint* tight = [self.heightAnchor constraintEqualToConstant:0];
  tight.priority = NSLayoutPriorityDefaultLow;
  tight.active = YES;
  [self setSubline:nil];
  [self setNow:nil];
  [self setEstimate:nil];
  [self setCredit:nil by:nil repo:nil];
  return self;
}
- (void)setSubline:(NSString*)text {
  self.sub.stringValue = text ?: @"";
  self.sub.hidden = !text.length;
}
- (void)setNow:(NSString*)text {
  if ([self.nowLine.stringValue isEqualToString:text ?: @""] && self.nowLine.hidden == !text.length) return;
  self.nowLine.stringValue = text ?: @"";
  self.nowLine.hidden = !text.length;
}
- (void)setCredit:(NSString*)name by:(NSString*)author repo:(NSString*)repo {
  self.creditLine.hidden = !name.length;
  if (name.length) {
    self.creditBy.stringValue = [NSString stringWithFormat:@"%@ by %@ ·", name, author];
    self.creditPage.attributedTitle = [[NSAttributedString alloc]
        initWithString:[repo stringByAppendingString:@" ↗"]
            attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.smallSystemFontSize],
                         NSForegroundColorAttributeName : NSColor.linkColor}];
    self.creditURL = [@"https://github.com/" stringByAppendingString:repo];
    self.creditPage.toolTip = self.creditURL;
  }
}
- (void)openCredit:(id)sender {
  if (NSURL* u = [NSURL URLWithString:self.creditURL ?: @""]) [NSWorkspace.sharedWorkspace openURL:u];
}
- (void)setEstimate:(NSString*)text {
  self.eta.stringValue = text ?: @"";
  self.eta.hidden = !text.length;
}
- (void)setElapsed:(NSString*)text {
  self.elapsedLabel.stringValue = text ?: @"";
}
@end

@implementation MacAndreasProgress
- (instancetype)initWithFrame:(NSRect)f {
  if (!(self = [super initWithFrame:f])) return nil;
  self.wantsLayer = YES;
  self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
  self.track = [CALayer layer];
  self.glow = [CALayer layer];
  self.glow.shadowOpacity = 0;
  self.glow.shadowRadius = 7;
  self.glow.shadowOffset = CGSizeZero;
  self.fill = [CALayer layer];
  self.fill.masksToBounds = YES;
  self.shimmer = [CAGradientLayer layer];
  self.shimmer.startPoint = CGPointMake(0, 0.5);
  self.shimmer.endPoint = CGPointMake(1, 0.5);
  self.shimmer.colors = @[
    (id)[NSColor colorWithWhite:1 alpha:0].CGColor, (id)[NSColor colorWithWhite:1 alpha:0.45].CGColor,
    (id)[NSColor colorWithWhite:1 alpha:0].CGColor
  ];
  [self.fill addSublayer:self.shimmer];
  self.sweep = [CALayer layer];
  self.sweep.hidden = YES;
  for (CALayer* l in @[ self.track, self.glow, self.fill ]) [self.layer addSublayer:l];
  [self.track addSublayer:self.sweep];
  self.track.masksToBounds = YES;
  return self;
}
- (NSSize)intrinsicContentSize {
  return NSMakeSize(NSViewNoIntrinsicMetric, 8);
}
- (BOOL)wantsUpdateLayer {
  return YES;
}
- (BOOL)reduceMotion {
  return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ||
         [NSUserDefaults.standardUserDefaults boolForKey:@"TestReduceMotion"];
}
- (void)updateLayer {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    NSColor* green = CompileGreenColor();
    self.track.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.1].CGColor;
    self.fill.backgroundColor = green.CGColor;
    self.sweep.backgroundColor = green.CGColor;
    self.glow.shadowColor = [green blendedColorWithFraction:0.3 ofColor:NSColor.whiteColor].CGColor;
  }];
}
- (void)viewDidChangeEffectiveAppearance {
  self.needsDisplay = YES;
}
- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  const CGRect b = NSRectToCGRect(self.bounds);
  const CGFloat r = b.size.height / 2;
  self.track.frame = b;
  self.track.cornerRadius = r;
  self.fill.cornerRadius = r;
  self.sweep.cornerRadius = r;
  self.sweep.frame = CGRectMake(0, 0, b.size.width * 0.3, b.size.height);
  self.shimmer.frame = CGRectMake(0, 0, std::max<CGFloat>(80, b.size.width * 0.18), b.size.height);
  [self placeFill];
  [CATransaction commit];
  [self startAnimation:nil];
}
- (CGRect)fillRect {
  const CGRect b = NSRectToCGRect(self.bounds);
  if (self.indeterminate) return CGRectMake(0, 0, self.reduceMotion ? b.size.width : 0, b.size.height);
  return CGRectMake(0, 0, b.size.width * self.shown, b.size.height);
}
- (double)target {
  return self.indeterminate ? 0 : std::max(0.1, self.doubleValue);
}
- (void)ease {
  const double target = self.target;
  if (self.reduceMotion || target < self.shown || self.window == nil) {
    self.shown = target;
    self.percentShown = self.indeterminate ? 0 : self.doubleValue;
    [self showPercent];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self placeFill];
    [CATransaction commit];
    return;
  }
  if ((target == self.shown && self.percentShown == self.doubleValue) || self.easing) return;
  self.easedAt = NSDate.timeIntervalSinceReferenceDate;
  self.easing = [NSTimer timerWithTimeInterval:1 / 60.0 target:self selector:@selector(easeStep) userInfo:nil repeats:YES];
  [NSRunLoop.mainRunLoop addTimer:self.easing forMode:NSRunLoopCommonModes];
}
- (void)easeStep {
  const double now = NSDate.timeIntervalSinceReferenceDate, dt = std::min(0.1, now - self.easedAt);
  self.easedAt = now;
  const double target = self.target, gap = target - self.shown;
  const double speed = self.hurry ? 3.0 : std::max(0.02, gap / 8);
  self.shown = gap <= speed * dt ? target : self.shown + speed * dt;
  const double real = self.indeterminate ? 0 : self.doubleValue, pg = real - self.percentShown;
  const double ps = self.hurry ? 3.0 : std::max(0.02, pg / 8);
  self.percentShown = pg <= ps * dt ? real : self.percentShown + ps * dt;
  [self showPercent];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self placeFill];
  [CATransaction commit];
  if (self.shown >= target && self.percentShown >= real) {
    [self.easing invalidate];
    self.easing = nil;
    self.hurry = NO;
  }
}
- (void)placeFill {
  self.fill.frame = self.fillRect;
  self.fill.opacity = self.indeterminate ? 0.35 : 1;
  self.glow.frame = self.fill.frame;
  self.glow.shadowPath = CGPathCreateWithRoundedRect(self.fill.bounds, self.fill.cornerRadius, self.fill.cornerRadius, nil);
}
- (void)completeThenRestart {
  [self.mirror completeThenRestart];
  if (self.completing || self.indeterminate || self.doubleValue >= 0.999 || self.reduceMotion || !self.window) return;
  self.pending = 0;
  self.hurry = YES;
  _doubleValue = 1;
  [self ease];
  self.completing = YES;
  __weak MacAndreasProgress* weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    MacAndreasProgress* me = weak;
    if (!me) return;
    me.completing = NO;
    me.shown = me.percentShown = 0;
    [me setDoubleValueOnly:0];
    [me setDoubleValueOnly:me.pending];
  });
}
- (void)setDoubleValueOnly:(double)v {
  _doubleValue = std::min(1.0, std::max(0.0, v));
  if (_doubleValue == 0) self.shown = self.percentShown = 0;
  if (_doubleValue < self.percentShown) self.percentShown = _doubleValue;
  [self ease];
  [self showPercent];
}
- (void)setDoubleValue:(double)v {
  self.mirror.doubleValue = v;
  if (self.completing) {
    self.pending = v;
    return;
  }
  _doubleValue = std::min(1.0, std::max(0.0, v));
  if (_doubleValue == 0) self.shown = self.percentShown = 0;
  if (_doubleValue < self.percentShown) self.percentShown = _doubleValue;
  [self ease];
  [self showPercent];
}
- (void)showPercent {
  [self pulseIfMoved];
  self.percent.stringValue =
      self.indeterminate ? @"" : [NSString stringWithFormat:@"%ld%%", lround(std::min(self.percentShown, self.doubleValue) * 100)];
  if (self.eased && !self.indeterminate) self.eased(std::min(self.percentShown, self.doubleValue));
}
- (void)setIndeterminate:(BOOL)i {
  self.mirror.indeterminate = i;
  if (_indeterminate == i) return;
  _indeterminate = i;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self placeFill];
  [CATransaction commit];
  [self ease];
  [self showPercent];
  [self startAnimation:nil];
}
- (void)setHidden:(BOOL)hidden {
  [super setHidden:hidden];
  if (!hidden) [self startAnimation:nil];
}
- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  if (!self.window) return;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self placeFill];
  [CATransaction commit];
  [self startAnimation:nil];
}
- (void)startAnimation:(id)sender {
  const CGFloat w = NSWidth(self.bounds);
  const BOOL still = self.reduceMotion || w <= 0;
  const BOOL moving = self.indeterminate ? [self.sweep animationForKey:@"sweep"] != nil : self.movingWidth > 0;
  if (moving && !still && w == self.movingWidth && self.indeterminate == self.movingUnknown) return;
  self.movingWidth = w;
  self.movingUnknown = self.indeterminate;
  [self.shimmer removeAllAnimations];
  [self.sweep removeAllAnimations];
  self.shimmer.hidden = still || self.indeterminate;
  self.sweep.hidden = still || !self.indeterminate;
  if (still) return;
  if (self.indeterminate) {
    const CGFloat band = self.sweep.bounds.size.width;
    CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
    a.fromValue = @(-band);
    a.toValue = @(w);
    a.duration = 1.4;
    a.repeatCount = HUGE_VALF;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [self.sweep addAnimation:a forKey:@"sweep"];
  } else {
    self.shimmer.hidden = YES;
  }
}
- (void)pulseIfMoved {
  if (self.indeterminate || self.reduceMotion || !self.window) return;
  const long pct = lround(self.doubleValue * 100);
  if (pct == self.pulsedPercent) return;
  const double now = NSDate.timeIntervalSinceReferenceDate;
  if (now - self.pulsedAt < 3) {
    if (self.pulseDue) return;
    self.pulseDue = YES;
    __weak MacAndreasProgress* weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((3 - (now - self.pulsedAt)) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
      MacAndreasProgress* me = weak;
      me.pulseDue = NO;
      [me pulseIfMoved];
    });
    return;
  }
  self.pulsedPercent = pct;
  self.pulsedAt = now;
  const CGFloat w = NSWidth(self.bounds), band = self.shimmer.bounds.size.width;
  if (w <= 0) return;
  CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
  a.fromValue = @(-band);
  a.toValue = @(w);
  a.duration = 1.5;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  __weak CALayer* shimmer = self.shimmer;
  [CATransaction setCompletionBlock:^{ shimmer.hidden = YES; }];
  self.shimmer.hidden = NO;
  [self.shimmer addAnimation:a forKey:@"pulse"];
  [CATransaction commit];
}
- (void)finish {
  [self.mirror finish];
  self.indeterminate = NO;
  self.hurry = YES;
  self.doubleValue = 1;
  if (self.reduceMotion) return;
  CAKeyframeAnimation* g = [CAKeyframeAnimation animationWithKeyPath:@"shadowOpacity"];
  g.values = @[ @0, @0.9, @0 ];
  g.keyTimes = @[ @0, @0.35, @1 ];
  g.duration = 0.8;
  [self.glow addAnimation:g forKey:@"glow"];
}
@end

@interface MacAndreasLogScroll : NSScrollView
@property double swipeEnded;
@property BOOL toPage;
@property BOOL lastMoved;
@property NSInteger stuck;
@property BOOL stuckUp;
@property double startY, swept;
@end
@implementation MacAndreasLogScroll
- (double)logY {
  const double most = std::max(0.0, NSHeight(self.documentView.frame) - NSHeight(self.contentView.bounds));
  return std::min(most, std::max(0.0, double(self.contentView.bounds.origin.y)));
}
- (void)scrollWheel:(NSEvent*)e {
  const BOOL swipe = e.phase != NSEventPhaseNone || e.momentumPhase != NSEventPhaseNone;
  if (!swipe) return [super scrollWheel:e];
  if (e.phase == NSEventPhaseMayBegin || e.phase == NSEventPhaseBegan) {
    const double since = self.swipeEnded > 0 ? e.timestamp - self.swipeEnded : 1e9;
    if (since > 2) self.stuck = 0;
    self.toPage = self.stuck >= 2;
    self.startY = self.logY;
    self.swept = 0;
  }
  if (e.phase == NSEventPhaseChanged) self.swept += e.scrollingDeltaY;
  if (self.toPage)
    [self.nextResponder scrollWheel:e];
  else
    [super scrollWheel:e];
  if (e.phase == NSEventPhaseEnded || e.phase == NSEventPhaseCancelled) {
    self.swipeEnded = e.timestamp;
    if (!self.toPage && self.swept != 0) {
      self.lastMoved = std::fabs(self.logY - self.startY) > 2;
      const BOOL up = self.swept > 0;
      self.stuck = self.lastMoved ? 0 : self.stuck > 0 && up == self.stuckUp ? self.stuck + 1 : 1;
      self.stuckUp = up;
      if (self.stuck == 2) [self nudgePage:self.swept > 0];
    }
  }
  if (e.momentumPhase == NSEventPhaseEnded || e.momentumPhase == NSEventPhaseCancelled) self.swipeEnded = e.timestamp;
}
- (void)nudgePage:(BOOL)up {
  NSScrollView* page = self.superview.enclosingScrollView;
  NSClipView* clip = page.contentView;
  if (!clip || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
  const BOOL flipped = page.documentView.isFlipped;
  const double most = std::max(0.0, NSHeight(page.documentView.frame) - NSHeight(clip.bounds));
  const double towardsTop = flipped ? -30 : 30;
  const double y = std::min(most, std::max(0.0, clip.bounds.origin.y + (up ? towardsTop : -towardsTop)));
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
    ctx.duration = 0.25;
    ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [clip.animator setBoundsOrigin:NSMakePoint(clip.bounds.origin.x, y)];
  } completionHandler:^{ [page reflectScrolledClipView:clip]; }];
}
@end

struct Usage {
  double cpu = 0;
  unsigned long long memory = 0;
  int threads = 0;
  double gpu = 0;
};
std::map<pid_t, double> GpuTimes() {
  std::map<pid_t, double> out;
  io_iterator_t it = 0;
  if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AGXDeviceUserClient"), &it) != KERN_SUCCESS) return out;
  for (io_object_t o; (o = IOIteratorNext(it));) {
    NSString* creator = (__bridge_transfer NSString*)IORegistryEntryCreateCFProperty(o, CFSTR("IOUserClientCreator"), kCFAllocatorDefault, 0);
    NSArray* uses = (__bridge_transfer NSArray*)IORegistryEntryCreateCFProperty(o, CFSTR("AppUsage"), kCFAllocatorDefault, 0);
    int pid = 0;
    if ([creator isKindOfClass:NSString.class] && std::sscanf(creator.UTF8String, "pid %d", &pid) == 1 && [uses isKindOfClass:NSArray.class])
      for (NSDictionary* u in uses)
        if ([u isKindOfClass:NSDictionary.class]) out[pid] += [u[@"accumulatedGPUTime"] doubleValue];
    IOObjectRelease(o);
  }
  IOObjectRelease(it);
  return out;
}
class UsageSampler {
 public:
  bool ownGpu = false;
  Usage Sample() {
    std::vector<pid_t> pids{getpid()};
    for (size_t i = 0; i < pids.size() && pids.size() < 4096; i++) {
      pid_t kids[512];
      const int bytes = proc_listpids(PROC_PPID_ONLY, uint32_t(pids[i]), kids, sizeof kids);
      for (int k = 0; k < bytes / int(sizeof(pid_t)); k++)
        if (kids[k] > 0) pids.push_back(kids[k]);
    }
    static const double tick = [] {
      mach_timebase_info_data_t tb;
      mach_timebase_info(&tb);
      return double(tb.numer) / tb.denom;
    }();
    const double now = double(mach_absolute_time()) * tick;
    Usage u;
    double used = 0;
    std::map<pid_t, double> seen;
    for (pid_t p : pids) {
      rusage_info_v2 ri{};
      if (proc_pid_rusage(p, RUSAGE_INFO_V2, (rusage_info_t*)&ri) != 0) continue;
      const double t = double(ri.ri_user_time + ri.ri_system_time) * tick;
      auto was = last_.find(p);
      used += was != last_.end() ? std::max(0.0, t - was->second) : (at_ > 0 ? t : 0);
      seen[p] = t;
      u.memory += ri.ri_phys_footprint;
      proc_taskinfo ti{};
      if (proc_pidinfo(p, PROC_PIDTASKINFO, 0, &ti, sizeof ti) == int(sizeof ti)) u.threads += ti.pti_threadnum;
    }
    static const int cores = int(NSProcessInfo.processInfo.activeProcessorCount);
    if (at_ > 0 && now > at_) u.cpu = std::min(1.0, used / ((now - at_) * std::max(1, cores)));
    if (ownGpu) {
      const std::map<pid_t, double> times = GpuTimes();
      double gpu = 0;
      std::map<pid_t, double> seenGpu;
      for (pid_t p : pids) {
        auto t = times.find(p);
        if (t == times.end()) continue;
        auto was = lastGpu_.find(p);
        gpu += was != lastGpu_.end() ? std::max(0.0, t->second - was->second) : 0;
        seenGpu[p] = t->second;
      }
      if (at_ > 0 && now > at_) u.gpu = std::min(1.0, gpu / (now - at_));
      lastGpu_ = seenGpu;
    }
    at_ = now;
    last_ = seen;
    return u;
  }

 private:
  std::map<pid_t, double> last_;
  std::map<pid_t, double> lastGpu_;
  double at_ = 0;
};

@interface MacAndreasMeter : NSView
@property(copy) NSString* name;
@property(copy) NSString* text;
@property(copy) NSString* detail;
@property(copy) NSString* low;
@property(copy) NSString* high;
@property double value;
@property(strong) NSMutableArray<NSNumber*>* history;
@property(strong) NSArray<NSNumber*>* cores;
@property(strong) NSMutableArray<NSArray<NSNumber*>*>* coreHistory;
@property(copy) NSString* load;
@property(copy) NSString* pressure;
@property double pressureValue;
@property NSInteger pressureLevel;
@property(strong) NSColor* tint;
@property NSInteger style;
@property BOOL wordsRight;
@property BOOL compact;
@property(nonatomic) BOOL dimmed;
- (void)add:(double)value text:(NSString*)text;
@end
@implementation MacAndreasMeter
- (instancetype)initWithFrame:(NSRect)f {
  if (!(self = [super initWithFrame:f])) return nil;
  self.history = [NSMutableArray new];
  self.coreHistory = [NSMutableArray new];
  return self;
}
- (NSSize)intrinsicContentSize {
  return NSMakeSize(NSViewNoIntrinsicMetric, 76);
}
- (void)add:(double)value text:(NSString*)text {
  self.value = std::min(1.0, std::max(0.0, value));
  self.text = text;
  [self.history addObject:@(self.value)];
  if (self.history.count > 60) [self.history removeObjectAtIndex:0];
  if (self.cores.count) {
    [self.coreHistory addObject:self.cores];
    if (self.coreHistory.count > 60) [self.coreHistory removeObjectAtIndex:0];
  }
  self.needsDisplay = YES;
}
- (void)drawDial:(NSRect)b tint:(NSColor*)tint track:(NSColor*)track {
  NSDictionary* small = @{NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightRegular],
                          NSForegroundColorAttributeName : NSColor.tertiaryLabelColor};
  const CGFloat r = std::min(NSHeight(b) / 2 - (self.compact ? 2 : 4), NSWidth(b) / 2 - 2);
  const CGFloat lw = std::max<CGFloat>(4, std::round(r * (self.compact ? 0.15 : 0.12)));
  const NSPoint c = NSMakePoint(NSMidX(b), NSMidY(b) + (self.compact ? 0 : 2));
  NSBezierPath* arc = [NSBezierPath bezierPath];
  [arc appendBezierPathWithArcWithCenter:c radius:r - lw / 2 startAngle:225 endAngle:-45 clockwise:YES];
  arc.lineWidth = lw;
  arc.lineCapStyle = NSLineCapStyleRound;
  [track setStroke];
  [arc stroke];
  if (self.value > 0.004) {
    NSBezierPath* done = [NSBezierPath bezierPath];
    [done appendBezierPathWithArcWithCenter:c radius:r - lw / 2 startAngle:225 endAngle:225 - 270 * self.value clockwise:YES];
    done.lineWidth = lw;
    done.lineCapStyle = NSLineCapStyleRound;
    [tint setStroke];
    [done stroke];
  }
  NSString* big = self.dimmed ? @"" : LocalDigits([NSString stringWithFormat:@"%ld%%", lround(self.value * 100)]);
  NSDictionary* bigA = @{NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:std::max<CGFloat>(10, r * 0.4)
                                                                                  weight:NSFontWeightSemibold],
                         NSForegroundColorAttributeName : NSColor.labelColor};
  NSDictionary* underA = @{NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:std::max<CGFloat>(8, r * 0.19)
                                                                                    weight:NSFontWeightRegular],
                           NSForegroundColorAttributeName : NSColor.secondaryLabelColor};
  NSDictionary* nameA = @{NSFontAttributeName : [NSFont systemFontOfSize:std::max<CGFloat>(8, r * (self.compact ? 0.24 : 0.19))
                                                                   weight:NSFontWeightSemibold],
                          NSForegroundColorAttributeName : NSColor.secondaryLabelColor};
  NSString* under = self.compact || self.dimmed ? nil : LocalDigits(self.detail);
  NSString* name = Tr(self.name);
  const NSSize bs = big.length ? [big sizeWithAttributes:bigA] : NSZeroSize, ns = [name sizeWithAttributes:nameA];
  const NSSize us = under.length ? [under sizeWithAttributes:underA] : NSZeroSize;
  CGFloat y = c.y + (bs.height + us.height + ns.height) / 2 - 2;
  [big drawAtPoint:NSMakePoint(c.x - bs.width / 2, y - bs.height) withAttributes:bigA];
  y -= bs.height - 1;
  if (under.length) {
    [under drawAtPoint:NSMakePoint(c.x - us.width / 2, y - us.height) withAttributes:underA];
    y -= us.height;
  }
  [name drawAtPoint:NSMakePoint(c.x - ns.width / 2, y - ns.height) withAttributes:nameA];
  const CGFloat endY = c.y - (r - lw / 2) * std::sin(M_PI / 4);
  if (self.compact || self.dimmed) return;
  const CGFloat endX = (r - lw / 2) * std::cos(M_PI / 4);
  if (self.low.length) {
    NSString* low = LocalDigits(self.low);
    const NSSize ls = [low sizeWithAttributes:small];
    [low drawAtPoint:NSMakePoint(c.x - endX - ls.width / 2, endY - lw / 2 - ls.height - 1) withAttributes:small];
  }
  if (self.high.length) {
    NSString* high = LocalDigits(self.high);
    const NSSize hs = [high sizeWithAttributes:small];
    [high drawAtPoint:NSMakePoint(c.x + endX - hs.width / 2, endY - lw / 2 - hs.height - 1) withAttributes:small];
  }
}
- (void)setDimmed:(BOOL)dimmed {
  if (_dimmed == dimmed) return;
  _dimmed = dimmed;
  self.alphaValue = dimmed ? 0.55 : 1;
  self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
  const NSRect b = self.bounds;
  NSColor* tint = self.dimmed ? NSColor.tertiaryLabelColor : (self.tint ?: NSColor.controlAccentColor);
  NSColor* track = [NSColor.labelColor colorWithAlphaComponent:0.1];
  NSString* text = self.text ?: @"";
  if (self.style == 2 || self.compact) {
    [self drawDial:b tint:tint track:track];
    return;
  }
  NSDictionary* nameA = @{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold],
                          NSForegroundColorAttributeName : NSColor.labelColor};
  NSDictionary* valueA = @{NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular],
                           NSForegroundColorAttributeName : NSColor.secondaryLabelColor};
  const BOOL coresArt = (self.style == 3 || self.style == 4) && self.cores.count;
  const BOOL pressureArt = self.style == 4 && self.pressure.length;
  NSString* name = Tr(coresArt ? @"Cores" : pressureArt ? @"Memory Pressure" : self.name);
  NSString* value = self.dimmed ? @"" : coresArt ? (self.load ?: @"") : pressureArt ? self.pressure : text;
  value = LocalDigits(value);
  const NSSize n = [name sizeWithAttributes:nameA], v = [value sizeWithAttributes:valueA];
  const CGFloat wordsW = std::max(n.width, v.width), gap = 12;
  const CGFloat mid = NSMidY(b);
  [name drawAtPoint:NSMakePoint(self.wordsRight ? NSMaxX(b) - n.width : NSMinX(b), mid + 1) withAttributes:nameA];
  [value drawAtPoint:NSMakePoint(self.wordsRight ? NSMaxX(b) - v.width : NSMinX(b), mid - v.height) withAttributes:valueA];
  const NSRect art = self.wordsRight ? NSMakeRect(NSMinX(b), NSMinY(b) + 6, NSWidth(b) - wordsW - gap, NSHeight(b) - 12)
                                     : NSMakeRect(NSMinX(b) + wordsW + gap, NSMinY(b) + 6, NSWidth(b) - wordsW - gap,
                                                  NSHeight(b) - 12);
  if (coresArt && self.style == 4) {
    const NSUInteger k = self.cores.count;
    const CGFloat each = (NSWidth(art) - (k - 1) * 4) / k;
    for (NSUInteger i = 0; i < k; i++) {
      const NSRect col = NSMakeRect(NSMinX(art) + i * (each + 4), NSMinY(art), each, NSHeight(art));
      [track setFill];
      [[NSBezierPath bezierPathWithRoundedRect:col xRadius:3 yRadius:3] fill];
      const double load = std::min(1.0, std::max(0.0, self.cores[i].doubleValue));
      if (load > 0.01) {
        [tint setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(col), NSMinY(col), each, std::max<CGFloat>(3, NSHeight(col) * load))
                                         xRadius:3
                                         yRadius:3] fill];
      }
    }
    return;
  }
  auto lineOf = [&](NSArray<NSNumber*>* values, NSColor* color, CGFloat width, BOOL fill) {
    const NSUInteger k = values.count;
    if (k < 2) return;
    NSBezierPath* line = [NSBezierPath bezierPath];
    for (NSUInteger i = 0; i < k; i++) {
      const NSPoint p = NSMakePoint(NSMinX(art) + NSWidth(art) * double(60 - k + i) / 59.0,
                                    NSMinY(art) + 1.5 + (NSHeight(art) - 3) * std::min(1.0, values[i].doubleValue));
      i ? [line lineToPoint:p] : [line moveToPoint:p];
    }
    if (fill) {
      NSBezierPath* area = [line copy];
      [area lineToPoint:NSMakePoint(NSMaxX(art), NSMinY(art))];
      [area lineToPoint:NSMakePoint(NSMinX(art) + NSWidth(art) * double(60 - k) / 59.0, NSMinY(art))];
      [area closePath];
      [[color colorWithAlphaComponent:0.25] setFill];
      [area fill];
    }
    line.lineWidth = width;
    line.lineJoinStyle = NSLineJoinStyleRound;
    [color setStroke];
    [line stroke];
  };
  if (self.style == 1 || coresArt) {
    [track setFill];
    [[NSBezierPath bezierPathWithRoundedRect:art xRadius:4 yRadius:4] fill];
    if (coresArt) {
      const NSUInteger k = self.cores.count;
      for (NSUInteger c = 0; c < k; c++) {
        NSMutableArray* one = [NSMutableArray new];
        for (NSArray* sample in self.coreHistory) [one addObject:c < sample.count ? sample[c] : @0];
        lineOf(one, [tint colorWithAlphaComponent:0.35 + 0.65 * double(c + 1) / k], 1.2, NO);
      }
    } else {
      lineOf(self.history, tint, 1.5, YES);
    }
    return;
  }
  const double shown = pressureArt ? self.pressureValue : self.value;
  NSColor* fill = !pressureArt ? tint
                  : self.pressureLevel >= 4 ? NSColor.systemRedColor
                  : self.pressureLevel >= 2 ? NSColor.systemYellowColor
                                            : NSColor.systemGreenColor;
  const NSRect bar = NSMakeRect(NSMinX(art), NSMidY(art) - 4, NSWidth(art), 8);
  [track setFill];
  [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:4 yRadius:4] fill];
  if (shown > 0.002) {
    [fill setFill];
    NSRect f = bar;
    f.size.width = std::max<CGFloat>(8, NSWidth(bar) * shown);
    [[NSBezierPath bezierPathWithRoundedRect:f xRadius:4 yRadius:4] fill];
  }
}
@end

int SysctlInt(const char* name);
void MemoryPressure(int* level, double* full, unsigned long long* swap) {
  *level = SysctlInt("kern.memorystatus_vm_pressure_level");
  vm_statistics64_data_t vm{};
  mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
  *full = 0;
  if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &n) == KERN_SUCCESS) {
    const double total = double(NSProcessInfo.processInfo.physicalMemory) / vm_kernel_page_size;
    const double easy = double(vm.free_count) + vm.inactive_count + vm.speculative_count + vm.purgeable_count;
    *full = total > 0 ? std::min(1.0, std::max(0.0, 1 - easy / total)) : 0;
  }
  xsw_usage sw{};
  size_t len = sizeof sw;
  *swap = sysctlbyname("vm.swapusage", &sw, &len, nullptr, 0) == 0 ? sw.xsu_used : 0;
}

struct ClockReader {
  CFStringRef group, subgroup;
  std::vector<std::pair<NSString*, const char*>> parts;
  void* sub = nullptr;
  CFMutableDictionaryRef subbed = nullptr;
  CFDictionaryRef last = nullptr;
  std::map<std::string, std::vector<double>> tables;
  bool tried = false;
};
double ReadClockMHz(ClockReader& c) {
  typedef void* IOReportSub;
  static CFMutableDictionaryRef (*copyChannels)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
  static IOReportSub (*createSub)(void*, CFMutableDictionaryRef, CFMutableDictionaryRef*, uint64_t, CFTypeRef);
  static CFDictionaryRef (*createSamples)(IOReportSub, CFMutableDictionaryRef, CFTypeRef);
  static CFDictionaryRef (*createDelta)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
  static int (*stateCount)(CFDictionaryRef);
  static int64_t (*stateResidency)(CFDictionaryRef, int);
  static CFStringRef (*stateName)(CFDictionaryRef, int);
  static CFStringRef (*channelName)(CFDictionaryRef);
  static const bool loaded = [] {
    void* h = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW);
    if (!h) return false;
    copyChannels = (decltype(copyChannels))dlsym(h, "IOReportCopyChannelsInGroup");
    createSub = (decltype(createSub))dlsym(h, "IOReportCreateSubscription");
    createSamples = (decltype(createSamples))dlsym(h, "IOReportCreateSamples");
    createDelta = (decltype(createDelta))dlsym(h, "IOReportCreateSamplesDelta");
    stateCount = (decltype(stateCount))dlsym(h, "IOReportStateGetCount");
    stateResidency = (decltype(stateResidency))dlsym(h, "IOReportStateGetResidency");
    stateName = (decltype(stateName))dlsym(h, "IOReportStateGetNameForIndex");
    channelName = (decltype(channelName))dlsym(h, "IOReportChannelGetChannelName");
    return copyChannels && createSub && createSamples && createDelta && stateCount && stateResidency && stateName &&
           channelName;
  }();
  if (!loaded) return 0;
  if (!c.tried) {
    c.tried = true;
    auto table = [](const char* key) {
      std::vector<double> out;
      io_iterator_t it = 0;
      if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &it) != KERN_SUCCESS) return out;
      for (io_object_t o; (o = IOIteratorNext(it));) {
        io_name_t name = {};
        IORegistryEntryGetName(o, name);
        if (!std::strcmp(name, "pmgr"))
          if (CFDataRef d = (CFDataRef)IORegistryEntryCreateCFProperty(o, (__bridge CFStringRef)@(key), kCFAllocatorDefault, 0)) {
            const UInt8* b = CFDataGetBytePtr(d);
            for (CFIndex i = 0; i + 8 <= CFDataGetLength(d); i += 8) {
              uint32_t f = 0;
              std::memcpy(&f, b + i, 4);
              if (f) out.push_back(f);
            }
            CFRelease(d);
          }
        IOObjectRelease(o);
      }
      IOObjectRelease(it);
      double most = 0;
      for (double f : out) most = std::max(most, f);
      for (double& f : out) f /= most > 1e8 ? 1e6 : most > 1e5 ? 1e3 : 1;
      return out;
    };
    for (auto& [prefix, key] : c.parts) c.tables[key] = table(key);
    CFMutableDictionaryRef channels = copyChannels(c.group, c.subgroup, 0, 0, 0);
    if (channels) c.sub = createSub(nullptr, channels, &c.subbed, 0, nullptr);
  }
  if (!c.sub) return 0;
  CFDictionaryRef now = createSamples(c.sub, c.subbed, nullptr);
  if (!now) return 0;
  double mhz = 0;
  if (c.last) {
    CFDictionaryRef delta = createDelta(c.last, now, nullptr);
    double sum = 0, time = 0;
    for (id ch in ((__bridge NSDictionary*)delta)[@"IOReportChannels"]) {
      CFDictionaryRef cd = (__bridge CFDictionaryRef)ch;
      NSString* name = (__bridge NSString*)channelName(cd);
      const std::vector<double>* speeds = nullptr;
      for (auto& [prefix, key] : c.parts)
        if ([name hasPrefix:prefix]) speeds = &c.tables[key];
      if (!speeds || speeds->empty()) continue;
      for (int i = 0, k = 0; i < stateCount(cd); i++) {
        NSString* state = (__bridge NSString*)stateName(cd, i);
        if ([state isEqualToString:@"IDLE"] || [state isEqualToString:@"DOWN"] || [state isEqualToString:@"OFF"]) continue;
        if (k < int(speeds->size())) {
          const double r = double(stateResidency(cd, i));
          sum += r * (*speeds)[k];
          time += r;
        }
        k++;
      }
    }
    if (delta) CFRelease(delta);
    mhz = time > 0 ? sum / time : 0;
    CFRelease(c.last);
  }
  c.last = now;
  return mhz;
}
double CpuClockMHz() {
  static ClockReader cpu{CFSTR("CPU Stats"), CFSTR("CPU Core Performance States"),
                         {{@"ECPU", "voltage-states1-sram"}, {@"PCPU", "voltage-states5-sram"}}};
  return ReadClockMHz(cpu);
}
double GpuClockMHz() {
  static ClockReader gpu{CFSTR("GPU Stats"), CFSTR("GPU Performance States"), {{@"GPUPH", "voltage-states9"}}};
  return ReadClockMHz(gpu);
}
void GpuUsage(double* busy, unsigned long long* memory) {
  *busy = 0;
  *memory = 0;
  io_iterator_t it = 0;
  if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) != KERN_SUCCESS) return;
  for (io_object_t o; (o = IOIteratorNext(it));) {
    if (CFDictionaryRef stats = (CFDictionaryRef)IORegistryEntryCreateCFProperty(o, CFSTR("PerformanceStatistics"), kCFAllocatorDefault, 0)) {
      NSDictionary* d = (__bridge_transfer NSDictionary*)stats;
      *busy = std::max(*busy, [d[@"Device Utilization %"] doubleValue] / 100);
      *memory = std::max(*memory, (unsigned long long)[d[@"In use system memory"] unsignedLongLongValue]);
    }
    IOObjectRelease(o);
  }
  IOObjectRelease(it);
}

NSArray<NSNumber*>* CoreLoads() {
  static std::vector<std::pair<uint64_t, uint64_t>> last;
  natural_t count = 0;
  processor_info_array_t info = nullptr;
  mach_msg_type_number_t size = 0;
  if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) != KERN_SUCCESS) return @[];
  NSMutableArray* loads = [NSMutableArray new];
  std::vector<std::pair<uint64_t, uint64_t>> now(count);
  for (natural_t i = 0; i < count; i++) {
    const integer_t* t = info + CPU_STATE_MAX * i;
    const uint64_t busy = uint64_t(t[CPU_STATE_USER]) + t[CPU_STATE_SYSTEM] + t[CPU_STATE_NICE];
    now[i] = {busy, busy + uint64_t(t[CPU_STATE_IDLE])};
    double load = 0;
    if (i < last.size() && now[i].second > last[i].second)
      load = double(now[i].first - last[i].first) / double(now[i].second - last[i].second);
    [loads addObject:@(load)];
  }
  vm_deallocate(mach_task_self(), vm_address_t(info), vm_size_t(size) * sizeof(integer_t));
  last = now;
  return loads;
}

NSColor* StopRed();
NSColor* ButtonBlueColor();
@interface MacAndreasAsk : NSObject
@property(strong) NSWindow* sheet;
@property(copy) void (^done)(BOOL right);
+ (void)ask:(NSWindow*)window
      title:(NSString*)title
       text:(NSString*)text
       left:(NSString*)left
 leftSymbol:(NSString*)leftSymbol
      right:(NSString*)right
rightSymbol:(NSString*)rightSymbol
       done:(void (^)(BOOL right))done;
+ (void)ask:(NSWindow*)window
      title:(NSString*)title
       text:(NSString*)text
       left:(NSString*)left
 leftSymbol:(NSString*)leftSymbol
   leftFill:(NSColor*)leftFill
      right:(NSString*)right
rightSymbol:(NSString*)rightSymbol
  rightFill:(NSColor*)rightFill
  safeRight:(BOOL)safeRight
       done:(void (^)(BOOL right))done;
@end
@implementation MacAndreasAsk
static MacAndreasAsk* gAsking;
+ (void)ask:(NSWindow*)window
      title:(NSString*)title
       text:(NSString*)text
       left:(NSString*)left
 leftSymbol:(NSString*)leftSymbol
      right:(NSString*)right
rightSymbol:(NSString*)rightSymbol
       done:(void (^)(BOOL right))done {
  [self ask:window title:title text:text left:left leftSymbol:leftSymbol leftFill:StopRed() right:right
      rightSymbol:rightSymbol rightFill:ButtonBlueColor() safeRight:YES done:done];
}
+ (void)ask:(NSWindow*)window
      title:(NSString*)title
       text:(NSString*)text
       left:(NSString*)left
 leftSymbol:(NSString*)leftSymbol
   leftFill:(NSColor*)leftFill
      right:(NSString*)right
rightSymbol:(NSString*)rightSymbol
  rightFill:(NSColor*)rightFill
  safeRight:(BOOL)safeRight
       done:(void (^)(BOOL right))done {
  if (gAsking || !window) return;
  MacAndreasAsk* me = [MacAndreasAsk new];
  me.done = done;
  NSTextField* t = [NSTextField wrappingLabelWithString:@""];
  NSFont* bold = [NSFont systemFontOfSize:NSFont.systemFontSize + 1 weight:NSFontWeightBold];
  {
    NSMutableAttributedString* a = [NSMutableAttributedString new];
    NSArray* parts = [Tr(title) componentsSeparatedByString:@"*"];
    for (NSUInteger i = 0; i < parts.count; i++)
      [a appendAttributedString:[[NSAttributedString alloc]
                                    initWithString:parts[i]
                                        attributes:@{NSFontAttributeName : bold,
                                                     NSForegroundColorAttributeName : i % 2 && parts.count > 2
                                                         ? NSColor.systemRedColor : NSColor.labelColor}]];
    t.attributedStringValue = a;
  }
  NSTextField* w = [NSTextField wrappingLabelWithString:text];
  w.textColor = NSColor.secondaryLabelColor;
  MacAndreasButton* no = [MacAndreasButton buttonWithTitle:left symbol:leftSymbol large:YES target:me
                                                    action:@selector(left:)];
  no.fill = leftFill;
  MacAndreasButton* yes = [MacAndreasButton buttonWithTitle:right symbol:rightSymbol large:YES target:me
                                                     action:@selector(right:)];
  yes.fill = rightFill;
  (safeRight ? yes : no).keyEquivalent = @"\r";
  no.focusRingType = yes.focusRingType = NSFocusRingTypeNone;
  NSButton* escape = [NSButton buttonWithTitle:@"" target:me action:safeRight ? @selector(right:) : @selector(left:)];
  escape.keyEquivalent = @"\e";
  escape.hidden = YES;
  NSView* apart = [NSView new];
  [apart setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* buttons = [NSStackView stackViewWithViews:@[ no, apart, yes, escape ]];
  buttons.spacing = 12;
  NSStackView* all = [NSStackView stackViewWithViews:@[ t, w, buttons ]];
  all.orientation = NSUserInterfaceLayoutOrientationVertical;
  all.alignment = NSLayoutAttributeLeading;
  all.spacing = 8;
  [all setCustomSpacing:20 afterView:w];
  all.edgeInsets = NSEdgeInsetsMake(22, 24, 20, 24);
  constexpr CGFloat kWide = 400;
  for (NSTextField* l in @[ t, w ]) l.preferredMaxLayoutWidth = kWide - 48;
  [buttons.widthAnchor constraintEqualToConstant:kWide - 48].active = YES;
  NSWindow* sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kWide, 160)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
  sheet.titlebarAppearsTransparent = YES;
  sheet.contentView = all;
  [all.widthAnchor constraintEqualToConstant:kWide].active = YES;
  me.sheet = sheet;
  gAsking = me;
  [window beginSheet:sheet completionHandler:^(NSModalResponse r) {
    void (^answer)(BOOL) = me.done;
    gAsking = nil;
    if (answer) answer(r == NSModalResponseOK);
  }];
  [sheet makeFirstResponder:safeRight ? yes : no];
}
- (void)left:(id)sender {
  [self.sheet.sheetParent endSheet:self.sheet returnCode:NSModalResponseCancel];
}
- (void)right:(id)sender {
  [self.sheet.sheetParent endSheet:self.sheet returnCode:NSModalResponseOK];
}
@end

@interface MacAndreasLanguagePicker : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@property(strong) NSWindow* sheet;
@property(strong) NSTableView* table;
@property(strong) NSSearchField* search;
@property(copy) NSArray<NSDictionary<NSString*, NSString*>*>* all;
@property(copy) NSArray<NSDictionary<NSString*, NSString*>*>* shown;
@property(copy) NSString* (^status)(NSString* code, BOOL* ready);
@property(copy) void (^done)(NSString* code);
+ (void)pick:(NSWindow*)window
       title:(NSString*)title
        text:(NSString*)text
      chosen:(NSString*)chosen
      status:(NSString* (^)(NSString* code, BOOL* ready))status
        done:(void (^)(NSString* code))done;
@end
@implementation MacAndreasLanguagePicker
static MacAndreasLanguagePicker* gPicking;
+ (void)pick:(NSWindow*)window
       title:(NSString*)title
        text:(NSString*)text
      chosen:(NSString*)chosen
      status:(NSString* (^)(NSString* code, BOOL* ready))status
        done:(void (^)(NSString* code))done {
  if (gPicking || gAsking || !window || window.attachedSheet) return;
  MacAndreasLanguagePicker* me = [MacAndreasLanguagePicker new];
  me.status = status;
  me.done = done;
  static NSArray* named = [] {
    NSMutableArray* out = [NSMutableArray new];
    for (NSDictionary* l in TranslatableLanguages())
      [out addObject:@{@"code" : l[@"code"], @"name" : l[@"name"], @"own" : NativeName(l[@"code"]) ?: @""}];
    return [out copy];
  }();
  me.all = me.shown = named;
  constexpr CGFloat kWide = 460;
  NSTextField* t = [NSTextField labelWithString:title];
  t.font = [NSFont systemFontOfSize:NSFont.systemFontSize + 1 weight:NSFontWeightBold];
  NSTextField* w = [NSTextField wrappingLabelWithString:text];
  w.textColor = NSColor.secondaryLabelColor;
  w.preferredMaxLayoutWidth = kWide - 48;
  me.search = [NSSearchField new];
  me.search.placeholderString = @"Search by name or code";
  me.search.delegate = me;
  [me.search.widthAnchor constraintEqualToConstant:kWide - 48].active = YES;
  me.table = [NSTableView new];
  NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:@"language"];
  column.width = kWide - 70;
  column.resizingMask = NSTableColumnAutoresizingMask;
  [me.table addTableColumn:column];
  me.table.headerView = nil;
  me.table.style = NSTableViewStylePlain;
  me.table.rowHeight = 26;
  me.table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  me.table.dataSource = me;
  me.table.delegate = me;
  me.table.target = me;
  me.table.doubleAction = @selector(choose:);
  NSScrollView* scroll = [NSScrollView new];
  scroll.documentView = me.table;
  scroll.hasVerticalScroller = YES;
  scroll.borderType = NSLineBorder;
  [scroll.widthAnchor constraintEqualToConstant:kWide - 48].active = YES;
  [scroll.heightAnchor constraintEqualToConstant:300].active = YES;
  MacAndreasButton* no = [MacAndreasButton buttonWithTitle:@"Cancel" symbol:nil large:YES target:me
                                                    action:@selector(cancel:)];
  MacAndreasButton* yes = [MacAndreasButton buttonWithTitle:@"Choose" symbol:@"checkmark" large:YES target:me
                                                     action:@selector(choose:)];
  yes.fill = ButtonBlueColor();
  yes.keyEquivalent = @"\r";
  NSButton* escape = [NSButton buttonWithTitle:@"" target:me action:@selector(cancel:)];
  escape.keyEquivalent = @"\e";
  escape.hidden = YES;
  NSView* apart = [NSView new];
  [apart setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* buttons = [NSStackView stackViewWithViews:@[ no, apart, yes, escape ]];
  buttons.spacing = 12;
  [buttons.widthAnchor constraintEqualToConstant:kWide - 48].active = YES;
  NSStackView* all = [NSStackView stackViewWithViews:@[ t, w, me.search, scroll, buttons ]];
  all.orientation = NSUserInterfaceLayoutOrientationVertical;
  all.alignment = NSLayoutAttributeLeading;
  all.spacing = 8;
  [all setCustomSpacing:14 afterView:w];
  [all setCustomSpacing:20 afterView:scroll];
  all.edgeInsets = NSEdgeInsetsMake(22, 24, 20, 24);
  NSWindow* sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kWide, 480)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
  sheet.titlebarAppearsTransparent = YES;
  sheet.contentView = all;
  [all.widthAnchor constraintEqualToConstant:kWide].active = YES;
  me.sheet = sheet;
  gPicking = me;
  [me.table reloadData];
  [me select:chosen];
  [window beginSheet:sheet completionHandler:^(NSModalResponse r) {
    void (^answer)(NSString*) = me.done;
    const NSInteger row = me.table.selectedRow;
    NSString* code = r == NSModalResponseOK && row >= 0 && row < NSInteger(me.shown.count) ? me.shown[row][@"code"] : nil;
    gPicking = nil;
    if (answer) answer(code);
  }];
  [sheet makeFirstResponder:me.search];
}
- (void)select:(NSString*)code {
  for (NSUInteger i = 0; i < self.shown.count; i++)
    if ([self.shown[i][@"code"] isEqualToString:code]) {
      [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
      [self.table scrollRowToVisible:i];
      return;
    }
  if (self.shown.count) [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView*)t {
  return self.shown.count;
}
- (NSView*)tableView:(NSTableView*)t viewForTableColumn:(NSTableColumn*)c row:(NSInteger)row {
  NSDictionary* l = self.shown[row];
  auto label = [](NSString* s, NSColor* color) {
    NSTextField* f = [NSTextField labelWithString:@""];
    [f.cell setStringValue:s];
    f.textColor = color;
    f.lineBreakMode = NSLineBreakByTruncatingTail;
    [f setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return f;
  };
  NSTextField* name = label(l[@"name"], NSColor.labelColor);
  NSTextField* own = label(l[@"own"], NSColor.secondaryLabelColor);
  own.hidden = ![l[@"own"] length];
  BOOL ready = NO;
  NSString* said = self.status ? self.status(l[@"code"], &ready) : nil;
  NSTextField* state = [NSTextField labelWithString:said ?: @""];
  state.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:ready ? NSFontWeightSemibold : NSFontWeightRegular];
  state.textColor = ready ? NSColor.systemGreenColor : NSColor.secondaryLabelColor;
  [state setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSView* gap = [NSView new];
  [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* line = [NSStackView stackViewWithViews:@[ name, own, gap, state ]];
  line.spacing = 6;
  line.alignment = NSLayoutAttributeCenterY;
  line.edgeInsets = NSEdgeInsetsMake(0, 6, 0, 8);
  return line;
}
- (void)controlTextDidChange:(NSNotification*)n {
  NSString* q = [self.search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  NSString* code = self.table.selectedRow >= 0 && self.table.selectedRow < NSInteger(self.shown.count)
                       ? self.shown[self.table.selectedRow][@"code"] : nil;
  if (!q.length) {
    self.shown = self.all;
  } else {
    const NSStringCompareOptions loose = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    NSMutableArray* found = [NSMutableArray new];
    for (NSDictionary* l in self.all) {
      if ([l[@"code"] caseInsensitiveCompare:q] == NSOrderedSame) [found insertObject:l atIndex:0];
      else if ([l[@"name"] rangeOfString:q options:loose].location != NSNotFound ||
               [l[@"own"] rangeOfString:q options:loose].location != NSNotFound ||
               [l[@"code"] rangeOfString:q options:loose | NSAnchoredSearch].location != NSNotFound)
        [found addObject:l];
    }
    self.shown = found;
  }
  [self.table reloadData];
  [self select:q.length ? nil : code];
}
- (BOOL)control:(NSControl*)c textView:(NSTextView*)v doCommandBySelector:(SEL)sel {
  if (sel == @selector(moveUp:) || sel == @selector(moveDown:)) {
    const NSInteger n = self.shown.count;
    if (!n) return YES;
    const NSInteger step = sel == @selector(moveUp:) ? -1 : 1;
    const NSInteger row = std::max<NSInteger>(0, std::min<NSInteger>(n - 1, self.table.selectedRow + step));
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [self.table scrollRowToVisible:row];
    return YES;
  }
  if (sel == @selector(insertNewline:)) {
    [self choose:nil];
    return YES;
  }
  if (sel == @selector(cancelOperation:) && !self.search.stringValue.length) {
    [self cancel:nil];
    return YES;
  }
  return NO;
}
- (void)choose:(id)sender {
  if (self.table.selectedRow < 0) return;
  [self.sheet.sheetParent endSheet:self.sheet returnCode:NSModalResponseOK];
}
- (void)cancel:(id)sender {
  [self.sheet.sheetParent endSheet:self.sheet returnCode:NSModalResponseCancel];
}
@end

@interface MacAndreasFlippedView : NSView
@end
@implementation MacAndreasFlippedView
- (BOOL)isFlipped {
  return YES;
}
@end

@interface MacAndreasBadge : NSView
@property NSInteger number;
@property(strong) NSColor* color;
@property BOOL done;
@end
@implementation MacAndreasBadge
- (NSSize)intrinsicContentSize {
  return NSMakeSize(30, 30);
}
- (void)drawRect:(NSRect)r {
  [[self.color colorWithAlphaComponent:0.18] setFill];
  [[NSBezierPath bezierPathWithOvalInRect:self.bounds] fill];
  NSString* s = self.done ? @"✓" : [NSString stringWithFormat:@"%ld", (long)self.number];
  NSDictionary* a = @{
    NSFontAttributeName : [NSFont systemFontOfSize:self.done ? 14 : 14 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : self.color
  };
  NSSize sz = [s sizeWithAttributes:a];
  [s drawAtPoint:NSMakePoint((NSWidth(self.bounds) - sz.width) / 2, (NSHeight(self.bounds) - sz.height) / 2)
      withAttributes:a];
}
@end

@interface MacAndreasDropZone : NSView
@property(copy) void (^onURL)(NSURL*);
@property BOOL targeted;
@property(strong) NSStackView* rows;
@property(strong) NSButton* chooseButton;
@property(nonatomic) BOOL enabled;
@end
@implementation MacAndreasDropZone
- (instancetype)initWithText:(NSString*)text onURL:(void (^)(NSURL*))onURL {
  if (!(self = [super initWithFrame:NSZeroRect])) return nil;
  self.onURL = onURL;
  [self registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
  NSImageView* icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"folder.badge.plus"
                                                                accessibilityDescription:nil]];
  icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithTextStyle:NSFontTextStyleTitle3];
  icon.contentTintColor = NSColor.secondaryLabelColor;
  NSTextField* label = [NSTextField labelWithString:text];
  label.textColor = NSColor.secondaryLabelColor;
  NSButton* choose = [NSButton buttonWithTitle:@"Choose" target:self action:@selector(choose:)];
  self.chooseButton = choose;
  self.enabled = YES;
  NSView* spacer = [NSView new];
  [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* row = [NSStackView stackViewWithViews:@[ icon, label, spacer, choose ]];
  row.spacing = 10;
  self.rows = [NSStackView new];
  self.rows.orientation = NSUserInterfaceLayoutOrientationVertical;
  self.rows.alignment = NSLayoutAttributeLeading;
  self.rows.spacing = 6;
  self.rows.edgeInsets = NSEdgeInsetsMake(0, 34, 0, 0);
  NSStackView* all = [NSStackView stackViewWithViews:@[ row, self.rows ]];
  all.orientation = NSUserInterfaceLayoutOrientationVertical;
  all.alignment = NSLayoutAttributeLeading;
  all.spacing = 10;
  all.edgeInsets = NSEdgeInsetsMake(12, 12, 12, 12);
  all.translatesAutoresizingMaskIntoConstraints = NO;
  [self addSubview:all];
  [NSLayoutConstraint activateConstraints:@[
    [all.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
    [all.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
    [all.topAnchor constraintEqualToAnchor:self.topAnchor],
    [all.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    [row.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-24],
    [self.rows.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-24],
  ]];
  return self;
}
- (void)setEnabled:(BOOL)enabled {
  _enabled = enabled;
  self.chooseButton.enabled = enabled;
}
- (void)drawRect:(NSRect)r {
  NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1, 1) xRadius:10 yRadius:10];
  const CGFloat dash[] = {6, 4};
  [p setLineDash:dash count:2 phase:0];
  p.lineWidth = 1.5;
  [(self.targeted ? NSColor.controlAccentColor : [NSColor.secondaryLabelColor colorWithAlphaComponent:0.5]) setStroke];
  [p stroke];
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
  if (!self.enabled) return NSDragOperationNone;
  self.targeted = YES;
  self.needsDisplay = YES;
  return NSDragOperationCopy;
}
- (void)draggingExited:(id<NSDraggingInfo>)info {
  self.targeted = NO;
  self.needsDisplay = YES;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
  self.targeted = NO;
  self.needsDisplay = YES;
  if (!self.enabled) return NO;
  NSArray<NSURL*>* urls = [info.draggingPasteboard readObjectsForClasses:@[ NSURL.class ]
                                                                 options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
  if (!urls.count) return NO;
  self.onURL(urls[0]);
  return YES;
}
- (void)choose:(id)sender {
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.canChooseDirectories = YES;
  panel.canChooseFiles = YES;
  panel.message = @"Choose your SA folder (or its .exe)";
  if ([panel runModal] == NSModalResponseOK && panel.URL) self.onURL(panel.URL);
}
@end

@interface MacAndreasDownload : NSObject <NSURLSessionDownloadDelegate>
@property(copy) void (^progress)(int64_t done, int64_t total);
@property(copy) void (^done)(NSString* path, NSString* error);
@property(copy) NSString* destination;
@property(strong) NSURLSession* session;
@end
@implementation MacAndreasDownload
- (void)start:(NSURL*)url {
  NSURLSessionConfiguration* c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  c.HTTPAdditionalHeaders = @{@"User-Agent" : @"MacAndreas"};
  self.session = [NSURLSession sessionWithConfiguration:c delegate:self delegateQueue:NSOperationQueue.mainQueue];
  [[self.session downloadTaskWithURL:url] resume];
}
- (void)cancel {
  [self.session invalidateAndCancel];
}
- (void)URLSession:(NSURLSession*)s downloadTask:(NSURLSessionDownloadTask*)t didWriteData:(int64_t)n
    totalBytesWritten:(int64_t)done totalBytesExpectedToWrite:(int64_t)total {
  if (self.progress) self.progress(done, total);
}
- (void)URLSession:(NSURLSession*)s downloadTask:(NSURLSessionDownloadTask*)t didFinishDownloadingToURL:(NSURL*)url {
  NSFileManager* fm = NSFileManager.defaultManager;
  const NSInteger status = [t.response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)t.response).statusCode : 200;
  [fm removeItemAtPath:self.destination error:nil];
  NSError* e = nil;
  if (status != 200)
    e = [NSError errorWithDomain:@"MacAndreas" code:status
                        userInfo:@{NSLocalizedDescriptionKey : [NSString stringWithFormat:@"the server answered %ld", (long)status]}];
  else
    [fm moveItemAtPath:url.path toPath:self.destination error:&e];
  void (^done)(NSString*, NSString*) = self.done;
  self.done = nil;
  if (done) done(e ? nil : self.destination, e.localizedDescription);
}
- (void)URLSession:(NSURLSession*)s task:(NSURLSessionTask*)t didCompleteWithError:(NSError*)error {
  void (^done)(NSString*, NSString*) = self.done;
  self.done = nil;
  if (done) done(nil, error ? error.localizedDescription : @"the download stopped");
  [s finishTasksAndInvalidate];
}
@end

NSColor* DarkerColor(NSColor* c, CGFloat by) {
  return [NSColor colorWithName:nil dynamicProvider:^NSColor*(NSAppearance* a) {
    __block NSColor* out = nil;
    [a performAsCurrentDrawingAppearance:^{
      out = [[c colorUsingColorSpace:NSColorSpace.sRGBColorSpace] blendedColorWithFraction:by ofColor:NSColor.blackColor];
    }];
    return out;
  }];
}
NSColor* AppUpdateGreen() {
  return DarkerColor(NSColor.systemGreenColor, 0.5);
}
NSAttributedString* MarkNewer(NSAttributedString* line, NSString* shown, NSString* newer) {
  NSMutableAttributedString* out = [line mutableCopy];
  const NSRange at = shown.length ? [out.string rangeOfString:[@"  " stringByAppendingString:shown]] : NSMakeRange(NSNotFound, 0);
  if (at.location == NSNotFound) return line;
  NSColor* orange = DarkerColor(NSColor.systemOrangeColor, 0.1), *green = NSColor.systemGreenColor;
  [out addAttribute:NSForegroundColorAttributeName value:newer ? orange : green range:at];
  NSString* note = newer ? [NSString stringWithFormat:Tr(@"Update available (%@)"), newer] : Tr(@"Downloaded");
  [out insertAttributedString:[[NSAttributedString alloc]
                                  initWithString:[@"  " stringByAppendingString:note]
                                      attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold],
                                                   NSForegroundColorAttributeName : green}]
                      atIndex:NSMaxRange(at)];
  return out;
}

NSAttributedString* LinkTitle(NSString* text, NSColor* color = nil) {
  return [[NSAttributedString alloc]
      initWithString:text
          attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium],
                       NSForegroundColorAttributeName : color ?: NSColor.linkColor}];
}
NSButton* LinkButton(NSString* text, id target, SEL action) {
  NSButton* b = [NSButton buttonWithTitle:@"" target:target action:action];
  b.bordered = NO;
  b.attributedTitle = LinkTitle(text);
  return b;
}

NSInteger ThisBuild() {
  NSString* b = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"";
  if (!b.length || [b rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound)
    return 0;
  return b.integerValue;
}
NSString* UpdatesDir() { return [CachesDir() stringByAppendingPathComponent:@"updates"]; }
NSString* AppBackupsDir() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/app-backups"];
}
NSString* AppPathForUpdate() {
  NSString* p = [NSUserDefaults.standardUserDefaults stringForKey:@"AppPathForUpdate"];
  return p.length ? p : NSBundle.mainBundle.bundlePath;
}

NSString* const kReadUpdate = @
    "set -u\n"
    "mnt=$(mktemp -d \"${TMPDIR:-/tmp}/macandreas-update.XXXXXX\") || exit 1\n"
    "hdiutil attach -nobrowse -readonly -noverify -quiet -mountpoint \"$mnt\" \"$1\" || { rmdir \"$mnt\"; exit 1; }\n"
    "app=$(find \"$mnt\" -maxdepth 1 -name '*.app' -type d | head -1)\n"
    "if [ -n \"$app\" ]; then\n"
    "  /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \"$app/Contents/Info.plist\"\n"
    "  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \"$app/Contents/Info.plist\"\n"
    "fi\n"
    "hdiutil detach \"$mnt\" -quiet 2> /dev/null || hdiutil detach \"$mnt\" -force -quiet\n"
    "rmdir \"$mnt\" 2> /dev/null; true\n";

NSString* const kInstallApp = @
    "set -euo pipefail\n"
    "app=$1 src=$2 want=$3 backups=$4 name=$5 mnt=\"\"\n"
    "cleanup() { if [ -n \"$mnt\" ]; then hdiutil detach \"$mnt\" -quiet 2> /dev/null || "
    "hdiutil detach \"$mnt\" -force -quiet 2> /dev/null; rmdir \"$mnt\" 2> /dev/null; fi; true; }\n"
    "trap cleanup EXIT\n"
    "echo \"== Keeping this MacAndreas ($name)\"\n"
    "mkdir -p \"$backups\"\n"
    "if [ ! -d \"$backups/$name\" ]; then\n"
    "  rm -rf \"${backups:?}/$name.part\"; ditto \"$app\" \"$backups/$name.part\"; mv \"$backups/$name.part\" \"$backups/$name\"\n"
    "fi\n"
    "touch \"$backups/$name\"\n"
    "ls -1dt \"$backups\"/MacAndreas-*.app 2> /dev/null | tail -n +3 | while IFS= read -r old; do rm -rf \"${old:?}\"; done\n"
    "new=$src\n"
    "case $src in *.dmg)\n"
    "  mnt=$(mktemp -d \"${TMPDIR:-/tmp}/macandreas-update.XXXXXX\")\n"
    "  hdiutil attach -nobrowse -readonly -noverify -quiet -mountpoint \"$mnt\" \"$src\"\n"
    "  new=$(find \"$mnt\" -maxdepth 1 -name '*.app' -type d | head -1) ;;\n"
    "esac\n"
    "[ -n \"$new\" ] && [ -d \"$new\" ] || { echo \"There's no MacAndreas.app in $src.\" >&2; exit 1; }\n"
    "got=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \"$new/Contents/Info.plist\")\n"
    "[ \"$got\" = \"$want\" ] || { echo \"It's build $got, not $want: nothing was changed.\" >&2; exit 1; }\n"
    "echo \"== Putting build $want in place of $app\"\n"
    "rm -rf \"${app:?}.new\" \"${app:?}.old\"\n"
    "ditto \"$new\" \"$app.new\"\n"
    "mv \"$app\" \"$app.old\"\n"
    "if ! mv \"$app.new\" \"$app\"; then mv \"$app.old\" \"$app\"; echo \"It couldn't be put in place: nothing was changed.\" >&2; exit 1; fi\n"
    "rm -rf \"${app:?}.old\"\n"
    "echo \"Build $want is in place.\"\n";

NSString* const kUpdateOnQuit = @
    "pid=$1 app=$2 again=$3 log=$4 formulae=$5 dmg=$6 build=$7 backups=$8 name=$9\n"
    "exec >> \"$log\" 2>&1\n"
    "while kill -0 \"$pid\" 2> /dev/null; do sleep 0.2; done\n"
    "failed=0\n"
    "if [ -n \"$formulae\" ]; then\n"
    "  echo \"== Updating the tools: $formulae\"\n"
    "  /opt/homebrew/bin/brew upgrade $formulae || failed=1\n"
    "fi\n"
    "if [ -n \"$dmg\" ]; then\n"
    "  echo \"== Updating MacAndreas to build $build\"\n"
    "  /bin/bash -c \"$INSTALL\" install \"$app\" \"$dmg\" \"$build\" \"$backups\" \"$name\" || failed=1\n"
    "fi\n"
    "if [ $failed = 0 ]; then echo \"== Finished at $(date '+%Y-%m-%d %H:%M:%S')\"; "
    "else echo \"== Stopped with an error at $(date '+%Y-%m-%d %H:%M:%S')\"; fi\n"
    "[ \"$again\" = 1 ] && /usr/bin/open \"$app\"\n"
    "exit 0\n";
void LaunchEnded();

NSString* ArchivePrefix(NSString* file) {
  for (NSString* p in @[ @"silentpatchsa-", @"skygfx-", @"cleoplus-", @"cleo-" ])
    if ([file hasPrefix:p]) return p;
  NSRegularExpression* re = [NSRegularExpression regularExpressionWithPattern:@"^github-[A-Za-z0-9]+-" options:0 error:nil];
  NSTextCheckingResult* m = [re firstMatchInString:file options:0 range:NSMakeRange(0, file.length)];
  return m ? [file substringWithRange:m.range] : nil;
}
NSString* ArchivePack(NSString* prefix) {
  if ([prefix hasPrefix:@"github-"]) return [[prefix substringFromIndex:7] stringByReplacingOccurrencesOfString:@"-" withString:@""];
  if ([prefix isEqualToString:@"silentpatchsa-"]) return @"silentpatch";
  return [prefix substringToIndex:prefix.length - 1];
}
NSString* ArchiveVersion(NSString* file) {
  NSString* p = ArchivePrefix(file);
  return p ? [file substringFromIndex:p.length].stringByDeletingPathExtension : nil;
}
NSString* PreviousDir() { return [CachesDir() stringByAppendingPathComponent:@"previous"]; }
NSArray<NSString*>* KeptVersions(NSString* prefix) {
  NSMutableArray* out = [NSMutableArray new];
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:PreviousDir() error:nil])
    if (![f hasPrefix:@"."] && [ArchivePrefix(f) isEqualToString:prefix]) [out addObject:f];
  [out sortUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
    return NewerVersion(ArchiveVersion(a), ArchiveVersion(b))   ? NSOrderedAscending
           : NewerVersion(ArchiveVersion(b), ArchiveVersion(a)) ? NSOrderedDescending
                                                                : [b compare:a];
  }];
  return out;
}
void StashArchives() {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* staging = [PreviousDir() stringByAppendingPathComponent:@".staging"];
  [fm removeItemAtPath:staging error:nil];
  [fm createDirectoryAtPath:staging withIntermediateDirectories:YES attributes:nil error:nil];
  for (NSString* f in [fm contentsOfDirectoryAtPath:PacksCache() error:nil])
    if (ArchivePrefix(f) && ![f hasPrefix:@"."])
      [fm copyItemAtPath:[PacksCache() stringByAppendingPathComponent:f]
                  toPath:[staging stringByAppendingPathComponent:f] error:nil];
}
void KeepReplacedArchives() {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* staging = [PreviousDir() stringByAppendingPathComponent:@".staging"];
  NSArray* now = [fm contentsOfDirectoryAtPath:PacksCache() error:nil] ?: @[];
  for (NSString* f in [fm contentsOfDirectoryAtPath:staging error:nil]) {
    NSString* prefix = ArchivePrefix(f);
    BOOL replaced = ![now containsObject:f];
    BOOL newer = NO;
    for (NSString* n in now) newer = newer || ([n hasPrefix:prefix] && ![n isEqualToString:f]);
    if (replaced && newer) {
      [fm removeItemAtPath:[PreviousDir() stringByAppendingPathComponent:f] error:nil];
      [fm moveItemAtPath:[staging stringByAppendingPathComponent:f] toPath:[PreviousDir() stringByAppendingPathComponent:f]
                   error:nil];
      NSArray* kept = KeptVersions(prefix);
      for (NSUInteger i = 2; i < kept.count; i++)
        [fm removeItemAtPath:[PreviousDir() stringByAppendingPathComponent:kept[i]] error:nil];
    }
  }
  [fm removeItemAtPath:staging error:nil];
}
NSString* SizeOnDisk(NSString* dir) {
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/du"];
  t.arguments = @[ @"-sk", dir ];
  NSPipe* out = [NSPipe pipe];
  t.standardOutput = out;
  t.standardError = [NSFileHandle fileHandleWithNullDevice];
  if (![t launchAndReturnError:nil]) return nil;
  NSData* d = [out.fileHandleForReading readDataToEndOfFile];
  [t waitUntilExit];
  const long long kb = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding].longLongValue;
  return [NSByteCountFormatter stringFromByteCount:kb * 1024 countStyle:NSByteCountFormatterCountStyleFile];
}

NSString* GBText(int mb) {
  static NSNumberFormatter* f = [] {
    NSNumberFormatter* n = [NSNumberFormatter new];
    n.numberStyle = NSNumberFormatterDecimalStyle;
    n.maximumFractionDigits = 2;
    return n;
  }();
  return [f stringFromNumber:@(mb / 1024.0)];
}

@interface MacAndreasSliderCell : NSSliderCell
@property(strong) NSColor* fill;
@end
@implementation MacAndreasSliderCell
- (void)drawBarInside:(NSRect)rect flipped:(BOOL)flipped {
  if (!self.fill) {
    [super drawBarInside:rect flipped:flipped];
    return;
  }
  const CGFloat h = 5;
  const NSRect bar = NSMakeRect(NSMinX(rect), round(NSMidY(rect) - h / 2), NSWidth(rect), h);
  [[NSColor.labelColor colorWithAlphaComponent:0.12] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:h / 2 yRadius:h / 2] fill];
  NSRect done = bar;
  done.size.width = std::max<CGFloat>(h, NSMidX([self knobRectFlipped:flipped]) - NSMinX(bar));
  [self.fill setFill];
  [[NSBezierPath bezierPathWithRoundedRect:done xRadius:h / 2 yRadius:h / 2] fill];
}
@end

constexpr NSUInteger kKeptLogs = 5;
NSString* TaskLogsDir() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/MacAndreas/App"];
}
NSArray<NSString*>* TaskLogs() {
  NSMutableArray* out = [NSMutableArray new];
  for (NSString* f in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:TaskLogsDir() error:nil]
           sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator)
    if ([f hasSuffix:@".log"] && ![f hasPrefix:@"."]) [out addObject:[TaskLogsDir() stringByAppendingPathComponent:f]];
  return out;
}
NSString* TaskName(NSString* kind) {
  return [kind isEqualToString:@"convert"]     ? @"Compiling"
         : [kind isEqualToString:@"downgrade"] ? @"Downgrading"
         : [kind isEqualToString:@"tools"]     ? @"Installing Tools"
         : [kind isEqualToString:@"packs"]     ? @"Installing Mods"
         : [kind isEqualToString:@"upscale"]   ? @"Upscaling"
         : [kind isEqualToString:@"update"]    ? @"Updating"
         : [kind isEqualToString:@"game"]      ? @"Translating the Game"
         : [kind isEqualToString:@"app"]       ? @"Translating MacAndreas"
                                               : kind.capitalizedString;
}
NSString* TaskLogEnd(NSString* path) {
  NSFileHandle* h = [NSFileHandle fileHandleForReadingAtPath:path];
  if (!h) return nil;
  const unsigned long long size = [h seekToEndOfFile];
  [h seekToFileOffset:size > 2048 ? size - 2048 : 0];
  NSString* tail = [[NSString alloc] initWithData:[h readDataToEndOfFile] encoding:NSUTF8StringEncoding] ?: @"";
  [h closeFile];
  for (NSString* line in [tail componentsSeparatedByString:@"\n"].reverseObjectEnumerator) {
    if ([line hasPrefix:@"== Finished"]) return @"Completed";
    if ([line hasPrefix:@"== Stopped with an error"]) return @"Failed";
    if ([line hasPrefix:@"== Cancelled at"]) return @"Cancelled";
    if (line.length) return nil;
  }
  return nil;
}

@interface MacAndreasLogRecord : NSObject
@property(strong) NSFileHandle* file;
@property(copy) NSString* path;
@end
@implementation MacAndreasLogRecord
NSString* LogClock(NSDate* d) {
  NSDateFormatter* f = [NSDateFormatter new];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
  return [f stringFromDate:d];
}
+ (instancetype)start:(NSString*)kind with:(NSString*)before {
  NSFileManager* fm = NSFileManager.defaultManager;
  [fm createDirectoryAtPath:TaskLogsDir() withIntermediateDirectories:YES attributes:nil error:nil];
  NSString* stamp = [[LogClock(NSDate.date) stringByReplacingOccurrencesOfString:@":" withString:@"."] copy];
  NSString* path = [TaskLogsDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@.log", stamp, TaskName(kind)]];
  for (int n = 2; [fm fileExistsAtPath:path]; n++)
    path = [TaskLogsDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@ %d.log", stamp, TaskName(kind), n]];
  if (![fm createFileAtPath:path contents:nil attributes:nil]) return nil;
  MacAndreasLogRecord* r = [MacAndreasLogRecord new];
  r.path = path;
  r.file = [NSFileHandle fileHandleForWritingAtPath:path];
  NSDictionary* info = NSBundle.mainBundle.infoDictionary;
  [r write:[NSString stringWithFormat:@"MacAndreas %@ (Build %@): %@, started %@\n%@", info[@"CFBundleShortVersionString"] ?: @"",
                                      info[@"CFBundleVersion"] ?: @"", TaskName(kind), LogClock(NSDate.date), before ?: @""]];
  NSArray* kept = TaskLogs();
  for (NSUInteger i = kKeptLogs; i < kept.count; i++) [fm removeItemAtPath:kept[i] error:nil];
  return r;
}
- (void)write:(NSString*)text {
  if (text.length) [self.file writeData:[text dataUsingEncoding:NSUTF8StringEncoding] error:nil];
}
- (void)end:(int)status {
  NSString* how = status == 0  ? @"Finished"
                  : status < 0 ? @"Cancelled"
                               : [NSString stringWithFormat:@"Stopped with an error (exit status %d)", status];
  [self write:[NSString stringWithFormat:@"\n== %@ at %@\n", how, LogClock(NSDate.date)]];
  [self.file closeFile];
  self.file = nil;
}
@end

void AddMenuItems(NSPopUpButton* p, NSArray<NSArray*>* items, id target, SEL action) {
  for (NSArray* f in items) {
    if (!f.count) {
      [p.menu addItem:NSMenuItem.separatorItem];
      continue;
    }
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:f[0] action:action keyEquivalent:@""];
    item.target = target;
    item.tag = [f[1] integerValue];
    [p.menu addItem:item];
  }
}
void ShowFilterSign(NSPopUpButton* p, BOOL leavesOut) {
  p.itemArray.firstObject.image =
      [NSImage imageWithSystemSymbolName:leavesOut ? @"line.3.horizontal.decrease.circle.fill"
                                                   : @"line.3.horizontal.decrease.circle"
                accessibilityDescription:nil];
}
void ShowSortChoice(NSPopUpButton* p, NSInteger kind) {
  NSString* name = @"Relevance";
  for (NSMenuItem* item in p.itemArray) {
    if (item == p.itemArray.firstObject || item.isSeparatorItem) continue;
    item.state = item.tag == kind ? NSControlStateValueOn : NSControlStateValueOff;
    if (item.tag == kind) name = item.title;
  }
  NSMenuItem* head = p.itemArray.firstObject;
  head.title = [NSString stringWithFormat:@"Sort: %@", name];
  head.image = [NSImage imageWithSystemSymbolName:@"arrow.up.arrow.down" accessibilityDescription:nil];
}
NSView* SearchBarOver(NSScrollView* scroll, NSArray<NSView*>* parts, CGFloat width) {
  NSStackView* bar = [NSStackView stackViewWithViews:parts];
  bar.spacing = 8;
  bar.alignment = NSLayoutAttributeCenterY;
  [parts.firstObject setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSView* box = [NSView new];
  for (NSView* v in @[ bar, scroll ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:v];
  }
  [NSLayoutConstraint activateConstraints:@[
    [bar.topAnchor constraintEqualToAnchor:box.topAnchor],
    [bar.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
    FluidC(bar, width),
    [scroll.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:14],
    [scroll.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
    [scroll.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
    [scroll.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
  ]];
  return box;
}
NSView* ViewNamed(NSView* top, NSString* identifier) {
  NSMutableArray<NSView*>* todo = [NSMutableArray arrayWithObject:top];
  while (todo.count) {
    NSView* v = todo.lastObject;
    [todo removeLastObject];
    if ([v.identifier isEqualToString:identifier]) return v;
    [todo addObjectsFromArray:v.subviews];
  }
  return nil;
}

@interface MacAndreasPageSearch : NSObject
@property(strong) NSSearchField* field;
@property(strong) NSPopUpButton* filter, *sort;
@property(strong) NSStackView* page;
@property(strong) NSTextField* head;
@property(copy) NSArray<NSString*>* found;
@property NSInteger filterKind;
@property NSInteger sortKind;
@property(strong) NSMapTable<NSView*, NSArray*>* rowWords;
@property(strong) NSHashTable<NSView*>* hid;
@property(strong) NSMapTable<NSView*, NSNumber*>* placed;
@property NSInteger places;
@property BOOL moved;
@end

@implementation MacAndreasPageSearch
+ (instancetype)over:(NSStackView*)page
         placeholder:(NSString*)placeholder
               found:(NSArray<NSString*>*)found
             filters:(NSArray<NSArray*>*)filters
               sorts:(NSArray<NSArray*>*)sorts
                rows:(NSMapTable*)rows {
  MacAndreasPageSearch* s = [self new];
  s.page = page;
  s.found = found;
  s.rowWords = rows;
  s.hid = [NSHashTable weakObjectsHashTable];
  s.placed = [NSMapTable weakToStrongObjectsMapTable];
  s.field = [NSSearchField new];
  s.field.placeholderString = placeholder;
  s.field.target = s;
  s.field.action = @selector(searched:);
  NSArray* boxes = [s boxes];
  NSMutableArray<NSArray*>* offered = [NSMutableArray new];
  for (NSArray* f in filters) {
    if (f.count) {
      const NSInteger tag = [f[1] integerValue];
      BOOL any = tag < 5;
      for (NSDictionary* b in boxes) any = any || [b[tag == 5 ? @"menu" : @"slider"] boolValue];
      if (any) [offered addObject:f];
    } else if (offered.lastObject.count) {
      [offered addObject:f];
    }
  }
  if (offered.count && !offered.lastObject.count) [offered removeLastObject];
  s.filter = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
  [s.filter addItemWithTitle:@"Filter"];
  AddMenuItems(s.filter, offered, s, @selector(filterChosen:));
  s.sort = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
  [s.sort addItemWithTitle:@"Sort"];
  AddMenuItems(s.sort, sorts, s, @selector(sortChosen:));
  [s showMenus];
  s.head = [NSTextField labelWithString:@""];
  s.head.font = [NSFont systemFontOfSize:15 weight:NSFontWeightBold];
  s.head.hidden = YES;
  [page insertArrangedSubview:s.head atIndex:0];
  [page setCustomSpacing:16 afterView:s.head];
  return s;
}

- (void)searched:(id)sender {
  [self show];
}
- (void)filterChosen:(NSMenuItem*)item {
  self.filterKind = item.tag == self.filterKind ? 0 : item.tag;
  [self showMenus];
  [self show];
}
- (void)sortChosen:(NSMenuItem*)item {
  self.sortKind = item.tag;
  [self showMenus];
  [self show];
}
- (void)clear {
  self.field.stringValue = @"";
  self.filterKind = self.sortKind = 0;
  [self showMenus];
  [self show];
}
- (void)showMenus {
  for (NSMenuItem* item in self.filter.itemArray)
    if (item != self.filter.itemArray.firstObject && !item.isSeparatorItem)
      item.state = item.tag == self.filterKind ? NSControlStateValueOn : NSControlStateValueOff;
  ShowFilterSign(self.filter, self.filterKind != 0);
  ShowSortChoice(self.sort, self.sortKind);
}

- (NSMutableDictionary*)read:(NSView*)top {
  NSString *title = nil, *author = @"";
  NSMutableArray<NSString*>* words = [NSMutableArray new];
  MacAndreasToggle* toggle = nil;
  BOOL menu = NO, slider = NO;
  NSMutableArray<NSView*>* todo = [NSMutableArray arrayWithObject:top];
  while (todo.count) {
    NSView* v = todo.lastObject;
    [todo removeLastObject];
    if (NSArray* row = [self.rowWords objectForKey:v]) {
      if (!title) {
        title = Tr(row[0]);
        author = row[1];
      }
      [words addObjectsFromArray:row];
    }
    if ([v isKindOfClass:MacAndreasToggle.class]) {
      if (!toggle) toggle = (MacAndreasToggle*)v;
    } else if ([v isKindOfClass:NSPopUpButton.class]) {
      menu = YES;
      if (NSString* t = ((NSPopUpButton*)v).titleOfSelectedItem) [words addObject:t];
    } else if ([v isKindOfClass:NSSlider.class]) {
      slider = YES;
    } else if ([v isKindOfClass:NSTextField.class] && !((NSTextField*)v).editable) {
      [words addObject:((NSTextField*)v).stringValue];
    }
    for (NSView* w in v.subviews.reverseObjectEnumerator) [todo addObject:w];
  }
  return [@{
    @"title" : title ?: @"",
    @"author" : author,
    @"sites" : [words componentsJoinedByString:@" "],
    @"toggle" : toggle ?: (id)NSNull.null,
    @"menu" : @(menu),
    @"slider" : @(slider),
  } mutableCopy];
}

- (NSArray<NSMutableDictionary*>*)boxes {
  NSMutableArray* out = [NSMutableArray new];
  for (NSView* s in self.page.arrangedSubviews) {
    if (![s.identifier isEqualToString:@"section"]) continue;
    NSStackView* section = (NSStackView*)s;
    NSView* head = section.arrangedSubviews.firstObject;
    NSStackView* list = (NSStackView*)section.arrangedSubviews.lastObject;
    if (head == list || ![list isKindOfClass:NSStackView.class]) continue;
    NSString* named = ((NSTextField*)ViewNamed(head, @"card.title")).stringValue ?: @"";
    id headToggle = [self read:head][@"toggle"];
    for (NSView* box in list.arrangedSubviews)
      if (![self.placed objectForKey:box]) [self.placed setObject:@(self.places++) forKey:box];
    for (NSView* box in list.arrangedSubviews) {
      NSMutableDictionary* b = [self read:box];
      b[@"sites"] = [NSString stringWithFormat:@"%@ %@", b[@"sites"], named];
      if (b[@"toggle"] == NSNull.null) b[@"toggle"] = headToggle;
      b[@"box"] = box;
      b[@"list"] = list;
      b[@"section"] = section;
      b[@"order"] = [self.placed objectForKey:box];
      b[@"score"] = @0;
      [out addObject:b];
    }
  }
  return out;
}

- (BOOL)passes:(NSDictionary*)b {
  MacAndreasToggle* t = [b[@"toggle"] isKindOfClass:MacAndreasToggle.class] ? b[@"toggle"] : nil;
  NSString* author = b[@"author"];
  const BOOL own = [author hasPrefix:@"MacAndreas"];
  switch (self.filterKind) {
    case 1: return t && t.state == NSControlStateValueOn;
    case 2: return t && t.state != NSControlStateValueOn;
    case 3: return own;
    case 4: return author.length && !own;
    case 5: return [b[@"menu"] boolValue];
    case 6: return [b[@"slider"] boolValue];
  }
  return YES;
}

- (void)arrange:(NSArray<NSDictionary*>*)boxes {
  const NSInteger k = self.sortKind;
  NSMapTable<NSStackView*, NSMutableArray*>* lists = [NSMapTable strongToStrongObjectsMapTable];
  for (NSDictionary* b in boxes) {
    NSMutableArray* l = [lists objectForKey:b[@"list"]];
    if (!l) [lists setObject:(l = [NSMutableArray new]) forKey:b[@"list"]];
    [l addObject:b];
  }
  for (NSStackView* list in lists) {
    NSMutableArray* l = [lists objectForKey:list];
    [l sortUsingComparator:^NSComparisonResult(NSDictionary* x, NSDictionary* y) {
      const double sx = [x[@"score"] doubleValue], sy = [y[@"score"] doubleValue];
      NSComparisonResult r = NSOrderedSame;
      if ((sx > 0) != (sy > 0)) r = sx > 0 ? NSOrderedAscending : NSOrderedDescending;
      else if (sx > 0 && k == 0) r = [@(sy) compare:@(sx)];
      else if (sx > 0 && k <= 2) r = NameOrder(x[@"title"], y[@"title"], int(k - 1));
      else if (sx > 0) r = NameOrder(x[@"author"], y[@"author"], int(k - 3));
      return r != NSOrderedSame ? r : [x[@"order"] compare:y[@"order"]];
    }];
    for (NSUInteger i = 0; i < l.count; i++) {
      NSView* v = l[i][@"box"];
      if (i < list.arrangedSubviews.count && list.arrangedSubviews[i] == v) continue;
      [list removeArrangedSubview:v];
      [list insertArrangedSubview:v atIndex:i];
    }
  }
}

- (void)show {
  NSString* q = [self.field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  const BOOL active = q.length || self.filterKind || self.sortKind;
  self.head.hidden = !active;
  if (!active && !self.hid.count && !self.moved) return;
  for (NSView* v in self.hid) v.hidden = NO;
  [self.hid removeAllObjects];
  NSArray<NSMutableDictionary*>* boxes = [self boxes];
  if (self.moved) {
    [self arrange:boxes];
    self.moved = NO;
  }
  if (!active) return;
  NSHashTable* sections = [NSHashTable weakObjectsHashTable];
  NSUInteger n = 0;
  for (NSMutableDictionary* b in boxes) {
    NSView* box = b[@"box"];
    if (box.hidden) continue;
    const double score = q.length ? ModMatch(b, q) : 1;
    if (score > 0 && [self passes:b]) {
      b[@"score"] = @(score);
      [sections addObject:b[@"section"]];
      n++;
    } else {
      box.hidden = YES;
      [self.hid addObject:box];
    }
  }
  for (NSView* s in self.page.arrangedSubviews)
    if ([s.identifier isEqualToString:@"section"] && !s.hidden && ![sections containsObject:s]) {
      s.hidden = YES;
      [self.hid addObject:s];
    }
  if (q.length || self.sortKind) {
    [self arrange:boxes];
    self.moved = YES;
  }
  self.head.stringValue = n == 0 ? self.found[0] : n == 1 ? self.found[1]
                                                          : [NSString stringWithFormat:self.found[2], (unsigned long)n];
}
@end

namespace sampquery {
bool Ask(NSString* host, uint16_t port, char op, int timeout_ms, std::string* out, double* ms) {
  addrinfo hints{};
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_DGRAM;
  addrinfo* res = nullptr;
  if (!host.length || getaddrinfo(host.UTF8String, nullptr, &hints, &res) != 0 || !res) return false;
  sockaddr_in sa = *reinterpret_cast<sockaddr_in*>(res->ai_addr);
  freeaddrinfo(res);
  sa.sin_port = htons(port);
  const int s = socket(AF_INET, SOCK_DGRAM, 0);
  if (s < 0) return false;
  bool ok = false;
  if (connect(s, reinterpret_cast<sockaddr*>(&sa), sizeof sa) == 0) {
    timeval tv{timeout_ms / 1000, (timeout_ms % 1000) * 1000};
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    uint8_t q[11] = {'S', 'A', 'M', 'P'};
    std::memcpy(q + 4, &sa.sin_addr, 4);
    q[8] = uint8_t(port & 0xFF), q[9] = uint8_t(port >> 8), q[10] = uint8_t(op);
    const auto t0 = std::chrono::steady_clock::now();
    if (send(s, q, sizeof q, 0) == ssize_t(sizeof q)) {
      std::vector<uint8_t> buf(65536);
      for (int tries = 0; tries < 4 && !ok; tries++) {
        const ssize_t got = recv(s, buf.data(), buf.size(), 0);
        if (got < 0) break;
        if (got >= 11 && !std::memcmp(buf.data(), "SAMP", 4) && buf[10] == uint8_t(op)) {
          ok = true;
          if (ms) *ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
          if (out) out->assign(reinterpret_cast<const char*>(buf.data()) + 11, size_t(got) - 11);
        }
      }
    }
  }
  close(s);
  return ok;
}
struct Reader {
  const std::string& d;
  size_t at = 0;
  bool ok = true;
  uint32_t Int(size_t bytes) {
    if (at + bytes > d.size()) return ok = false, 0;
    uint32_t v = 0;
    for (size_t i = 0; i < bytes; i++) v |= uint32_t(uint8_t(d[at + i])) << (8 * i);
    at += bytes;
    return v;
  }
  std::string Bytes(size_t n) {
    if (at + n > d.size()) return ok = false, std::string();
    std::string s = d.substr(at, n);
    at += n;
    return s;
  }
};
NSString* Text(const std::string& b, NSString* language) {
  if (NSString* s = [[NSString alloc] initWithBytes:b.data() length:b.size() encoding:NSUTF8StringEncoding]) return s;
  NSString* la = language.lowercaseString ?: @"";
  BOOL cyrillic = NO;
  for (NSString* k in @[ @"ru", @"рус", @"ua", @"укр", @"bg", @"by" ]) cyrillic = cyrillic || [la containsString:k];
  return [[NSString alloc] initWithBytes:b.data()
                                  length:b.size()
                                encoding:cyrillic ? NSWindowsCP1251StringEncoding : NSWindowsCP1252StringEncoding]
             ?: @"";
}
NSString* Unmangled(NSString* s) {
  if (s.length < 3) return s;
  NSUInteger accented = 0, letters = 0;
  for (NSUInteger i = 0; i < s.length; i++) {
    const unichar c = [s characterAtIndex:i];
    if (c > 0xFF && c != 0x2026 && c != 0x2122 && c != 0x2014 && c != 0x2013) return s;
    if (c >= 0xC0) accented++, letters++;
    else if ((c | 0x20) >= 'a' && (c | 0x20) <= 'z') letters++;
  }
  if (accented < 3 || accented * 5 < letters * 2) return s;
  NSData* bytes = [s dataUsingEncoding:NSWindowsCP1252StringEncoding allowLossyConversion:NO];
  NSString* cyr = bytes ? [[NSString alloc] initWithData:bytes encoding:NSWindowsCP1251StringEncoding] : nil;
  return cyr ?: s;
}
}

@interface MacAndreasServer : NSObject
@property(copy) NSString* host;
@property uint16_t port;
@property(copy) NSString* name;
@property(copy) NSString* mode;
@property(copy) NSString* language;
@property(copy) NSString* version;
@property(copy) NSString* discord;
@property BOOL locked, omp, partner;
@property NSInteger players, maxPlayers;
@property NSInteger ping;
@property(copy) NSDictionary<NSString*, NSString*>* rules;
@property(copy) NSArray<NSArray*>* people;
@property NSTimeInterval askedAt;
@property(readonly) NSString* address;
@end
@implementation MacAndreasServer
- (instancetype)init {
  if ((self = [super init])) self.ping = -1;
  return self;
}
- (NSString*)address {
  return [NSString stringWithFormat:@"%@:%u", self.host, self.port];
}
+ (instancetype)serverAt:(NSString*)text {
  NSString* t = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  for (NSString* scheme in @[ @"samp://", @"omp://" ])
    if ([t.lowercaseString hasPrefix:scheme]) t = [t substringFromIndex:scheme.length];
  while ([t hasSuffix:@"/"]) t = [t substringToIndex:t.length - 1];
  NSArray* parts = [t componentsSeparatedByString:@":"];
  if (parts.count < 1 || parts.count > 2 || ![parts[0] length]) return nil;
  NSString* host = parts[0];
  if ([host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" /\\@"]].location != NSNotFound)
    return nil;
  NSInteger port = parts.count == 2 ? [parts[1] integerValue] : 7777;
  if (port <= 0 || port > 65535) return nil;
  MacAndreasServer* s = [self new];
  s.host = host;
  s.port = uint16_t(port);
  return s;
}
@end

@interface MacAndreasServers : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate,
                                         NSTextFieldDelegate, NSMenuDelegate>
@property(strong) NSMutableArray<MacAndreasServer*>* internet;
@property(strong) NSMutableArray<MacAndreasServer*>* favourites;
@property(strong) NSArray<MacAndreasServer*>* shown;
@property NSInteger list;
@property BOOL ompOnly, notEmpty, noPassword;
@property(copy) NSString* language;
@property BOOL loading, loaded;
@property(copy) NSString* loadError;
@property(strong) MacAndreasServer* selected;
@property(atomic) NSInteger generation;
@property(strong) NSTimer* poll;
@property NSInteger pollTicks;
@property BOOL polling, visible, reloadPending;
@property(strong) MacAndreasTabBar* lists;
@property(strong) NSSearchField* search;
@property(strong) MacAndreasButton* filterButton;
@property(strong) NSTableView* table;
@property(strong) NSTextField* status;
@property(strong) NSTextField* nickname;
@property(strong) NSTextField* sideName;
@property(strong) NSTextField* sideAddress;
@property(strong) NSTextField* sideFacts;
@property(strong) NSTextField* sideNone;
@property(strong) NSTextField* peopleHead;
@property(strong) NSStackView* sideLinks;
@property(strong) NSTableView* people;
@property(strong) NSView* sideBody;
@property(strong) MacAndreasButton* favButton;
@property(strong) MacAndreasButton* joinButton;
- (NSView*)makePage;
- (void)tabShown:(BOOL)visible;
@end

@implementation MacAndreasServers
static NSString* const kFavouritesKey = @"MPFavourites", *const kNicknameKey = @"MPNickname", *const kListKey = @"MPList";

- (instancetype)init {
  if (!(self = [super init])) return nil;
  self.internet = [NSMutableArray new];
  self.favourites = [NSMutableArray new];
  for (NSDictionary* f in [NSUserDefaults.standardUserDefaults arrayForKey:kFavouritesKey]) {
    if (![f isKindOfClass:NSDictionary.class]) continue;
    MacAndreasServer* s = [MacAndreasServer serverAt:f[@"address"] ?: @""];
    if (!s) continue;
    s.name = f[@"name"];
    [self.favourites addObject:s];
  }
  self.list = std::clamp<NSInteger>([NSUserDefaults.standardUserDefaults integerForKey:kListKey], 0, 2);
  return self;
}

- (void)saveFavourites {
  NSMutableArray* out = [NSMutableArray new];
  for (MacAndreasServer* s in self.favourites)
    [out addObject:s.name.length ? @{@"address" : s.address, @"name" : s.name} : @{@"address" : s.address}];
  [NSUserDefaults.standardUserDefaults setObject:out forKey:kFavouritesKey];
}
- (MacAndreasServer*)favouriteAt:(NSString*)address {
  for (MacAndreasServer* s in self.favourites)
    if ([s.address caseInsensitiveCompare:address] == NSOrderedSame) return s;
  return nil;
}

static NSTextField* MpLabel(NSString* text, CGFloat size, NSFontWeight weight, NSColor* color) {
  NSTextField* l = [NSTextField wrappingLabelWithString:text];
  l.font = [NSFont systemFontOfSize:size weight:weight];
  l.textColor = color;
  l.selectable = NO;
  return l;
}
static NSTableColumn* MpColumn(NSString* ident, NSString* title, CGFloat width, CGFloat min, BOOL sorts) {
  NSTableColumn* c = [[NSTableColumn alloc] initWithIdentifier:ident];
  c.title = Tr(title);
  c.width = width;
  c.minWidth = min;
  if (sorts) c.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:ident ascending:![ident isEqual:@"players"]];
  return c;
}

- (NSView*)makePage {
  NSView* page = [NSView new];
  self.lists = [[MacAndreasTabBar alloc] initWithLabels:@[ @"Favourites", @"Internet", @"Partners" ] target:self
                                                 action:@selector(listChanged:)];
  self.lists.selectedSegment = self.list;
  for (NSButton* b in self.lists.segments) b.refusesFirstResponder = YES;
  NSTextField* nickLabel = MpLabel(@"Nickname", NSFont.systemFontSize, NSFontWeightRegular, NSColor.secondaryLabelColor);
  self.nickname = [NSTextField textFieldWithString:[NSUserDefaults.standardUserDefaults stringForKey:kNicknameKey] ?: @""];
  self.nickname.placeholderString = @"Your name in the game";
  self.nickname.delegate = self;
  self.nickname.toolTip = @"3 to 24 letters, digits, _, [ or ]";
  [self.nickname.widthAnchor constraintEqualToConstant:180].active = YES;
  [self showNicknameValid];
  NSView* gap = [NSView new];
  [gap setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* top = [NSStackView stackViewWithViews:@[ self.lists, gap, nickLabel, self.nickname ]];
  top.spacing = 8;
  self.search = [NSSearchField new];
  self.search.placeholderString = @"Search servers or modes";
  self.search.sendsSearchStringImmediately = YES;
  self.search.target = self;
  self.search.action = @selector(searchChanged:);
  [self.search setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.filterButton = [MacAndreasButton buttonWithTitle:@"Filter" symbol:@"line.3.horizontal.decrease.circle" large:NO
                                                 target:self action:@selector(showFilters:)];
  MacAndreasButton* add = [MacAndreasButton buttonWithTitle:@"Add Server" symbol:@"plus" large:NO target:self
                                                     action:@selector(addServer:)];
  MacAndreasButton* again = [MacAndreasButton buttonWithTitle:@"Refresh" symbol:@"arrow.clockwise" large:NO target:self
                                                       action:@selector(refresh:)];
  for (MacAndreasButton* b in @[ self.filterButton, add, again ]) b.refusesFirstResponder = YES;
  NSStackView* bar = [NSStackView stackViewWithViews:@[ self.search, self.filterButton, add, again ]];
  bar.spacing = 8;
  [self showFilterCount];

  self.table = [NSTableView new];
  self.table.style = NSTableViewStyleFullWidth;
  self.table.usesAlternatingRowBackgroundColors = YES;
  self.table.allowsMultipleSelection = NO;
  self.table.allowsEmptySelection = YES;
  self.table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  self.table.rowHeight = 22;
  self.table.intercellSpacing = NSMakeSize(8, 2);
  NSTableColumn* lock = MpColumn(@"lock", @"", 16, 16, NO);
  lock.headerToolTip = @"With a password";
  lock.resizingMask = NSTableColumnNoResizing;
  [self.table addTableColumn:lock];
  NSTableColumn* name = MpColumn(@"name", @"Name", 320, 160, YES);
  name.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
  [self.table addTableColumn:name];
  for (NSTableColumn* c in @[ MpColumn(@"players", @"Players", 76, 60, YES), MpColumn(@"ping", @"Ping", 62, 50, YES),
                              MpColumn(@"mode", @"Mode", 170, 80, YES), MpColumn(@"language", @"Language", 110, 70, YES) ]) {
    c.resizingMask = NSTableColumnUserResizingMask;
    [self.table addTableColumn:c];
  }
  self.table.dataSource = self;
  self.table.delegate = self;
  self.table.menu = [NSMenu new];
  self.table.menu.delegate = self;
  NSScrollView* listScroll = [NSScrollView new];
  listScroll.documentView = self.table;
  listScroll.hasVerticalScroller = YES;
  listScroll.borderType = NSNoBorder;
  listScroll.drawsBackground = NO;
  self.table.backgroundColor = NSColor.clearColor;
  MacAndreasCard* listCard = [MacAndreasCard new];
  listCard.radius = 10;
  listScroll.translatesAutoresizingMaskIntoConstraints = NO;
  [listCard addSubview:listScroll];
  [NSLayoutConstraint activateConstraints:@[
    [listScroll.leadingAnchor constraintEqualToAnchor:listCard.leadingAnchor constant:1],
    [listScroll.trailingAnchor constraintEqualToAnchor:listCard.trailingAnchor constant:-1],
    [listScroll.topAnchor constraintEqualToAnchor:listCard.topAnchor constant:4],
    [listScroll.bottomAnchor constraintEqualToAnchor:listCard.bottomAnchor constant:-4],
  ]];
  [listCard setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

  MacAndreasCard* side = [self makeSide];
  NSStackView* body = [NSStackView stackViewWithViews:@[ listCard, side ]];
  body.spacing = 12;
  body.alignment = NSLayoutAttributeTop;
  body.distribution = NSStackViewDistributionFill;
  [side.widthAnchor constraintEqualToConstant:290].active = YES;
  [listCard.heightAnchor constraintEqualToAnchor:body.heightAnchor].active = YES;
  [side.heightAnchor constraintEqualToAnchor:body.heightAnchor].active = YES;

  self.status = MpLabel(@"", NSFont.smallSystemFontSize, NSFontWeightRegular, NSColor.secondaryLabelColor);
  for (NSView* v in @[ top, bar, body, self.status ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [page addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
      [v.leadingAnchor constraintEqualToAnchor:page.leadingAnchor],
      [v.trailingAnchor constraintEqualToAnchor:page.trailingAnchor constant:-10],
    ]];
  }
  [NSLayoutConstraint activateConstraints:@[
    [top.topAnchor constraintEqualToAnchor:page.topAnchor constant:2],
    [bar.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:12],
    [body.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:12],
    [self.status.topAnchor constraintEqualToAnchor:body.bottomAnchor constant:8],
    [self.status.bottomAnchor constraintEqualToAnchor:page.bottomAnchor constant:-6],
  ]];
  [self arrange];
  [self showSelected];
  return page;
}

- (MacAndreasCard*)makeSide {
  MacAndreasCard* side = [MacAndreasCard new];
  side.radius = 10;
  self.sideNone = MpLabel(@"Pick a server to see who is on it.", NSFont.systemFontSize, NSFontWeightRegular,
                          NSColor.secondaryLabelColor);
  self.sideName = MpLabel(@"", 14, NSFontWeightSemibold, NSColor.labelColor);
  self.sideName.maximumNumberOfLines = 3;
  self.sideAddress = MpLabel(@"", NSFont.systemFontSize, NSFontWeightRegular, NSColor.secondaryLabelColor);
  self.sideAddress.selectable = YES;
  NSButton* copy = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"doc.on.doc"
                                                       accessibilityDescription:@"Copy the address"]
                                      target:self action:@selector(copyAddress:)];
  copy.bordered = NO;
  copy.refusesFirstResponder = YES;
  copy.contentTintColor = NSColor.secondaryLabelColor;
  copy.toolTip = @"Copy the address";
  NSStackView* address = [NSStackView stackViewWithViews:@[ self.sideAddress, copy ]];
  address.spacing = 4;
  self.sideFacts = MpLabel(@"", NSFont.smallSystemFontSize + 1, NSFontWeightRegular, NSColor.secondaryLabelColor);
  self.sideLinks = [NSStackView new];
  self.sideLinks.spacing = 10;
  NSTextField* peopleHead = MpLabel(@"Players", NSFont.systemFontSize, NSFontWeightSemibold, NSColor.labelColor);
  self.peopleHead = peopleHead;
  self.people = [NSTableView new];
  self.people.style = NSTableViewStylePlain;
  self.people.headerView = nil;
  self.people.rowHeight = 18;
  self.people.backgroundColor = NSColor.clearColor;
  self.people.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  NSTableColumn* who = MpColumn(@"who", @"Name", 190, 80, NO);
  NSTableColumn* score = MpColumn(@"score", @"Score", 60, 40, NO);
  [self.people addTableColumn:who];
  [self.people addTableColumn:score];
  self.people.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
  self.people.dataSource = self;
  self.people.delegate = self;
  NSScrollView* peopleScroll = [NSScrollView new];
  peopleScroll.documentView = self.people;
  peopleScroll.hasVerticalScroller = YES;
  peopleScroll.drawsBackground = NO;
  peopleScroll.borderType = NSNoBorder;
  [peopleScroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
  [peopleScroll.heightAnchor constraintGreaterThanOrEqualToConstant:60].active = YES;
  self.favButton = [MacAndreasButton buttonWithTitle:@"Add to Favourites" symbol:@"star" large:NO target:self
                                              action:@selector(toggleFavourite:)];
  self.joinButton = [MacAndreasButton buttonWithTitle:@"Join" symbol:@"play.fill" large:NO target:self
                                               action:@selector(join:)];
  self.joinButton.fill = ButtonBlueColor();
  self.joinButton.enabled = NO;
  self.joinButton.toolTip = @"Joining comes with MacAndreas's multiplayer, still being built.";
  for (MacAndreasButton* b in @[ self.favButton, self.joinButton ]) b.refusesFirstResponder = YES;
  NSTextField* soon = MpLabel(@"Joining comes with MacAndreas's multiplayer, still being built.",
                              NSFont.smallSystemFontSize, NSFontWeightRegular, NSColor.tertiaryLabelColor);
  NSStackView* buttons = [NSStackView stackViewWithViews:@[ self.favButton, self.joinButton ]];
  buttons.spacing = 8;
  NSStackView* body = [NSStackView stackViewWithViews:@[ self.sideName, address, self.sideFacts, self.sideLinks,
                                                         peopleHead, peopleScroll, buttons, soon ]];
  body.orientation = NSUserInterfaceLayoutOrientationVertical;
  body.alignment = NSLayoutAttributeLeading;
  body.spacing = 8;
  [body setCustomSpacing:2 afterView:self.sideName];
  [body setCustomSpacing:14 afterView:self.sideLinks];
  [body setCustomSpacing:14 afterView:peopleScroll];
  self.sideBody = body;
  for (NSView* v in @[ self.sideNone, body ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [side addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
      [v.leadingAnchor constraintEqualToAnchor:side.leadingAnchor constant:14],
      [v.trailingAnchor constraintEqualToAnchor:side.trailingAnchor constant:-14],
      [v.topAnchor constraintEqualToAnchor:side.topAnchor constant:14],
    ]];
  }
  [body.bottomAnchor constraintEqualToAnchor:side.bottomAnchor constant:-14].active = YES;
  for (NSView* v in @[ self.sideName, self.sideFacts, peopleScroll, soon ])
    [v.widthAnchor constraintEqualToAnchor:body.widthAnchor].active = YES;
  return side;
}

- (void)tabShown:(BOOL)visible {
  self.visible = visible;
  if (visible && !self.loaded && !self.loading) [self load];
  if (visible) [self askAll:self.shown];
  if (visible && !self.poll) {
    self.poll = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    self.poll.tolerance = 0.2;
  } else if (!visible) {
    [self.poll invalidate];
    self.poll = nil;
  }
}

- (void)listChanged:(MacAndreasTabBar*)sender {
  self.list = sender.selectedSegment;
  [NSUserDefaults.standardUserDefaults setInteger:self.list forKey:kListKey];
  [self arrange];
}
- (void)searchChanged:(id)sender {
  [self arrange];
}
- (void)controlTextDidChange:(NSNotification*)n {
  if (n.object == self.nickname) {
    [NSUserDefaults.standardUserDefaults setObject:self.nickname.stringValue forKey:kNicknameKey];
    [self showNicknameValid];
  }
}
- (void)showNicknameValid {
  NSString* n = self.nickname.stringValue;
  NSRegularExpression* ok = [NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9_\\[\\]]{3,24}$" options:0 error:nil];
  const BOOL good = !n.length || [ok numberOfMatchesInString:n options:0 range:NSMakeRange(0, n.length)] == 1;
  self.nickname.textColor = good ? NSColor.labelColor : NSColor.systemRedColor;
}

- (void)arrange {
  NSArray<MacAndreasServer*>* base = self.list == 0 ? self.favourites : self.internet;
  NSString* q = [self.search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  NSMutableArray<MacAndreasServer*>* out = [NSMutableArray new];
  for (MacAndreasServer* s in base) {
    if (self.list == 2 && !s.partner) continue;
    if (self.ompOnly && !s.omp) continue;
    if (self.notEmpty && s.players <= 0) continue;
    if (self.noPassword && s.locked) continue;
    if (self.language.length && [s.language rangeOfString:self.language options:NSCaseInsensitiveSearch].location == NSNotFound)
      continue;
    if (q.length && [s.name rangeOfString:q options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location ==
                        NSNotFound &&
        [s.mode rangeOfString:q options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location == NSNotFound &&
        [s.address rangeOfString:q options:NSCaseInsensitiveSearch].location == NSNotFound)
      continue;
    [out addObject:s];
  }
  NSSortDescriptor* by = self.table.sortDescriptors.firstObject;
  NSString* key = by.key;
  const BOOL up = by ? by.ascending : NO;
  if (!key && self.list != 0) key = @"players";
  if (key) {
    [out sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(MacAndreasServer* a, MacAndreasServer* b) {
      NSComparisonResult r = NSOrderedSame;
      if ([key isEqual:@"players"]) {
        r = a.players < b.players ? NSOrderedAscending : a.players > b.players ? NSOrderedDescending : NSOrderedSame;
      } else if ([key isEqual:@"ping"]) {
        const BOOL na = a.ping < 0, nb = b.ping < 0;
        if (na != nb) return na ? NSOrderedDescending : NSOrderedAscending;
        r = a.ping < b.ping ? NSOrderedAscending : a.ping > b.ping ? NSOrderedDescending : NSOrderedSame;
      } else {
        NSString* x = [key isEqual:@"mode"] ? a.mode : [key isEqual:@"language"] ? a.language : a.name;
        NSString* y = [key isEqual:@"mode"] ? b.mode : [key isEqual:@"language"] ? b.language : b.name;
        r = [x ?: @"" localizedCaseInsensitiveCompare:y ?: @""];
      }
      return up ? r : (NSComparisonResult)(-r);
    }];
  }
  self.shown = out;
  [self.table reloadData];
  const NSUInteger at = self.selected ? [out indexOfObjectIdenticalTo:self.selected] : NSNotFound;
  if (at != NSNotFound) [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:at] byExtendingSelection:NO];
  else [self.table deselectAll:nil];
  [self showStatus];
  if (self.visible) [self askAll:out];
}

- (void)showStatus {
  if (!self.status) return;
  NSInteger people = 0;
  for (MacAndreasServer* s in self.shown) people += std::max<NSInteger>(0, s.players);
  NSString* text;
  if (self.list != 0 && self.loading && !self.internet.count) {
    text = @"Getting the server list…";
  } else if (self.list != 0 && self.loading) {
    text = [NSString stringWithFormat:@"%@ servers (the last list), getting it again…",
                                      [NSNumberFormatter localizedStringFromNumber:@(self.shown.count)
                                                                       numberStyle:NSNumberFormatterDecimalStyle]];
  } else if (self.list != 0 && self.loadError && !self.internet.count) {
    text = [NSString stringWithFormat:@"Couldn't get the server list: %@", self.loadError];
  } else if (self.list == 0 && !self.favourites.count) {
    text = @"No favourites yet: add a server with Add Server, or from the Internet list.";
  } else {
    text = [NSString stringWithFormat:@"%@ servers, %@ players",
                                      [NSNumberFormatter localizedStringFromNumber:@(self.shown.count)
                                                                       numberStyle:NSNumberFormatterDecimalStyle],
                                      [NSNumberFormatter localizedStringFromNumber:@(people)
                                                                       numberStyle:NSNumberFormatterDecimalStyle]];
  }
  self.status.stringValue = text;
}

- (void)reloadSoon {
  if (self.reloadPending) return;
  self.reloadPending = YES;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    self.reloadPending = NO;
    NSIndexSet* rows = self.table.selectedRowIndexes;
    [self.table reloadData];
    [self.table selectRowIndexes:rows byExtendingSelection:NO];
    [self showStatus];
  });
}

static NSString* ServersCachePath() {
  NSString* dir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
      stringByAppendingPathComponent:@"MacAndreas"];
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  return [dir stringByAppendingPathComponent:@"servers.json"];
}

- (void)load {
  self.loading = YES;
  self.loadError = nil;
  if (!self.internet.count)
    if (NSData* old = [NSData dataWithContentsOfFile:ServersCachePath()])
      if (NSArray* items = [NSJSONSerialization JSONObjectWithData:old options:0 error:nil];
          [items isKindOfClass:NSArray.class])
        [self takeList:items];
  [self showStatus];
  [self fetch:@"https://api.open.mp/servers/full" else:@"https://api.open.mp/servers"];
}
- (void)fetch:(NSString*)url else:(NSString*)other {
  NSMutableURLRequest* r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
  r.timeoutInterval = 90;
  [[NSURLSession.sharedSession dataTaskWithRequest:r
                                 completionHandler:^(NSData* data, NSURLResponse* resp, NSError* error) {
    NSArray* items = nil;
    if (data && !error) items = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    const NSInteger code = [resp isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)resp).statusCode : 0;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (![items isKindOfClass:NSArray.class] && other) {
        [self fetch:other else:nil];
        return;
      }
      self.loading = NO;
      if (![items isKindOfClass:NSArray.class]) {
        self.loadError = error.localizedDescription ?: [NSString stringWithFormat:@"the list answered %ld", (long)code];
        [self arrange];
        return;
      }
      [data writeToFile:ServersCachePath() atomically:YES];
      [self takeList:items];
    });
  }] resume];
}

- (void)takeList:(NSArray*)items {
  NSMutableDictionary<NSString*, MacAndreasServer*>* had = [NSMutableDictionary new];
  for (MacAndreasServer* s in self.internet) had[s.address.lowercaseString] = s;
  NSMutableArray* list = [NSMutableArray new];
  auto str = ^NSString*(id v) { return [v isKindOfClass:NSString.class] ? v : nil; };
  for (NSDictionary* item in items) {
    if (![item isKindOfClass:NSDictionary.class]) continue;
    NSDictionary* core = [item[@"core"] isKindOfClass:NSDictionary.class] ? item[@"core"] : item;
    MacAndreasServer* s = [MacAndreasServer serverAt:str(core[@"ip"]) ?: @""];
    if (!s) continue;
    MacAndreasServer* old = had[s.address.lowercaseString] ?: [self favouriteAt:s.address];
    if (old) s = old;
    s.name = sampquery::Unmangled(str(core[@"hn"])) ?: s.name;
    s.mode = sampquery::Unmangled(str(core[@"gm"])) ?: s.mode;
    s.language = sampquery::Unmangled(str(core[@"la"])) ?: s.language;
    s.version = str(core[@"vn"]) ?: s.version;
    s.locked = [core[@"pa"] boolValue];
    s.omp = [core[@"omp"] boolValue];
    s.partner = [core[@"pr"] boolValue];
    if (s.ping < 0) s.players = [core[@"pc"] integerValue], s.maxPlayers = [core[@"pm"] integerValue];
    if ([item[@"ru"] isKindOfClass:NSDictionary.class]) s.rules = item[@"ru"];
    NSDictionary* extra = item[@"extra"];
    if ([extra isKindOfClass:NSDictionary.class]) s.discord = str(extra[@"discord"]);
    [list addObject:s];
  }
  NSMutableDictionary<NSString*, MacAndreasServer*>* byAddress = [NSMutableDictionary new];
  for (MacAndreasServer* s in list) byAddress[s.address.lowercaseString] = s;
  for (NSUInteger i = 0; i < self.favourites.count; i++)
    if (MacAndreasServer* s = byAddress[self.favourites[i].address.lowercaseString]) self.favourites[i] = s;
  [self.internet setArray:list];
  self.loaded = YES;
  [self arrange];
  if ([NSUserDefaults.standardUserDefaults boolForKey:@"MPSelectFirst"] && self.shown.count && !self.selected)
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
  [self showSelected];
}

- (void)refresh:(id)sender {
  for (MacAndreasServer* s in self.favourites) s.askedAt = 0;
  for (MacAndreasServer* s in self.internet) s.askedAt = 0;
  if (self.list != 0 || !self.loaded) [self load];
  [self arrange];
}

- (void)askAll:(NSArray<MacAndreasServer*>*)servers {
  const NSInteger gen = ++self.generation;
  const NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
  NSMutableArray<MacAndreasServer*>* todo = [NSMutableArray new];
  for (MacAndreasServer* s in servers) {
    if (now - s.askedAt <= 60) continue;
    [todo addObject:s];
    s.askedAt = now;
  }
  if (!todo.count) return;
  NSLock* lock = [NSLock new];
  for (int w = 0; w < 16; w++)
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      for (;;) {
        [lock lock];
        MacAndreasServer* s = todo.firstObject;
        if (s) [todo removeObjectAtIndex:0];
        [lock unlock];
        if (!s) return;
        if (gen != self.generation) {
          s.askedAt = 0;
          continue;
        }
        [self askInfo:s];
      }
    });
}

- (void)askInfo:(MacAndreasServer*)s {
  std::string d;
  double ms = 0;
  NSString* host = s.host, *la = s.language;
  const bool ok = sampquery::Ask(host, s.port, 'i', 1500, &d, &ms);
  sampquery::Reader r{d};
  const uint32_t locked = ok ? r.Int(1) : 0, players = ok ? r.Int(2) : 0, max = ok ? r.Int(2) : 0;
  NSString* name = ok ? sampquery::Text(r.Bytes(r.Int(4)), la) : nil;
  NSString* mode = ok ? sampquery::Text(r.Bytes(r.Int(4)), la) : nil;
  NSString* language = ok ? sampquery::Text(r.Bytes(r.Int(4)), la) : nil;
  const bool good = ok && r.ok;
  dispatch_async(dispatch_get_main_queue(), ^{
    s.ping = ok ? std::max<NSInteger>(1, NSInteger(std::lround(ms))) : -2;
    if (good) {
      s.locked = locked != 0, s.players = players, s.maxPlayers = max;
      if (!s.name.length && name.length) {
        s.name = name;
        if ([self.favourites indexOfObjectIdenticalTo:s] != NSNotFound) [self saveFavourites];
      }
      if (!s.mode.length) s.mode = mode;
      if (!s.language.length) s.language = language;
    }
    [self reloadSoon];
    if (s == self.selected) [self showSelected];
  });
}

- (void)tick:(NSTimer*)t {
  MacAndreasServer* s = self.selected;
  if (!s || self.polling || !self.table.window.isVisible) return;
  const BOOL full = self.pollTicks++ % 6 == 0;
  self.polling = YES;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    [self askInfo:s];
    NSArray* people = nil;
    NSDictionary* rules = nil;
    if (full) {
      std::string d;
      if (sampquery::Ask(s.host, s.port, 'c', 1500, &d, nullptr)) {
        sampquery::Reader r{d};
        NSMutableArray* list = [NSMutableArray new];
        const uint32_t n = std::min<uint32_t>(r.Int(2), 1000);
        for (uint32_t i = 0; i < n && r.ok; i++) {
          NSString* who = sampquery::Text(r.Bytes(r.Int(1)), s.language);
          const int32_t score = int32_t(r.Int(4));
          if (r.ok) [list addObject:@[ who, @(score) ]];
        }
        people = list;
      }
      if (sampquery::Ask(s.host, s.port, 'r', 1500, &d, nullptr)) {
        sampquery::Reader r{d};
        NSMutableDictionary* list = [NSMutableDictionary new];
        const uint32_t n = std::min<uint32_t>(r.Int(2), 64);
        for (uint32_t i = 0; i < n && r.ok; i++) {
          NSString* k = sampquery::Text(r.Bytes(r.Int(1)), s.language);
          NSString* v = sampquery::Text(r.Bytes(r.Int(1)), s.language);
          if (r.ok && k.length) list[k] = v;
        }
        rules = list;
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      self.polling = NO;
      if (full) {
        s.people = people ?: @[];
        if (rules.count) {
          s.rules = rules;
          NSString* v = rules[@"version"];
          if (rules[@"allowed_clients"] || [v containsString:@"omp "]) s.omp = YES;
          if (v.length) s.version = v;
        }
      }
      if (s == self.selected) [self showSelected];
    });
  });
}

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tv {
  if (tv == self.people) return (NSInteger)self.selected.people.count;
  return (NSInteger)self.shown.count;
}
- (NSView*)tableView:(NSTableView*)tv viewForTableColumn:(NSTableColumn*)col row:(NSInteger)row {
  NSString* ident = col.identifier;
  NSTableCellView* cell = [tv makeViewWithIdentifier:ident owner:self];
  if (!cell) {
    cell = [NSTableCellView new];
    cell.identifier = ident;
    if ([ident isEqual:@"lock"]) {
      NSImageView* iv = [NSImageView new];
      iv.translatesAutoresizingMaskIntoConstraints = NO;
      iv.contentTintColor = NSColor.secondaryLabelColor;
      [cell addSubview:iv];
      cell.imageView = iv;
      [NSLayoutConstraint activateConstraints:@[
        [iv.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor],
        [iv.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
      ]];
    } else {
      NSTextField* t = [NSTextField labelWithString:@""];
      t.translatesAutoresizingMaskIntoConstraints = NO;
      t.lineBreakMode = NSLineBreakByTruncatingTail;
      t.font = [ident isEqual:@"ping"] || [ident isEqual:@"players"] || [ident isEqual:@"score"]
                   ? [NSFont monospacedDigitSystemFontOfSize:NSFont.systemFontSize weight:NSFontWeightRegular]
                   : [NSFont systemFontOfSize:NSFont.systemFontSize];
      [t setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
      [cell addSubview:t];
      cell.textField = t;
      [NSLayoutConstraint activateConstraints:@[
        [t.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
        [t.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
        [t.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
      ]];
    }
  }
  if (tv == self.people) {
    NSArray* p = row < (NSInteger)self.selected.people.count ? self.selected.people[row] : nil;
    cell.textField.stringValue = [ident isEqual:@"who"] ? (p[0] ?: @"") : ([p[1] description] ?: @"");
    cell.textField.textColor = [ident isEqual:@"score"] ? NSColor.secondaryLabelColor : NSColor.labelColor;
    return cell;
  }
  MacAndreasServer* s = row < (NSInteger)self.shown.count ? self.shown[row] : nil;
  if ([ident isEqual:@"lock"]) {
    cell.imageView.image = s.locked ? [NSImage imageWithSystemSymbolName:@"lock.fill" accessibilityDescription:@"Password"]
                                    : nil;
  } else if ([ident isEqual:@"name"]) {
    cell.textField.stringValue = s.name.length ? s.name : s.address;
    cell.textField.textColor = s.ping == -2 ? NSColor.secondaryLabelColor : NSColor.labelColor;
    cell.textField.toolTip = s.name.length ? [NSString stringWithFormat:@"%@\n%@", s.name, s.address] : s.address;
  } else if ([ident isEqual:@"players"]) {
    cell.textField.stringValue = s.maxPlayers > 0 || s.players > 0
                                     ? [NSString stringWithFormat:@"%ld/%ld", (long)s.players, (long)s.maxPlayers]
                                     : @"";
  } else if ([ident isEqual:@"ping"]) {
    cell.textField.stringValue = s.ping == -1 ? @"…" : s.ping == -2 ? @"–" : [NSString stringWithFormat:@"%ld", (long)s.ping];
    cell.textField.toolTip = s.ping == -2 ? @"No answer" : nil;
  } else {
    cell.textField.stringValue = ([ident isEqual:@"mode"] ? s.mode : s.language) ?: @"";
  }
  return cell;
}
- (void)tableView:(NSTableView*)tv sortDescriptorsDidChange:(NSArray<NSSortDescriptor*>*)old {
  if (tv == self.table) [self arrange];
}
- (void)tableViewSelectionDidChange:(NSNotification*)n {
  if (n.object != self.table) return;
  const NSInteger row = self.table.selectedRow;
  MacAndreasServer* s = row >= 0 && row < (NSInteger)self.shown.count ? self.shown[row] : nil;
  if (s == self.selected) return;
  self.selected = s;
  self.pollTicks = 0;
  [self showSelected];
  if (s) [self tick:nil];
}
- (BOOL)tableView:(NSTableView*)tv shouldSelectRow:(NSInteger)row {
  return tv == self.table;
}

- (void)menuNeedsUpdate:(NSMenu*)menu {
  [menu removeAllItems];
  const NSInteger row = self.table.clickedRow;
  if (row < 0 || row >= (NSInteger)self.shown.count) return;
  MacAndreasServer* s = self.shown[row];
  const BOOL fav = [self.favourites indexOfObjectIdenticalTo:s] != NSNotFound;
  NSMenuItem* f = [menu addItemWithTitle:fav ? @"Remove from Favourites" : @"Add to Favourites"
                                  action:@selector(toggleFavouriteFromMenu:) keyEquivalent:@""];
  f.target = self;
  f.representedObject = s;
  NSMenuItem* c = [menu addItemWithTitle:@"Copy Address" action:@selector(copyAddressFromMenu:) keyEquivalent:@""];
  c.target = self;
  c.representedObject = s;
}

- (void)showSelected {
  if (!self.sideBody) return;
  MacAndreasServer* s = self.selected;
  self.sideBody.hidden = !s;
  self.sideNone.hidden = s != nil;
  if (!s) return;
  self.sideName.stringValue = s.name.length ? s.name : s.address;
  self.sideAddress.stringValue = s.address;
  NSMutableArray* facts = [NSMutableArray new];
  if (s.maxPlayers > 0)
    [facts addObject:[NSString stringWithFormat:@"%ld of %ld players", (long)s.players, (long)s.maxPlayers]];
  if (s.ping >= 0) [facts addObject:[NSString stringWithFormat:@"Ping %ld ms", (long)s.ping]];
  else if (s.ping == -2) [facts addObject:@"No answer"];
  if (s.mode.length) [facts addObject:[NSString stringWithFormat:@"Mode: %@", s.mode]];
  if (s.language.length) [facts addObject:[NSString stringWithFormat:@"Language: %@", s.language]];
  if (s.version.length) [facts addObject:[NSString stringWithFormat:@"Version: %@", s.version]];
  if (NSString* map = s.rules[@"mapname"]; map.length) [facts addObject:[NSString stringWithFormat:@"Map: %@", map]];
  if (s.locked) [facts addObject:@"With a password"];
  if (s.partner) [facts addObject:@"An open.mp partner"];
  self.sideFacts.stringValue = [facts componentsJoinedByString:@"\n"];
  for (NSView* v in self.sideLinks.arrangedSubviews) [v removeFromSuperview];
  NSString* web = s.rules[@"weburl"];
  if (web.length && ![web.lowercaseString isEqual:@"open.mp"]) {
    NSButton* b = LinkButton(@"Website ↗", self, @selector(openLink:));
    b.identifier = [web hasPrefix:@"http"] ? web : [@"https://" stringByAppendingString:web];
    b.toolTip = web;
    [self.sideLinks addArrangedSubview:b];
  }
  if (s.discord.length) {
    NSButton* b = LinkButton(@"Discord ↗", self, @selector(openLink:));
    b.identifier = s.discord;
    b.toolTip = s.discord;
    [self.sideLinks addArrangedSubview:b];
  }
  self.sideLinks.hidden = !self.sideLinks.arrangedSubviews.count;
  [self.people reloadData];
  const BOOL fav = [self.favourites indexOfObjectIdenticalTo:s] != NSNotFound;
  self.favButton.title = fav ? @"Remove from Favourites" : @"Add to Favourites";
  self.favButton.symbolName = fav ? @"star.fill" : @"star";
  self.peopleHead.stringValue = s.people && !s.people.count && s.players > 100 ? @"Players: over 100, not listed by the server"
                                : s.people && !s.people.count                ? @"Players: no one on"
                                                                             : @"Players";
}

- (void)toggleFavourite:(id)sender {
  if (self.selected) [self toggle:self.selected];
}
- (void)toggleFavouriteFromMenu:(NSMenuItem*)item {
  [self toggle:item.representedObject];
}
- (void)toggle:(MacAndreasServer*)s {
  const NSUInteger at = [self.favourites indexOfObjectIdenticalTo:s];
  if (at != NSNotFound) [self.favourites removeObjectAtIndex:at];
  else [self.favourites addObject:s];
  [self saveFavourites];
  if (self.list == 0) [self arrange];
  [self showSelected];
}
- (void)copyAddress:(id)sender {
  if (self.selected) [self copyServer:self.selected];
}
- (void)copyAddressFromMenu:(NSMenuItem*)item {
  [self copyServer:item.representedObject];
}
- (void)copyServer:(MacAndreasServer*)s {
  [NSPasteboard.generalPasteboard clearContents];
  [NSPasteboard.generalPasteboard setString:s.address forType:NSPasteboardTypeString];
}
- (void)openLink:(NSButton*)sender {
  if (NSURL* u = [NSURL URLWithString:sender.identifier]) [NSWorkspace.sharedWorkspace openURL:u];
}
- (void)join:(id)sender {
}

- (void)addServer:(id)sender {
  NSAlert* a = [NSAlert new];
  a.messageText = @"Add a Server";
  a.informativeText = @"Its address, as host:port (7777 if no port).";
  NSTextField* field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
  field.placeholderString = @"127.0.0.1:7777";
  NSString* clip = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
  if (clip.length < 80 && [MacAndreasServer serverAt:clip]) field.stringValue = clip;
  a.accessoryView = field;
  [a addButtonWithTitle:@"Add"];
  [a addButtonWithTitle:@"Cancel"];
  a.window.initialFirstResponder = field;
  [a beginSheetModalForWindow:self.table.window completionHandler:^(NSModalResponse r) {
    if (r != NSAlertFirstButtonReturn) return;
    MacAndreasServer* s = [MacAndreasServer serverAt:field.stringValue];
    if (!s) {
      NSBeep();
      return;
    }
    MacAndreasServer* known = [self favouriteAt:s.address];
    for (MacAndreasServer* i in self.internet)
      if (!known && [i.address caseInsensitiveCompare:s.address] == NSOrderedSame) known = i;
    s = known ?: s;
    if ([self.favourites indexOfObjectIdenticalTo:s] == NSNotFound) [self.favourites addObject:s];
    [self saveFavourites];
    self.list = 0;
    self.lists.selectedSegment = 0;
    [NSUserDefaults.standardUserDefaults setInteger:0 forKey:kListKey];
    self.selected = s;
    s.askedAt = 0;
    [self arrange];
    [self showSelected];
    [self tick:nil];
  }];
}

- (void)showFilterCount {
  const int n = int(self.ompOnly) + int(self.notEmpty) + int(self.noPassword) + int(self.language.length > 0);
  self.filterButton.title = n ? [NSString stringWithFormat:@"Filter (%d)", n] : @"Filter";
  self.filterButton.fill = n ? ButtonBlueColor() : nil;
}
- (void)showFilters:(MacAndreasButton*)sender {
  NSMenu* m = [NSMenu new];
  auto item = ^(NSString* title, BOOL on, NSInteger tag) {
    NSMenuItem* i = [m addItemWithTitle:title action:@selector(filterChosen:) keyEquivalent:@""];
    i.target = self;
    i.tag = tag;
    i.state = on ? NSControlStateValueOn : NSControlStateValueOff;
  };
  item(@"open.mp servers only", self.ompOnly, 1);
  item(@"Not empty", self.notEmpty, 2);
  item(@"No password", self.noPassword, 3);
  [m addItem:NSMenuItem.separatorItem];
  NSMenuItem* langs = [m addItemWithTitle:@"Language" action:nil keyEquivalent:@""];
  NSMenu* sub = [NSMenu new];
  NSMenuItem* any = [sub addItemWithTitle:@"Any" action:@selector(languageChosen:) keyEquivalent:@""];
  any.target = self;
  any.state = self.language.length ? NSControlStateValueOff : NSControlStateValueOn;
  [sub addItem:NSMenuItem.separatorItem];
  NSCountedSet* seen = [NSCountedSet new];
  for (MacAndreasServer* s in self.internet) {
    NSString* l = [s.language stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (l.length && l.length <= 24) [seen addObject:l.capitalizedString];
  }
  NSArray* common = [seen.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
    const NSUInteger x = [seen countForObject:a], y = [seen countForObject:b];
    return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : [a localizedCaseInsensitiveCompare:b];
  }];
  for (NSString* l in [common subarrayWithRange:NSMakeRange(0, std::min<NSUInteger>(common.count, 20))]) {
    NSMenuItem* i = [sub addItemWithTitle:l action:@selector(languageChosen:) keyEquivalent:@""];
    i.target = self;
    i.representedObject = l;
    i.state = [self.language caseInsensitiveCompare:l] == NSOrderedSame ? NSControlStateValueOn : NSControlStateValueOff;
  }
  langs.submenu = sub;
  [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4) inView:sender];
}
- (void)filterChosen:(NSMenuItem*)i {
  if (i.tag == 1) self.ompOnly = !self.ompOnly;
  if (i.tag == 2) self.notEmpty = !self.notEmpty;
  if (i.tag == 3) self.noPassword = !self.noPassword;
  [self showFilterCount];
  [self arrange];
}
- (void)languageChosen:(NSMenuItem*)i {
  self.language = i.representedObject;
  [self showFilterCount];
  [self arrange];
}
@end

@interface MacAndreasLauncher : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTabViewDelegate, NSTextFieldDelegate,
                                         NSMenuDelegate>
@property(strong) NSWindow* window;
@property(strong) NSStatusItem* statusItem;
@property(strong) MacAndreasBadge* gameBadge;
@property(strong) MacAndreasBadge* toolsBadge;
@property(strong) MacAndreasBadge* brewBadge;
@property(strong) NSTextField* gameState;
@property(strong) NSTextField* toolsState;
@property(strong) NSTextField* brewState;
@property(strong) NSButton* toolsButton;
@property(strong) NSButton* brewButton;
@property(strong) NSTextField* stepLabel;
@property(strong) MacAndreasStepBox* stepBox;
@property(strong) MacAndreasAlert* failBox;
@property(copy) NSString* buildOutcome;
@property BOOL buildFailed;
@property BOOL justStopped;
@property BOOL finishing;
@property(copy) NSString* phaseKind;
@property(copy) NSString* phaseKey;
@property double phaseStart, phaseExpected;
@property BOOL phaseCounted;
@property(copy) NSArray<NSString*>* stepTool;
@property(strong) NSTimer* phaseTimer;
@property(copy) NSString* phaseNote;
@property double stepStart;
@property double taskBegan;
@property(copy) NSString* cloneFrom, *cloneTo;
@property NSInteger cloneTotal;
@property double rate;
@property double rateTime, rateDone;
@property double countStart, countStartTime, countDone;
@property double countTime;
@property long long countTotal;
@property(strong) MacAndreasProgress* progress;
@property(strong) NSTextField* progressPercent;
@property(strong) NSStackView* progressRow;
@property double overallShown;
@property double pushAt, pushedActivity, lineAt;
@property double restShown, stepRestShown;
@property double restAt;
@property NSInteger genSeen;
@property double genSeenAt;
@property double fileCountAt;
@property long fileCountFirst;
@property(copy) NSString* stepEstimateText;
@property(copy) NSString* countUnit;
@property(strong) NSMutableString* logHeld;
@property double logLineAt;
@property(strong) NSMutableString* logPartial;
@property(strong) MacAndreasButton* logCopyButton;
@property(strong) NSProgressIndicator* logSpinner;
@property(strong) NSButton* logNewer;
@property(copy) NSString* resumeUntil;
@property BOOL cancelledBuild;
@property NSInteger liftTotal;
@property(strong) NSTextField* footStepEstimate;
@property(strong) NSTextField* footStepPercent;
@property(strong) NSStackView* usage;
@property(strong) NSView* bottom;
@property(strong) NSPopover* usagePopover;
@property BOOL sectionStyle;
@property(weak) NSStackView* lastBoxIn;
@property(weak) NSStackView* lastBoxRows;
@property(strong) NSMutableDictionary<NSString*, NSString*>* componentStates;
@property(strong) NSMutableDictionary<NSString*, NSString*>* componentNewer;
@property(copy) void (^componentsChecked)(void);
@property(copy) void (^modsChecked)(void);
@property NSInteger modChecksLeft;
@property NSInteger launchStep;
@property NSTimeInterval launchStepAt;
@property(strong) NSTimer* launchTimer;
@property BOOL launchSkipped, launchToolsAsked;
@property(strong) NSMutableArray<NSString*>* launchTools;
@property(strong) NSPanel* splash;
@property(strong) NSTextField* splashStatus;
@property(strong) NSProgressIndicator* splashBar;
@property(strong) NSMutableDictionary<NSString*, NSDictionary*>* componentRows;
@property(strong) MacAndreasMeter* cpuMeter;
@property(strong) MacAndreasMeter* memoryMeter;
@property(strong) MacAndreasMeter* gpuMeter;
@property(strong) MacAndreasMeter* headGpu;
@property(strong) NSButton* usageStyleButton;
@property(strong) NSTimer* usageTimer;
@property(strong) NSStackView* headUsage;
@property(strong) MacAndreasMeter* headCpu;
@property(strong) MacAndreasMeter* headMemory;
@property(strong) NSStackView* foot;
@property(strong) NSTextField* footTask, *footStep, *footElapsed, *footPercent, *footEstimate;
@property(strong) MacAndreasProgress* footBar, *footStepBar;
@property(copy) NSString* elapsedText, *estimateText;
@property(strong) NSButton* footCancel, *footGo;
@property BOOL footFailed;

@property(strong) NSView* details;
@property(strong) NSButton* detailsToggle;
@property BOOL detailsOpen;
@property(strong) MacAndreasDropZone* drop;
@property(copy) NSArray<NSDictionary<NSString*, NSString*>*>* installs;
@property(copy) NSString* installsShown;
@property(strong) NSTextField* gameNotes;
@property(strong) MacAndreasAlert* gameError;
@property(strong) NSView* downgradeRow;
@property(strong) MacAndreasButton* downgradeButton;
@property(copy) NSString* downgradeCount;
@property(strong) MacAndreasDownload* download;
@property(copy) NSString* downgradeStep;
@property(copy) NSString* downgradeFailed;
@property(strong) MacAndreasAlert* toolsError;
@property(strong) MacAndreasAlert* brewError;
@property(strong) NSImageView* buildIcon;
@property(strong) NSTextField* buildTitle;
@property(strong) NSTextField* buildSubtitle;
@property(strong) NSTextField* buildDetail;
@property(strong) NSTextField* buildChanges;
@property(strong) MacAndreasAlert* otherApp;
@property(strong) NSMutableDictionary<NSString*, NSArray*>* getLinks;
@property(strong) NSMapTable<NSSegmentedControl*, NSDictionary*>* compareOf;
@property(strong) NSMutableArray<MacAndreasCompare*>* compares;
@property(strong) NSMapTable<NSSegmentedControl*, MacAndreasCompare*>* compareFilters;
@property(strong) MacAndreasButton* toggleAllButton;
@property(strong) NSView* sectionAccessory;
@property(strong) NSMutableArray<MacAndreasButton*>* sectionButtons;
@property(strong) NSMutableArray<NSArray<MacAndreasToggle*>*>* sectionToggles;
@property(strong) NSArray<MacAndreasToggle*>* loaderToggles;
@property(strong) NSStackView* buildsList;
@property CGFloat buildsRowWidth;
@property(strong) NSStackView* buildTextRow;
@property(strong) MacAndreasButton* buildButton;
@property(strong) MacAndreasButton* notNowButton;
@property(strong) NSButton* recompileMenu;
@property(strong) NSDate* appCheckStarted;
@property(strong) NSDate* appUpToDateUntil;
@property BOOL foundShownBuilt, foundShownTask;
@property BOOL gameRunning;
@property(weak) NSStackView* skyRows;
@property NSInteger lockShown;
@property(strong) NSTabView* tabs;
@property(strong) MacAndreasServers* servers;
@property(strong) MacAndreasTabBar* tabBar;
@property(strong) NSView* banner;
@property(strong) NSButton* bannerGo;
@property(strong) NSTextField* bannerText;
@property(strong) NSPopUpButton* display;
@property(strong) NSPopUpButton* vsync;
@property(strong) NSButton* hud;
@property(strong) MacAndreasToggle* cloud;
@property(strong) NSButton* skip;
@property(strong) NSMutableArray<MacAndreasToggle*>* extraBoxes;
@property(strong) NSPopUpButton* aspect;
@property(strong) NSPopUpButton* msaa;
@property(strong) NSPopUpButton* renderScale;
@property(strong) NSPopUpButton* npu;
@property(strong) NSSlider* stream;
@property int streamAgreedMB;
@property(strong) NSTextField* streamField;
@property(strong) NSTextField* streamUnit;
@property(strong) NSPopUpButton* liveMaxMenu;
@property(strong) NSMapTable<MacAndreasButton*, MacAndreasToggle*>* standIns;
@property(strong) NSStackView* updatesList;
@property(strong) NSMutableDictionary<NSString*, NSTextField*>* updateLabels;
@property(strong) NSMutableDictionary<NSString*, NSButton*>* updateButtons;
@property(strong) NSMutableDictionary<NSString*, MacAndreasProgress*>* updateBars;
@property(strong) NSTimer* updateTimer;
@property(copy) NSArray<NSString*>* updating;
@property(strong) NSMutableDictionary<NSString*, NSView*>* followRows;
@property(strong) NSMutableDictionary<NSString*, MacAndreasPill*>* updateBoxes;
@property(strong) NSView* lastRow;
@property(copy) NSString* firstModUpdate;
@property(strong) MacAndreasButton* appUpdateButton;
@property(strong) NSStackView* modsUpdateLine;
@property(strong) NSStackView* updatesColumn;
@property(strong) NSStackView* languageOffer;
@property(strong) NSTextField* appCheckedLine;
@property(strong) NSTextField* appAvailableLine;
@property(strong) NSMapTable<NSTextField*, NSArray*>* dateNames;
@property(strong) NSPopUpButton* regionMenu;
@property(strong) NSPopUpButton* languageMenu;
@property(strong) NSPopUpButton* threadsMenu;
@property(strong) NSPopUpButton* coresMenu;
@property(strong) NSPopUpButton* gpuMenu;
@property(strong) NSTask* upscaleTask;
@property(strong) MacAndreasButton* upscaleButton;
@property(strong) NSTextField* upscaleStatus;
@property(strong) MacAndreasProgress* upscaleBar;
@property(strong) MacAndreasButton* upscaleLogsButton;
@property(strong) NSScrollView* upscaleLogScroll;
@property(strong) NSTextView* upscaleLog;
@property(copy) NSString* upscaleApplied;
@property(copy) NSString* translateKind;
@property(copy) NSString* translateCode;
@property(strong) NSTask* translateTask;
@property(copy) NSArray<NSString*>* translateQueued;
@property(strong) NSMutableSet<NSString*>* translateFetched;
@property(copy) NSString* translateNeeds;
@property(copy) NSString* translateLast;
@property(copy) NSString* translateHeld;
@property BOOL translateStopped;
@property double translateCountAt, translateCountFrom;
@property(strong) NSMutableDictionary<NSString*, NSString*>* translateOutcomes;
@property(strong) MacAndreasLogRecord* translateRecord;
@property(strong) NSPopUpButton* gameLanguageButton;
@property(strong) MacAndreasButton* translateButton;
@property(strong) NSTextField* translateStatus;
@property(strong) MacAndreasProgress* translateBar;
@property(strong) MacAndreasButton* translateLogsButton;
@property(strong) NSScrollView* translateLogScroll;
@property(strong) NSTextView* translateLog;
@property(strong) NSStackView* gameLanguagesList;
@property CGFloat translateWidth;
@property(strong) NSStackView* appLanguageLine;
@property(strong) NSTextField* appLanguageStatus;
@property(strong) NSTextField* hfStatus;
@property(strong) MacAndreasButton* hfButton;
@property(strong) MacAndreasButton* appLanguageCancel;
@property(strong) MacAndreasProgress* appLanguageBar;
@property(strong) NSPopUpButton* memoryMenu;
@property(strong) NSTextField* compileSummary;
@property(strong) NSPopUpButton* dateFormatMenu;
@property(strong) NSPopUpButton* dateJoinMenu;
@property(strong) NSPopUpButton* clockMenu;
@property(strong) NSTextField* dateSample;
@property(strong) NSButton* modsUpdateLink;
@property(copy) NSString* appUpdateState;
@property(copy) NSString* appUpdateVersion, *appUpdateDMG, *appUpdateNote;
@property NSInteger appUpdateBuild, appUpdatePercent;
@property BOOL appCheckManual;
@property BOOL appAutoInstall;
@property BOOL updateAndReopen;
@property BOOL updatesOnQuitStarted;
@property(copy) NSString* appUpdateURL;
@property(strong) MacAndreasDownload* appDownload;
@property(strong) NSMutableDictionary<NSString*, NSTextField*>* cacheSizes;
@property(strong) NSMutableDictionary<NSString*, NSButton*>* cacheButtons;
@property(strong) NSStackView* revertModsList, *revertAppList;
@property(strong) NSSearchField* modSearch;
@property(strong) NSPopUpButton* modFilter, *modSort;
@property NSInteger modSortKind;
@property BOOL modHideOn, modHideOff, modHideShipped, modHideOthers;
@property(strong) NSMutableArray<NSDictionary*>* modEntries;
@property(strong) NSMutableArray<NSArray*>* modLists;
@property(strong) NSStackView* modsPage, *modResults, *modResultsBlock;
@property(strong) NSTextField* modResultsHead;
@property(strong) NSMapTable<NSView*, NSNumber*>* modPageHidden;
@property BOOL modsFiltered;
@property(strong) NSMutableDictionary<NSString*, MacAndreasPageSearch*>* pageSearches;
@property(strong) NSMapTable<NSView*, NSArray*>* rowWords;
@property BOOL ownBoxes;
@property(strong) NSStackView* logsList;
@property(strong) MacAndreasLogRecord* taskRecord;
@property(strong) MacAndreasLogRecord* upscaleRecord;
@property(strong) NSMutableString* recordBefore;
@property CGFloat settingsRowWidth;
@property BOOL buildingMods;
@property BOOL rowIsMod;
@property BOOL rowIsNew;
@property(strong) NSArray* offerActions;
@property CGFloat columnWidth;
@property BOOL catalogPending;
@property(copy) void (^buildWhenCatalog)(void);
@property(strong) NSMutableArray<NSDictionary<NSString*, NSString*>*>* modTable;
@property(strong) NSMutableArray<NSTextField*>* modNames;
@property BOOL modsSelected;
@property(strong) NSMapTable<MacAndreasToggle*, NSStackView*>* cardSwitches;
@property(strong) id modsKeys;
@property(strong) id titleClicks;
@property(strong) NSMutableArray<NSView*>* skyControls;
@property(strong) NSMutableArray<NSView*>* rainControls;
@property(strong) NSButton* skyGet;
@property(strong) NSProgressIndicator* skySpin;
@property(strong) NSTextField* skyError;
@property(strong) NSTask* skyTask;
@property(strong) NSMutableDictionary<NSString*, NSTask*>* recompileTasks;
@property(strong) NSMutableDictionary<NSString*, NSButton*>* recompileButtons;
@property(strong) NSView* titleAccessory;
@property(strong) NSView* rowDetails;
@property(nonatomic) CGFloat layoutWidth;
@property BOOL relayoutPending;
@property(strong) NSMutableArray<NSDictionary*>* detailLines;
@property(strong) NSMapTable<NSButton*, NSView*>* detailsOf;
@property(copy) NSString* titleNeeds;
@property BOOL lastCreditBelow;
@property(strong) NSArray<NSArray*>* titleLinks;
@property(strong) NSMutableDictionary<NSString*, NSArray*>* titleRows;
@property(strong) NSView* lastSites;
@property(strong) NSMutableArray<NSButton*>* finderButtons;
@property(strong) NSMutableArray<NSTextField*>* valueFields;
@property(strong) NSMutableDictionary<NSString*, NSButton*>* resetButtons;
@property CGFloat textWidth;
@property(strong) NSStackView* lastBelow;
@property(weak) NSStackView* lastWords;
@property(strong) NSMutableDictionary<NSString*, NSArray*>* modSettings;
@property(strong) NSTextField* lastName;
@property(strong) NSMutableDictionary<NSString*, NSTextField*>* titleLabels;
@property(strong) NSMutableDictionary<NSString*, NSArray<NSString*>*>* titleParts;
@property BOOL wrapAbout;
@property(strong) MacAndreasToggle* npuToggle;
@property(strong) NSPopUpButton* menuStyle;
@property(strong) NSPopUpButton* language;
@property(strong) NSMutableSet<NSString*>* shownTabs;
@property(strong) NSMutableDictionary<NSString*, NSDictionary*>* downloadRows;
@property BOOL modsToApply, forceApply, applyScheduled;
@property BOOL autoInstalling;
@property(strong) NSMutableSet<NSString*>* queuedMods;
@property(copy) NSString* installedNotedFor;
@property(strong) NSMapTable<MacAndreasToggle*, MacAndreasProgress*>* rowBars;
@property(strong) NSMapTable<MacAndreasToggle*, NSImageView*>* rowSigns;
@property(strong) NSMutableDictionary<NSString*, NSString*>* foundTips;
@property(strong) NSMutableDictionary<NSString*, NSString*>* heldTips;
@property(strong) NSDictionary<NSString*, NSString*>* brokenTips;
@property(strong) NSMutableDictionary<NSString*, NSPopUpButton*>* compressionMenus;
@property(strong) NSMutableArray* downloadWatches;
@property(strong) NSMutableArray<NSString*>* pendingTitles;
@property(strong) NSTextField* wsField;
@property BOOL gameKnown;
@property BOOL gameExists;
@property(copy) NSDictionary<NSString*, NSString*>* gameStamp;
@property BOOL codeChanged;
@property(copy) NSArray<NSString*>* changedFiles;
@property NSUInteger checks;
@property BOOL hashingGame;
@property(copy) NSString* kitHashValue;
@property(strong) MacAndreasButton* play;
@property(strong) MacAndreasButton* appearanceButton;
@property(strong) NSTextField* problem;
@property(strong) MacAndreasAlert* problemBox;
@property(strong) NSMutableArray<NSControl*>* needsGame;
@property(strong) NSMapTable<NSControl*, NSString*>* tips;
@property(strong) NSMapTable<NSControl*, NSArray*>* locked;
@property(strong) NSTextView* logView;
@property(strong) NSScrollView* logScroll;
@property(strong) NSTask* task;
@property(copy) NSString* taskKind;
@property(strong) NSStackView* root;
@end

@implementation MacAndreasLauncher

- (NSPopUpButton*)popup:(NSArray<NSString*>*)items selected:(NSInteger)i {
  NSPopUpButton* p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  [p addItemsWithTitles:items];
  [p selectItemAtIndex:i];
  return p;
}

- (NSString*)bottlesRoot {
  NSString* r = [NSUserDefaults.standardUserDefaults stringForKey:@"BottlesRoot"];
  return r.length ? r.stringByExpandingTildeInPath
                  : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/CrossOver/Bottles"];
}
- (void)findInstalls {
  NSMutableArray* found = [NSMutableArray new];
  for (const Install& i : FindInstalls(self.bottlesRoot))
    [found addObject:@{@"path" : i.path, @"label" : i.label, @"edition" : EditionText(i.path, YES)}];
  self.installs = found;
}
- (NSString*)gameDir {
  NSString* g = [NSUserDefaults.standardUserDefaults stringForKey:kGameDirKey] ?: @"";
  BOOL dir = NO;
  if (g.length && [NSFileManager.defaultManager fileExistsAtPath:g isDirectory:&dir] && dir) return g;
  if (self.installs.count) return self.installs[0][@"path"];
  return g;
}
- (NSString*)exe10From:(NSString* __autoreleasing*)from {
  if (from) *from = nil;
  NSString* exe = GameExeIn(self.gameDir);
  return IsExe10(exe) ? exe : nil;
}
- (NSString*)exePath {
  return [self exe10From:nil] ?: GameExeIn(self.gameDir) ?: self.gameDir;
}
- (NSString*)exeForBuild:(NSString*)copy {
  return [self exeForBuild:copy normaliseFrom:nil];
}
- (NSString*)exeForBuild:(NSString*)copy normaliseFrom:(NSString* __autoreleasing*)source {
  if (source) *source = nil;
  if (copy && self.willDowngrade)
    return [copy stringByAppendingPathComponent:GameExeIn(self.gameDir).lastPathComponent ?: @""];
  NSString* e = self.exePath;
  NSString* dir = [self.gameDir.stringByStandardizingPath stringByAppendingString:@"/"];
  NSString* inCopy = copy && [e.stringByStandardizingPath hasPrefix:dir]
                         ? [copy stringByAppendingPathComponent:[e.stringByStandardizingPath substringFromIndex:dir.length]]
                         : nil;
  if (copy && IsCommon10Exe(e)) {
    if (source) *source = inCopy ?: e;
    return [[copy stringByAppendingString:@"-exe"] stringByAppendingPathComponent:e.lastPathComponent];
  }
  return inCopy ?: e;
}
- (BOOL)devRequested {
  return [NSUserDefaults.standardUserDefaults boolForKey:@"DevWorkspace"];
}
- (NSString*)workspace {
  NSString* w = [NSUserDefaults.standardUserDefaults stringForKey:kWorkspaceKey];
  if (w.length && self.devRequested) return w.stringByExpandingTildeInPath;
  NSString* before = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/build"];
  if ([NSFileManager.defaultManager fileExistsAtPath:[before stringByAppendingPathComponent:@"scripts/build.sh"]])
    return before;
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas/build"];
}
- (NSString*)kit {
  return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"project"];
}
- (BOOL)devWorkspace {
  return self.devRequested &&
         [NSFileManager.defaultManager fileExistsAtPath:[self.workspace stringByAppendingPathComponent:@".git"]];
}
- (NSString*)gameApp {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* given = [NSUserDefaults.standardUserDefaults stringForKey:@"GameApp"];
  if (given.length) return given.stringByExpandingTildeInPath;
  NSArray* places = @[
    @"/Applications/SA.app",
    [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/SA.app"],
  ];
  for (NSString* p in places)
    if ([fm fileExistsAtPath:p]) return p;
  return places[0];
}
- (BOOL)isBuilt {
  return self.gameKnown;
}
- (NSString*)stampPath {
  return [self.workspace stringByAppendingPathComponent:@"dist/kit.sha"];
}
- (NSString*)kitHash {
  if (!self.kitHashValue) self.kitHashValue = KitHash(self.kit);
  return self.kitHashValue;
}

- (void)checkGameThen:(void (^)(void))then {
  const NSUInteger run = ++self.checks;
  NSString *app = self.gameApp, *ws = self.workspace;
  const BOOL dev = self.devWorkspace, git = dev && self.hasCommandLineTools;
  NSString* kit = dev ? nil : self.kitHash;
  __weak MacAndreasLauncher* weak = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const GameCheck g = CheckGame(app, ws, kit, dev, git, NO);
    dispatch_async(dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      if (!me || run != me.checks) return;
      const BOOL wasBuilt = me.gameKnown;
      me.gameExists = g.exists;
      me.gameKnown = g.stamped && (g.same || !g.hashed);
      me.gameStamp = g.stamp;
      me.codeChanged = me.gameKnown && g.changed;
      me.changedFiles = g.files;
      if (then) then();
      else [me followCheckFrom:wasBuilt];
      if (g.stamped && !g.hashed) [me hashGame:app];
    });
  });
}

- (void)hashGame:(NSString*)app {
  if (self.hashingGame) return;
  self.hashingGame = YES;
  __weak MacAndreasLauncher* weak = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    CachedSha256([app stringByAppendingPathComponent:@"Contents/MacOS/game"], YES);
    dispatch_async(dispatch_get_main_queue(), ^{
      weak.hashingGame = NO;
      [weak checkGameThen:nil];
    });
  });
}

- (void)followCheckFrom:(BOOL)wasBuilt {
  [self fillBuilds];
  if (!self.root) return;
  if (!self.task && wasBuilt != self.isBuilt && (!self.isBuilt || self.tabBar.selectedSegment == kBuildTab))
    [self selectTab:self.isBuilt ? kGeneralTab : kBuildTab];
  [self refresh];
}

- (NSInteger)gameBuild {
  return [self.gameStamp[@"built_with"] integerValue];
}
- (NSString*)changeHeadline {
  if (self.codeChanged) {
    if (self.gameBuild > 0 && self.gameBuild < ThisBuild())
      return [NSString stringWithFormat:@"Your game is from Build %ld", (long)self.gameBuild];
    return @"MacAndreas has new updates";
  }
  return self.modsNeedBuild || self.choiceChanged ? @"Your mods changed" : nil;
}
- (NSString*)changeNext {
  if (self.codeChanged && self.gameBuild > 0 && self.gameBuild < ThisBuild())
    return [NSString stringWithFormat:@"Recompile it to get Build %ld's changes.", (long)ThisBuild()];
  return @"Recompile the game to get them.";
}
- (BOOL)modsOnly {
  return self.isBuilt && !self.codeChanged && (self.choiceChanged || self.modsNeedBuild);
}
- (NSString*)builtChoice {
  return [NSString stringWithContentsOfFile:[self.workspace stringByAppendingPathComponent:@"dist/packs/.choice"]
                                   encoding:NSUTF8StringEncoding
                                      error:nil] ?: @"off=;on=";
}
- (BOOL)choiceChanged {
  if (!self.isBuilt || !self.workspace.length) return NO;
  return ![PackChoice(NSUserDefaults.standardUserDefaults) isEqualToString:self.builtChoice];
}
- (BOOL)modsNeedBuild {
  return self.isBuilt && [NSUserDefaults.standardUserDefaults stringArrayForKey:@"ModsNeedBuild"].count > 0;
}

- (NSString*)changeDetail {
  if (!self.codeChanged) {
    NSArray* mods = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"ModsNeedBuild"];
    if (mods.count) return [NSString stringWithFormat:@"Updated: %@.", [mods componentsJoinedByString:@", "]];
    return self.choiceChanged ? ChoiceChanges(self.builtChoice, PackChoice(NSUserDefaults.standardUserDefaults)) : @"";
  }
  NSArray* files = self.changedFiles;
  if (files.count) {
    const NSUInteger shown = files.count > 6 ? 5 : files.count;
    NSString* named = [[files subarrayWithRange:NSMakeRange(0, shown)] componentsJoinedByString:@", "];
    if (shown < files.count)
      return [NSString stringWithFormat:@"Changed: %@ and %lu more.", named, (unsigned long)(files.count - shown)];
    return [NSString stringWithFormat:@"Changed: %@.", named];
  }
  NSString* then = self.gameStamp[@"macandreas"];
  NSString* now = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
  if ([then length] && now.length && ![then isEqualToString:now])
    return [NSString stringWithFormat:@"Your game was built with MacAndreas %@; this is MacAndreas %@.", then, now];
  return @"Its build kit (the scripts, the game's fixes, SwARc's changes) isn't the one your game was made with.";
}

- (NSString*)gameMadeText {
  NSString* made = self.gameStamp[@"made"];
  NSDate* when = [made length] ? [[NSISO8601DateFormatter new] dateFromString:made] : nil;
  NSString* version = self.gameStamp[@"macandreas"];
  NSString* build = [self.gameStamp[@"built_with"] integerValue] > 0 ? self.gameStamp[@"built_with"] : nil;
  if (!when) return @"Built";
  if (![version length]) return [NSString stringWithFormat:@"Last built at %@", DateTimeText(when)];
  if (!build) return [NSString stringWithFormat:@"Last built at %@ by MacAndreas %@", DateTimeText(when), version];
  return [NSString stringWithFormat:@"Last built at %@ by MacAndreas %@ (Build %@)", DateTimeText(when), version, build];
}

- (BOOL)hasCommandLineTools {
  NSFileManager* fm = NSFileManager.defaultManager;
  return [fm fileExistsAtPath:@"/Library/Developer/CommandLineTools/usr/bin/clang"] ||
         [fm fileExistsAtPath:@"/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang"];
}
- (BOOL)hasHomebrew {
  return [NSFileManager.defaultManager isExecutableFileAtPath:[kBrew stringByAppendingPathComponent:@"brew"]];
}
- (NSArray<NSString*>*)missingPackages {
  NSMutableArray* missing = [NSMutableArray new];
  NSMutableArray* all = [Packages() mutableCopy];
  if (self.needsDowngrade) [all addObject:@"xdelta"];
  for (NSString* p in all)
    if (![NSFileManager.defaultManager fileExistsAtPath:[@"/opt/homebrew/opt/" stringByAppendingString:p]])
      [missing addObject:p];
  return missing;
}

- (NSString*)gameProblem {
  NSString* dir = self.gameDir;
  if (!dir.length) return nil;
  NSFileManager* fm = NSFileManager.defaultManager;
  for (NSString* item in @[ @"models", @"data", @"audio", @"anim", @"text" ])
    if (![fm fileExistsAtPath:[dir stringByAppendingPathComponent:item]])
      return [NSString stringWithFormat:@"This folder has no %@: choose the folder SA is installed in.", item];
  for (NSString* dll in @[ @"ogg.dll", @"vorbis.dll", @"vorbisFile.dll" ])
    if (!FileIn(dir, dll)) return [NSString stringWithFormat:@"This folder has no %@.", dll];
  if (!GameVorbisFile(dir))
    return @"Its vorbisFile.dll is a mod loader's, and the game's own isn't beside it: put the original back.";
  const Edition ed = EditionOf(dir);
  if ([self exe10From:nil] || ed.downgradable) return nil;
  return @"This folder's .exe isn't one MacAndreas can build from (1.0 US).";
}

- (BOOL)needsDowngrade {
  return EditionOf(self.gameDir).downgradable && ![self exe10From:nil] && !ReadyCopy(self.gameDir) && !PatchesManifest();
}

- (BOOL)willDowngrade {
  return EditionOf(self.gameDir).downgradable && ![self exe10From:nil] &&
         (ReadyCopy(self.gameDir) != nil || PatchesManifest() != nil);
}
- (BOOL)downgradeGivesExe {
  NSDictionary* m = PatchesManifest();
  NSString* exe = DowngradeExeMD5(m);
  return m && EditionOf(self.gameDir).downgradable && ([exe isEqualToString:kExeMD5] || [exe isEqualToString:kCommon10MD5]);
}

- (NSString*)gameNotesText {
  NSString* dir = self.gameDir;
  NSMutableArray* notes = [NSMutableArray new];
  NSString* from = nil;
  NSString* exe = [self exe10From:&from];
  BOOL listed = NO;
  for (NSDictionary* i in self.installs) listed = listed || [i[@"path"] isEqualToString:dir.stringByStandardizingPath];
  if (listed) {
  } else if (EditionOf(dir).downgradable && !exe)
    [notes addObject:ReadyCopy(dir) ? @"Your .exe: this folder's, downgraded (MacAndreas's copy, in its caches)."
                     : PatchesManifest() ? @"Your .exe: this folder's, downgraded in MacAndreas's copy as it compiles."
                                         : @"Your .exe: this folder's, once it's downgraded (Downgrade)."];
  else if (exe)
    [notes addObject:[NSString stringWithFormat:@"%@: 1.0 US%@.", exe.lastPathComponent,
                                                IsCommon10Exe(exe) ? @" (MacAndreas adds its skip-intro patch)"
                                                                  : @""]];
  NSString* vorbis = GameVorbisFile(dir);
  if (vorbis && [vorbis.lastPathComponent caseInsensitiveCompare:@"vorbisFile.dll"] != NSOrderedSame)
    [notes addObject:@"vorbisFile.dll: the game's own, vorbisFile_o.dll (this folder's is a mod loader's)."];
  const Edition ed = EditionOf(dir);
  if (ed.name && !ed.ours && !exe && !listed) [notes insertObject:[@"Edition: " stringByAppendingString:EditionText(dir, NO)] atIndex:0];
  return [notes componentsJoinedByString:@"\n"];
}

- (void)setGame:(NSURL*)url {
  NSFileManager* fm = NSFileManager.defaultManager;
  BOOL dir = NO;
  [fm fileExistsAtPath:url.path isDirectory:&dir];
  NSString* folder = dir ? url.path : url.path.stringByDeletingLastPathComponent;
  if (!dir && ![fm fileExistsAtPath:[folder stringByAppendingPathComponent:@"models"]]) {
    self.problem.stringValue = @"Choose your SA folder (the game's own, with models, data and audio).";
    [self refresh];
    return;
  }
  [NSUserDefaults.standardUserDefaults setObject:folder forKey:kGameDirKey];
  self.problem.stringValue = @"";
  [self refresh];
}

- (void)chooseFolder:(id)sender {
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.canChooseDirectories = YES;
  panel.canChooseFiles = NO;
  panel.message = @"Choose the folder of your SA install";
  if ([panel runModal] == NSModalResponseOK) [self setGame:panel.URL];
}

- (NSView*)card:(NSInteger)n title:(NSString*)title badge:(MacAndreasBadge*)badge
          state:(NSTextField*)state content:(NSArray<NSView*>*)content width:(CGFloat)width {
  badge.number = n;
  badge.color = NSColor.controlAccentColor;
  NSTextField* t = [NSTextField labelWithString:title];
  t.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
  state.lineBreakMode = NSLineBreakByTruncatingMiddle;
  [state setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSMutableArray* views = [@[ t, state ] mutableCopy];
  [views addObjectsFromArray:content];
  NSStackView* body = [NSStackView stackViewWithViews:views];
  body.orientation = NSUserInterfaceLayoutOrientationVertical;
  body.alignment = NSLayoutAttributeLeading;
  body.spacing = 8;
  NSStackView* row = [NSStackView stackViewWithViews:@[ badge, body ]];
  row.alignment = NSLayoutAttributeTop;
  row.spacing = 14;
  FluidC(body, width - 44).active = YES;
  return row;
}

- (void)clearWindow {
  for (NSView* v in [self.window.contentView.subviews copy]) [v removeFromSuperview];
}

- (NSScrollView*)makeBuildPage:(CGFloat)width {
  NSStackView* page = [self list];
  page.spacing = 16;
  const CGFloat inner = width - 36;
  NSStackView* rows = [self addCardTo:page title:@"" subtitle:@"" symbol:@"hammer" width:width];
  self.buildIcon = [self part:@"icon" ofCard:rows];
  self.buildTitle = [self part:@"title" ofCard:rows];
  self.buildSubtitle = [self part:@"subtitle" ofCard:rows];
  rows.spacing = 10;

  self.otherApp = [[MacAndreasAlert alloc] initWithWidth:inner color:NSColor.systemOrangeColor];
  [rows addArrangedSubview:self.otherApp];
  const CGFloat wordsWidth = inner;
  self.buildDetail = [NSTextField wrappingLabelWithString:@""];
  self.buildDetail.selectable = NO;
  FluidWrap(self.buildDetail, wordsWidth);
  self.buildChanges = Note(@"", wordsWidth);
  NSStackView* words = [NSStackView stackViewWithViews:@[ self.buildDetail, self.buildChanges ]];
  words.orientation = NSUserInterfaceLayoutOrientationVertical;
  words.alignment = NSLayoutAttributeLeading;
  words.spacing = 12;
  FluidC(words, wordsWidth).active = YES;
  self.buildTextRow = words;
  [rows addArrangedSubview:self.buildTextRow];
  self.stepBox = [[MacAndreasStepBox alloc] initWithWidth:inner];
  self.failBox = [[MacAndreasAlert alloc] initWithWidth:inner color:NSColor.systemRedColor];
  for (NSView* v in @[ self.stepBox, self.failBox ]) [rows addArrangedSubview:v];
  self.progress = [MacAndreasProgress new];
  [self.progress.heightAnchor constraintEqualToConstant:8].active = YES;
  self.progressPercent = [NSTextField labelWithString:@""];
  self.progressPercent.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium];
  self.progressPercent.textColor = NSColor.secondaryLabelColor;
  self.progressPercent.alignment = NSTextAlignmentRight;
  [self.progressPercent.widthAnchor constraintEqualToConstant:38].active = YES;
  FluidC(self.progress, inner - 38 - 8).active = YES;
  self.progress.percent = self.progressPercent;
  self.progressRow = [NSStackView stackViewWithViews:@[ self.progress, self.progressPercent ]];
  self.progressRow.spacing = 8;
  self.progressRow.alignment = NSLayoutAttributeCenterY;
  [rows addArrangedSubview:self.progressRow];
  self.notNowButton = [MacAndreasButton buttonWithTitle:@"Not Now" symbol:nil large:YES target:self
                                                 action:@selector(notNow:)];
  self.buildButton = [self bigButton:@"Compile SA" symbol:@"hammer.fill" action:@selector(convert:)];
  {
    CGFloat w = 0;
    for (NSArray* t in @[ @[ @"Compile SA", @"hammer.fill" ], @[ @"Recompile", @"hammer.fill" ],
                          @[ @"Resume Compiling", @"play.fill" ], @[ @"Install Mods", @"puzzlepiece.extension.fill" ],
                          @[ @"Cancel", @"stop.fill" ], @[ @"Cancelled", @"stop.fill" ] ]) {
      self.buildButton.title = t[0];
      self.buildButton.image = [NSImage imageWithSystemSymbolName:t[1] accessibilityDescription:nil];
      self.buildButton.menuRoom = [t[0] isEqualToString:@"Recompile"] ? 34 : 0;
      w = std::max(w, self.buildButton.intrinsicContentSize.width);
    }
    self.buildButton.title = @"Compile SA";
    self.buildButton.image = [NSImage imageWithSystemSymbolName:@"hammer.fill" accessibilityDescription:nil];
    self.buildButton.menuRoom = 0;
    [self.buildButton.widthAnchor constraintEqualToConstant:std::ceil(w)].active = YES;
  }
  self.recompileMenu = [NSButton
      buttonWithImage:[[NSImage imageWithSystemSymbolName:@"chevron.down" accessibilityDescription:@"Full or fresh recompile"]
                          imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                           configurationWithPointSize:13
                                                                               weight:NSFontWeightSemibold]]
               target:self
               action:@selector(showRecompileMenu:)];
  self.recompileMenu.bordered = NO;
  self.recompileMenu.contentTintColor = NSColor.whiteColor;
  self.recompileMenu.translatesAutoresizingMaskIntoConstraints = NO;
  [self.buildButton addSubview:self.recompileMenu];
  [NSLayoutConstraint activateConstraints:@[
    [self.recompileMenu.trailingAnchor constraintEqualToAnchor:self.buildButton.trailingAnchor],
    [self.recompileMenu.topAnchor constraintEqualToAnchor:self.buildButton.topAnchor],
    [self.recompileMenu.bottomAnchor constraintEqualToAnchor:self.buildButton.bottomAnchor],
    [self.recompileMenu.widthAnchor constraintEqualToConstant:34],
  ]];
  self.play = [self bigButton:@"Play" symbol:@"play.fill" action:@selector(play:)];
  self.detailsToggle = [MacAndreasButton buttonWithTitle:@"Logs" symbol:@"chevron.right" large:YES target:self
                                                  action:@selector(toggleDetails:)];
  [self.detailsToggle.widthAnchor constraintEqualToConstant:116].active = YES;
  self.detailsToggle.refusesFirstResponder = YES;
  [(NSButtonCell*)self.detailsToggle.cell setHighlightsBy:NSNoCellMask];
  self.logSpinner = [NSProgressIndicator new];
  self.logSpinner.style = NSProgressIndicatorStyleSpinning;
  self.logSpinner.controlSize = NSControlSizeSmall;
  self.logSpinner.displayedWhenStopped = NO;
  self.logSpinner.translatesAutoresizingMaskIntoConstraints = NO;
  [self.detailsToggle addSubview:self.logSpinner];
  [NSLayoutConstraint activateConstraints:@[
    [self.logSpinner.trailingAnchor constraintEqualToAnchor:self.detailsToggle.trailingAnchor constant:-9],
    [self.logSpinner.centerYAnchor constraintEqualToAnchor:self.detailsToggle.centerYAnchor],
    [self.logSpinner.widthAnchor constraintEqualToConstant:14],
    [self.logSpinner.heightAnchor constraintEqualToConstant:14],
  ]];
  self.logCopyButton = [MacAndreasButton buttonWithTitle:@"Copy" symbol:@"doc.on.doc" large:YES target:self
                                                  action:@selector(copyLog:)];
  self.logCopyButton.refusesFirstResponder = YES;
  [(NSButtonCell*)self.logCopyButton.cell setHighlightsBy:NSNoCellMask];
  self.logCopyButton.hidden = YES;
  [self makeLogView];
  NSView* spacer = [NSView new];
  [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* buttonRow = [NSStackView stackViewWithViews:@[
    self.detailsToggle, self.logCopyButton, self.logNewer, spacer, [self makeDowngradeRow], self.buildButton, self.play
  ]];
  buttonRow.spacing = 14;
  for (NSView* v in buttonRow.arrangedSubviews)
    if ([v isKindOfClass:MacAndreasButton.class]) [(MacAndreasButton*)v setHeightTo:46];
  [self.notNowButton setHeightTo:46];
  buttonRow.alignment = NSLayoutAttributeCenterY;
  for (NSView* v in @[ self.logCopyButton, self.logNewer ])
    [buttonRow setVisibilityPriority:NSStackViewVisibilityPriorityDetachOnlyIfNecessary forView:v];
  FluidC(buttonRow, inner).active = YES;
  [rows addArrangedSubview:buttonRow];

  NSScrollView* log = self.logScroll;
  log.translatesAutoresizingMaskIntoConstraints = NO;
  for (NSLayoutConstraint* c in [log.constraints copy])
    if (c.firstItem == log && !c.secondItem) c.active = NO;
  [log.heightAnchor constraintEqualToConstant:160].active = YES;
  FluidC(log, inner).active = YES;
  NSStackView* details = [NSStackView stackViewWithViews:@[ log ]];
  details.orientation = NSUserInterfaceLayoutOrientationVertical;
  details.alignment = NSLayoutAttributeLeading;
  details.spacing = 6;
  self.details = details;
  [rows addArrangedSubview:self.details];
  [self toggleDetails:nil];

  self.buildsList = [self addCardTo:page title:@"Builds"
                           subtitle:@"The newest and the two before it, kept to play: Use picks the one Play starts."
                             symbol:@"square.stack.3d.up" width:width];
  self.buildsRowWidth = inner;
  [self fillBuilds];

  NSStackView* steps = [self addCardTo:page title:@"What It Needs" subtitle:nil symbol:@"checklist" width:width];
  steps.spacing = 18;
  steps.edgeInsets = NSEdgeInsetsMake(4, 0, 0, 0);
  __weak MacAndreasLauncher* weak = self;
  self.gameBadge = [MacAndreasBadge new];
  self.gameState = [NSTextField labelWithString:@""];
  self.gameNotes = Note(@"", inner - 44);
  self.gameError = [[MacAndreasAlert alloc] initWithWidth:inner - 44 color:NSColor.systemOrangeColor];
  self.drop = [[MacAndreasDropZone alloc] initWithText:@"Drop the SA folder here"
                                                 onURL:^(NSURL* url) { [weak setGame:url]; }];
  FluidC(self.drop, inner - 44).active = YES;
  self.installsShown = nil;
  [steps addArrangedSubview:[self card:1 title:@"Your game" badge:self.gameBadge state:self.gameState
                               content:@[ self.gameNotes, self.gameError, self.drop ]
                                 width:inner]];
  self.toolsBadge = [MacAndreasBadge new];
  self.toolsState = [NSTextField labelWithString:@""];
  self.toolsError = [[MacAndreasAlert alloc] initWithWidth:inner - 44 color:NSColor.systemOrangeColor];
  self.toolsButton = [NSButton buttonWithTitle:@"Install the Command Line Tools" target:self action:@selector(installTools:)];
  [steps addArrangedSubview:[self card:2 title:@"Apple's developer tools" badge:self.toolsBadge state:self.toolsState
                               content:@[ self.toolsError, self.toolsButton ] width:inner]];
  self.brewBadge = [MacAndreasBadge new];
  self.brewState = [NSTextField labelWithString:@""];
  self.brewError = [[MacAndreasAlert alloc] initWithWidth:inner - 44 color:NSColor.systemOrangeColor];
  self.brewButton = [NSButton buttonWithTitle:@"Install Them" target:self action:@selector(installBrew:)];
  [steps addArrangedSubview:[self card:3 title:@"Build tools (Homebrew)" badge:self.brewBadge state:self.brewState
                               content:@[ self.brewError, self.brewButton ] width:inner]];

  return [self scrolling:page];
}

- (void)fitWindow {
  if (!self.root || (self.window.styleMask & NSWindowStyleMaskFullScreen)) return;
  [self.window layoutIfNeeded];
  const NSSize s = self.root.fittingSize;
  const NSRect old = self.window.frame;
  if (s.height <= self.window.contentLayoutRect.size.height + 0.5) return;
  NSRect f = [self.window frameRectForContentRect:NSMakeRect(0, 0, s.width, s.height)];
  f.size.width = std::max(f.size.width, old.size.width);
  f.origin.x = old.origin.x;
  f.origin.y = NSMaxY(old) - f.size.height;
  if (!NSEqualRects(f, old)) [self.window setFrame:f display:YES animate:NO];
}

- (void)install:(NSStackView*)all width:(CGFloat)width {
  self.root = all;
  all.translatesAutoresizingMaskIntoConstraints = NO;
  NSView* content = self.window.contentView;
  [content addSubview:all];
  [NSLayoutConstraint activateConstraints:@[
    [all.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
    [all.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor],
    [all.topAnchor constraintEqualToAnchor:content.topAnchor],
    [all.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    FluidC(all, width),
  ]];
  self.columnWidth = width;
  [self.window layoutIfNeeded];
  const NSSize fits = all.fittingSize;
  self.window.contentMinSize = NSMakeSize(kWindowWidth, fits.height);
  self.window.contentMaxSize = NSMakeSize(100000, 100000);
  [self fitWindow];
}

- (void)openSmallest {
  NSScreen* screen = self.window.screen ?: NSScreen.mainScreen;
  if (!screen || (self.window.styleMask & NSWindowStyleMaskFullScreen)) return;
  const NSRect vis = screen.visibleFrame;
  const NSSize least = self.window.contentMinSize;
  NSRect own = [self.window frameRectForContentRect:NSMakeRect(0, 0, least.width, least.height)];
  own.size.width = std::min(own.size.width, vis.size.width);
  own.size.height = std::min(own.size.height, vis.size.height);
  own.origin = NSMakePoint(NSMidX(vis) - own.size.width / 2, NSMidY(vis) - own.size.height / 2);
  [self.window setFrame:own display:YES];
}
- (CGFloat)fittingLayoutWidth {
  const CGFloat w = self.window ? self.window.contentLayoutRect.size.width
                                : (self.window.screen ?: NSScreen.mainScreen).visibleFrame.size.width;
  return std::clamp<CGFloat>(std::floor(w - 120), kWindowWidth, 1600);
}
- (CGFloat)layoutWidth {
  return _layoutWidth > 0 ? _layoutWidth : kWindowWidth;
}
- (void)windowDidResize:(NSNotification*)n {
  if (n.object != self.window || !self.root) return;
  const CGFloat w = self.fittingLayoutWidth, dw = w - self.layoutWidth;
  if (std::fabs(dw) < 1) return;
  const double t0 = NSDate.timeIntervalSinceReferenceDate;
  FluidTo(w);
  self.textWidth += dw;
  self.settingsRowWidth += dw;
  self.buildsRowWidth += dw;
  self.columnWidth = w;
  _layoutWidth = w;
  if (getenv("MACANDREAS_TIME_LAYOUT"))
    NSLog(@"live width %.0f: %.1f ms", w, (NSDate.timeIntervalSinceReferenceDate - t0) * 1000);
}
- (void)relayout {
  const CGFloat w = self.fittingLayoutWidth;
  if (std::fabs(w - self.layoutWidth) < 24) return;
  if (self.task) {
    self.relayoutPending = YES;
    return;
  }
  self.relayoutPending = NO;
  NSTabViewItem* item = self.tabs.selectedTabViewItem;
  const NSInteger tab = item ? [self.tabs indexOfTabViewItem:item] : -1;
  self.layoutWidth = w;
  const double t0 = NSDate.timeIntervalSinceReferenceDate;
  [self buildLauncher];
  if (tab >= 0) [self selectTab:tab];
  if (getenv("MACANDREAS_TIME_LAYOUT"))
    NSLog(@"relayout to %.0f: %.0f ms", w, (NSDate.timeIntervalSinceReferenceDate - t0) * 1000);
}
- (void)testZoom:(NSInteger)done of:(NSInteger)zooms {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSLog(@"zoom %ld%@: %@ zoomed %d", (long)done, done ? @"" : @" (opened)", NSStringFromRect(self.window.frame),
        self.window.isZoomed);
  if (done == zooms) return;
  const BOOL right = [d boolForKey:@"TestZoomRight"], control = [d boolForKey:@"TestZoomControl"];
  const NSRect f = self.window.frame;
  const NSPoint p = NSMakePoint(f.size.width / 2, (NSMaxY(self.window.contentLayoutRect) + f.size.height) / 2);
  for (NSInteger click = 1; click <= 2; click++)
    for (NSEventType t : {right ? NSEventTypeRightMouseDown : NSEventTypeLeftMouseDown,
                          right ? NSEventTypeRightMouseUp : NSEventTypeLeftMouseUp})
      [NSApp postEvent:[NSEvent mouseEventWithType:t location:p modifierFlags:control ? NSEventModifierFlagControl : 0
                                         timestamp:NSProcessInfo.processInfo.systemUptime
                                      windowNumber:self.window.windowNumber context:nil eventNumber:0
                                        clickCount:click pressure:1]
               atStart:NO];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    [self testZoom:done + 1 of:zooms];
  });
}

- (NSEvent*)titleBarClick:(NSEvent*)e {
  NSWindow* w = self.window;
  if (!w || e.window != w || e.clickCount != 2 || (e.modifierFlags & NSEventModifierFlagControl) ||
      (w.styleMask & NSWindowStyleMaskFullScreen))
    return e;
  const NSPoint p = e.locationInWindow;
  if (p.y < NSMaxY(w.contentLayoutRect)) return e;
  for (NSNumber* b in @[ @(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton) ])
    if (NSButton* button = [w standardWindowButton:NSWindowButton(b.integerValue)];
        button && NSPointInRect(p, [button convertRect:button.bounds toView:nil]))
      return e;
  switch (TitleBarDoubleClick()) {
    case 'z': [w zoom:nil]; break;
    case 'm': [w miniaturize:nil]; break;
    default: return e;
  }
  return nil;
}

- (NSRect)windowWillUseStandardFrame:(NSWindow*)window defaultFrame:(NSRect)frame {
  if (window != self.window) return frame;
  NSScreen* screen = window.screen ?: NSScreen.mainScreen;
  return screen ? screen.visibleFrame : frame;
}

- (NSSize)window:(NSWindow*)window willUseFullScreenContentSize:(NSSize)proposed {
  return proposed;
}
- (void)windowWillEnterFullScreen:(NSNotification*)n {
  if (n.object != self.window) return;
  self.window.contentMaxSize = NSMakeSize(100000, 100000);
}
- (void)windowDidExitFullScreen:(NSNotification*)n {
  if (n.object != self.window || !self.columnWidth) return;
  self.window.contentMaxSize = NSMakeSize(100000, 100000);
}

- (void)fillInstalls {
  NSStackView* list = self.drop.rows;
  if (!list) return;
  const BOOL converting =
      self.task && ([self.taskKind isEqualToString:@"convert"] || [self.taskKind isEqualToString:@"downgrade"]);
  NSString* chosen = self.gameDir.stringByStandardizingPath;
  BOOL any = NO;
  for (NSDictionary* i in self.installs) any = any || [i[@"path"] isEqualToString:chosen];
  NSMutableString* shown = [NSMutableString stringWithFormat:@"%d|%@|", converting, chosen];
  for (NSDictionary* i in self.installs) [shown appendFormat:@"%@:%@;", i[@"path"], i[@"edition"]];
  if ([shown isEqualToString:self.installsShown]) return;
  self.installsShown = shown;
  for (NSView* v in [list.arrangedSubviews copy]) {
    [list removeArrangedSubview:v];
    [v removeFromSuperview];
  }
  for (NSDictionary* i in self.installs) {
    const BOOL on = [i[@"path"] isEqualToString:chosen];
    NSTextField* name = [NSTextField labelWithString:i[@"label"]];
    name.toolTip = [i[@"path"] stringByAbbreviatingWithTildeInPath];
    name.lineBreakMode = NSLineBreakByTruncatingTail;
    [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
    name.textColor = on || !any ? NSColor.labelColor : NSColor.secondaryLabelColor;
    NSView* control;
    if (on) {
      MacAndreasButton* mark = [MacAndreasButton buttonWithTitle:@"Selected" symbol:@"checkmark" large:NO target:nil
                                                          action:nil];
      mark.fill = NSColor.systemGreenColor;
      mark.fillWhenOff = YES;
      mark.enabled = NO;
      control = mark;
    } else {
      MacAndreasButton* select = [MacAndreasButton buttonWithTitle:@"Select" symbol:nil large:NO target:self
                                                            action:@selector(selectInstall:)];
      select.identifier = i[@"path"];
      select.enabled = !converting;
      if (!any && !converting) select.fill = NSColor.systemGreenColor;
      if (converting) select.toolTip = @"Not while your game is being compiled or downgraded.";
      control = select;
    }
    NSTextField* edition = [NSTextField labelWithString:i[@"edition"]];
    edition.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    edition.textColor = name.textColor == NSColor.labelColor ? NSColor.secondaryLabelColor : name.textColor;
    NSStackView* words = [NSStackView stackViewWithViews:[i[@"edition"] length] ? @[ name, edition ] : @[ name ]];
    words.orientation = NSUserInterfaceLayoutOrientationVertical;
    words.alignment = NSLayoutAttributeLeading;
    words.spacing = 1;
    NSView* gap = [NSView new];
    [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView* row = [NSStackView stackViewWithViews:@[ words, gap, control ]];
    row.alignment = NSLayoutAttributeCenterY;
    row.edgeInsets = NSEdgeInsetsMake(5, 10, 5, 6);
    MacAndreasCard* box = [MacAndreasCard new];
    box.radius = 8;
    box.tint = on ? NSColor.systemGreenColor : nil;
    box.wantsLayer = YES;
    if (converting) box.alphaValue = 0.45;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    box.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
      [row.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
      [row.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
      [row.topAnchor constraintEqualToAnchor:box.topAnchor],
      [row.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
      [row.heightAnchor constraintGreaterThanOrEqualToConstant:30],
    ]];
    [list addArrangedSubview:box];
    [box.widthAnchor constraintEqualToAnchor:list.widthAnchor
                                    constant:-(list.edgeInsets.left + list.edgeInsets.right)].active = YES;
  }
  list.hidden = !self.installs.count;
}

- (MacAndreasButton*)bigButton:(NSString*)title symbol:(NSString*)symbol action:(SEL)action {
  MacAndreasButton* b = [MacAndreasButton buttonWithTitle:title symbol:symbol large:YES target:self action:action];
  [b.widthAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
  return b;
}

NSString* VersionText() {
  NSDictionary* info = NSBundle.mainBundle.infoDictionary;
  NSString* version = info[@"CFBundleShortVersionString"] ?: @"";
  NSString* build = info[@"CFBundleVersion"] ?: @"";
  NSString* text = [@"v" stringByAppendingString:version];
  const BOOL real = build.length && build.length < 10 && build.integerValue > 0 &&
                    [build rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
  const BOOL test = [build rangeOfString:@"^TEST[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound;
  return real || test ? [text stringByAppendingFormat:@" (Build %@)", build] : text;
}

NSColor* ButtonBlueColor() {
  return [NSColor colorWithName:nil dynamicProvider:^NSColor*(NSAppearance* a) {
    __block NSColor* blue = nil;
    [a performAsCurrentDrawingAppearance:^{
      blue = [[NSColor.systemBlueColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
          blendedColorWithFraction:0.2
                           ofColor:NSColor.blackColor];
    }];
    return blue;
  }];
}

NSColor* CompileGreenColor() {
  return [NSColor colorWithName:nil dynamicProvider:^NSColor*(NSAppearance* a) {
    const BOOL dark = [a bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] ==
                      NSAppearanceNameDarkAqua;
    return dark ? [NSColor colorWithSRGBRed:0.16 green:0.60 blue:0.30 alpha:1]
                : [NSColor colorWithSRGBRed:0.13 green:0.55 blue:0.25 alpha:1];
  }];
}

NSColor* StopRed() {
  return [NSColor colorWithName:nil dynamicProvider:^NSColor*(NSAppearance* a) {
    const BOOL dark = [a bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] ==
                      NSAppearanceNameDarkAqua;
    return dark ? [NSColor colorWithSRGBRed:0.62 green:0.13 blue:0.12 alpha:1]
                : [NSColor colorWithSRGBRed:0.66 green:0.11 blue:0.10 alpha:1];
  }];
}

- (NSView*)makeDowngradeRow {
  self.downgradeButton = [MacAndreasButton buttonWithTitle:@"Download" symbol:@"arrow.down.circle" large:YES
                                                    target:self
                                                    action:@selector(downgrade:)];
  NSString* const keep = self.downgradeButton.title;
  CGFloat w = 120;
  for (NSString* t in @[ @"Download", @"Downgrade" ]) {
    self.downgradeButton.title = t;
    w = std::max(w, self.downgradeButton.intrinsicContentSize.width);
  }
  for (NSString* t in @[ @"Downloading", @"Checking", @"Downgrading" ]) {
    self.downgradeButton.busy = YES;
    self.downgradeButton.title = t;
    w = std::max(w, self.downgradeButton.intrinsicContentSize.width);
    self.downgradeButton.busy = NO;
  }
  self.downgradeButton.title = keep;
  [self.downgradeButton.widthAnchor constraintEqualToConstant:std::ceil(w)].active = YES;
  self.downgradeButton.toolTip = @"Downloads Open Downgrader's patches (839 MB) once; your copy of the game is "
                                 @"downgraded when it's compiled. Your folder isn't changed.";
  self.downgradeRow = self.downgradeButton;
  return self.downgradeButton;
}

- (void)downgradeCopy {
  if (self.task || self.download || self.downgradeStep) return;
  [self save];
  if (![self prepareWorkspace]) {
    [self refresh];
    return;
  }
  NSString* dir = self.gameDir;
  self.downgradeFailed = nil;
  self.buildOutcome = nil;
  self.stepBox.step.stringValue = @"Downgrading your copy";
  self.stepBox.count.stringValue = @"";
  [self.stepBox setEstimate:nil];
  NSArray* args = @[
    @"/bin/bash", @"-c", kMakeCopy, @"make-copy", GameCopyDir(), dir, CopyMark(dir), PatchesDir(), kExeSHA256
  ];
  self.cloneFrom = dir, self.cloneTo = [GameCopyDir() stringByAppendingString:@".new"];
  [self run:@"downgrade" args:args in:self.workspace done:^(int status) {
    if (status != 0)
      self.downgradeFailed = status < 0 ? nil : @"the copy couldn't be downgraded: Logs has why";
    [self refresh];
  }];
}

- (void)downgrade:(id)sender {
  if (PatchesManifest()) {
    [self downgradeCopy];
    return;
  }
  if (self.download || self.downgradeStep) return;
  self.downgradeFailed = nil;
  [NSFileManager.defaultManager createDirectoryAtPath:DowngraderDir() withIntermediateDirectories:YES attributes:nil
                                                error:nil];
  NSString* zip = [DowngraderDir() stringByAppendingPathComponent:@"Patches_v2.1.zip"];
  if ([NSFileManager.defaultManager fileExistsAtPath:zip]) {
    [self unpackPatches:zip];
    return;
  }
  NSString* given = [NSUserDefaults.standardUserDefaults stringForKey:@"DowngraderURL"];
  NSURL* url = [NSURL URLWithString:given.length ? given : kPatchesURL];
  self.downgradeStep = @"Downloading Open Downgrader's patches";
  self.downgradeCount = @"";
  self.countStartTime = 0;
  [self.stepBox setEstimate:nil];
  self.progress.indeterminate = NO;
  self.progress.doubleValue = 0;
  self.download = [MacAndreasDownload new];
  self.download.destination = zip;
  __weak MacAndreasLauncher* weak = self;
  self.download.progress = ^(int64_t done, int64_t total) {
    MacAndreasLauncher* me = weak;
    const int64_t all = total > 0 ? total : kPatchesBytes;
    me.progress.indeterminate = NO;
    me.progress.doubleValue = double(done) / double(all);
    me.downgradeCount = DownloadText(done, all);
    me.stepBox.count.stringValue = me.downgradeCount;
    [me noteProgress:done >> 20 of:all >> 20];
  };
  self.download.done = ^(NSString* path, NSString* error) {
    MacAndreasLauncher* me = weak;
    me.download = nil;
    if (path) {
      [me unpackPatches:path];
    } else {
      me.downgradeStep = nil;
      me.downgradeFailed = error;
      [me refresh];
    }
  };
  [self.download start:url];
  [self refresh];
}

- (void)unpackPatches:(NSString*)zip {
  self.downgradeStep = @"Checking and unpacking its patches";
  self.downgradeCount = @"";
  [self.stepBox setEstimate:nil];
  [self startPhases:@"patches" first:self.downgradeStep];
  [self refresh];
  __weak MacAndreasLauncher* weak = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSFileManager* fm = NSFileManager.defaultManager;
    NSString* error = nil;
    if (![Sha256(zip) isEqualToString:kPatchesSHA256]) {
      error = @"the archive isn't the one Open Downgrader publishes (its SHA-256 differs)";
    } else {
      dispatch_async(dispatch_get_main_queue(), ^{
        weak.phaseNote = @"Unpacking its patches";
        [weak tickPhase];
      });
      NSString* tmp = [DowngraderDir() stringByAppendingPathComponent:[NSString stringWithFormat:@".unpack-%d", getpid()]];
      [fm removeItemAtPath:tmp error:nil];
      NSTask* t = [NSTask new];
      t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ditto"];
      t.arguments = @[ @"-x", @"-k", zip, tmp ];
      t.standardOutput = t.standardError = [NSFileHandle fileHandleWithNullDevice];
      if ([t launchAndReturnError:nil]) [t waitUntilExit];
      NSString* root = nil;
      for (NSString* r in @[ tmp, [tmp stringByAppendingPathComponent:@"Patches"] ])
        if ([fm fileExistsAtPath:[r stringByAppendingPathComponent:@"manifest.json"]]) root = r;
      for (NSString* n in root ? @[] : [fm contentsOfDirectoryAtPath:tmp error:nil])
        if ([fm fileExistsAtPath:[[tmp stringByAppendingPathComponent:n] stringByAppendingPathComponent:@"manifest.json"]])
          root = [tmp stringByAppendingPathComponent:n];
      if (t.terminationStatus != 0 || !root) {
        error = @"its archive couldn't be unpacked";
      } else {
        [fm removeItemAtPath:PatchesDir() error:nil];
        if (![fm moveItemAtPath:root toPath:PatchesDir() error:nil]) error = @"its patches couldn't be put in place";
        else if (!PatchesManifest()) error = @"its patches aren't the release MacAndreas knows, or aren't whole";
      }
      [fm removeItemAtPath:tmp error:nil];
    }
    [fm removeItemAtPath:zip error:nil];
    if (error) [fm removeItemAtPath:PatchesDir() error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      [me endPhases:error == nil];
      me.downgradeStep = nil;
      me.downgradeFailed = error;
      [me refresh];
    });
  });
}

- (void)selectInstall:(NSButton*)sender {
  if (self.task) return;
  [self setGame:[NSURL fileURLWithPath:sender.identifier]];
}

- (void)toggleDetails:(id)sender {
  if (sender) self.detailsOpen = !self.detailsOpen;
  self.details.hidden = !self.detailsOpen;
  self.logCopyButton.hidden = !self.detailsOpen;
  if (!self.detailsOpen) self.logNewer.hidden = YES;
  self.detailsToggle.image =
      [[NSImage imageWithSystemSymbolName:self.detailsOpen ? @"chevron.down" : @"chevron.right"
                 accessibilityDescription:nil]
          imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:13
                                                                                      weight:NSFontWeightSemibold]];
}

- (void)setBadge:(MacAndreasBadge*)b ok:(BOOL)ok bad:(BOOL)bad {
  b.done = ok;
  b.color = ok ? NSColor.systemGreenColor : bad ? NSColor.systemOrangeColor : NSColor.controlAccentColor;
  b.needsDisplay = YES;
}

- (NSStackView*)list {
  NSStackView* l = [NSStackView new];
  l.orientation = NSUserInterfaceLayoutOrientationVertical;
  l.alignment = NSLayoutAttributeLeading;
  l.spacing = 2;
  return l;
}

- (NSScrollView*)scrolling:(NSStackView*)list {
  NSScrollView* sv = [NSScrollView new];
  sv.hasVerticalScroller = YES;
  sv.drawsBackground = NO;
  sv.borderType = NSNoBorder;
  MacAndreasFlippedView* doc = [MacAndreasFlippedView new];
  list.translatesAutoresizingMaskIntoConstraints = NO;
  [doc addSubview:list];
  doc.translatesAutoresizingMaskIntoConstraints = NO;
  sv.documentView = doc;
  [NSLayoutConstraint activateConstraints:@[
    [list.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor],
    [list.topAnchor constraintEqualToAnchor:doc.topAnchor],
    [list.bottomAnchor constraintEqualToAnchor:doc.bottomAnchor constant:-14],
    [doc.widthAnchor constraintEqualToAnchor:sv.contentView.widthAnchor],
  ]];
  return sv;
}

- (void)addHead:(NSString*)head note:(NSString*)note to:(NSStackView*)list width:(CGFloat)width {
  NSTextField* h = [NSTextField labelWithString:head];
  h.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
  if (list.views.count) [list setCustomSpacing:18 afterView:list.views.lastObject];
  [list addArrangedSubview:h];
  NSView* last = h;
  if (note.length) {
    last = Note(note, width);
    [list addArrangedSubview:last];
  }
  [list setCustomSpacing:12 afterView:last];
}

- (void)addRow:(NSString*)title
        credit:(NSString*)credit
         about:(NSString*)about
       control:(NSView*)control
        indent:(CGFloat)indent
            to:(NSStackView*)list
         width:(CGFloat)width {
  [self addRow:title version:nil credit:credit about:about control:control indent:indent to:list width:width];
}

- (void)addRow:(NSString*)title
       version:(NSString*)version
        credit:(NSString*)credit
         about:(NSString*)about
       control:(NSView*)control
        indent:(CGFloat)indent
            to:(NSStackView*)list
         width:(CGFloat)width {
  if ([list.identifier isEqualToString:@"boxed"]) {
    if (self.ownBoxes) indent = 0;
    if (indent > 0 && self.lastBoxIn == list && self.lastBoxRows) {
      list = self.lastBoxRows;
    } else {
      NSStackView* rows = [self modBoxIn:list width:width + 36];
      self.lastBoxIn = list;
      self.lastBoxRows = rows;
      list = rows;
    }
  }
  NSArray* links = self.titleLinks;
  self.titleLinks = nil;
  NSAttributedString* line = TitleLine(title, version, credit, links);
  NSView* pill = nil;
  if (self.rowIsNew) {
    pill = [NSTextField labelWithAttributedString:NewPill()];
    self.rowIsNew = NO;
  }
  NSTextField* name = [NSTextField labelWithAttributedString:line];
  if (IsDateVersion(version)) {
    if (!self.dateNames) self.dateNames = [NSMapTable weakToStrongObjectsMapTable];
    [self.dateNames setObject:@[ title, version, credit ?: @"", links ?: @[] ] forKey:name];
  }
  const CGFloat textWidth = std::max<CGFloat>(160, width - indent - control.fittingSize.width - 24);
  self.textWidth = textWidth;
  self.lastName = name;
  name.lineBreakMode = NSLineBreakByTruncatingTail;
  name.usesSingleLineMode = YES;
  const BOOL modRow = self.buildingMods && self.rowIsMod;
  if (modRow) {
    name.selectable = YES;
    name.allowsEditingTextAttributes = YES;
    [self.modNames addObject:name];
  }
  self.rowIsMod = NO;
  NSView* sites = links.count ? SiteLinks(links) : nil;
  self.lastSites = sites;
  NSView* needs = nil;
  if (NSString* words = self.titleNeeds) {
    NSTextField* dot = [NSTextField labelWithString:@"·"];
    NSTextField* text = [NSTextField labelWithString:words];
    for (NSTextField* t in @[ dot, text ]) {
      t.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
      t.textColor = NSColor.secondaryLabelColor;
    }
    if ([words rangeOfString:@"^Needs CLEO(\\+| and CLEO\\+)?$" options:NSRegularExpressionSearch].location != NSNotFound)
      text.toolTip = @"Installed with it, even while switched off.";
    NSStackView* h = [NSStackView stackViewWithViews:@[ dot, text ]];
    h.spacing = 4;
    h.alignment = NSLayoutAttributeFirstBaseline;
    [h setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    needs = h;
    self.titleNeeds = nil;
  }
  FluidWrap(name, textWidth - (self.titleAccessory ? self.titleAccessory.fittingSize.width + 8 : 0) -
                                 (sites ? sites.fittingSize.width + 4 : 0) - (needs ? needs.fittingSize.width + 4 : 0) -
                                 (pill ? pill.fittingSize.width + 6 : 0));
  name.maximumNumberOfLines = 1;
  NSTextField* byLine = nil;
  self.lastCreditBelow = NO;
  if (credit.length && std::ceil(line.size.width) > name.preferredMaxLayoutWidth) {
    NSMutableAttributedString* shorter = [TitleLine(title, version, nil, links) mutableCopy];
    name.attributedStringValue = shorter;
    byLine = [NSTextField wrappingLabelWithString:[NSString stringWithFormat:@"by %@", credit]];
    NSFont* small = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    byLine.font = [NSFontManager.sharedFontManager convertFont:small toHaveTrait:NSItalicFontMask];
    byLine.textColor = NSColor.secondaryLabelColor;
    FluidWrap(byLine, textWidth);
    byLine.maximumNumberOfLines = 2;
    if (modRow) byLine.selectable = YES;
    self.lastCreditBelow = YES;
    if (NSArray* d = [self.dateNames objectForKey:name]) [self.dateNames setObject:@[ d[0], d[1], @"", d[3] ] forKey:name];
  }
  [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* below = [NSStackView new];
  below.orientation = NSUserInterfaceLayoutOrientationVertical;
  below.alignment = NSLayoutAttributeLeading;
  below.spacing = 2;
  if (byLine) [below addArrangedSubview:byLine];
  if (about.length) {
    NSTextField* what = Note(about, textWidth);
    if (self.wrapAbout) {
      what.maximumNumberOfLines = 2;
      what.cell.truncatesLastVisibleLine = YES;
    } else {
      what.maximumNumberOfLines = 2;
      if ([NSUserDefaults.standardUserDefaults boolForKey:@"ListLongRows"] &&
          std::ceil(what.attributedStringValue.size.width) > textWidth)
        fprintf(stderr, "long row: %s | %s\n", title.UTF8String, about.UTF8String);
    }
    if (modRow) what.selectable = YES;
    [below addArrangedSubview:what];
  }
  below.hidden = !below.arrangedSubviews.count;
  NSView* head = name;
  if (sites || needs || pill) {
    NSView* rest = [NSView new];
    [rest setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [rest setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [name setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSMutableArray* parts = [NSMutableArray arrayWithObject:name];
    for (NSView* v in @[ sites ?: (id)NSNull.null, pill ?: (id)NSNull.null, needs ?: (id)NSNull.null ])
      if ([v isKindOfClass:NSView.class]) {
        [v setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [parts addObject:v];
      }
    [parts addObject:rest];
    NSStackView* h = [NSStackView stackViewWithViews:parts];
    h.spacing = 4;
    h.alignment = NSLayoutAttributeFirstBaseline;
    head = h;
  }
  if (self.titleAccessory) {
    NSStackView* h = [NSStackView stackViewWithViews:@[ head, self.titleAccessory ]];
    h.spacing = 8;
    h.alignment = NSLayoutAttributeCenterY;
    head = h;
    self.titleAccessory = nil;
  }
  NSView* lead = nil;
  NSView* dropdown = nil;
  if (NSView* details = self.rowDetails) {
    self.rowDetails = nil;
    NSButton* chev = [NSButton buttonWithImage:[[NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:@"What it covers"]
                                                   imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightSemibold]]
                                        target:self
                                        action:@selector(toggleModDetails:)];
    chev.bordered = NO;
    chev.refusesFirstResponder = YES;
    chev.focusRingType = NSFocusRingTypeNone;
    [(NSButtonCell*)chev.cell setHighlightsBy:NSNoCellMask];
    chev.contentTintColor = NSColor.secondaryLabelColor;
    chev.toolTip = @"What it covers";
    MacAndreasCard* tile = [MacAndreasCard new];
    tile.radius = 9;
    chev.translatesAutoresizingMaskIntoConstraints = NO;
    [tile addSubview:chev];
    [NSLayoutConstraint activateConstraints:@[
      [chev.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor], [chev.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor],
      [chev.topAnchor constraintEqualToAnchor:tile.topAnchor], [chev.bottomAnchor constraintEqualToAnchor:tile.bottomAnchor],
    ]];
    if (!self.detailsOf) self.detailsOf = [NSMapTable weakToWeakObjectsMapTable];
    [self.detailsOf setObject:details forKey:chev];
    details.hidden = YES;
    dropdown = details;
    lead = tile;
  }
  NSStackView* summary = [NSStackView stackViewWithViews:@[ head, below ]];
  summary.orientation = NSUserInterfaceLayoutOrientationVertical;
  summary.alignment = NSLayoutAttributeLeading;
  summary.spacing = 3;
  NSStackView* words = summary;
  if (dropdown) {
    words = [NSStackView stackViewWithViews:@[ summary, dropdown ]];
    words.orientation = NSUserInterfaceLayoutOrientationVertical;
    words.alignment = NSLayoutAttributeLeading;
    words.spacing = 8;
  }
  NSStackView* text = words;
  if (lead) {
    text = [NSStackView stackViewWithViews:@[ lead, words ]];
    text.spacing = 12;
    text.alignment = NSLayoutAttributeTop;
    lead.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
      [lead.widthAnchor constraintEqualToConstant:32],
      [lead.heightAnchor constraintEqualToConstant:32],
    ]];
    NSLayoutConstraint* mid = [lead.centerYAnchor constraintEqualToAnchor:summary.centerYAnchor];
    mid.priority = NSLayoutPriorityDefaultHigh;
    mid.active = YES;
    [lead.topAnchor constraintGreaterThanOrEqualToAnchor:text.topAnchor].active = YES;
  }
  NSView* gap = [NSView new];
  [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* row = [NSStackView stackViewWithViews:@[ text, gap, control ]];
  row.alignment = NSLayoutAttributeCenterY;
  row.spacing = 10;
  row.edgeInsets = NSEdgeInsetsMake(0, indent, 0, 0);
  FluidC(row, width).active = YES;
  [list addArrangedSubview:row];
  [list setCustomSpacing:14 afterView:row];
  if (dropdown || modRow) {
    row.alignment = NSLayoutAttributeTop;
    NSLayoutConstraint* mid = [control.centerYAnchor constraintEqualToAnchor:summary.centerYAnchor];
    mid.priority = NSLayoutPriorityDefaultHigh;
    mid.active = YES;
    [control.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor].active = YES;
  }
  self.lastWords = words;
  self.lastBelow = below;
  self.lastRow = row;
  if (!self.rowWords) self.rowWords = [NSMapTable weakToStrongObjectsMapTable];
  [self.rowWords setObject:@[ title ?: @"", credit ?: @"" ] forKey:row];
}

- (void)addLine:(NSView*)line to:(NSStackView*)list width:(CGFloat)width {
  if ([list.identifier isEqualToString:@"boxed"]) list = [self modBoxIn:list width:width + 36];
  [list addArrangedSubview:line];
}

- (NSView*)modDetails:(const Extra&)x width:(CGFloat)width {
  static NSDictionary<NSString*, NSArray*>* own = @{
    @"Night Sky" : @[ @"The stars, planets and Milky Way where they really are, at the game's time and date",
                      @"The moon in its real place and phase, its light washing out the faint stars",
                      @"Meteors on their real nights, and the moon's shadows at night" ],
    @"Enhanced Photo Camera" : @[ @"The photo camera as a 1992 pro SLR: modes, shutter, aperture, film speed, exposure",
                                  @"A viewfinder with a light meter and zoom marks",
                                  @"Long exposures that gather Night Sky's stars" ],
    @"3D Birds" : @[ @"The birds as 3D models, wings beating and folding",
                     @"Birds that steer clear of buildings and objects",
                     @"With The Birds Update, its birds in 3D" ],
    @"Mac Essentials Patch" : @[
      @"Every resolution your Mac offers, starting at your display's own",
      @"Widescreen: your screen's true shape and a wider view, the HUD kept in its own shape",
      @"The splash screens at 4:3 between black bars",
      @"VSYNC, anisotropic filtering and Streamer Mode in the game's menus",
      @"Sharper real-time shadows, and ULTRA quality with an HD texture mod",
      @"A smooth heat-haze shimmer instead of moving bars",
      @"Rain puts fires out, slowly, their flames shrinking a step at a time",
      @"Characters no longer washed out white in cutscenes",
      @"The Mac's keys, with help boxes the first times you drive",
      @"Trackpad: click to aim and keep aiming, click again to stop; a mouse aims while held",
      @"A two-finger swipe on a trackpad changes the radio station",
      @"Room for big map mods, and no crash on quit with mods" ],
    @"RainFX" : @[ @"Puddles that form in the rain and dry after it",
                   @"Rings where the drops fall in the puddles",
                   @"Drops on the screen, more on a bike or in an open car" ],
  };
  NSArray* covers = x.covers.count ? x.covers : own[x.title];
  NSArray<NSDictionary*>* files = x.pack.length && self.workspace.length ? ReplacedByPack(self.workspace)[x.pack] : nil;
  if (!covers.count && !x.duplicates.count && !x.kept.count && !files.count && !x.images.count) return nil;
  NSStackView* v = [NSStackView new];
  v.orientation = NSUserInterfaceLayoutOrientationVertical;
  v.alignment = NSLayoutAttributeLeading;
  v.spacing = 2;
  v.edgeInsets = NSEdgeInsetsMake(6, 0, 4, 0);
  NSFont* small = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  NSTextField* (^head)(NSString*) = ^NSTextField*(NSString* t) {
    NSTextField* f = [NSTextField labelWithString:t];
    f.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold];
    f.textColor = NSColor.secondaryLabelColor;
    if (v.arrangedSubviews.count) [v setCustomSpacing:6 afterView:v.arrangedSubviews.lastObject];
    [v addArrangedSubview:f];
    return f;
  };
  NSTextField* (^bullet)(NSString*, NSColor*) = ^NSTextField*(NSString* t, NSColor* c) {
    NSTextField* dot = [NSTextField labelWithString:@"•"];
    NSTextField* f = [NSTextField wrappingLabelWithString:t];
    for (NSTextField* l in @[ dot, f ]) {
      l.font = small;
      l.textColor = c;
    }
    FluidWrap(f, width - 16);
    NSStackView* h = [NSStackView stackViewWithViews:@[ dot, f ]];
    h.spacing = 5;
    h.alignment = NSLayoutAttributeFirstBaseline;
    [v addArrangedSubview:h];
    return f;
  };
  if (covers.count) {
    head(@"What it covers");
    for (NSString* t in covers) bullet(t, NSColor.secondaryLabelColor);
  }
  if (!self.detailLines) self.detailLines = [NSMutableArray new];
  NSMutableOrderedSet* packs = [NSMutableOrderedSet new];
  for (NSDictionary* d in x.duplicates) [packs addObject:d[@"pack"]];
  for (NSString* pack in packs) {
    NSTextField* h = head(@"");
    NSMutableArray* lines = [NSMutableArray new];
    for (NSDictionary* d in x.duplicates)
      if ([d[@"pack"] isEqualToString:pack]) [lines addObject:bullet(d[@"text"], NSColor.secondaryLabelColor)];
    [self.detailLines addObject:@{@"head" : h, @"lines" : lines, @"pack" : pack}];
  }
  if (x.kept.count) {
    head(@"Its own").textColor = NSColor.systemGreenColor;
    for (NSString* t in x.kept) bullet(t, NSColor.systemGreenColor);
  }
  if (x.images.count) {
    NSStackView* pics = [NSStackView new];
    pics.spacing = 8;
    pics.identifier = @"pictures";
    for (NSString* u in x.images) {
      NSButton* b = [NSButton new];
      b.bordered = NO;
      b.title = @"";
      b.imageScaling = NSImageScaleProportionallyUpOrDown;
      b.identifier = u;
      b.toolTip = @"Opens the picture in your browser";
      b.target = self;
      b.action = @selector(openPicture:);
      b.wantsLayer = YES;
      b.layer.cornerRadius = 6;
      b.layer.masksToBounds = YES;
      b.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.06].CGColor;
      [b.widthAnchor constraintEqualToConstant:160].active = YES;
      [b.heightAnchor constraintEqualToConstant:90].active = YES;
      [pics addArrangedSubview:b];
    }
    [v insertArrangedSubview:pics atIndex:0];
    [v setCustomSpacing:10 afterView:pics];
  }
  if (!files.count) return v;
  long long only = 0, won = 0, lost = 0, over = 0, game = 0;
  NSInteger nOwn = 0, nWon = 0, nLost = 0, nOver = 0, nNew = 0;
  for (NSDictionary* r in files) {
    const long long b = [r[@"mine"] longLongValue];
    if (![(NSArray*)r[@"others"] count]) only += b, nOwn++;
    else if ([r[@"kept"] isEqualToString:x.pack]) won += b, nWon++;
    else lost += b, nLost++;
    if (r[@"game"] == NSNull.null) nNew++;
    else nOver++, over += b, game += [r[@"game"] longLongValue];
  }
  head(@"Its files beside the other mods'");
  MacAndreasFileBar* bar = [MacAndreasFileBar new];
  bar.parts = @[ @(only), @(won), @(lost) ];
  [bar.heightAnchor constraintEqualToConstant:10].active = YES;
  FluidC(bar, width - 16);
  [v addArrangedSubview:bar];
  [v setCustomSpacing:6 afterView:bar];
  NSMutableArray* legend = [NSMutableArray new];
  if (nOwn)
    [legend addObject:@[ [NSString stringWithFormat:@"Only this mod's: %ld files, %@", (long)nOwn, BytesText(only)],
                         NSColor.systemGreenColor ]];
  if (nWon)
    [legend addObject:@[ [NSString stringWithFormat:@"Another mod has them too, this mod's used: %ld files, %@",
                                                    (long)nWon, BytesText(won)],
                         NSColor.systemBlueColor ]];
  if (nLost)
    [legend addObject:@[ [NSString stringWithFormat:@"Another mod's used instead: %ld files, %@", (long)nLost,
                                                    BytesText(lost)],
                         NSColor.systemOrangeColor ]];
  for (NSArray* l in legend) bullet(l[0], NSColor.secondaryLabelColor);
  for (NSUInteger i = 0; i < legend.count; i++) {
    NSStackView* h = (NSStackView*)v.arrangedSubviews[v.arrangedSubviews.count - legend.count + i];
    ((NSTextField*)h.arrangedSubviews.firstObject).textColor = legend[i][1];
  }
  bullet([NSString stringWithFormat:@"Over %ld of the game's files (%@ in place of %@), %ld new", (long)nOver,
                                    BytesText(over), BytesText(game), (long)nNew],
         NSColor.secondaryLabelColor);
  NSSegmentedControl* tabs = [NSSegmentedControl segmentedControlWithLabels:@[ @"Details", @"Compare" ]
                                                                trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                      target:self
                                                                      action:@selector(modDetailsTab:)];
  tabs.selectedSegment = 0;
  tabs.controlSize = NSControlSizeSmall;
  NSStackView* whole = [NSStackView stackViewWithViews:@[ tabs, v ]];
  whole.orientation = NSUserInterfaceLayoutOrientationVertical;
  whole.alignment = NSLayoutAttributeLeading;
  whole.spacing = 8;
  whole.edgeInsets = NSEdgeInsetsMake(6, 0, 0, 0);
  v.edgeInsets = NSEdgeInsetsMake(0, 0, 4, 0);
  if (!self.compareOf) self.compareOf = [NSMapTable weakToStrongObjectsMapTable];
  [self.compareOf setObject:@{@"details" : v, @"whole" : whole, @"pack" : x.pack, @"files" : files,
                              @"less" : @(gLayoutWidth - width)}
                     forKey:tabs];
  return whole;
}
- (void)modDetailsTab:(NSSegmentedControl*)tabs {
  NSMutableDictionary* e = [[self.compareOf objectForKey:tabs] mutableCopy];
  if (!e) return;
  NSStackView* whole = e[@"whole"];
  NSView* compare = e[@"compare"];
  if (tabs.selectedSegment == 1 && !compare) {
    compare = [self compareView:e[@"files"] pack:e[@"pack"] width:gLayoutWidth - [e[@"less"] doubleValue]];
    e[@"compare"] = compare;
    [self.compareOf setObject:e forKey:tabs];
    [whole addArrangedSubview:compare];
  }
  ((NSView*)e[@"details"]).hidden = tabs.selectedSegment != 0;
  compare.hidden = tabs.selectedSegment != 1;
}
- (NSView*)compareView:(NSArray<NSDictionary*>*)files pack:(NSString*)pack width:(CGFloat)width {
  MacAndreasCompare* c = [MacAndreasCompare new];
  c.pack = pack;
  c.all = files;
  NSInteger shared = 0;
  for (NSDictionary* r in files) shared += [(NSArray*)r[@"others"] count] ? 1 : 0;
  c.sharedOnly = shared > 0;
  NSTableView* t = [NSTableView new];
  t.usesAlternatingRowBackgroundColors = YES;
  t.rowHeight = 20;
  t.style = NSTableViewStyleInset;
  t.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  const struct { NSString* key; NSString* title; CGFloat share; BOOL up; } cols[] = {
      {@"path", @"File", 0.30, YES},  {@"mine", @"This mod", 0.11, NO}, {@"others", @"Also from", 0.29, NO},
      {@"kept", @"Used", 0.18, YES},  {@"game", @"The game's", 0.12, NO},
  };
  const CGFloat room = std::max<CGFloat>(400, width - 16 - 40 - 5 * 18);
  for (const auto& col : cols) {
    NSTableColumn* tc = [[NSTableColumn alloc] initWithIdentifier:col.key];
    tc.title = col.title;
    tc.width = std::floor(room * col.share);
    tc.minWidth = 50;
    tc.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:col.key ascending:col.up];
    [t addTableColumn:tc];
  }
  t.dataSource = c;
  t.delegate = c;
  c.table = t;
  [c refilter];
  NSScrollView* sv = [NSScrollView new];
  sv.documentView = t;
  sv.hasVerticalScroller = YES;
  sv.hasHorizontalScroller = YES;
  sv.autohidesScrollers = YES;
  sv.borderType = NSNoBorder;
  sv.drawsBackground = NO;
  [sv.heightAnchor constraintEqualToConstant:std::min<CGFloat>(280, 28 + 20 * CGFloat(std::max<NSUInteger>(c.rows.count, 3)))]
      .active = YES;
  FluidC(sv, width - 16);
  NSSegmentedControl* which = [NSSegmentedControl segmentedControlWithLabels:@[ @"Shared with other mods", @"All its files" ]
                                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                       target:self
                                                                       action:@selector(compareFilter:)];
  which.controlSize = NSControlSizeSmall;
  which.selectedSegment = c.sharedOnly ? 0 : 1;
  [which setEnabled:shared > 0 forSegment:0];
  NSTextField* sum = [NSTextField labelWithString:[NSString stringWithFormat:@"%ld files, %ld of them other mods give too",
                                                                             (long)files.count, (long)shared]];
  sum.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  sum.textColor = NSColor.secondaryLabelColor;
  NSStackView* top = [NSStackView stackViewWithViews:@[ which, sum ]];
  top.spacing = 12;
  NSStackView* box = [NSStackView stackViewWithViews:@[ top, sv ]];
  box.orientation = NSUserInterfaceLayoutOrientationVertical;
  box.alignment = NSLayoutAttributeLeading;
  box.spacing = 6;
  box.edgeInsets = NSEdgeInsetsMake(0, 0, 4, 0);
  if (!self.compares) self.compares = [NSMutableArray new];
  [self.compares addObject:c];
  if (!self.compareFilters) self.compareFilters = [NSMapTable weakToStrongObjectsMapTable];
  [self.compareFilters setObject:c forKey:which];
  return box;
}
- (void)compareFilter:(NSSegmentedControl*)which {
  MacAndreasCompare* c = [self.compareFilters objectForKey:which];
  c.sharedOnly = which.selectedSegment == 0;
  [c refilter];
}
- (void)openPicture:(NSButton*)b {
  if (NSURL* u = [NSURL URLWithString:b.identifier]) [NSWorkspace.sharedWorkspace openURL:u];
}
- (void)loadPicturesIn:(NSView*)root {
  NSStackView* pics = nil;
  NSMutableArray* todo = [NSMutableArray arrayWithObject:root];
  while (todo.count && !pics) {
    NSView* v = todo.lastObject;
    [todo removeLastObject];
    if ([v.identifier isEqualToString:@"pictures"] && [v isKindOfClass:NSStackView.class]) pics = (NSStackView*)v;
    [todo addObjectsFromArray:v.subviews];
  }
  NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas/mod-pictures"];
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  for (NSButton* b in pics.arrangedSubviews) {
    if (![b isKindOfClass:NSButton.class] || b.image) continue;
    NSString* u = b.identifier;
    NSString* name = [NSString stringWithFormat:@"%lx", (unsigned long)u.hash];
    NSString* file = [dir stringByAppendingPathComponent:name];
    if (NSImage* img = [[NSImage alloc] initWithContentsOfFile:file]) {
      b.image = img;
      continue;
    }
    NSURL* url = [NSURL URLWithString:u];
    if (!url) continue;
    __weak NSButton* wb = b;
    [[NSURLSession.sharedSession dataTaskWithURL:url
                               completionHandler:^(NSData* data, NSURLResponse* r, NSError* err) {
                                 NSImage* img = data.length ? [[NSImage alloc] initWithData:data] : nil;
                                 if (!img) return;
                                 [data writeToFile:file atomically:YES];
                                 dispatch_async(dispatch_get_main_queue(), ^{ wb.image = img; });
                               }] resume];
  }
}
- (void)showModDetails {
  for (NSDictionary* e in self.detailLines) {
    NSString* pack = e[@"pack"];
    const BOOL on = PackOnNow(pack);
    NSTextField* h = e[@"head"];
    NSString* words = on ? [NSString stringWithFormat:@"Already in %@: left out", PackTitle(pack)]
                         : [NSString stringWithFormat:@"Back in: %@ is off", PackTitle(pack)];
    if (![h.stringValue isEqualToString:words]) h.stringValue = words;
    h.textColor = on ? NSColor.secondaryLabelColor : NSColor.systemGreenColor;
    for (NSTextField* l in e[@"lines"]) l.textColor = on ? NSColor.tertiaryLabelColor : NSColor.systemGreenColor;
  }
}
- (void)toggleModDetails:(NSButton*)sender {
  NSView* d = [self.detailsOf objectForKey:sender];
  if (!d) return;
  d.hidden = !d.hidden;
  if (!d.hidden) [self loadPicturesIn:d];
  sender.image = [[NSImage imageWithSystemSymbolName:d.hidden ? @"chevron.right" : @"chevron.down"
                            accessibilityDescription:@"What it covers"]
      imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightSemibold]];
  if (!d.hidden) [self showModDetails];
}

- (void)toggleModSettings:(NSButton*)sender {
  NSArray* e = self.modSettings[sender.identifier];
  NSStackView* panel = e[1];
  if (!panel) return;
  if (!panel.arrangedSubviews.count) {
    NSView* controls = sender.superview, *row = controls.superview;
    const CGFloat w = NSWidth(row.frame) - 44 - 20 - NSWidth(controls.frame);
    [self fillModSettings:sender.identifier into:panel width:std::max<CGFloat>(300, w)];
  }
  panel.hidden = !panel.hidden;
}
- (void)fillModSettings:(NSString*)pack into:(NSStackView*)panel width:(CGFloat)w {
  const BOOL wasMods = self.buildingMods, wasBoxes = self.ownBoxes;
  self.buildingMods = NO;
  self.ownBoxes = NO;
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  if ([pack isEqualToString:@"skygfx"]) {
    for (size_t i = 1; i < std::size(kSkyGfx); i++) [self addExtra:kSkyGfx[i] to:panel width:w];
    self.skyControls = [NSMutableArray new];
    for (const SkyChoice& ch : kSkyChoices) {
      NSString* k = [@"SkyGfx." stringByAppendingString:ch.key];
      NSInteger v = [d objectForKey:k] ? [d integerForKey:k] : ch.def;
      NSPopUpButton* pop = [self popup:ch.values selected:std::min<NSInteger>(v, NSInteger(ch.values.count) - 1)];
      pop.identifier = k;
      [pop.widthAnchor constraintEqualToConstant:kPopupWidth].active = YES;
      [self.skyControls addObject:pop];
      [self addRow:ch.title credit:nil about:ch.about control:pop indent:22 to:panel width:w];
    }
    for (const SkySlider& sl : kSkySliders) {
      NSView* control = [self settingSlider:sl key:[@"SkyGfx." stringByAppendingString:sl.key] into:self.skyControls];
      [self addRow:sl.title credit:nil about:sl.about control:control indent:22 to:panel width:w];
    }
  } else {
    for (size_t i = 1; i < std::size(kRainFX); i++) [self addExtra:kRainFX[i] to:panel width:w];
    self.rainControls = [NSMutableArray new];
    for (const SkySlider& sl : kRainSliders) {
      NSView* control = [self settingSlider:sl key:[@"RainFX." stringByAppendingString:sl.key] into:self.rainControls];
      [self addRow:sl.title credit:nil about:sl.about control:control indent:22 to:panel width:w];
    }
  }
  self.buildingMods = wasMods;
  self.ownBoxes = wasBoxes;
  [self extraChanged:nil];
}

- (void)addExtra:(const Extra&)x to:(NSStackView*)list width:(CGFloat)width {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  MacAndreasToggle* toggle = [MacAndreasToggle new];
  toggle.target = self;
  toggle.action = @selector(extraChanged:);
  toggle.state = ExtraOn(d, x) ? NSControlStateValueOn : NSControlStateValueOff;
  toggle.enabled = x.key != nil && x.missing == nil;
  toggle.identifier = x.key ?: @"";
  NSView* barred = [self barBeside:toggle];
  NSView* control = barred;
  const BOOL fromPage = x.pack && ModSources()[x.pack] != nil;
  const BOOL recommended = [x.pack isEqualToString:@"graphics"];
  const BOOL waiting = fromPage && !x.missing && !ModDownloaded(x.pack);
  if (waiting) {
    toggle.enabled = NO;
    toggle.needsDownload = YES;
    toggle.state = NSControlStateValueOff;
  }
  if (fromPage && !recommended) {
    NSButton* link = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"arrow.up.right.square"
                                                         accessibilityDescription:@"Download page"]
                                        target:self
                                        action:@selector(openModPage:)];
    link.bordered = NO;
    link.identifier = x.pack;
    link.toolTip = [NSString stringWithFormat:@"Download %@ from its page", ModSources()[x.pack][@"title"]];
    NSStackView* both = [NSStackView stackViewWithViews:@[ link, control ]];
    both.spacing = 8;
    control = both;
  }
  if (x.follow) {
    MacAndreasButton* update = [MacAndreasButton buttonWithTitle:@"Update" symbol:@"arrow.down.circle.fill" large:NO
                                                           target:self
                                                           action:@selector(checkOrUpdate:)];
    update.fill = DarkerColor(NSColor.systemGreenColor, 0.25);
    update.identifier = x.follow;
    self.updateButtons[x.follow] = update;
    MacAndreasProgress* bar = [MacAndreasProgress new];
    [bar.heightAnchor constraintEqualToConstant:3].active = YES;
    bar.alphaValue = 0;
    self.updateBars[x.follow] = bar;
    NSView* above = [NSView new];
    [above.heightAnchor constraintEqualToConstant:3].active = YES;
    NSStackView* column = [NSStackView stackViewWithViews:@[ above, update, bar ]];
    column.orientation = NSUserInterfaceLayoutOrientationVertical;
    column.spacing = 3;
    column.detachesHiddenViews = NO;
    [bar.widthAnchor constraintEqualToAnchor:update.widthAnchor].active = YES;
    NSMutableArray<NSView*>* parts = [NSMutableArray arrayWithObjects:column, barred, nil];
    NSStackView* both = [NSStackView stackViewWithViews:parts];
    both.spacing = 10;
    both.alignment = NSLayoutAttributeCenterY;
    control = both;
  }
  if ([x.pack isEqualToString:@"nightsky"]) {
    NSPopUpButton* pop = [self popup:@[ @"HD Sky", @"SA Sky" ] selected:[d integerForKey:kNightSkyStyleKey] == 1 ? 1 : 0];
    pop.target = self;
    pop.action = @selector(nightSkyStyleChosen:);
    pop.toolTip = @"HD Sky: the Milky Way from NASA's star maps, and sharp stars. "
                  @"SA Sky: the game's own star sprites and a soft Milky Way.";
    NSStackView* both = [NSStackView stackViewWithViews:@[ control, pop ]];
    both.orientation = NSUserInterfaceLayoutOrientationVertical;
    both.alignment = NSLayoutAttributeTrailing;
    both.spacing = 6;
    control = both;
  }
  if (NSURL* repo = RepoURL(x)) self.titleLinks = @[ @[ @"GitHub", repo ] ];
  if ([x.pack isEqualToString:@"skygfx"]) self.titleAccessory = [self makeSkyGet];
  self.titleNeeds = NeedsText(x);
  if (self.buildingMods) {
    self.rowIsMod = YES;
    [self listMod:x shipped:!fromPage];
    self.rowDetails = [self modDetails:x width:width - 120];
  }
  MacAndreasButton* gear = nil;
  if (self.buildingMods && ([x.pack isEqualToString:@"skygfx"] || [x.pack isEqualToString:@"rainfx"])) {
    gear = [MacAndreasButton buttonWithTitle:@"Settings" symbol:@"slider.horizontal.3" large:NO target:self
                                      action:@selector(toggleModSettings:)];
    gear.identifier = x.pack;
    gear.refusesFirstResponder = YES;
    [(NSButtonCell*)gear.cell setHighlightsBy:NSNoCellMask];
    gear.hidden = YES;
    NSStackView* both = [NSStackView stackViewWithViews:@[ gear, control ]];
    both.spacing = 10;
    both.alignment = NSLayoutAttributeCenterY;
    control = both;
  }
  const BOOL essentials = [x.title isEqualToString:@"Mac Essentials Patch"];
  if (essentials) {
    control = [NSView new];
    self.rowDetails = [self modDetails:x width:width - 120];
  }
  [self addRow:x.title
         version:waiting ? nil : ModVersion(x, self.workspace)
          credit:x.credit
           about:x.about
         control:control
          indent:x.parent && !self.buildingMods ? ([x.parent isEqualToString:@"NoTrackpadPatch"] ? 44 : 22)
                                                 : 0
              to:list
           width:width];
  NSStackView* below = self.lastBelow;
  if (gear) {
    NSStackView* panel = [NSStackView new];
    panel.orientation = NSUserInterfaceLayoutOrientationVertical;
    panel.alignment = NSLayoutAttributeLeading;
    panel.spacing = 6;
    panel.edgeInsets = NSEdgeInsetsMake(8, 0, 4, 0);
    panel.hidden = YES;
    [self.lastWords addArrangedSubview:panel];
    if (!self.modSettings) self.modSettings = [NSMutableDictionary new];
    self.modSettings[x.pack] = @[ gear, panel, self.lastWords ];
  }
  if (NSString* id = x.pack ?: [x.follow isEqualToString:@"JuniorDjjr/CLEOPlus"] ? @"cleoplus" : nil)
    [below addArrangedSubview:[self finderButton:id]];
  if (NSString* why = x.missing ?: !x.key ? x.note : nil) toggle.toolTip = why;
  if (x.follow) {
    NSTextField* status = OneLine(Note(@"", self.textWidth));
    self.updateLabels[x.follow] = status;
    [below addArrangedSubview:status];
    MacAndreasPill* news = [[MacAndreasPill alloc] initWithMaxWidth:self.textWidth];
    self.updateBoxes[x.follow] = news;
    [below addArrangedSubview:news];
    self.followRows[x.follow] = self.lastRow;
    self.titleLabels[x.follow] = self.lastName;
    NSURL* repo = RepoURL(x);
    self.titleParts[x.follow] = @[ x.title ?: @"", x.credit ?: @"", repo ? @[ @[ @"GitHub", repo ] ] : @[] ];
  }
  if ([x.pack isEqualToString:@"skygfx"]) {
    self.skyError = Note(@"", self.textWidth);
    self.skyError.textColor = NSColor.systemRedColor;
    self.skyError.maximumNumberOfLines = 2;
    self.skyError.hidden = YES;
    [below addArrangedSubview:self.skyError];
  }
  NSTextField* note = nil;
  if (waiting && !recommended && !toggle.toolTip) toggle.toolTip = kWaitingTip;
  if (recommended) {
    NSButton* get = [NSButton buttonWithTitle:@"Download Recommended Mod" target:self action:@selector(openModPage:)];
    get.image = [NSImage imageWithSystemSymbolName:@"arrow.up.right.square" accessibilityDescription:nil];
    get.imagePosition = NSImageTrailing;
    get.identifier = x.pack;
    get.toolTip = ModSources()[x.pack][@"title"];
    get.controlSize = NSControlSizeSmall;
    [below addArrangedSubview:get];
  }
  below.hidden = !below.arrangedSubviews.count;
  if (fromPage && x.key) self.downloadRows[x.pack] = note ? @{@"toggle" : toggle, @"note" : note} : @{@"toggle" : toggle};
  if (fromPage && x.key) [self showBrokenSign:x.pack];
  [self.extraBoxes addObject:toggle];
}

- (void)noteMod:(const Extra&)x rows:(NSStackView*)rows in:(NSStackView*)list shipped:(BOOL)shipped
     toggleFrom:(NSUInteger)from {
  MacAndreasToggle* t = self.extraBoxes.count > from ? self.extraBoxes[from] : nil;
  NSMutableArray<NSString*>* sites = [NSMutableArray new];
  auto site = [&](NSURL* u) {
    NSString* h = u.host.lowercaseString;
    if (!h.length) return;
    [sites addObject:[h hasPrefix:@"www."] ? [h substringFromIndex:4] : h];
    if (NSString* n = SiteName(u)) [sites addObject:n];
  };
  if (x.pack) {
    site(ModPage(x.pack));
    site(ModPage2(x.pack));
  }
  site(RepoURL(x));
  NSString* version = ModVersion(x, self.workspace) ?: x.version ?: (x.pack ? KnownVersion(x.pack) : nil);
  [self.modEntries addObject:@{
    @"box" : rows.superview ?: rows,
    @"title" : x.title ?: @"",
    @"author" : x.credit ?: @"",
    @"sites" : [sites componentsJoinedByString:@" "],
    @"version" : [version stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"vV "]] ?: @"",
    @"added" : AddedOn(x),
    @"shipped" : @(shipped),
    @"toggle" : t ?: (id)NSNull.null,
    @"order" : @(self.modEntries.count),
  }];
}

- (NSView*)modsSearchOver:(NSScrollView*)scroll width:(CGFloat)width {
  self.modSearch = [NSSearchField new];
  self.modSearch.placeholderString = @"Search mods, authors or sites";
  self.modSearch.target = self;
  self.modSearch.action = @selector(modsSearched:);
  self.modFilter = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
  [self.modFilter addItemWithTitle:@"Filter"];
  AddMenuItems(self.modFilter, @[ @[ @"Enabled", @1 ], @[ @"Disabled", @2 ], @[], @[ @"Shipped with MacAndreas", @3 ],
                                  @[ @"Third-Party", @4 ] ],
               self, @selector(modFilterChosen:));
  self.modSort = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
  [self.modSort addItemWithTitle:@"Sort"];
  AddMenuItems(self.modSort, @[ @[ @"Relevance", @0 ], @[ @"Version", @1 ], @[ @"Oldest First", @2 ],
                                @[ @"Newest First", @3 ], @[], @[ @"Author A–Z", @4 ], @[ @"Author Z–A", @5 ],
                                @[ @"Author #–Z", @6 ], @[], @[ @"Name A–Z", @7 ], @[ @"Name Z–A", @8 ],
                                @[ @"Name #–Z", @9 ] ],
               self, @selector(modSortChosen:));
  [self showModMenus];
  return SearchBarOver(scroll, @[ self.modSearch, self.modFilter, self.modSort ], width);
}

- (void)showModMenus {
  const BOOL hide[] = {NO, self.modHideOn, self.modHideOff, self.modHideShipped, self.modHideOthers};
  BOOL any = NO;
  for (NSMenuItem* item in self.modFilter.itemArray) {
    if (item.tag < 1 || item.tag > 4 || item.isSeparatorItem || item == self.modFilter.itemArray.firstObject) continue;
    item.state = hide[item.tag] ? NSControlStateValueOff : NSControlStateValueOn;
    any = any || hide[item.tag];
  }
  ShowFilterSign(self.modFilter, any);
  ShowSortChoice(self.modSort, self.modSortKind);
}

- (NSView*)search:(NSString*)tab
             page:(NSStackView*)page
      placeholder:(NSString*)placeholder
            found:(NSArray<NSString*>*)found
          filters:(NSArray<NSArray*>*)filters
            sorts:(NSArray<NSArray*>*)sorts
            width:(CGFloat)width {
  if (!self.rowWords) self.rowWords = [NSMapTable weakToStrongObjectsMapTable];
  MacAndreasPageSearch* s = [MacAndreasPageSearch over:page placeholder:placeholder found:found filters:filters
                                                 sorts:sorts rows:self.rowWords];
  self.pageSearches[tab] = s;
  return SearchBarOver([self scrolling:page], @[ s.field, s.filter, s.sort ], width);
}
- (NSView*)settingsSearch:(NSString*)tab page:(NSStackView*)page placeholder:(NSString*)placeholder
                    width:(CGFloat)width {
  return [self search:tab page:page placeholder:placeholder
                found:@[ @"No settings found.", @"1 setting", @"%lu settings" ]
              filters:@[ @[ @"All Settings", @0 ], @[], @[ @"Enabled", @1 ], @[ @"Disabled", @2 ], @[], @[ @"Menus", @5 ],
                         @[ @"Sliders", @6 ] ]
                sorts:@[ @[ @"Relevance", @0 ], @[], @[ @"Name A–Z", @1 ], @[ @"Name Z–A", @2 ] ]
                width:width];
}

- (void)modsSearched:(id)sender {
  [self showModResults];
}
- (void)modFilterChosen:(NSMenuItem*)item {
  switch (item.tag) {
    case 1: self.modHideOn = !self.modHideOn; if (self.modHideOn) self.modHideOff = NO; break;
    case 2: self.modHideOff = !self.modHideOff; if (self.modHideOff) self.modHideOn = NO; break;
    case 3: self.modHideShipped = !self.modHideShipped; if (self.modHideShipped) self.modHideOthers = NO; break;
    case 4: self.modHideOthers = !self.modHideOthers; if (self.modHideOthers) self.modHideShipped = NO; break;
  }
  [self showModMenus];
  [self showModResults];
}
- (void)modSortChosen:(NSMenuItem*)item {
  self.modSortKind = item.tag;
  [self showModMenus];
  [self showModResults];
}

- (void)showModResults {
  NSString* q = [self.modSearch.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  const BOOL active = q.length || self.modHideOn || self.modHideOff || self.modHideShipped || self.modHideOthers ||
                      self.modSortKind != 0;
  if (self.modsFiltered) {
    for (NSView* v in [self.modResults.arrangedSubviews copy]) {
      [self.modResults removeArrangedSubview:v];
      [v removeFromSuperview];
    }
    for (NSArray* l in self.modLists) {
      NSStackView* list = l[0];
      for (NSView* v in [list.arrangedSubviews copy]) {
        [list removeArrangedSubview:v];
        [v removeFromSuperview];
      }
      for (NSView* v in l[1]) [list addArrangedSubview:v];
    }
    for (NSView* v in self.modsPage.arrangedSubviews)
      if (NSNumber* was = [self.modPageHidden objectForKey:v]) v.hidden = was.boolValue;
    self.modResultsBlock.hidden = YES;
    self.modsFiltered = NO;
  }
  if (!active) {
    [self showToggleAll];
    return;
  }
  self.modPageHidden = [NSMapTable weakToStrongObjectsMapTable];
  for (NSView* v in self.modsPage.arrangedSubviews) {
    if (v == self.modResultsBlock) continue;
    [self.modPageHidden setObject:@(v.hidden) forKey:v];
    v.hidden = YES;
  }
  NSMutableArray<NSDictionary*>* hits = [NSMutableArray new];
  for (NSDictionary* m in self.modEntries) {
    const double score = q.length ? ModMatch(m, q) : 1;
    if (score <= 0) continue;
    MacAndreasToggle* t = [m[@"toggle"] isKindOfClass:MacAndreasToggle.class] ? m[@"toggle"] : nil;
    const BOOL on = t && t.state == NSControlStateValueOn;
    if (on ? self.modHideOn : self.modHideOff) continue;
    if ([m[@"shipped"] boolValue] ? self.modHideShipped : self.modHideOthers) continue;
    [hits addObject:@{@"m" : m, @"score" : @(score)}];
  }
  const NSInteger k = self.modSortKind;
  [hits sortUsingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
    NSDictionary *x = a[@"m"], *y = b[@"m"];
    NSComparisonResult r = NSOrderedSame;
    if (k == 0) {
      r = [b[@"score"] compare:a[@"score"]];
    } else if (k == 1) {
      NSString *vx = x[@"version"], *vy = y[@"version"];
      r = !vx.length != !vy.length ? (vx.length ? NSOrderedAscending : NSOrderedDescending) : [vy localizedStandardCompare:vx];
    } else if (k == 2 || k == 3) {
      r = k == 2 ? [x[@"added"] compare:y[@"added"]] : [y[@"added"] compare:x[@"added"]];
    } else if (k >= 4 && k <= 6) {
      r = NameOrder(x[@"author"], y[@"author"], int(k - 4));
    } else {
      r = NameOrder(x[@"title"], y[@"title"], int(k - 7));
    }
    return r != NSOrderedSame ? r : [x[@"order"] compare:y[@"order"]];
  }];
  for (NSDictionary* h in hits) {
    NSView* box = h[@"m"][@"box"];
    if ([box.superview isKindOfClass:NSStackView.class]) [(NSStackView*)box.superview removeArrangedSubview:box];
    [box removeFromSuperview];
    [self.modResults addArrangedSubview:box];
  }
  self.modResultsHead.stringValue = hits.count == 0   ? @"No mods found."
                                    : hits.count == 1 ? @"1 mod"
                                                      : [NSString stringWithFormat:@"%lu mods", (unsigned long)hits.count];
  self.modResultsBlock.hidden = NO;
  self.modsFiltered = YES;
}

- (void)downloadAllMissing:(id)sender {
  NSMutableArray<NSURL*>* pages = [NSMutableArray new];
  NSMutableSet* seen = [NSMutableSet new];
  ForEachExtra([&](const Extra& x) {
    if (!x.pack || !x.key || x.missing || [seen containsObject:x.pack] || !ModSources()[x.pack] ||
        ModDownloaded(x.pack))
      return;
    [seen addObject:x.pack];
    if (NSURL* u = ModPage(x.pack)) [pages addObject:u];
  });
  NSAlert* a = [NSAlert new];
  if (!pages.count) {
    a.messageText = @"Every mod MacAndreas can install is downloaded.";
    [a runModal];
    return;
  }
  a.messageText = [NSString stringWithFormat:@"Open %lu download pages?", (unsigned long)pages.count];
  a.informativeText = @"Each opens in your browser: download the mod there. MacAndreas finds each one in your "
                      @"Downloads folder and installs it into the game.";
  [a addButtonWithTitle:@"Open Pages"];
  [a addButtonWithTitle:@"Cancel"];
  if ([a runModal] != NSAlertFirstButtonReturn) return;
  for (NSUInteger i = 0; i < pages.count; i++)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(i) * 400 * int64_t(NSEC_PER_MSEC)), dispatch_get_main_queue(),
                   ^{ [NSWorkspace.sharedWorkspace openURL:pages[i]]; });
}

- (void)addRecommended:(const Extra&)x to:(NSStackView*)list width:(CGFloat)width {
  NSString* site = SiteName(ModPage(x.pack));
  MacAndreasButton* link = [MacAndreasButton buttonWithTitle:site ? [NSString stringWithFormat:@"Get on %@", site] : @"Find It"
                                                      symbol:@"arrow.up.right.square" large:NO target:self
                                                      action:@selector(openModPage:)];
  link.fill = ButtonBlueColor();
  link.identifier = x.pack;
  if (!self.getLinks) self.getLinks = [NSMutableDictionary new];
  if (site) self.getLinks[x.pack] = @[ @[ link, site ] ];
  link.toolTip = [NSString stringWithFormat:@"%@: its download page", ModSources()[x.pack][@"title"]];
  MacAndreasButton* recompile = nil;
  if (Recompilable(x.pack)) {
    recompile = [MacAndreasButton buttonWithTitle:@"Download and Compile" symbol:@"hammer" large:NO target:self
                                           action:@selector(recompileMod:)];
    recompile.identifier = x.pack;
    if (!self.recompileButtons) self.recompileButtons = [NSMutableDictionary new];
    self.recompileButtons[x.pack] = recompile;
    [self showRecompile:x.pack];
    [self.getLinks removeObjectForKey:x.pack];
    link = nil;
  }
  const BOOL builtHere = BuiltHere(x.pack);
  if (builtHere) {
    [self.getLinks removeObjectForKey:x.pack];
    link = nil;
  }
  NSMutableArray<NSArray*>* pages = [NSMutableArray new];
  for (NSURL* u in @[ ModPage(x.pack) ?: (id)NSNull.null, ModPage2(x.pack) ?: (id)NSNull.null ])
    if ([u isKindOfClass:NSURL.class])
      if (NSString* site = SiteName(u)) [pages addObject:@[ site, u ]];
  if (self.buildingMods) {
    self.rowIsMod = YES;
    [self listMod:x shipped:NO];
  }
  const BOOL installable = (x.key || x.missing) && ([ModSources()[x.pack][@"cache"] length] || builtHere);
  MacAndreasToggle* toggle = nil;
  NSView* control = link;
  if (NSString* site2 = link ? SiteName(ModPage2(x.pack)) : nil) {
    MacAndreasButton* link2 = [MacAndreasButton buttonWithTitle:[NSString stringWithFormat:@"Get on %@", site2]
                                                          symbol:@"arrow.up.right.square" large:NO target:self
                                                          action:@selector(openModPage:)];
    link2.fill = ButtonBlueColor();
    link2.identifier = [x.pack stringByAppendingString:@"#2"];
    self.getLinks[x.pack] = [self.getLinks[x.pack] ?: @[] arrayByAddingObject:@[ link2, site2 ]];
    link2.toolTip = [NSString stringWithFormat:@"%@ on %@", ModSources()[x.pack][@"title"], site2];
    NSStackView* both = [NSStackView stackViewWithViews:@[ link, link2 ]];
    both.alignment = NSLayoutAttributeCenterY;
    both.spacing = 8;
    both.identifier = @"getLinks";
    control = both;
  }
  MacAndreasButton* install = nil;
  if (installable) {
    toggle = [MacAndreasToggle new];
    toggle.target = self;
    toggle.action = @selector(extraChanged:);
    toggle.identifier = x.key ?: @"";
    toggle.state = ExtraOn(NSUserDefaults.standardUserDefaults, x) ? NSControlStateValueOn : NSControlStateValueOff;
    if (x.missing) {
      toggle.enabled = NO;
      toggle.state = NSControlStateValueOff;
      toggle.toolTip = x.missing;
    }
    install = [MacAndreasButton buttonWithTitle:@"Recompile" symbol:@"hammer.fill" large:NO target:self
                                         action:@selector(installMod:)];
    install.fill = DarkerColor(NSColor.systemGreenColor, 0.25);
    install.identifier = x.pack;
    install.hidden = YES;
    NSMutableArray<NSView*>* column = [NSMutableArray arrayWithObjects:[self barBeside:toggle], install, nil];
    if ([CompressiblePacks() containsObject:x.pack] && !SmallMemoryMac()) {
      const BOOL reduced = [ReducedPacks() containsObject:x.pack];
      NSPopUpButton* pop = [self popup:reduced ? @[ @"Reduced", @"Full" ] : @[ @"Compressed", @"Uncompressed" ]
                              selected:[NSUserDefaults.standardUserDefaults boolForKey:UncompressedKey(x.pack)] ? 1 : 0];
      pop.identifier = x.pack;
      pop.target = self;
      pop.action = @selector(compressionChosen:);
      pop.toolTip = reduced ? @"Reduced: its biggest textures a step smaller, a quarter of their memory. "
                              @"Full: as they come. Changing it installs the mod again."
                            : @"Compressed: its textures in a quarter of the memory, all but the same to see. "
                              @"Uncompressed: as they come. Changing it installs the mod again.";
      if (!self.compressionMenus) self.compressionMenus = [NSMutableDictionary new];
      self.compressionMenus[x.pack] = pop;
      [column addObject:pop];
    }
    if (control) [column addObject:control];
    NSStackView* both = [NSStackView stackViewWithViews:column];
    both.orientation = NSUserInterfaceLayoutOrientationVertical;
    both.alignment = NSLayoutAttributeTrailing;
    both.spacing = 6;
    control = both;
    [self.extraBoxes addObject:toggle];
  }
  if (!control) control = [NSView new];
  self.rowIsNew = x.isNew;
  self.titleLinks = pages;
  self.titleNeeds = NeedsText(x);
  NSString* version = ModVersion(x, self.workspace) ?: KnownVersion(x.pack);
  [self showGetLinks:x.pack];
  self.rowDetails = [self modDetails:x width:width - 120];
  [self addRow:x.title
         version:version
          credit:x.credit
           about:x.about
         control:control
          indent:0
              to:list
           width:width];
  if (installable) {
    NSTextField* found = Note(@"Found in your Downloads.", self.textWidth);
    self.downloadRows[x.pack] = @{@"toggle" : toggle, @"found" : found, @"install" : install, @"missing" : @(x.missing != nil)};
  }
  if ([ModSources()[x.pack][@"cache"] length]) {
    NSButton* finder = [self finderButton:x.pack];
    if (recompile) {
      NSStackView* both = [NSStackView stackViewWithViews:@[ finder, recompile ]];
      both.spacing = 8;
      [self.lastBelow addArrangedSubview:both];
    } else {
      [self.lastBelow addArrangedSubview:finder];
    }
    self.lastBelow.hidden = NO;
  } else if (recompile) {
    [self.lastBelow addArrangedSubview:recompile];
    self.lastBelow.hidden = NO;
  }
  if (link) {
    if (!self.titleRows) self.titleRows = [NSMutableDictionary new];
    self.titleRows[x.pack] = @[ self.lastName, x.title ?: @"", version ?: @"", self.lastCreditBelow ? @"" : x.credit ?: @"", pages, @(x.isNew),
                                self.lastSites ?: NSNull.null ];
  }
  if (installable) [self showFound:x.pack];
  [self showGetLinks:x.pack];
}

- (void)showGetLinks:(NSString*)pack {
  const BOOL here = [ModSources()[pack][@"cache"] length] && ModDownloaded(pack);
  NSString* broken = here ? nil : self.brokenTips[pack];
  NSString* title = ModSources()[pack][@"title"];
  NSArray* links = self.getLinks[pack];
  for (NSUInteger i = 0; i < links.count; i++) {
    MacAndreasButton* b = links[i][0];
    NSString* site = links[i][1];
    b.title = [NSString stringWithFormat:broken ? @"Get Again on %@" : @"Get on %@", site];
    b.symbolName = broken ? @"exclamationmark.triangle.fill" : @"arrow.up.right.square";
    b.fill = ButtonBlueColor();
    b.toolTip = broken ?: i == 0 ? [NSString stringWithFormat:@"%@: its download page", title]
                                 : [NSString stringWithFormat:@"%@ on %@", title, site];
    b.hidden = here;
    if ([b.superview.identifier isEqualToString:@"getLinks"]) b.superview.hidden = here;
  }
  if (NSArray* t = self.titleRows[pack]) {
    NSTextField* name = t[0];
    NSArray* links = here ? t[4] : @[];
    NSMutableAttributedString* line =
        [TitleLine(t[1], [t[2] length] ? t[2] : nil, [t[3] length] ? t[3] : nil, links) mutableCopy];
    name.attributedStringValue = line;
    if ([t[6] isKindOfClass:NSView.class]) ((NSView*)t[6]).hidden = !here;
    if (NSArray* d = [self.dateNames objectForKey:name]) [self.dateNames setObject:@[ d[0], d[1], d[2], links ] forKey:name];
  }
}

- (NSArray<MacAndreasToggle*>*)togglesFor:(NSString*)scope {
  NSMutableArray* all = [NSMutableArray new];
  if ([scope isEqualToString:@"all"]) {
    [all addObjectsFromArray:self.loaderToggles ?: @[]];
    for (NSArray* section in self.sectionToggles) [all addObjectsFromArray:section];
  } else if (scope.integerValue >= 0 && NSUInteger(scope.integerValue) < self.sectionToggles.count) {
    [all addObjectsFromArray:self.sectionToggles[scope.integerValue]];
  }
  NSView* page = self.modsPage;
  auto shown = [page](NSView* v) {
    for (; v && v != page; v = v.superview)
      if (v.hidden) return false;
    return true;
  };
  NSMutableArray* out = [NSMutableArray new];
  for (MacAndreasToggle* t in all)
    if (t.enabled && (t.awaitingInstall || shown(t))) [out addObject:t];
  return out;
}
BOOL AnyShownOff(NSArray<MacAndreasToggle*>* ts) {
  for (MacAndreasToggle* t in ts)
    if (!t.awaitingInstall && t.state != NSControlStateValueOn) return YES;
  return NO;
}
- (void)showToggleAll {
  NSMutableArray* buttons = [NSMutableArray arrayWithArray:self.sectionButtons ?: @[]];
  if (self.toggleAllButton) [buttons addObject:self.toggleAllButton];
  for (MacAndreasButton* b in buttons) {
    NSArray* ts = [self togglesFor:b.identifier];
    const BOOL anyOff = AnyShownOff(ts);
    b.hidden = ts.count == 0;
    b.title = anyOff ? @"Enable All" : @"Disable All";
    b.symbolName = anyOff ? @"checkmark.circle" : @"xmark.circle";
    b.fill = anyOff ? DarkerColor(NSColor.systemGreenColor, 0.25) : StopRed();
    b.toolTip = anyOff ? @"Turns on every mod here, and installs the ones found in your Downloads."
                       : @"Turns off every mod here: taken out of the game.";
  }
}
- (void)toggleAllMods:(NSButton*)sender {
  NSArray* ts = [self togglesFor:sender.identifier];
  const BOOL anyOff = AnyShownOff(ts);
  for (MacAndreasToggle* t in ts) {
    if (!anyOff && t.awaitingInstall) continue;
    t.state = anyOff ? NSControlStateValueOn : NSControlStateValueOff;
    if (anyOff && t.awaitingInstall) self.forceApply = YES;
  }
  [self save];
  [self extraChanged:nil];
  self.modsToApply = YES;
  [self applyModsSoon:YES];
  [self refresh];
}

- (NSView*)barBeside:(MacAndreasToggle*)toggle {
  MacAndreasProgress* bar = [MacAndreasProgress new];
  [bar.heightAnchor constraintEqualToConstant:4].active = YES;
  [bar.widthAnchor constraintEqualToConstant:90].active = YES;
  bar.hidden = YES;
  if (!self.rowBars) self.rowBars = [NSMapTable strongToStrongObjectsMapTable];
  [self.rowBars setObject:bar forKey:toggle];
  NSImageView* sign = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"exclamationmark.triangle.fill"
                                                                   accessibilityDescription:@"Download didn't finish"]];
  sign.contentTintColor = NSColor.systemYellowColor;
  sign.hidden = YES;
  if (!self.rowSigns) self.rowSigns = [NSMapTable strongToStrongObjectsMapTable];
  [self.rowSigns setObject:sign forKey:toggle];
  NSStackView* both = [NSStackView new];
  [both setViews:@[ bar, sign, toggle ] inGravity:NSStackViewGravityTrailing];
  both.alignment = NSLayoutAttributeCenterY;
  both.spacing = 10;
  return both;
}
- (void)showRowBars {
  if (!self.rowBars.count) return;
  const BOOL installing = self.task && [self.taskKind isEqualToString:@"packs"];
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSString* now = installing ? PackChoice(d) : nil;
  NSString* had = installing ? self.builtChoice : nil;
  for (MacAndreasToggle* t in self.rowBars) {
    MacAndreasProgress* bar = [self.rowBars objectForKey:t];
    BOOL changing = NO;
    if (installing && t.identifier.length && !t.hidden)
      ForEachExtra([&](const Extra& x) {
        if (!x.pack || ![x.key isEqualToString:t.identifier]) return;
        const BOOL goingIn = t.state == NSControlStateValueOn && [ModSources()[x.pack][@"cache"] length] &&
                             ModDownloaded(x.pack) && !ModWasInstalled(d, x.pack);
        changing = changing || goingIn || ChoiceHas(now, x) != ChoiceHas(had, x) ||
                   ChoiceRaw(now, x.pack) != ChoiceRaw(had, x.pack);
      });
    if (changing) {
      bar.indeterminate = self.progress.indeterminate;
      bar.doubleValue = self.progress.doubleValue;
    }
    bar.hidden = !changing;
  }
}

- (void)showFound:(NSString*)pack {
  [self showGetLinks:pack];
  NSDictionary* row = self.downloadRows[pack];
  if (!row[@"found"]) return;
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  const BOOL here = ModDownloaded(pack);
  const BOOL built = self.isBuilt;
  const BOOL installed = ModWasInstalled(d, pack);
  const BOOL awaiting = here && built && !installed && [d boolForKey:kNoAutoRecompileKey] && ![row[@"missing"] boolValue];
  MacAndreasToggle* toggle = row[@"toggle"];
  MacAndreasButton* install = row[@"install"];
  toggle.awaitingInstall = awaiting;
  toggle.hidden = !here || awaiting;
  install.hidden = !awaiting;
  NSTextField* found = row[@"found"];
  found.hidden = !here;
  NSColor* green = [NSColor.systemGreenColor blendedColorWithFraction:0.25 ofColor:NSColor.blackColor];
  found.textColor = green;
  const BOOL compiled = ModRecompiled(pack) || BuiltHere(pack);
  const BOOL installing = self.task && [self.taskKind isEqualToString:@"packs"];
  if (!built) {
    found.stringValue = compiled ? @"Compiled from its source: compile the game to install it."
                                 : @"Found in your Downloads: compile the game to install it.";
  } else if (awaiting) {
    BOOL inBuild = NO;
    if (self.task && [self.taskKind isEqualToString:@"convert"]) {
      NSString* now = PackChoice(d);
      ForEachExtra([&](const Extra& x) {
        if ([x.pack isEqualToString:pack]) inBuild = ChoiceHas(now, x);
      });
    }
    const BOOL queued = self.task && [self.queuedMods containsObject:pack];
    install.hidden = inBuild || queued;
    found.stringValue = installing && self.forceApply ? @"Installing"
                        : inBuild                     ? @"Going into the game with the build running."
                        : queued                      ? @"Queued: it goes in when the task running ends."
                        : compiled                    ? @"Compiled from its source: not in the game yet."
                                                      : @"Found in your Downloads: not in the game yet.";
  } else {
    const BOOL wantOn = toggle.state == NSControlStateValueOn;
    BOOL gameOn = NO;
    NSString* had = self.builtChoice;
    ForEachExtra([&](const Extra& x) {
      if (![x.pack isEqualToString:pack]) return;
      gameOn = ChoiceHas(had, x);
    });
    if (wantOn != gameOn) {
      found.stringValue = installing ? @"Installing" : wantOn ? @"Turned on: in the game once installed." : @"Turned off: out of the game once installed.";
      found.textColor = NSColor.systemOrangeColor;
    } else if (wantOn) {
      found.stringValue = @"In the game.";
    } else {
      found.stringValue = @"Off: not in the game.";
      found.textColor = NSColor.secondaryLabelColor;
    }
  }
  self.compressionMenus[pack].hidden = toggle.hidden || toggle.state != NSControlStateValueOn;
  if ([CompressiblePacks() containsObject:pack] && SmallMemoryMac())
    found.stringValue = [found.stringValue
        stringByAppendingString:[ReducedPacks() containsObject:pack]
                                    ? @" Its biggest textures reduced: this Mac has 8 GB of memory."
                                    : @" Its textures compressed: this Mac has 8 GB of memory."];
  found.hidden = YES;
  if (!toggle.toolTip.length || [toggle.toolTip isEqualToString:self.foundTips[pack] ?: @""]) {
    toggle.toolTip = found.stringValue;
    if (!self.foundTips) self.foundTips = [NSMutableDictionary new];
    self.foundTips[pack] = found.stringValue;
  }
  BOOL held = NO;
  ForEachExtra([&](const Extra& x) {
    if (x.key && [x.pack isEqualToString:pack] && self.heldTips[x.key]) held = YES;
  });
  install.enabled = !self.gameRunning && !held;
  install.toolTip = self.task          ? @"Waits for the task running to end (Build tab)."
                    : self.gameRunning ? @"Quit the game first."
                    : held             ? nil
                                       : @"Puts it in the game: its files installed, a plugin compiled with the game, no full recompile.";
}

- (void)installMod:(NSButton*)sender {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSString* pack = sender.identifier;
  ForEachExtra([&](const Extra& x) {
    if (![x.pack isEqualToString:pack] || !x.key) return;
    if (x.optional) [d setBool:YES forKey:x.key];
    else [d removeObjectForKey:x.key];
  });
  MacAndreasToggle* t = self.downloadRows[pack][@"toggle"];
  t.state = NSControlStateValueOn;
  if (self.codeChanged && !self.task) {
    [self save];
    [self convert:nil];
    return;
  }
  self.modsToApply = YES;
  self.forceApply = YES;
  if (self.task) {
    if (!self.queuedMods) self.queuedMods = [NSMutableSet new];
    [self.queuedMods addObject:pack];
  }
  [self applyMods];
  [self showFound:pack];
}

- (void)compressionChosen:(NSPopUpButton*)sender {
  [NSUserDefaults.standardUserDefaults setBool:sender.indexOfSelectedItem == 1 forKey:UncompressedKey(sender.identifier)];
  [self save];
  self.modsToApply = YES;
  [self applyModsSoon:YES];
  [self refresh];
}

- (void)applyModsSoon:(BOOL)restart {
  if (restart) [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyMods) object:nil];
  else if (self.applyScheduled) return;
  self.applyScheduled = YES;
  [self performSelector:@selector(applyMods) withObject:nil afterDelay:1.5];
}
- (void)applyMods {
  self.applyScheduled = NO;
  if (!self.modsToApply) return;
  if (!self.isBuilt) {
    self.modsToApply = self.forceApply = NO;
    return;
  }
  if (self.codeChanged) {
    self.modsToApply = self.forceApply = NO;
    [self.queuedMods removeAllObjects];
    [self refresh];
    return;
  }
  if (self.task || self.upscaleTask || self.translateKind || self.gameRunning || !self.gameDir.length) return;
  [self save];
  const BOOL force = self.forceApply;
  self.modsToApply = NO;
  if (!force && !self.choiceChanged) return;
  [self.queuedMods removeAllObjects];
  [self prepareThen:^{
    self.forceApply = NO;
    [self refresh];
  }];
  for (NSString* pack in self.downloadRows) [self showFound:pack];
}

- (void)noteInstalledMods {
  if (!self.isBuilt || !self.workspace.length) return;
  NSString* had = self.builtChoice;
  NSString* stampPath = [self.gameApp stringByAppendingPathComponent:@"Contents/Resources/MacAndreas/build.stamp"];
  NSDate* made = [NSFileManager.defaultManager attributesOfItemAtPath:stampPath error:nil].fileModificationDate;
  NSString* key = [NSString stringWithFormat:@"%@|%@", had, made];
  if ([key isEqualToString:self.installedNotedFor]) return;
  self.installedNotedFor = key;
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  const BOOL first = [d objectForKey:@"ModsInstalled"] == nil;
  NSMutableOrderedSet* all = [NSMutableOrderedSet orderedSetWithArray:[d stringArrayForKey:@"ModsInstalled"] ?: @[]];
  NSString* cache = PacksCache();
  NSArray* names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:cache error:nil];
  ForEachExtra([&](const Extra& x) {
    if (x.pack && BuiltHere(x.pack) && ChoiceHas(had, x)) [all addObject:x.pack];
    NSString* prefix = x.pack ? ModSources()[x.pack][@"cache"] : nil;
    if (!prefix.length || [all containsObject:x.pack] || !ChoiceHas(had, x)) return;
    BOOL before = NO;
    for (NSString* f in names) {
      if (![f.lowercaseString hasPrefix:prefix]) continue;
      NSDate* when = [NSFileManager.defaultManager attributesOfItemAtPath:[cache stringByAppendingPathComponent:f]
                                                                    error:nil].fileModificationDate;
      if (!first || !made || [when compare:made] != NSOrderedDescending) before = YES;
    }
    if (before || (ModRecompiled(x.pack) && !first)) [all addObject:x.pack];
  });
  [d setObject:all.array forKey:@"ModsInstalled"];
  for (NSString* pack in self.downloadRows) [self showFound:pack];
}

- (NSView*)makeSkyGet {
  NSButton* b = [NSButton buttonWithTitle:@"Get" target:self action:@selector(getSkyGfx:)];
  b.controlSize = NSControlSizeSmall;
  b.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  b.image = [NSImage imageWithSystemSymbolName:@"arrow.down.circle" accessibilityDescription:nil];
  b.imagePosition = NSImageTrailing;
  b.toolTip = @"Downloads SkyGfx's newest release from its GitHub page (aap/skygfx); MacAndreas recompiles it with "
              @"the game.";
  CGFloat w = 0;
  for (NSString* t in @[ @"Get", @"Downloading", @"Update", @"Installed ✓" ]) {
    b.title = t;
    w = std::max(w, b.fittingSize.width);
  }
  [b.widthAnchor constraintEqualToConstant:std::ceil(w)].active = YES;
  self.skyGet = b;
  self.skySpin = [NSProgressIndicator new];
  self.skySpin.style = NSProgressIndicatorStyleSpinning;
  self.skySpin.controlSize = NSControlSizeSmall;
  self.skySpin.displayedWhenStopped = NO;
  [self.skySpin.widthAnchor constraintEqualToConstant:16].active = YES;
  [self.skySpin.heightAnchor constraintEqualToConstant:16].active = YES;
  NSStackView* both = [NSStackView stackViewWithViews:@[ b, self.skySpin ]];
  both.spacing = 6;
  both.alignment = NSLayoutAttributeCenterY;
  [self showSkyGet];
  return both;
}
- (void)showSkyGet {
  NSButton* b = self.skyGet;
  if (!b) return;
  NSString* have = InstalledRelease(@"skygfx-");
  NSString* latest = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"Latest.aap/skygfx"][@"tag"];
  const BOOL newer = NewerVersion(latest, have);
  NSString* title = self.skyTask ? @"Downloading" : !have ? @"Get" : newer ? @"Update" : @"Installed ✓";
  b.title = title;
  b.bordered = ![title isEqualToString:@"Installed ✓"];
  b.imagePosition = self.skyTask || !b.bordered ? NSNoImage : NSImageTrailing;
  const BOOL on = !self.skyTask && (!have || newer);
  if (NSArray* was = [self.locked objectForKey:b])
    [self.locked setObject:@[ @(on), was[1] ] forKey:b];
  else
    b.enabled = on;
  if (self.skyTask) [self.skySpin startAnimation:nil];
  else [self.skySpin stopAnimation:nil];
}
- (void)getSkyGfx:(id)sender {
  if (self.skyTask) return;
  self.skyError.hidden = YES;
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
  t.arguments = @[ @"-c", kGetSkyGfx, @"get-skygfx" ];
  NSPipe* err = [NSPipe pipe];
  t.standardError = err;
  t.standardOutput = [NSFileHandle fileHandleWithNullDevice];
  __weak MacAndreasLauncher* weak = self;
  t.terminationHandler = ^(NSTask* done) {
    NSData* said = [err.fileHandleForReading readDataToEndOfFile];
    dispatch_async(dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      me.skyTask = nil;
      if (done.terminationStatus != 0) {
        NSString* why = [[[NSString alloc] initWithData:said encoding:NSUTF8StringEncoding]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        why = [why componentsSeparatedByString:@"\n"].lastObject;
        me.skyError.stringValue = why.length ? why : @"SkyGfx couldn't be downloaded (offline?).";
        me.skyError.hidden = NO;
      }
      [me extraChanged:nil];
      [me showUpdates];
    });
  };
  if (![t launchAndReturnError:nil]) {
    self.skyError.stringValue = @"SkyGfx couldn't be downloaded.";
    self.skyError.hidden = NO;
    return;
  }
  self.skyTask = t;
  [self showSkyGet];
}

- (void)recompileMod:(NSButton*)sender {
  NSString* pack = sender.identifier;
  if (!pack.length || self.recompileTasks[pack]) return;
  if (!self.recompileTasks) self.recompileTasks = [NSMutableDictionary new];
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
  t.arguments = @[ [self.kit stringByAppendingPathComponent:@"scripts/gist-mods.sh"], pack ];
  NSPipe* err = [NSPipe pipe];
  t.standardError = err;
  t.standardOutput = [NSFileHandle fileHandleWithNullDevice];
  __weak MacAndreasLauncher* weak = self;
  t.terminationHandler = ^(NSTask* done) {
    NSData* said = [err.fileHandleForReading readDataToEndOfFile];
    dispatch_async(dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      [me.recompileTasks removeObjectForKey:pack];
      [me showRecompile:pack];
      if (done.terminationStatus != 0) {
        NSString* why = [[[NSString alloc] initWithData:said encoding:NSUTF8StringEncoding]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSAlert* a = [NSAlert new];
        a.messageText = [NSString stringWithFormat:@"%@ couldn't be recompiled.", ModSources()[pack][@"title"] ?: pack];
        a.informativeText = [why componentsSeparatedByString:@"\n"].lastObject ?: @"";
        [a runModal];
      }
      [me showFound:pack];
      [me extraChanged:nil];
    });
  };
  if (![t launchAndReturnError:nil]) return;
  self.recompileTasks[pack] = t;
  [self showRecompile:pack];
}
- (void)showRecompile:(NSString*)pack {
  MacAndreasButton* b = (MacAndreasButton*)self.recompileButtons[pack];
  if (![b isKindOfClass:MacAndreasButton.class]) return;
  NSString* title = ModSources()[pack][@"title"] ?: pack;
  if (self.recompileTasks[pack]) {
    b.busy = YES;
    b.title = @"Compiling";
    b.enabled = NO;
    return;
  }
  b.busy = NO;
  b.enabled = YES;
  NSString* have = CompiledGistRevision(pack), *pin = PinnedGistRevision(self.kit, pack);
  if (!have) {
    b.title = @"Download and Compile";
    b.symbolName = @"hammer";
    b.fill = ButtonBlueColor();
    b.toolTip = [NSString stringWithFormat:@"Downloads %@'s source from its author's gist and compiles it on your Mac, "
                                           @"the same as its author's build.", title];
  } else if (pin.length && ![have isEqualToString:pin]) {
    b.title = @"Update";
    b.symbolName = @"arrow.down.circle";
    b.fill = DarkerColor(NSColor.systemGreenColor, 0.25);
    b.toolTip = [NSString stringWithFormat:@"%@'s newer source: downloaded and compiled again.", title];
  } else {
    b.title = @"Recompile";
    b.symbolName = @"hammer";
    b.fill = nil;
    b.toolTip = [NSString stringWithFormat:@"%@ is made on your Mac from its author's source: downloads it again and "
                                           @"compiles it.", title];
  }
}

- (void)openModPage:(NSButton*)sender {
  NSString* pack = sender.identifier;
  const BOOL second = [pack hasSuffix:@"#2"];
  if (second) pack = [pack substringToIndex:pack.length - 2];
  NSURL* u = second ? ModPage2(pack) : ModPage(pack);
  if (!u) return;
  [NSWorkspace.sharedWorkspace openURL:u];
}

- (void)addStatus:(NSString*)text to:(NSStackView*)list {
  NSStackView* below = self.lastBelow;
  below.hidden = NO;
  NSTextField* why = Note(text, self.textWidth);
  why.maximumNumberOfLines = 2;
  why.textColor = NSColor.systemOrangeColor;
  [below addArrangedSubview:why];
}

- (NSStackView*)addCardTo:(NSStackView*)page
                    title:(NSString*)title
                 subtitle:(NSString*)subtitle
                   symbol:(NSString*)symbol
                    width:(CGFloat)width {
  if (self.sectionStyle) {
    NSStackView* rows = [self addSectionTo:page title:title subtitle:subtitle symbol:symbol width:width];
    rows.identifier = @"boxed";
    return rows;
  }
  NSImageView* icon = [NSImageView new];
  NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:20
                                                                                    weight:NSFontWeightSemibold];
  icon.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title]
      imageWithSymbolConfiguration:cfg];
  icon.contentTintColor = NSColor.controlAccentColor;
  [icon.widthAnchor constraintEqualToConstant:30].active = YES;
  NSTextField* t = [NSTextField labelWithString:title];
  t.font = [NSFont systemFontOfSize:15 weight:NSFontWeightBold];
  NSTextField* sub = Note(subtitle ?: @"", width - 90);
  sub.hidden = !subtitle.length;
  icon.identifier = @"card.icon";
  t.identifier = @"card.title";
  sub.identifier = @"card.subtitle";
  NSStackView* words = [NSStackView stackViewWithViews:@[ t, sub ]];
  words.orientation = NSUserInterfaceLayoutOrientationVertical;
  words.alignment = NSLayoutAttributeLeading;
  words.spacing = 2;
  NSStackView* head = [NSStackView stackViewWithViews:@[ icon, words ]];
  head.alignment = NSLayoutAttributeCenterY;
  head.spacing = 10;
  NSBox* line = [NSBox new];
  line.boxType = NSBoxSeparator;
  NSStackView* rows = [self list];
  NSStackView* inner = [NSStackView stackViewWithViews:@[ head, line, rows ]];
  inner.orientation = NSUserInterfaceLayoutOrientationVertical;
  inner.alignment = NSLayoutAttributeLeading;
  inner.spacing = 12;
  inner.edgeInsets = NSEdgeInsetsMake(14, 18, 16, 18);
  FluidC(line, width - 36).active = YES;
  MacAndreasCard* box = [MacAndreasCard new];
  box.wantsLayer = YES;
  inner.translatesAutoresizingMaskIntoConstraints = NO;
  [box addSubview:inner];
  box.translatesAutoresizingMaskIntoConstraints = NO;
  [NSLayoutConstraint activateConstraints:@[
    [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
    [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
    [inner.topAnchor constraintEqualToAnchor:box.topAnchor],
    [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
    FluidC(box, width),
  ]];
  [page addArrangedSubview:box];
  return rows;
}

- (NSStackView*)addSectionTo:(NSStackView*)page
                       title:(NSString*)title
                    subtitle:(NSString*)subtitle
                      symbol:(NSString*)symbol
                       width:(CGFloat)width {
  NSImageView* icon = [NSImageView new];
  icon.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title]
      imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:18 weight:NSFontWeightSemibold]];
  icon.contentTintColor = NSColor.controlAccentColor;
  [icon.widthAnchor constraintEqualToConstant:28].active = YES;
  NSTextField* t = [NSTextField labelWithString:title];
  t.font = [NSFont systemFontOfSize:15 weight:NSFontWeightBold];
  icon.identifier = @"card.icon";
  t.identifier = @"card.title";
  NSStackView* words = [NSStackView stackViewWithViews:@[ t ]];
  words.orientation = NSUserInterfaceLayoutOrientationVertical;
  words.alignment = NSLayoutAttributeLeading;
  words.spacing = 2;
  if (subtitle.length) {
    const CGFloat beside = self.sectionAccessory ? std::ceil(self.sectionAccessory.fittingSize.width) + 30 : 0;
    NSTextField* sub = Note(subtitle, width - 40 - beside);
    sub.identifier = @"card.subtitle";
    [words addArrangedSubview:sub];
  }
  NSStackView* head = [NSStackView stackViewWithViews:@[ icon, words ]];
  head.alignment = NSLayoutAttributeCenterY;
  head.spacing = 10;
  head.edgeInsets = NSEdgeInsetsMake(0, 4, 0, 0);
  if (NSView* extra = self.sectionAccessory) {
    self.sectionAccessory = nil;
    NSView* gap = [NSView new];
    [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [head addArrangedSubview:gap];
    [head addArrangedSubview:extra];
    [extra setContentCompressionResistancePriority:NSLayoutPriorityRequired - 1
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    [extra setContentHuggingPriority:NSLayoutPriorityRequired - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [words setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    FluidC(head, width).active = YES;
  }
  NSStackView* mods = [NSStackView new];
  mods.orientation = NSUserInterfaceLayoutOrientationVertical;
  mods.alignment = NSLayoutAttributeLeading;
  mods.spacing = 8;
  NSStackView* section = [NSStackView stackViewWithViews:@[ head, mods ]];
  section.orientation = NSUserInterfaceLayoutOrientationVertical;
  section.alignment = NSLayoutAttributeLeading;
  section.spacing = 10;
  section.identifier = @"section";
  [page addArrangedSubview:section];
  return mods;
}
- (NSStackView*)modBoxIn:(NSStackView*)section width:(CGFloat)width {
  NSStackView* rows = [self list];
  rows.edgeInsets = NSEdgeInsetsMake(12, 18, 12, 18);
  MacAndreasCard* box = [MacAndreasCard new];
  box.radius = 10;
  box.wantsLayer = YES;
  rows.translatesAutoresizingMaskIntoConstraints = NO;
  [box addSubview:rows];
  box.translatesAutoresizingMaskIntoConstraints = NO;
  [NSLayoutConstraint activateConstraints:@[
    [rows.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
    [rows.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
    [rows.topAnchor constraintEqualToAnchor:box.topAnchor],
    [rows.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
    FluidC(box, width),
  ]];
  [section addArrangedSubview:box];
  return rows;
}

- (void)placeSwitch:(MacAndreasToggle*)toggle onCard:(NSStackView*)rows {
  NSStackView* inner = (NSStackView*)rows.superview;
  NSStackView* head = (NSStackView*)inner.views.firstObject;
  NSView* gap = [NSView new];
  [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  [head addArrangedSubview:gap];
  MacAndreasButton* button = [MacAndreasButton buttonWithTitle:@"Disable" symbol:@"xmark.circle" large:NO target:self
                                                        action:@selector(cardButtonPressed:)];
  if (!self.standIns) self.standIns = [NSMapTable strongToWeakObjectsMapTable];
  [self.standIns setObject:toggle forKey:button];
  __weak MacAndreasButton* weakButton = button;
  toggle.mirror = ^(MacAndreasToggle* t) {
    MacAndreasButton* b = weakButton;
    if (!b) return;
    const BOOL on = t.state == NSControlStateValueOn;
    b.title = on ? @"Disable" : @"Enable";
    b.symbolName = on ? @"xmark.circle" : @"checkmark.circle";
    b.fill = on ? StopRed() : DarkerColor(NSColor.systemGreenColor, 0.25);
    b.alphaValue = t.enabled && !t.lock ? 1 : 0.5;
    b.toolTip = t.toolTip;
  };
  toggle.mirror(toggle);
  toggle.hidden = YES;
  [head addArrangedSubview:toggle];
  [head addArrangedSubview:button];
  const CGFloat inset = [rows.identifier isEqualToString:@"boxed"] ? 18 : 36;
  [head.widthAnchor constraintEqualToAnchor:inner.widthAnchor constant:-inset].active = YES;
  NSTextField* sub = [self part:@"subtitle" ofCard:rows];
  sub.preferredMaxLayoutWidth -= button.fittingSize.width + 16;
}
- (void)cardButtonPressed:(MacAndreasButton*)sender {
  MacAndreasToggle* t = [self.standIns objectForKey:sender];
  if (!t) return;
  if (!t.enabled || t.lock) {
    if (t.toolTip.length) ShowWhy(sender, t.toolTip);
    return;
  }
  t.state = t.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
  [t sendAction:t.action to:t.target];
}
- (void)putSwitch:(MacAndreasToggle*)toggle onCard:(NSStackView*)rows {
  [self placeSwitch:toggle onCard:rows];
  toggle.target = self;
  toggle.action = @selector(cardSwitched:);
  [self.cardSwitches setObject:rows forKey:toggle];
  [self showCard:rows open:toggle.state == NSControlStateValueOn animated:NO];
}
- (void)showCard:(NSStackView*)rows open:(BOOL)open animated:(BOOL)animated {
  NSStackView* inner = (NSStackView*)rows.superview;
  for (NSView* v in inner.views) {
    if (v == inner.views.firstObject) continue;
    if (!animated || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
      v.hidden = !open;
      continue;
    }
    if (open) {
      v.alphaValue = 0;
      v.hidden = NO;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0.2;
      v.animator.alphaValue = open ? 1 : 0;
    } completionHandler:^{
      if (!open) v.hidden = YES;
    }];
  }
}
- (void)cardSwitched:(MacAndreasToggle*)toggle {
  if (NSStackView* rows = [self.cardSwitches objectForKey:toggle])
    [self showCard:rows open:toggle.state == NSControlStateValueOn animated:YES];
  [self save];
}

- (id)part:(NSString*)name ofCard:(NSStackView*)rows {
  NSString* want = [@"card." stringByAppendingString:name];
  NSMutableArray<NSView*>* todo = [NSMutableArray arrayWithObject:rows.superview];
  while (todo.count) {
    NSView* v = todo.lastObject;
    [todo removeLastObject];
    if ([v.identifier isEqualToString:want]) return v;
    if (v != rows) [todo addObjectsFromArray:v.subviews];
  }
  return nil;
}

- (NSView*)settingSlider:(const SkySlider&)sl key:(NSString*)k into:(NSMutableArray<NSView*>*)controls {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  const double v = [d objectForKey:k] ? [d doubleForKey:k] : sl.def;
  NSSlider* slider = [NSSlider sliderWithValue:v minValue:sl.lo maxValue:sl.hi target:self
                                        action:@selector(skySliderChanged:)];
  slider.identifier = k;
  [slider.widthAnchor constraintEqualToConstant:150].active = YES;
  NSTextField* val = [NSTextField textFieldWithString:[NSString stringWithFormat:@"%.*f", sl.places, v]];
  val.identifier = [k stringByAppendingString:@".value"];
  val.alignment = NSTextAlignmentLeft;
  val.target = self;
  val.action = @selector(skyValueEntered:);
  val.delegate = self;
  [self.valueFields addObject:val];
  [self setValueField:val editing:NO];
  [val.widthAnchor constraintEqualToConstant:44].active = YES;
  NSClickGestureRecognizer* tap = [[NSClickGestureRecognizer alloc] initWithTarget:self
                                                                           action:@selector(skyValueClicked:)];
  [val addGestureRecognizer:tap];
  NSButton* reset = [self resetButtonFor:k];
  NSStackView* control = [NSStackView stackViewWithViews:@[ reset, slider, val ]];
  control.spacing = 6;
  [controls addObject:slider];
  [controls addObject:val];
  [controls addObject:reset];
  [self skySliderChanged:slider];
  return control;
}

- (NSArray<NSView*>*)settingControls {
  return [(self.skyControls ?: @[]) arrayByAddingObjectsFromArray:self.rainControls ?: @[]];
}

- (void)skySliderChanged:(NSSlider*)sender {
  const SkySlider* spec = SliderFor(sender.identifier);
  const double def = spec ? spec->def : 0;
  const int places = spec ? spec->places : 2;
  if (places == 0) sender.doubleValue = std::round(sender.doubleValue);
  for (NSView* v in [self settingControls])
    if ([v.identifier isEqualToString:[sender.identifier stringByAppendingString:@".value"]]) {
      ((NSTextField*)v).stringValue = [NSString stringWithFormat:@"%.*f", places, sender.doubleValue];
      ((NSTextField*)v).textColor = ChangeColor(sender.doubleValue, def);
      [self showReset:sender.identifier changed:std::fabs(sender.doubleValue - def) >= (places ? 0.005 : 0.5)];
      if (NSApp.currentEvent.type == NSEventTypeLeftMouseDown || NSApp.currentEvent.type == NSEventTypeLeftMouseDragged)
        [self setValueField:(NSTextField*)v editing:YES];
    }
}

- (void)setValueField:(NSTextField*)f editing:(BOOL)editing {
  f.editable = editing;
  f.selectable = editing;
  f.bezeled = editing;
  f.drawsBackground = editing;
  if (editing)
    for (NSTextField* v in self.valueFields)
      if (v != f) [self setValueField:v editing:NO];
}

- (NSTextField*)valueFieldFor:(NSString*)key {
  for (NSView* v in [self settingControls])
    if ([v.identifier isEqualToString:[key stringByAppendingString:@".value"]]) return (NSTextField*)v;
  return nil;
}

- (void)skyValueClicked:(NSClickGestureRecognizer*)g {
  NSTextField* f = (NSTextField*)g.view;
  if (!f.enabled) return;
  [self setValueField:f editing:YES];
  [f.window makeFirstResponder:f];
}

- (void)skyValueEntered:(NSTextField*)f {
  NSString* key = [f.identifier stringByDeletingPathExtension];
  for (NSView* v in [self settingControls])
    if ([v isKindOfClass:NSSlider.class] && [v.identifier isEqualToString:key]) {
      NSSlider* sl = (NSSlider*)v;
      sl.doubleValue = std::max(sl.minValue, std::min(sl.maxValue, f.doubleValue));
      [self skySliderChanged:sl];
    }
  [self setValueField:f editing:NO];
  [f.window makeFirstResponder:nil];
}

- (void)controlTextDidEndEditing:(NSNotification*)n {
  NSTextField* f = n.object;
  if (f == self.streamField) [self streamChanged:f];
  else if ([f.identifier hasSuffix:@".value"]) [self skyValueEntered:f];
}

- (NSButton*)resetButtonFor:(NSString*)key {
  NSImage* img = [NSImage imageWithSystemSymbolName:@"arrow.counterclockwise" accessibilityDescription:@"Reset"];
  NSButton* b = [NSButton buttonWithImage:img target:self action:@selector(resetSlider:)];
  b.bezelStyle = NSBezelStyleRounded;
  b.controlSize = NSControlSizeSmall;
  b.toolTip = @"Back to the default";
  b.identifier = [key stringByAppendingString:@".reset"];
  self.resetButtons[key] = b;
  return b;
}

- (void)showReset:(NSString*)key changed:(BOOL)changed {
  NSButton* b = self.resetButtons[key];
  b.enabled = changed;
  b.contentTintColor = changed ? NSColor.systemRedColor : NSColor.tertiaryLabelColor;
}

- (void)resetSlider:(NSButton*)sender {
  NSString* key = [sender.identifier stringByDeletingPathExtension];
  if ([key isEqualToString:kStreamKey]) {
    self.stream.integerValue = DefaultStreamMB();
    [self streamChanged:self.stream];
    return;
  }
  if (const SkySlider* sl = SliderFor(key))
    for (NSView* v in [self settingControls])
      if ([v isKindOfClass:NSSlider.class] && [v.identifier isEqualToString:key]) {
        ((NSSlider*)v).doubleValue = sl->def;
        [self skySliderChanged:(NSSlider*)v];
      }
}

- (void)showStream:(int)v {
  self.streamUnit.stringValue = v >= 1024 ? [NSString stringWithFormat:@"MB (%@ GB)", GBText(v)] : @"MB";
  const int def = DefaultStreamMB();
  NSColor* c = v > def ? NSColor.systemRedColor : v < def ? NSColor.systemOrangeColor : NSColor.labelColor;
  self.streamField.textColor = c;
  ((MacAndreasSliderCell*)self.stream.cell).fill = v > def ? NSColor.systemRedColor : nil;
  self.stream.needsDisplay = YES;
  [self showReset:kStreamKey changed:v != def];
}
- (void)streamChanged:(id)sender {
  const int v = std::max(kStreamMinMB, std::min(kStreamMaxMB, int(lround(
      sender == self.stream ? self.stream.doubleValue : self.streamField.doubleValue))));
  self.stream.integerValue = v;
  self.streamField.stringValue = [NSString stringWithFormat:@"%d", v];
  [self showStream:v];
  const NSEventType t = NSApp.currentEvent.type;
  const BOOL dragging = sender == self.stream && (t == NSEventTypeLeftMouseDown || t == NSEventTypeLeftMouseDragged);
  if (dragging)
    [self setValueField:self.streamField editing:YES];
  else if (sender == self.streamField) {
    [self setValueField:self.streamField editing:NO];
    [self.streamField.window makeFirstResponder:nil];
  }
  const int recommended = DefaultStreamMB();
  if (v <= recommended || v == self.streamAgreedMB) {
    [self keepStream:v];
    return;
  }
  if (dragging) return;
  const int gb = int((NSProcessInfo.processInfo.physicalMemory + (1ull << 29)) >> 30);
  [MacAndreasAsk ask:self.window
               title:[NSString stringWithFormat:@"Use %d MB for streaming?", v]
                text:[NSString stringWithFormat:@"%d GB is recommended for a Mac with %d GB of memory. More keeps more "
                                                @"of the city loaded, but macOS can run short of memory, and the game "
                                                @"stutter. The game can count up to 4 GB.",
                                                recommended / 1024, gb]
                left:[NSString stringWithFormat:@"Keep %d GB", recommended / 1024]
          leftSymbol:@"arrow.uturn.backward"
               right:[NSString stringWithFormat:@"Use %d MB", v]
         rightSymbol:@"checkmark"
                done:^(BOOL yes) {
                  const int kept = yes ? v : recommended;
                  if (yes) self.streamAgreedMB = v;
                  self.stream.integerValue = kept;
                  self.streamField.stringValue = [NSString stringWithFormat:@"%d", kept];
                  [self showStream:kept];
                  [self keepStream:kept];
                }];
}
- (void)keepStream:(int)v {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  if (v == DefaultStreamMB()) [d removeObjectForKey:kStreamKey];
  else [d setInteger:v forKey:kStreamKey];
}

- (NSString*)installedOf:(const Followed&)f {
  if ([f.repo isEqualToString:@"CookiePLMonster/SilentPatch"]) return InstalledRelease(@"silentpatchsa-");
  if ([f.repo isEqualToString:@"aap/skygfx"]) return InstalledRelease(@"skygfx-");
  if ([f.repo isEqualToString:@"cleolibrary/CLEO5"]) return InstalledRelease(@"cleo-");
  if ([f.repo isEqualToString:@"JuniorDjjr/CLEOPlus"]) return InstalledCleoPlus();
  for (const Extra& x : kGitHubMods)
    if ([f.repo isEqualToString:x.follow]) {
      NSString* v = InstalledRelease([NSString stringWithFormat:@"github-%@-", x.pack]);
      return [v rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location == NSNotFound ? nil : v;
    }
  NSString* c = [NSString stringWithContentsOfFile:[self.workspace stringByAppendingPathComponent:@"work/asi/built/.fv-commit"]
                                          encoding:NSUTF8StringEncoding
                                             error:nil];
  return c.length >= 7 ? [c substringToIndex:7] : nil;
}

- (void)showUpdates {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSString* firstNewer = nil;
  int newers = 0;
  for (const Followed& f : kFollowed) {
    NSTextField* label = self.updateLabels[f.repo];
    NSButton* button = self.updateButtons[f.repo];
    if (!label) continue;
    NSDictionary* seen = [d dictionaryForKey:[@"Latest." stringByAppendingString:f.repo]];
    NSString* latest = seen[@"tag"];
    NSString* have = [self installedOf:f];
    BOOL newer = NO;
    NSString* text;
    if (!have)
      text = latest ? [NSString stringWithFormat:@"Not installed yet; the newest is %@.", QuoteVersion(latest)]
                    : @"Not installed yet.";
    else if (!latest)
      text = [NSString stringWithFormat:@"%@ installed.", have];
    else if (!NewerVersion(latest, have))
      text = [NSString stringWithFormat:@"%@ installed: the newest.", have];
    else
      text = [NSString stringWithFormat:@"%@ installed; %@ is out.", have, latest], newer = YES;
    const BOOL downloaded = !newer && [[d stringArrayForKey:@"ModsNeedBuild"] containsObject:f.name];
    if (NSArray* parts = self.titleParts[f.repo]) {
      NSTextField* t = self.titleLabels[f.repo];
      NSAttributedString* line = TitleLine(parts[0], have, parts[1], parts[2]);
      if (newer) line = MarkNewer(line, VersionText(have), VersionText(latest));
      else if (downloaded) line = MarkNewer(line, VersionText(have), nil);
      t.attributedStringValue = line;
      t.toolTip = t.stringValue;
    }
    if (have && !newer) text = @"";
    else if (newer) text = @"";
    [self.updateBoxes[f.repo] setNewer:newer ? latest : nil current:have];
    label.stringValue = text;
    label.toolTip = text.length ? text : nil;
    label.hidden = !text.length;
    label.textColor = newer ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
    const BOOL updatingThis = [self.updating containsObject:f.repo];
    const BOOL installing = downloaded && self.task && [self.taskKind isEqualToString:@"convert"];
    MacAndreasButton* mb = (MacAndreasButton*)button;
    button.hidden = (!newer && !updatingThis && !downloaded) || [f.repo isEqualToString:@"aap/skygfx"];
    mb.busy = updatingThis || installing;
    button.title = updatingThis ? @"Downloading" : installing ? @"Installing" : downloaded ? @"Install Update" : @"Download Update";
    mb.symbolName = downloaded ? @"checkmark.circle" : @"arrow.down.circle";
    mb.fill = downloaded ? DarkerColor(NSColor.systemGreenColor, 0.25) : ButtonBlueColor();
    button.enabled = (!self.task && self.isBuilt) || mb.busy;
    button.toolTip = !self.isBuilt ? @"Compile SA first: then the update goes into the game."
                     : self.task && !mb.busy ? @"After the build"
                     : downloaded ? @"Builds the game again with it (Recompile: only what changed)."
                                  : [NSString stringWithFormat:@"Downloads %@ into the mods; Install Update then builds "
                                                               @"the game with it.", QuoteVersion(latest)];
    if (newer) {
      if (!firstNewer) firstNewer = f.repo;
      newers++;
    }
  }
  [self showSkyGet];
  self.firstModUpdate = firstNewer;
  self.modsUpdateLink.attributedTitle =
      LinkTitle(newers == 1 ? @"1 mod has an update" : [NSString stringWithFormat:@"%d mods have updates", newers],
                DarkerColor(NSColor.systemOrangeColor, 0.2));
  self.modsUpdateLink.toolTip = @"To the first of them";
  self.modsUpdateLine.hidden = newers == 0;
}

- (void)checkOrUpdate:(NSButton*)sender {
  NSArray* waiting = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"ModsNeedBuild"];
  for (const Followed& f : kFollowed)
    if ([f.repo isEqualToString:sender.identifier] && [waiting containsObject:f.name]) {
      if (self.modsOnly) [self prepareThen:nil];
      else [self convert:sender];
      return;
    }
  [self updateMods:sender];
}

- (void)openRelease:(NSButton*)sender {
  if (NSURL* u = [NSURL URLWithString:sender.identifier]) [NSWorkspace.sharedWorkspace openURL:u];
}

- (void)checkUpdates:(id)sender {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSDate* at = [d objectForKey:@"LatestCheckedAt"];
  if (!sender && at && -at.timeIntervalSinceNow < 24 * 3600 && [d integerForKey:@"LatestCheckedBuild"] == ThisBuild())
    return;
  [d setObject:NSDate.date forKey:@"LatestCheckedAt"];
  [d setInteger:ThisBuild() forKey:@"LatestCheckedBuild"];
  self.modChecksLeft = NSInteger(std::size(kFollowed));
  for (const Followed& f : kFollowed) {
    NSString* repo = f.repo, *match = f.tagMatch, *asset = f.asset;
    NSString* api = match ? [NSString stringWithFormat:@"%@/releases?per_page=%d", GitHubAPI(repo), asset ? 100 : 20]
                          : [GitHubAPI(repo) stringByAppendingString:@"/commits?per_page=1"];
    NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:api]];
    [req setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"MacAndreas" forHTTPHeaderField:@"User-Agent"];
    [[NSURLSession.sharedSession dataTaskWithRequest:req
                                   completionHandler:^(NSData* data, NSURLResponse* r, NSError* e) {
      NSArray* list = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
      if (![list isKindOfClass:NSArray.class]) list = @[];
      NSDictionary* found = asset && list.count ? NewestShipped(list, match, asset) : nil;
      for (NSDictionary* item in asset ? @[] : list) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        if (!match) {
          NSString* sha = item[@"sha"];
          if ([sha isKindOfClass:NSString.class] && sha.length >= 7)
            found = @{@"tag" : [sha substringToIndex:7], @"url" : item[@"html_url"] ?: @""};
          break;
        }
        if ([item[@"draft"] boolValue] || [item[@"prerelease"] boolValue]) continue;
        NSString* tag = item[@"tag_name"];
        if (![tag isKindOfClass:NSString.class] || (match.length && ![tag containsString:match])) continue;
        found = @{@"tag" : tag, @"url" : item[@"html_url"] ?: @""};
        break;
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        if (found) [NSUserDefaults.standardUserDefaults setObject:found forKey:[@"Latest." stringByAppendingString:repo]];
        [self showUpdates];
        if (--self.modChecksLeft == 0 && self.modsChecked) {
          void (^then)(void) = self.modsChecked;
          self.modsChecked = nil;
          then();
        }
      });
    }] resume];
  }
  [self showUpdates];
}

- (void)buildLauncher {
  [self clearWindow];
  [FluidTable() removeAllObjects];
  gLayoutWidth = self.layoutWidth;
  self.locked = nil;
  self.needsGame = nil;
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;

  self.extraBoxes = [NSMutableArray new];
  self.valueFields = [NSMutableArray new];
  self.resetButtons = [NSMutableDictionary new];
  self.updateLabels = [NSMutableDictionary new];
  self.followRows = [NSMutableDictionary new];
  self.titleLabels = [NSMutableDictionary new];
  self.titleParts = [NSMutableDictionary new];
  self.updateBoxes = [NSMutableDictionary new];
  self.updateButtons = [NSMutableDictionary new];
  self.updateBars = [NSMutableDictionary new];
  self.cardSwitches = [NSMapTable weakToWeakObjectsMapTable];
  self.modTable = [NSMutableArray new];
  self.modNames = [NSMutableArray new];
  self.downloadRows = [NSMutableDictionary new];
  self.pageSearches = [NSMutableDictionary new];
  self.rowWords = [NSMapTable weakToStrongObjectsMapTable];
  const CGFloat cardWidth = self.layoutWidth - 110, rowWidth = cardWidth - 36;

  self.wrapAbout = YES;
  NSStackView* generalPage = [self list];
  generalPage.spacing = 26;
  self.sectionStyle = YES;
  NSStackView* general = [self addCardTo:generalPage title:@"Display & Graphics"
                                subtitle:@"How the game opens and looks on your Mac." symbol:@"display"
                                   width:cardWidth];
  NSStackView* displayCard = general;
  self.display = [self popup:@[ @"Full Screen", @"Windowed" ] selected:[d boolForKey:kWindowKey] ? 1 : 0];
  [self.display.widthAnchor constraintEqualToConstant:kPopupWidth].active = YES;
  [self addRow:@"Display Mode" credit:nil
         about:@"Windowed, the green button takes it full screen too."
       control:self.display indent:0 to:general width:rowWidth];
  general = [self addCardTo:generalPage title:@"iCloud Save"
                   subtitle:@"Your saves kept in iCloud Drive, as well as on this Mac."
                     symbol:@"icloud" width:cardWidth];
  self.cloud = [MacAndreasToggle new];
  self.cloud.state = [d boolForKey:kCloudKey] ? NSControlStateValueOff : NSControlStateValueOn;
  [self addRow:CloudSaves() ? @"On Every Mac You Play On" : @"iCloud Drive Is Off" credit:nil
         about:CloudSaves() ? @"The newer copy of a save wins; the one it replaces is kept in Backups."
                            : @"Turn on iCloud Drive (System Settings, your name, iCloud); until then saves stay here."
       control:[NSView new] indent:0 to:general width:rowWidth];
  [self putSwitch:self.cloud onCard:general];
  self.wrapAbout = NO;

  self.sectionStyle = NO;
  NSStackView* enhPage = [self list];
  enhPage.spacing = 26;
  self.buildingMods = YES;
  self.toggleAllButton = [MacAndreasButton buttonWithTitle:@"Disable All" symbol:@"xmark.circle" large:NO target:self
                                                    action:@selector(toggleAllMods:)];
  self.toggleAllButton.identifier = @"all";
  self.sectionAccessory = self.toggleAllButton;
  self.sectionButtons = [NSMutableArray new];
  self.sectionToggles = [NSMutableArray new];
  [self noteInstalledMods];
  NSStackView* loader = [self addSectionTo:enhPage title:@"Mod Loader"
                                  subtitle:@"CLEO runs CLEO mods: yours in the Mods folder, and MacAndreas's. "
                                           @"Translations puts the game's text in your language."
                                    symbol:@"scroll" width:cardWidth];
  const NSUInteger loaderFrom = self.extraBoxes.count;
  self.modEntries = [NSMutableArray new];
  self.modLists = [NSMutableArray new];
  self.modsFiltered = NO;
  self.modHideOn = self.modHideOff = self.modHideShipped = self.modHideOthers = NO;
  self.modSortKind = 0;
  for (const Extra& x : kModLoader) {
    NSStackView* rows = [self modBoxIn:loader width:cardWidth];
    const NSUInteger from = self.extraBoxes.count;
    [self addExtra:x to:rows width:rowWidth];
    [self noteMod:x rows:rows in:loader shipped:YES toggleFrom:from];
  }
  self.loaderToggles = [self.extraBoxes subarrayWithRange:NSMakeRange(loaderFrom, self.extraBoxes.count - loaderFrom)];
  [self addTranslationsTo:[self modBoxIn:loader width:cardWidth] width:rowWidth];
  MacAndreasButton* modsFolder = [MacAndreasButton buttonWithTitle:@"Open Mods Folder" symbol:@"folder" large:NO
                                                            target:self action:@selector(openMods:)];
  [self addRow:@"Your Mods" credit:nil
         about:@"Your own mods, as Modloader takes them: each a folder or an archive in the Mods folder."
       control:modsFolder indent:0 to:[self modBoxIn:loader width:cardWidth] width:rowWidth];
  NSStackView* card = nil;
  NSTextField* recTitle = [NSTextField labelWithString:@"Recommended Mods"];
  recTitle.font = [NSFont systemFontOfSize:NSFont.systemFontSize + 4 weight:NSFontWeightBold];

  NSStackView* recHead = [NSStackView stackViewWithViews:@[ recTitle ]];
  recHead.orientation = NSUserInterfaceLayoutOrientationVertical;
  recHead.alignment = NSLayoutAttributeLeading;
  recHead.spacing = 4;
  [enhPage addArrangedSubview:recHead];
  NSDictionary<NSString*, NSString*>* kindOf = @{
    @"Night Sky" : @"Visuals & Textures", @"Enhanced Photo Camera" : @"Visuals & Textures", @"3D Birds" : @"World",
    @"RainFX" : @"Visuals & Textures", @"Drops on Screen" : @"Visuals & Textures", @"SkyGfx" : @"Visuals & Textures",
    @"Project 2DFX" : @"Quality of Life",
    @"SA-MixSets" : @"Quality of Life",
    @"NPC Skin Model Variations" : @"Enhanced NPCs", @"PedFuncs" : @"Enhanced NPCs",
    @"Extended Gang Wars" : @"Enhanced NPCs", @"Blood Stains" : @"Enhanced NPCs", @"VehFuncs" : @"Vehicle Enhancements", @"Real Traffic Fix" : @"Enhanced NPCs", @"Wheel Detach" : @"Vehicle Enhancements",
  };
  std::vector<const Extra*> shipped;
  for (const Extra& x : kNightSky) shipped.push_back(&x);
  for (const Extra& x : kPhotoCamera) shipped.push_back(&x);
  for (const Extra& x : kBirds3D) shipped.push_back(&x);
  shipped.push_back(&kSkyGfx[0]);
  shipped.push_back(&kRainFX[0]);
  shipped.push_back(&kScreenDrops[0]);
  for (const Extra& x : kGitHubMods) shipped.push_back(&x);
  for (const Tier& t : kTiers) {
    NSStackView* section = nil;
    MacAndreasButton* all = [MacAndreasButton buttonWithTitle:@"Disable All" symbol:@"xmark.circle" large:NO target:self
                                                       action:@selector(toggleAllMods:)];
    all.identifier = [NSString stringWithFormat:@"%lu", (unsigned long)self.sectionButtons.count];
    const NSUInteger from = self.extraBoxes.count;
    auto boxFor = [&]() {
      if (!section) {
        self.sectionAccessory = all;
        section = [self addSectionTo:enhPage title:t.title subtitle:t.subtitle symbol:t.symbol width:cardWidth];
      }
      return [self modBoxIn:section width:cardWidth];
    };
    for (const Extra* x : shipped)
      if ([kindOf[x->title] ?: @"Quality of Life" isEqualToString:t.title]) {
        NSStackView* rows = boxFor();
        const NSUInteger at = self.extraBoxes.count;
        [self addExtra:*x to:rows width:rowWidth];
        if (x == &kScreenDrops[0]) {
          self.buildingMods = NO;
          for (size_t i = 1; i < std::size(kScreenDrops); i++) [self addExtra:kScreenDrops[i] to:rows width:rowWidth];
          self.buildingMods = YES;
        }
        [self noteMod:*x rows:rows in:section shipped:YES toggleFrom:at];
      }
    for (size_t i = 0; i < t.count; i++) {
      const Extra& x = t.rows[i];
      if (!x.pack || !ModSources()[x.pack]) continue;
      if (std::any_of(shipped.begin(), shipped.end(), [&](const Extra* y) { return [y->pack isEqualToString:x.pack]; }))
        continue;
      NSStackView* rows = boxFor();
      const NSUInteger at = self.extraBoxes.count;
      [self addRecommended:x to:rows width:rowWidth];
      [self noteMod:x rows:rows in:section shipped:NO toggleFrom:at];
    }
    if (section) {
      [self.modLists addObject:@[ section, [section.arrangedSubviews copy] ]];
      [self.sectionButtons addObject:all];
      [self.sectionToggles addObject:[self.extraBoxes subarrayWithRange:NSMakeRange(from, self.extraBoxes.count - from)]];
    }
  }
  self.buildingMods = NO;
  [self showModDetails];
  [self.modLists insertObject:@[ loader, [loader.arrangedSubviews copy] ] atIndex:0];
  self.modsPage = enhPage;
  self.modResultsHead = [NSTextField labelWithString:@""];
  self.modResultsHead.font = [NSFont systemFontOfSize:15 weight:NSFontWeightBold];
  self.modResults = [NSStackView new];
  self.modResults.orientation = NSUserInterfaceLayoutOrientationVertical;
  self.modResults.alignment = NSLayoutAttributeLeading;
  self.modResults.spacing = 8;
  self.modResultsBlock = [NSStackView stackViewWithViews:@[ self.modResultsHead, self.modResults ]];
  self.modResultsBlock.orientation = NSUserInterfaceLayoutOrientationVertical;
  self.modResultsBlock.alignment = NSLayoutAttributeLeading;
  self.modResultsBlock.spacing = 10;
  self.modResultsBlock.hidden = YES;
  [enhPage insertArrangedSubview:self.modResultsBlock atIndex:0];
  NSView* enhancements = [self modsSearchOver:[self scrolling:enhPage] width:cardWidth];

  NSStackView* patchPage = [self list];
  patchPage.spacing = 26;
  self.sectionStyle = YES;
  card = [self addCardTo:patchPage title:@"Patches"
                subtitle:@"Fixes for the game, on unless you turn them off. SilentPatch and FramerateVigilante are "
                         @"checked for updates once a day."
                  symbol:@"bandage" width:cardWidth];
  for (const Extra& x : kPatches) [self addExtra:x to:card width:rowWidth];
  NSView* patches = [self search:@"Patches" page:patchPage placeholder:@"Search patches or authors"
                           found:@[ @"No patches found.", @"1 patch", @"%lu patches" ]
                         filters:@[ @[ @"All Patches", @0 ], @[], @[ @"Enabled", @1 ], @[ @"Disabled", @2 ], @[],
                                    @[ @"Made by MacAndreas", @3 ], @[ @"Third-Party", @4 ] ]
                           sorts:@[ @[ @"Relevance", @0 ], @[], @[ @"Name A–Z", @1 ], @[ @"Name Z–A", @2 ], @[],
                                    @[ @"Author A–Z", @3 ], @[ @"Author Z–A", @4 ] ]
                           width:cardWidth];

  NSStackView* gfxPage = [self list];
  gfxPage.spacing = 26;
  for (NSView* v in [generalPage.arrangedSubviews copy]) {
    [generalPage removeArrangedSubview:v];
    [v removeFromSuperview];
    [gfxPage addArrangedSubview:v];
  }
  card = displayCard;
  const NSSize screen = NSScreen.mainScreen.frame.size;
  const double shape = screen.height > 0 ? screen.width / screen.height : 1.6;
  NSString* autoShape = std::fabs(shape - 1.6) <= std::fabs(shape - 16.0 / 9.0) ? @"16:10" : @"16:9";
  self.aspect = [self popup:@[ [NSString stringWithFormat:@"Auto (%@)", autoShape], @"16:10", @"16:9" ]
                   selected:std::min<NSInteger>(2, std::max<NSInteger>(0, [d integerForKey:kAspectKey]))];
  [self addRow:@"Aspect Ratio" credit:nil
         about:@"The screen's shape in full screen; Auto is your display's."
       control:self.aspect indent:0 to:card width:rowWidth];
  [self.aspect.widthAnchor constraintEqualToConstant:kPopupWidth].active = YES;
  self.msaa = [self popup:@[ @"Off", @"2×", @"4×" ] selected:MsaaChoice(d) - 1];
  [self addRow:@"Antialiasing" credit:nil
         about:@"Smooths edges, at a cost: off is the fastest, 4× the smoothest. In place of the game's own setting."
       control:self.msaa indent:0 to:card width:rowWidth];
  [self.msaa.widthAnchor constraintEqualToConstant:kPopupWidth].active = YES;
  self.renderScale = [self popup:@[ @"100%", @"85%", @"75%", @"67%", @"50%" ]
                        selected:std::min<NSInteger>(4, std::max<NSInteger>(0, [d integerForKey:kRenderScaleKey] - 1))];
  [self addRow:@"Render Scale" credit:nil
         about:@"Draws the game at a share of your screen's size, shown filling it: lower is faster and a little softer."
       control:self.renderScale indent:0 to:card width:rowWidth];
  [self.renderScale.widthAnchor constraintEqualToConstant:kPopupWidth].active = YES;
  for (const Extra& x : kGraphics) [self addExtra:x to:card width:rowWidth];
  const NSInteger npu = std::min<NSInteger>(3, std::max<NSInteger>(0, [d integerForKey:kNpuKey]));
  self.npuToggle = [MacAndreasToggle new];
  self.npuToggle.state = npu ? NSControlStateValueOn : NSControlStateValueOff;
  self.npuToggle.target = self;
  self.npuToggle.action = @selector(extraChanged:);
  [self addRow:@"Neural Engine" credit:@"Apple (VideoToolbox)"
         about:@"Apple's Neural Engine works on each frame: sharper upscaling or extra frames. macOS 26 or later."
       control:self.npuToggle indent:0 to:card width:rowWidth];
  self.npu = [self popup:@[ @"Upscaling 1.5×", @"Upscaling 2×", @"Frame generation" ]
                selected:std::max<NSInteger>(0, (npu ? npu : std::max<NSInteger>(1, [d integerForKey:@"NeuralEngineMode"])) - 1)];
  [self addRow:@"Mode" credit:nil
         about:@"Upscaling: fewer pixels, made sharp. Frame generation: extra frames."
       control:self.npu indent:22 to:card width:rowWidth];
  [self.npu.widthAnchor constraintEqualToConstant:kPopupWidth].active = YES;
  self.stream = [NSSlider new];
  self.stream.cell = [MacAndreasSliderCell new];
  self.stream.minValue = kStreamMinMB;
  self.stream.maxValue = kStreamMaxMB;
  self.stream.doubleValue = StreamMB(d);
  self.stream.target = self;
  self.stream.action = @selector(streamChanged:);
  self.stream.continuous = YES;
  [self.stream.widthAnchor constraintEqualToConstant:150].active = YES;
  self.streamField = [NSTextField textFieldWithString:[NSString stringWithFormat:@"%d", StreamMB(d)]];
  NSNumberFormatter* mb = [NSNumberFormatter new];
  mb.allowsFloats = NO;
  mb.minimum = @(kStreamMinMB);
  mb.maximum = @(kStreamMaxMB);
  self.streamField.formatter = mb;
  self.streamField.alignment = NSTextAlignmentRight;
  self.streamField.target = self;
  self.streamField.action = @selector(streamChanged:);
  self.streamField.identifier = [kStreamKey stringByAppendingString:@".value"];
  self.streamField.delegate = self;
  [self.valueFields addObject:self.streamField];
  [self setValueField:self.streamField editing:NO];
  [self.streamField addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self
                                                                                    action:@selector(skyValueClicked:)]];
  [self.streamField.widthAnchor constraintEqualToConstant:40].active = YES;
  self.streamUnit = [NSTextField labelWithString:@"MB"];
  NSTextField* widest = [NSTextField labelWithString:[NSString stringWithFormat:@"MB (%@ GB)", GBText(1920)]];
  [self.streamUnit.widthAnchor constraintEqualToConstant:std::ceil(widest.fittingSize.width) + 2].active = YES;
  NSView* sliderBox = [NSView new];
  self.stream.translatesAutoresizingMaskIntoConstraints = NO;
  [sliderBox addSubview:self.stream];
  [NSLayoutConstraint activateConstraints:@[
    [self.stream.leadingAnchor constraintEqualToAnchor:sliderBox.leadingAnchor],
    [self.stream.trailingAnchor constraintEqualToAnchor:sliderBox.trailingAnchor],
    [self.stream.centerYAnchor constraintEqualToAnchor:sliderBox.centerYAnchor constant:1],
    [sliderBox.heightAnchor constraintEqualToAnchor:self.stream.heightAnchor constant:2],
  ]];
  NSStackView* streamControl = [NSStackView stackViewWithViews:@[
    [self resetButtonFor:kStreamKey], sliderBox, self.streamField, self.streamUnit
  ]];
  streamControl.spacing = 6;
  streamControl.alignment = NSLayoutAttributeCenterY;
  [streamControl setCustomSpacing:3 afterView:self.streamField];
  [self addRow:@"Memory for Streaming" credit:nil
         about:@"How much of the city and how many kinds of cars stay loaded."
       control:streamControl indent:0 to:card width:rowWidth];
  self.stream.toolTip = [NSString stringWithFormat:@"Up to %d MB, the most the 32-bit game's memory holds beside the rest (recommended: "
                                                  @"%d MB). Applies in the game as it runs.",
                                                  kStreamMaxMB, DefaultStreamMB()];
  if (StreamMB(d) > DefaultStreamMB()) self.streamAgreedMB = StreamMB(d);
  [self showStream:StreamMB(d)];

  card = [self addCardTo:gfxPage title:@"AI Upscaling"
                subtitle:@"Your game's own textures upscaled on your Mac's Neural Engine (macOS 26)."
                  symbol:@"sparkles" width:cardWidth];
  for (const Extra& x : kMacHD) [self addExtra:x to:card width:rowWidth];
  self.liveMaxMenu = [self popup:@[ @"256 px", @"512 px", @"1024 px" ]
                        selected:std::min<NSInteger>(2, std::max<NSInteger>(0, [d integerForKey:kLiveMaxKey]))];
  self.liveMaxMenu.target = self;
  self.liveMaxMenu.action = @selector(liveMaxChanged:);
  [self.liveMaxMenu.widthAnchor constraintEqualToConstant:kPopupWidth].active = YES;
  [self addRow:@"Textures Up To" credit:nil
         about:@"Bigger ones, from HD mods, are upscaled too: slower the first time, and a bigger cache."
       control:self.liveMaxMenu indent:22 to:card width:rowWidth];
  [self addUpscaleTo:card width:rowWidth];
  self.ownBoxes = NO;
  self.sectionStyle = NO;
  NSView* graphics = [self settingsSearch:@"Game Settings" page:gfxPage placeholder:@"Search game settings"
                                    width:cardWidth];
  [self showUpdates];
  [self checkUpdates:nil];
  [self checkAppUpdate:NO];
  [self launchUpdates];
  [self extraChanged:nil];


  self.wrapAbout = YES;
  NSStackView* aboutPage = [self list];
  aboutPage.spacing = 16;
  card = [self addCardTo:aboutPage title:@"MacAndreas"
                subtitle:VersionText()
                  symbol:@"info.circle" width:cardWidth];
  [self paragraph:@"A faithful recompile of your own legally owned copy of SA for Apple "
                  @"silicon, with mod support: your game's code and files, made into a Mac app on your Mac. No Wine, no "
                  @"emulator: the same game, only the platform under it is new."
               in:card width:rowWidth];
  [self addRow:@"Licence" credit:nil
         about:@"Free software under the GNU General Public License, version 3 (GPL-3.0): you may use, study, share and "
               @"change it."
       control:[self link:@"Licence" to:@"https://github.com/Mac-Andreas/app/blob/main/LICENSE"]
        indent:0 to:card width:rowWidth];
  [self addRow:@"Source Code" credit:nil about:@"github.com/Mac-Andreas/app"
       control:[self link:@"GitHub" to:@"https://github.com/Mac-Andreas/app"]
        indent:0 to:card width:rowWidth];
  [self paragraph:@"Credit goes to the respective owners. MacAndreas contains no part of the game: it is built on "
                  @"your Mac from your own legally owned copy."
               in:card width:rowWidth].textColor = NSColor.secondaryLabelColor;
  card = [self addCardTo:aboutPage title:@"A Request to Modders" subtitle:@"To the authors of SA mods."
                  symbol:@"hand.wave" width:cardWidth];
  [self paragraph:@"We like your mods. Many of them say they mustn't be re-uploaded or bundled, so MacAndreas ships only "
                  @"the mods whose licences allow it and links to the rest as Recommended Mods."
               in:card width:rowWidth];
  [self paragraph:@"If you'd let MacAndreas ship yours, it will be recompiled for the Mac and come with MacAndreas, "
                  @"credited to you. This is a community project: we'd like players to get a great SA in "
                  @"one bundle, rather than following videos to install a hundred mods one by one."
               in:card width:rowWidth];
  [self paragraph:@"We hope we can agree. To give your permission, create a pull request adding your name and mod to "
                  @"packaging/PERMISSIONS.md: it marks the permission as granted by you and approves your mod for "
                  @"recompiling and bundling with MacAndreas."
               in:card width:rowWidth];
  [self addRow:@"Give Your Permission" credit:nil about:@"Add a row with your name and your mod (and any limits)."
       control:[self link:@"PERMISSIONS.md"
                       to:@"https://github.com/Mac-Andreas/app/blob/main/packaging/PERMISSIONS.md"]
        indent:0 to:card width:rowWidth];
  NSString* version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
  NSStackView* cc = [self addCardTo:aboutPage title:@"Made With"
                           subtitle:[NSString stringWithFormat:@"What MacAndreas %@ is built on.", version]
                             symbol:@"wrench.and.screwdriver" width:cardWidth];
  [self creditName:@"SwARc / x86recomp" licence:@"MIT" by:@"JTM-rootstorm" url:@"https://github.com/JTM-rootstorm/SwARc"
               about:@"The translator and the Mac runtime." to:cc width:rowWidth];
  [self creditName:@"Liberty Pro Max" licence:@"GPL-3.0" by:@"Awis13" url:@"https://github.com/Awis13/liberty-pro-max"
               about:@"The approach MacAndreas follows, and these windows' design." to:cc width:rowWidth];
  [self creditName:@"Ghidra" licence:@"Apache-2.0" by:@"the NSA" url:@"https://github.com/NationalSecurityAgency/ghidra"
               about:@"Maps the game's code for the translator, on your Mac; not shipped." to:cc width:rowWidth];
  [self creditName:@"LLVM and clang" licence:@"Apache-2.0 with LLVM exceptions" by:nil url:@"https://github.com/llvm/llvm-project"
               about:@"Compiles the translated game for Apple silicon." to:cc width:rowWidth];
  [self creditName:@"Zydis" licence:@"MIT" by:@"zyantific" url:@"https://github.com/zyantific/zydis"
               about:@"Decodes the game's x86 instructions for the translator." to:cc width:rowWidth];
  [self creditName:@"SDL 3" licence:@"zlib" by:nil url:@"https://github.com/libsdl-org/SDL"
               about:@"The game's window, input and controllers." to:cc width:rowWidth];
  [self creditName:@"glslang" licence:@"BSD-3-Clause and others" by:@"the Khronos Group" url:@"https://github.com/KhronosGroup/glslang"
               about:@"Compiles the renderer's shaders." to:cc width:rowWidth];
  [self creditName:@"SPIRV-Cross" licence:@"Apache-2.0" by:@"the Khronos Group" url:@"https://github.com/KhronosGroup/SPIRV-Cross"
               about:@"Turns those shaders into Metal's." to:cc width:rowWidth];
  [self creditName:@"FFmpeg" licence:@"LGPL-2.1 or later (GPL-2.0 in Homebrew's build)" by:nil url:@"https://github.com/FFmpeg/FFmpeg"
               about:@"Plays the game's audio streams and intro movies." to:cc width:rowWidth];
  [self creditName:@"FreeType" licence:@"FreeType License or GPL-2.0" by:nil url:@"https://github.com/freetype/freetype"
               about:@"Draws text, such as the intro's \"Press any key to skip\"." to:cc width:rowWidth];
  [self creditName:@"Fontconfig" licence:@"MIT-style" by:@"freedesktop.org" url:@"https://gitlab.freedesktop.org/fontconfig/fontconfig"
               about:@"Finds fonts for FreeType." to:cc width:rowWidth];
  [self creditName:@"xwin" licence:@"MIT or Apache-2.0" by:@"Jake Shadle" url:@"https://github.com/Jake-Shadle/xwin"
               about:@"Microsoft's C runtime headers, to build the open-source plugins from source." to:cc width:rowWidth];
  [self creditName:@"CMake" licence:@"BSD-3-Clause" by:@"Kitware" url:@"https://github.com/Kitware/CMake"
               about:@"Configures the build." to:cc width:rowWidth];
  [self creditName:@"Ninja" licence:@"Apache-2.0" by:nil url:@"https://github.com/ninja-build/ninja"
               about:@"Runs the build." to:cc width:rowWidth];
  [self creditName:@"xdelta" licence:@"Apache-2.0" by:@"Joshua MacDonald" url:@"https://github.com/jmacd/xdelta"
               about:@"Applies the downgrader's patches." to:cc width:rowWidth];
  [self creditName:@"The Unarchiver (unar)" licence:@"LGPL-2.1" by:@"MacPaw" url:@"https://github.com/MacPaw/XADMaster"
               about:@"Unpacks mod archives." to:cc width:rowWidth];
  [self creditName:@"7-Zip" licence:@"LGPL-2.1 with the unRAR restriction" by:@"Igor Pavlov" url:@"https://github.com/ip7z/7zip"
               about:@"Unpacks mod archives." to:cc width:rowWidth];
  [self creditName:@"bc7enc" licence:@"MIT or public domain" by:@"Richard Geldreich, Jr." url:@"https://github.com/richgel999/bc7enc_rdo"
               about:@"Compresses mods' textures to BC7, a quarter of their memory." to:cc width:rowWidth];
  [self creditName:@"Homebrew" licence:@"BSD-2-Clause" by:nil url:@"https://github.com/Homebrew/brew"
               about:@"Installs these tools on your Mac." to:cc width:rowWidth];
  cc = [self addCardTo:aboutPage title:@"Shipped With MacAndreas"
              subtitle:@"Recompiled for the Mac with the game: their licences let it." symbol:@"shippingbox"
                 width:cardWidth];
  [self creditName:@"SilentPatch" licence:@"MIT" by:@"Silent" url:@"https://github.com/CookiePLMonster/SilentPatch"
               about:@"Fixes for the game's own bugs; on by default." to:cc width:rowWidth];
  [self creditName:@"FramerateVigilante" licence:@"MIT" by:@"Junior_Djjr, ThirteenAG" url:@"https://github.com/JuniorDjjr"
               about:@"What the game made for 30 fps, right at 60; built from its source, always on." to:cc width:rowWidth];
  [self creditName:@"plugin-sdk" licence:@"zlib" by:@"DK22Pac" url:@"https://github.com/DK22Pac/plugin-sdk"
               about:@"What the plugins MacAndreas builds from source are built with." to:cc width:rowWidth];
  [self creditName:@"CLEO 5" licence:@"MIT" by:@"the CLEO team" url:@"https://github.com/cleolibrary/CLEO5"
               about:@"Runs CLEO scripts: the mod loader." to:cc width:rowWidth];
  [self creditName:@"CLEO+" licence:@"MIT" by:@"Junior_Djjr" url:@"https://github.com/JuniorDjjr/CLEOPlus"
               about:@"CLEO's plugin many CLEO mods need." to:cc width:rowWidth];
  [self creditName:@"Project 2DFX" licence:@"GPL-3.0" by:@"ThirteenAG" url:@"https://github.com/ThirteenAG/III.VC.SA.IV.Project2DFX"
               about:@"The city's lights seen from far away; off until you turn it on." to:cc width:rowWidth];
  [self creditName:@"ModelVariations" licence:@"GPL-3.0" by:@"ViperJohnGR" url:@"https://github.com/ViperJohnGR/ModelVariations"
               about:@"Variety for people, vehicles and weapons; off until you turn it on." to:cc width:rowWidth];
  [self creditName:@"ExGangWars" licence:@"MIT" by:@"Silent" url:@"https://github.com/CookiePLMonster/ExGangWars"
               about:@"Gang wars that spread further; off until you turn it on." to:cc width:rowWidth];
  [self creditName:@"BloodStains" licence:@"MIT" by:@"Ahmed Hazem" url:@"https://github.com/qhmedhazem/BloodStains"
               about:@"Blood where people are hit; on unless you turn it off. With safetyhook (BSL-1.0) and Zydis (MIT)."
                  to:cc width:rowWidth];
  [self creditName:@"SA-MixSets" licence:@"MIT" by:@"Junior_Djjr" url:@"https://github.com/JuniorDjjr/SA-MixSets"
               about:@"Dozens of the game's settings and fixes; built from its source, off until you turn it on." to:cc width:rowWidth];
  [self creditName:@"PedFuncs" licence:@"MIT" by:@"Junior_Djjr" url:@"https://github.com/JuniorDjjr/PedFuncs"
               about:@"What people's models made for it do; built from its source, off until you turn it on." to:cc width:rowWidth];
  [self creditName:@"VehFuncs" licence:@"MIT" by:@"Junior_Djjr" url:@"https://github.com/JuniorDjjr/VehFuncs"
               about:@"What vehicles' models made for it do; built from its source, off until you turn it on." to:cc width:rowWidth];
  [self creditName:@"Real Traffic Fix" licence:@"MIT" by:@"Junior_Djjr" url:@"https://github.com/JuniorDjjr/real-traffic-fix"
               about:@"Traffic that drives as in life; built from its source (its settings MacAndreas's), off until you "
                     @"turn it on." to:cc width:rowWidth];
  [self creditName:@"Wheel Detach" licence:@"MIT" by:@"Junior_Djjr" url:@"https://github.com/JuniorDjjr/wheel-detach"
               about:@"Wheels come off in crashes." to:cc width:rowWidth];
  [self creditName:@"ModelExtras" licence:@"MIT" by:@"Grinch_, Caner Karaca, Ameer, KaiQ" url:@"https://github.com/user-grinch/ModelExtras"
               about:@"Lights, sirens and gauges for vehicles' models made for it; built from its source, with Revamped Vehicles "
                     @"Project or on its own." to:cc width:rowWidth];
  cc = [self addCardTo:aboutPage title:@"MacAndreas's Own, After Others' Ideas"
              subtitle:@"Made for MacAndreas from the start: the idea is theirs, the code isn't."
                symbol:@"lightbulb" width:cardWidth];
  [self creditName:@"Widescreen fix" licence:@"GPL-3.0" by:@"MacAndreas, after ThirteenAG's Widescreen Fix"
               url:@"https://github.com/ThirteenAG/WidescreenFixesPack"
             about:@"Any screen's true shape and a wider view (Hor+), with Widescreen on in Display Setup; always on."
                to:cc width:rowWidth];
  [self creditName:@"RainFX" licence:@"MIT" by:@"MacAndreas, after TrushinVlad's Rain Mods (updated by ArtemQa146)"
               url:@"https://github.com/xyranaut/RainFX-SA"
             about:@"Puddles and drops on the screen in the rain." to:cc width:rowWidth];
  [self creditName:@"3D Birds" licence:@"MIT" by:@"MacAndreas, after The Birds Update (LINK/2012, Junior_Djjr)"
               url:@"https://github.com/xyranaut/3DBirds-SA"
             about:@"The game's birds in 3D, steering clear of buildings; The Birds Update's flocks too when it's on."
                to:cc width:rowWidth];
  cc = [self addCardTo:aboutPage title:@"Used When You Ask"
              subtitle:@"Downloaded when you turn them on or use them: never shipped."
                symbol:@"arrow.down.circle" width:cardWidth];
  [self creditName:@"SkyGfx" licence:nil by:@"aap, with ThirteenAG, NTAuthority, Silent, Dexx and ASH" url:@"https://github.com/aap/skygfx"
               about:@"The PS2 version's look: its Get button downloads it; never shipped (no licence stated)." to:cc width:rowWidth];
  [self creditName:@"SkyGfx Extended" licence:nil by:@"Junior_Djjr, after aap's SkyGfx" url:@"https://github.com/JuniorDjjr/skygfx"
               about:@"SkyGfx with trees that sway in the wind: built on your Mac from its source when you turn it on; "
                     @"never shipped (no licence stated)."
                  to:cc
               width:rowWidth];
  [self creditName:@"Open Downgrader" licence:@"MIT" by:@"Ivan Potiienko" url:@"https://github.com/xxanqw"
               about:@"Its patches downgrade other copies, when you ask." to:cc width:rowWidth];
  cc = [self addCardTo:aboutPage title:@"Also" subtitle:@"Thank you to the modding community."
                symbol:@"heart" width:cardWidth];
  [self creditName:@"plugin-sdk's research" licence:nil by:@"its contributors and the reverse engineering community" url:@"https://github.com/DK22Pac/plugin-sdk"
               about:@"The game's addresses and names, used as reference." to:cc width:rowWidth];
  [self creditName:@"HD artwork and the icon" licence:nil by:@"Apple's VideoToolbox" url:nil
               about:@"Made on your Mac by Apple's super-resolution." to:cc width:rowWidth];
  [aboutPage addArrangedSubview:Note(@"Credit goes to the respective owners of the game and of each tool and mod "
                                      @"above. MacAndreas uses your own legally owned copy.",
                                      cardWidth)];
  NSScrollView* about = [self scrolling:aboutPage];
  self.wrapAbout = NO;

  NSScrollView* buildPage = [self makeBuildPage:cardWidth];

  self.tabs = [NSTabView new];
  self.tabs.tabViewType = NSNoTabsNoBorder;
  self.tabs.drawsBackground = NO;
  NSMutableArray* labels = [NSMutableArray new];
  if (!self.servers) self.servers = [MacAndreasServers new];
  NSView* multiplayer = [self.servers makePage];
  for (NSArray* tab in @[ @[ @"Build", buildPage ], @[ @"Mods", enhancements ], @[ @"Multiplayer", multiplayer ],
                          @[ @"Patches", patches ],
                          @[ @"Game Settings", graphics ], @[ @"App Settings", [self makeSettingsPage:cardWidth] ],
                          @[ @"About", about ] ]) {
    NSTabViewItem* item = [[NSTabViewItem alloc] initWithIdentifier:tab[0]];
    item.label = tab[0];
    [labels addObject:tab[0]];
    NSView* page = [NSView new];
    NSView* g = tab[1];
    g.translatesAutoresizingMaskIntoConstraints = NO;
    [page addSubview:g];
    [NSLayoutConstraint activateConstraints:@[
      [g.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:21],
      [g.topAnchor constraintEqualToAnchor:page.topAnchor constant:31],
      [g.trailingAnchor constraintEqualToAnchor:page.trailingAnchor constant:-11],
      [g.bottomAnchor constraintEqualToAnchor:page.bottomAnchor constant:-13],
    ]];
    item.view = page;
    [self.tabs addTabViewItem:item];
  }
  self.tabBar = [[MacAndreasTabBar alloc] initWithLabels:labels target:self action:@selector(tabBarChanged:)];
  NSView* tabArea = [NSView new];
  MacAndreasPanel* box = [MacAndreasPanel new];
  for (NSView* v in @[ box, self.tabs, self.tabBar ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [tabArea addSubview:v];
  }
  [NSLayoutConstraint activateConstraints:@[
    [self.tabBar.topAnchor constraintEqualToAnchor:tabArea.topAnchor],
    [self.tabBar.centerXAnchor constraintEqualToAnchor:tabArea.centerXAnchor],
    [box.topAnchor constraintEqualToAnchor:self.tabBar.centerYAnchor],
    [box.leadingAnchor constraintEqualToAnchor:tabArea.leadingAnchor constant:-1],
    [box.trailingAnchor constraintEqualToAnchor:tabArea.trailingAnchor constant:1],
    [box.bottomAnchor constraintEqualToAnchor:tabArea.bottomAnchor],
    [self.tabs.topAnchor constraintEqualToAnchor:box.topAnchor],
    [self.tabs.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
    [self.tabs.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
    [self.tabs.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
  ]];
  NSView* banner = [self makeBanner:self.layoutWidth - 56];

  self.problemBox = [[MacAndreasAlert alloc] initWithWidth:self.layoutWidth - 56 color:NSColor.systemRedColor];
  self.problem = self.problemBox.label;
  [self makeStepLabel];

  NSStackView* header = [self launcherHeader];
  [self showUpdates];
  [self makeFoot];
  [self makeUsage];
  self.bottom = [NSView new];
  for (NSView* v in @[ self.foot ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.bottom addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
      [v.leadingAnchor constraintEqualToAnchor:self.bottom.leadingAnchor],
      [v.trailingAnchor constraintEqualToAnchor:self.bottom.trailingAnchor],
      [v.centerYAnchor constraintEqualToAnchor:self.bottom.centerYAnchor],
    ]];
  }
  [self.bottom.heightAnchor constraintEqualToConstant:66].active = YES;
  self.bottom.hidden = YES;
  NSStackView* all = [NSStackView
      stackViewWithViews:@[ header, banner, tabArea, self.problemBox, self.stepLabel, self.bottom ]];
  all.orientation = NSUserInterfaceLayoutOrientationVertical;
  all.distribution = NSStackViewDistributionFill;
  [tabArea setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
  [tabArea setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
  all.alignment = NSLayoutAttributeLeading;
  all.spacing = 14;
  [all setCustomSpacing:18 afterView:header];
  [all setCustomSpacing:16 afterView:banner];
  all.edgeInsets = NSEdgeInsetsMake(24, 28, 16, 28);
  [NSLayoutConstraint activateConstraints:@[
    [tabArea.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-56],
    [self.tabs.heightAnchor constraintGreaterThanOrEqualToConstant:360],
    [self.stepLabel.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-56],
    [self.bottom.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-56],
  ]];
  self.shownTabs = [NSMutableSet new];
  self.tabs.delegate = self;
  const NSInteger tab = [d objectForKey:@"SelectTab"] ? [d integerForKey:@"SelectTab"] : -1;
  const BOOL open = tab >= 0 && tab < self.tabs.numberOfTabViewItems;
  [self selectTab:open ? tab : !self.isBuilt || self.codeChanged ? kBuildTab : kGeneralTab];
  [self tabView:self.tabs didSelectTabViewItem:self.tabs.selectedTabViewItem];
  [self install:all width:self.layoutWidth];
  [self refresh];
  static BOOL shotOnce = NO;
  if (NSString* shot = [d stringForKey:@"ShotTo"]; shot.length && !shotOnce) {
    shotOnce = YES;
    MacAndreasPageSearch* search = self.pageSearches[self.tabs.selectedTabViewItem.identifier];
    if (NSString* q = [d stringForKey:@"ModSearch"]; q.length) {
      if (search) {
        search.field.stringValue = q;
        [search show];
      } else {
        self.modSearch.stringValue = q;
        [self showModResults];
      }
    }
    if (search && [d objectForKey:@"SearchFilter"]) {
      search.filterKind = [d integerForKey:@"SearchFilter"];
      [search showMenus];
      [search show];
    }
    if (NSString* q = [d stringForKey:@"LanguageSearch"]) {
      MacAndreasSearchPopUp* menu = [d boolForKey:@"GameLanguage"] ? (MacAndreasSearchPopUp*)self.gameLanguageButton
                                                                   : (MacAndreasSearchPopUp*)self.languageMenu;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [menu scrollRectToVisible:menu.bounds];
        [menu openPicker:q];
      });
    }
    if ([d boolForKey:@"OpenDetails"]) {
      for (NSButton* chev in self.detailsOf.keyEnumerator.allObjects) [self toggleModDetails:chev];
      if (const NSInteger after = [d integerForKey:@"ShowCompare"]; after > 0)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(after) * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
          for (NSSegmentedControl* tabs in self.compareOf.keyEnumerator.allObjects) {
            tabs.selectedSegment = 1;
            [self modDetailsTab:tabs];
          }
        });
      for (NSString* pack in self.modSettings)
        if (!((NSView*)self.modSettings[pack][0]).hidden) [self toggleModSettings:self.modSettings[pack][0]];
    }
    if (const NSInteger lines = [d integerForKey:@"TestLogLines"]; lines > 0) {
      if (!self.detailsOpen) [self toggleDetails:self.detailsToggle];
      self.logLineAt = NSDate.timeIntervalSinceReferenceDate;
      for (NSInteger i = 0; i < lines; i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(double(i) * 1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
          [self appendLog:[NSString stringWithFormat:@"[%ld/%ld] plugin sets learnt: now Test%ld.asi CLEO.asi\n", (long)i,
                                                     (long)lines, (long)i]];
        });
    }
    if (const NSInteger zooms = [d integerForKey:@"TestZoom"]; zooms > 0)
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        [self testZoom:0 of:zooms];
      });
    if (const double tw = [d doubleForKey:@"TestWidth"]; tw > 0)
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        NSRect f = self.window.frame;
        const CGFloat least = [self.window frameRectForContentRect:NSMakeRect(0, 0, self.window.contentMinSize.width, 1)]
                                  .size.width;
        f.size.width = std::max<CGFloat>(least, tw);
        [self.window setFrame:f display:YES];
        NSLog(@"width: %@", NSStringFromRect(self.window.frame));
      });
    const double after = [d doubleForKey:@"ShotAfter"] > 0 ? [d doubleForKey:@"ShotAfter"] : 2;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(after * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      NSView* v = self.window.contentView.superview ?: self.window.contentView;
      NSBitmapImageRep* rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
      [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
      [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:shot.stringByExpandingTildeInPath
                                                                             atomically:YES];
      MacAndreasSearchPopUp* menu = [d boolForKey:@"GameLanguage"] ? (MacAndreasSearchPopUp*)self.gameLanguageButton
                                                                   : (MacAndreasSearchPopUp*)self.languageMenu;
      if ([d stringForKey:@"LanguageSearch"] && menu.picker.isShown) {
        NSView* pv = menu.picker.contentViewController.view.window.contentView.superview ?: menu.picker.contentViewController.view;
        NSBitmapImageRep* prep = [pv bitmapImageRepForCachingDisplayInRect:pv.bounds];
        [pv cacheDisplayInRect:pv.bounds toBitmapImageRep:prep];
        [[prep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
            writeToFile:[[shot.stringByExpandingTildeInPath stringByDeletingPathExtension] stringByAppendingString:@"-picker.png"]
             atomically:YES];
      }
    });
  }
}

- (void)selectTab:(NSInteger)i {
  if (i < 0 || i >= self.tabs.numberOfTabViewItems) return;
  self.tabBar.selectedSegment = i;
  [self.tabs selectTabViewItemAtIndex:i];
}

- (void)tabBarChanged:(MacAndreasTabBar*)sender {
  [self.tabs selectTabViewItemAtIndex:sender.selectedSegment];
}

- (void)openBuildTab:(id)sender {
  const BOOL elsewhere = [self.tabs indexOfTabViewItem:self.tabs.selectedTabViewItem] != kBuildTab;
  [self selectTab:kBuildTab];
  if (!sender || !elsewhere) return;
  __weak MacAndreasLauncher* weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 35 / 100), dispatch_get_main_queue(),
                 ^{ [weak pointAtBuild]; });
}
- (void)pointAtBuild {
  MacAndreasButton* b = self.buildButton;
  NSView* card = b.superview;
  while (card && ![card isKindOfClass:MacAndreasCard.class]) card = card.superview;
  if (!b || !card || b.hiddenOrHasHiddenAncestor) return;
  [card scrollRectToVisible:card.bounds];
  [card.window layoutIfNeeded];
  NSColor* red = NSColor.systemRedColor;
  NSMutableArray<NSView*>* marks = [NSMutableArray new];
  auto outline = [&](NSRect r, CGFloat radius) {
    MacAndreasMark* m = [[MacAndreasMark alloc] initWithFrame:r];
    m.wantsLayer = YES;
    m.layer.borderColor = red.CGColor;
    m.layer.borderWidth = 2.5;
    m.layer.cornerRadius = radius;
    [card addSubview:m];
    [marks addObject:m];
  };
  outline(card.bounds, ((MacAndreasCard*)card).radius ?: 12);
  const NSRect button = [card convertRect:b.bounds fromView:b];
  outline(NSInsetRect(button, -4, -4), 12);
  NSImage* hand = [[NSImage imageWithSystemSymbolName:@"hand.point.up.left.fill" accessibilityDescription:nil]
      imageWithSymbolConfiguration:[[NSImageSymbolConfiguration configurationWithPointSize:26 weight:NSFontWeightRegular]
                                       configurationByApplyingConfiguration:[NSImageSymbolConfiguration
                                                                                configurationWithHierarchicalColor:red]]];
  NSImageView* pointer = [NSImageView imageViewWithImage:hand];
  MacAndreasMark* holder = [[MacAndreasMark alloc]
      initWithFrame:NSMakeRect(NSMidX(button) - 6, card.isFlipped ? NSMaxY(button) + 2 : NSMinY(button) - 36, 34, 34)];
  pointer.frame = holder.bounds;
  [holder addSubview:pointer];
  holder.wantsLayer = YES;
  [card addSubview:holder];
  [marks addObject:holder];
  if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    CABasicAnimation* bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
    bob.fromValue = @0;
    bob.toValue = @(card.isFlipped ? -5 : 5);
    bob.duration = 0.45;
    bob.autoreverses = YES;
    bob.repeatCount = HUGE_VALF;
    [holder.layer addAnimation:bob forKey:@"bob"];
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0.4;
      for (NSView* m in marks) m.animator.alphaValue = 0;
    } completionHandler:^{
      for (NSView* m in marks) [m removeFromSuperview];
    }];
  });
}

- (void)notNow:(id)sender {
  [self selectTab:kGeneralTab];
}

- (NSView*)makeBanner:(CGFloat)width {
  NSImageView* icon = [NSImageView imageViewWithImage:AlertImage(18)];
  self.bannerText = [NSTextField wrappingLabelWithString:@""];
  self.bannerText.selectable = NO;
  FluidWrap(self.bannerText, width - 200);
  NSButton* go = [NSButton buttonWithTitle:@"Go to Build" target:self action:@selector(openBuildTab:)];
  self.bannerGo = go;
  NSView* spacer = [NSView new];
  [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* row = [NSStackView stackViewWithViews:@[ icon, self.bannerText, spacer, go ]];
  row.alignment = NSLayoutAttributeCenterY;
  row.spacing = 10;
  row.edgeInsets = NSEdgeInsetsMake(10, 14, 10, 12);
  MacAndreasCard* box = [MacAndreasCard new];
  box.tint = NSColor.systemOrangeColor;
  box.wantsLayer = YES;
  row.translatesAutoresizingMaskIntoConstraints = NO;
  box.translatesAutoresizingMaskIntoConstraints = NO;
  [box addSubview:row];
  [NSLayoutConstraint activateConstraints:@[
    [row.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
    [row.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
    [row.topAnchor constraintEqualToAnchor:box.topAnchor],
    [row.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
    FluidC(box, width),
  ]];
  self.banner = box;
  return box;
}

- (NSStackView*)launcherHeader {
  NSTextField* title = [NSTextField labelWithString:@"MacAndreas"];
  title.font = [NSFont systemFontOfSize:22 weight:NSFontWeightBold];
  NSImageView* logo = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
  logo.imageScaling = NSImageScaleProportionallyUpOrDown;
  [logo.widthAnchor constraintEqualToConstant:52].active = YES;
  [logo.heightAnchor constraintEqualToConstant:52].active = YES;
  NSTextField* versionLabel = [NSTextField labelWithString:VersionText()];
  versionLabel.textColor = NSColor.secondaryLabelColor;
  NSStackView* names = [NSStackView stackViewWithViews:@[ title, versionLabel ]];
  names.orientation = NSUserInterfaceLayoutOrientationVertical;
  names.alignment = NSLayoutAttributeLeading;
  names.spacing = 2;
  self.appearanceButton = [MacAndreasButton buttonWithTitle:@"" symbol:@"circle.lefthalf.filled" large:NO target:self
                                                     action:@selector(cycleAppearance:)];
  self.appearanceButton.padX = 7;
  self.appearanceButton.menuRoom = 22;
  self.appearanceButton.refusesFirstResponder = YES;
  self.appearanceButton.focusRingType = NSFocusRingTypeNone;
  NSButton* lookMenu = [NSButton
      buttonWithImage:[[NSImage imageWithSystemSymbolName:@"chevron.down" accessibilityDescription:@"Appearance menu"]
                          imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:9
                                                                                                         weight:NSFontWeightSemibold]]
               target:self
               action:@selector(appearanceMenu:)];
  lookMenu.bordered = NO;
  lookMenu.refusesFirstResponder = YES;
  lookMenu.focusRingType = NSFocusRingTypeNone;
  [(NSButtonCell*)lookMenu.cell setHighlightsBy:NSNoCellMask];
  lookMenu.contentTintColor = NSColor.secondaryLabelColor;
  lookMenu.toolTip = @"Appearance";
  lookMenu.translatesAutoresizingMaskIntoConstraints = NO;
  [self.appearanceButton addSubview:lookMenu];
  [NSLayoutConstraint activateConstraints:@[
    [lookMenu.trailingAnchor constraintEqualToAnchor:self.appearanceButton.trailingAnchor],
    [lookMenu.topAnchor constraintEqualToAnchor:self.appearanceButton.topAnchor],
    [lookMenu.bottomAnchor constraintEqualToAnchor:self.appearanceButton.bottomAnchor],
    [lookMenu.widthAnchor constraintEqualToConstant:22],
  ]];
  [self showAppearance];
  NSButton* look = self.appearanceButton;
  self.appUpdateButton = [MacAndreasButton buttonWithTitle:@"Check for Updates" symbol:nil large:NO target:self
                                                    action:@selector(appUpdatePressed:)];
  self.appUpdateButton.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.systemFontSize weight:NSFontWeightRegular];
  CGFloat w = 0;
  for (NSString* t in @[ @"Check for Updates", @"Up to Date", @"Checking", @"Downloading (100%)", @"Restart to Update" ]) {
    for (NSString* sign in @[ @"", @"checkmark" ]) {
      self.appUpdateButton.title = t;
      self.appUpdateButton.symbolName = sign.length ? sign : nil;
      w = std::max(w, self.appUpdateButton.intrinsicContentSize.width);
    }
  }
  self.appUpdateButton.symbolName = nil;
  for (NSString* t in @[ @"Checking", @"Downloading (100%)" ]) {
    self.appUpdateButton.busy = YES;
    self.appUpdateButton.title = t;
    w = std::max(w, self.appUpdateButton.intrinsicContentSize.width);
    self.appUpdateButton.busy = NO;
  }
  [self.appUpdateButton.widthAnchor constraintEqualToConstant:std::ceil(w)].active = YES;
  self.modsUpdateLink = LinkButton(@"", self, @selector(goToFirstModUpdate:));
  NSTextField* dot = [NSTextField labelWithString:@"·"];
  dot.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  dot.textColor = NSColor.secondaryLabelColor;
  NSButton* all = LinkButton(@"Update All", self, @selector(updateAllMods:));
  all.attributedTitle = LinkTitle(@"Update All", DarkerColor(NSColor.systemGreenColor, 0.25));
  all.toolTip = @"Updates every mod with a newer version, then builds the game once.";
  self.modsUpdateLine = [NSStackView stackViewWithViews:@[ self.modsUpdateLink, dot, all ]];
  self.modsUpdateLine.spacing = 4;
  self.modsUpdateLine.hidden = YES;
  NSStackView* buttons = [NSStackView stackViewWithViews:@[ self.appUpdateButton, look ]];
  buttons.spacing = 8;
  self.appCheckedLine = [NSTextField labelWithString:@""];
  self.appCheckedLine.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  self.appCheckedLine.textColor = NSColor.secondaryLabelColor;
  self.appCheckedLine.stringValue = @" ";
  self.appAvailableLine = [NSTextField labelWithString:@" "];
  self.appAvailableLine.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold];
  self.appAvailableLine.textColor = AppUpdateGreen();
  self.appAvailableLine.alphaValue = 0;
  NSStackView* updates = [NSStackView stackViewWithViews:@[ self.appAvailableLine, buttons, self.appCheckedLine,
                                                             self.modsUpdateLine ]];
  updates.detachesHiddenViews = NO;
  self.updatesColumn = updates;
  updates.orientation = NSUserInterfaceLayoutOrientationVertical;
  updates.alignment = NSLayoutAttributeTrailing;
  updates.spacing = 3;
  [self showAppUpdate];
  NSView* gap = [NSView new];
  [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.headCpu = [MacAndreasMeter new];
  self.headCpu.name = @"CPU";
  self.headCpu.tint = NSColor.systemBlueColor;
  self.headMemory = [MacAndreasMeter new];
  self.headMemory.name = @"Memory";
  self.headMemory.tint = NSColor.systemPurpleColor;
  self.headGpu = [MacAndreasMeter new];
  self.headGpu.name = @"GPU";
  self.headGpu.tint = NSColor.systemOrangeColor;
  for (MacAndreasMeter* m in @[ self.headCpu, self.headGpu, self.headMemory ]) {
    m.style = 2;
    [m.widthAnchor constraintEqualToConstant:84].active = YES;
    [m.heightAnchor constraintEqualToConstant:80].active = YES;
  }
  self.headUsage = [NSStackView stackViewWithViews:@[ self.headCpu, self.headGpu, self.headMemory ]];
  self.headUsage.spacing = 14;
  self.headUsage.alphaValue = 0;
  [self.headUsage addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self
                                                                                  action:@selector(showUsageViews:)]];
  NSView* gap2 = [NSView new];
  [gap2 setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* header = [NSStackView stackViewWithViews:@[ logo, names, gap, self.headUsage, gap2, updates ]];
  [gap.widthAnchor constraintEqualToAnchor:gap2.widthAnchor].active = YES;
  header.alignment = NSLayoutAttributeCenterY;
  header.spacing = 12;
  [header setVisibilityPriority:NSStackViewVisibilityPriorityDetachOnlyIfNecessary forView:self.headUsage];
  FluidC(header, self.layoutWidth - 56);
  return header;
}

- (void)showAppearance {
  const NSInteger a = [NSUserDefaults.standardUserDefaults integerForKey:kAppearanceKey];
  NSString* symbol = a == 1 ? @"sun.max" : a == 2 ? @"moon" : @"circle.lefthalf.filled";
  self.appearanceButton.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@"Appearance"]
      imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium]];
  self.appearanceButton.toolTip =
      [@"Appearance: " stringByAppendingString:a == 1 ? @"Light" : a == 2 ? @"Dark" : @"System"];
}
- (void)cycleAppearance:(id)sender {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  [d setInteger:([d integerForKey:kAppearanceKey] + 1) % 3 forKey:kAppearanceKey];
  ApplyAppearance();
  [self showAppearance];
}

- (void)appearanceMenu:(NSButton*)sender {
  const NSInteger a = [NSUserDefaults.standardUserDefaults integerForKey:kAppearanceKey];
  NSMenu* menu = [NSMenu new];
  NSArray* names = @[ @"System", @"Light", @"Dark" ];
  NSArray* symbols = @[ @"circle.lefthalf.filled", @"sun.max", @"moon" ];
  for (NSInteger i = 0; i < 3; i++) {
    NSMenuItem* item = [menu addItemWithTitle:names[i] action:@selector(appearanceChosen:) keyEquivalent:@""];
    item.target = self;
    item.tag = i;
    item.image = [NSImage imageWithSystemSymbolName:symbols[i] accessibilityDescription:nil];
    item.state = i == a ? NSControlStateValueOn : NSControlStateValueOff;
  }
  NSView* under = self.appearanceButton ?: sender;
  [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(under.bounds) + 4) inView:under];
}

- (void)appearanceChosen:(NSMenuItem*)item {
  [NSUserDefaults.standardUserDefaults setInteger:item.tag forKey:kAppearanceKey];
  ApplyAppearance();
  [self showAppearance];
}

- (void)makeFoot {
  auto small = ^NSTextField*(NSString* text) {
    NSTextField* l = [NSTextField labelWithString:text];
    l.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
    l.textColor = NSColor.secondaryLabelColor;
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    return l;
  };
  self.footTask = [NSTextField labelWithString:@""];
  self.footTask.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold];
  self.footStep = small(@"");
  self.footStep.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  [self.footStep setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.footStepBar = [MacAndreasProgress new];
  self.stepBox.bar.mirror = self.footStepBar;
  self.footBar = [MacAndreasProgress new];
  self.progress.mirror = self.footBar;
  self.footPercent = small(@"");
  self.footBar.percent = self.footPercent;
  self.footElapsed = small(@"");
  self.footEstimate = small(@"");
  self.footStepEstimate = small(@"");
  self.footStepPercent = small(@"");
  self.footStepBar.percent = self.footStepPercent;
  NSView* info = [NSView new];
  for (NSView* v in @[ self.footTask, self.footStep, self.footStepBar, self.footBar, self.footPercent, self.footElapsed,
                       self.footEstimate, self.footStepEstimate, self.footStepPercent ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [info addSubview:v];
  }
  [self.footTask setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
  for (NSTextField* t in @[ self.footPercent, self.footStepPercent, self.footElapsed ])
    [t setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
  [NSLayoutConstraint activateConstraints:@[
    [self.footEstimate.topAnchor constraintEqualToAnchor:info.topAnchor],
    [self.footEstimate.centerXAnchor constraintEqualToAnchor:self.footBar.centerXAnchor],
    [self.footPercent.trailingAnchor constraintEqualToAnchor:self.footBar.trailingAnchor],
    [self.footPercent.firstBaselineAnchor constraintEqualToAnchor:self.footEstimate.firstBaselineAnchor],
    [self.footBar.topAnchor constraintEqualToAnchor:self.footEstimate.bottomAnchor constant:3],
    [self.footBar.heightAnchor constraintEqualToConstant:6],
    [self.footBar.widthAnchor constraintGreaterThanOrEqualToConstant:160],
    [self.footBar.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.footTask.trailingAnchor constant:14],
    [self.footBar.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.footStep.trailingAnchor constant:14],
    [self.footTask.leadingAnchor constraintEqualToAnchor:info.leadingAnchor],
    [self.footTask.centerYAnchor constraintEqualToAnchor:self.footBar.centerYAnchor],
    [self.footElapsed.leadingAnchor constraintEqualToAnchor:self.footBar.trailingAnchor constant:14],
    [self.footElapsed.centerYAnchor constraintEqualToAnchor:self.footBar.centerYAnchor],
    [self.footElapsed.trailingAnchor constraintEqualToAnchor:info.trailingAnchor],
    [self.footStepBar.topAnchor constraintEqualToAnchor:self.footBar.bottomAnchor constant:12],
    [self.footStepBar.leadingAnchor constraintEqualToAnchor:self.footBar.leadingAnchor],
    [self.footStepBar.widthAnchor constraintEqualToConstant:160],
    [self.footStepBar.heightAnchor constraintEqualToConstant:4],
    [self.footStepPercent.leadingAnchor constraintEqualToAnchor:self.footStepBar.trailingAnchor constant:8],
    [self.footStepPercent.centerYAnchor constraintEqualToAnchor:self.footStepBar.centerYAnchor],
    [self.footStep.leadingAnchor constraintEqualToAnchor:info.leadingAnchor],
    [self.footStep.centerYAnchor constraintEqualToAnchor:self.footStepBar.centerYAnchor],
    [self.footStepEstimate.topAnchor constraintEqualToAnchor:self.footStepBar.bottomAnchor constant:3],
    [self.footStepEstimate.leadingAnchor constraintEqualToAnchor:self.footStepBar.leadingAnchor],
    [info.bottomAnchor constraintEqualToAnchor:self.footStepEstimate.bottomAnchor],
  ]];
  NSLayoutConstraint* left = [self.footBar.leadingAnchor constraintEqualToAnchor:info.leadingAnchor];
  left.priority = NSLayoutPriorityDefaultLow - 50;
  [NSLayoutConstraint activateConstraints:@[ left ]];
  [info setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.footCancel = [MacAndreasButton buttonWithTitle:@"Cancel" symbol:@"xmark" large:NO target:self
                                               action:@selector(convert:)];
  ((MacAndreasButton*)self.footCancel).fill = StopRed();
  self.footGo = LinkButton(@"Go to Build", self, @selector(openBuildTab:));
  self.foot = [NSStackView stackViewWithViews:@[ info, self.footGo, self.footCancel ]];
  self.foot.spacing = 12;
  self.foot.alignment = NSLayoutAttributeCenterY;
  self.foot.hidden = YES;
  self.foot.wantsLayer = YES;
}

- (void)makeUsage {
  const NSInteger style = [NSUserDefaults.standardUserDefaults integerForKey:@"UsageStyle"];
  self.cpuMeter = [MacAndreasMeter new];
  self.cpuMeter.name = @"CPU";
  self.cpuMeter.tint = NSColor.systemBlueColor;
  self.memoryMeter = [MacAndreasMeter new];
  self.memoryMeter.name = @"Memory";
  self.memoryMeter.tint = NSColor.systemPurpleColor;
  self.memoryMeter.wordsRight = YES;
  self.gpuMeter = [MacAndreasMeter new];
  self.gpuMeter.name = @"GPU";
  self.gpuMeter.tint = NSColor.systemOrangeColor;
  for (MacAndreasMeter* m in @[ self.cpuMeter, self.gpuMeter, self.memoryMeter ]) m.style = style;
  NSTextField* who = [NSTextField labelWithString:@"MacAndreas"];
  who.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold];
  who.textColor = NSColor.secondaryLabelColor;
  self.usageStyleButton = [NSButton
      buttonWithImage:[NSImage imageWithSystemSymbolName:@"slider.horizontal.3" accessibilityDescription:@"Show as"]
               target:self
               action:@selector(usageMenu:)];
  self.usageStyleButton.bordered = NO;
  self.usage = [NSStackView stackViewWithViews:@[ who, self.cpuMeter, self.gpuMeter, self.memoryMeter, self.usageStyleButton ]];
  [self.gpuMeter.widthAnchor constraintEqualToAnchor:self.memoryMeter.widthAnchor].active = YES;
  self.usage.spacing = 18;
  self.usage.alignment = NSLayoutAttributeCenterY;
  [self.cpuMeter.widthAnchor constraintEqualToAnchor:self.memoryMeter.widthAnchor].active = YES;
  self.usage.hidden = YES;
}
- (void)showUsageViews:(id)sender {
  if (self.headUsage.alphaValue < 0.5) return;
  if (self.usagePopover.shown) {
    [self.usagePopover close];
    return;
  }
  if (!self.usagePopover) {
    NSView* box = [NSView new];
    self.usage.translatesAutoresizingMaskIntoConstraints = NO;
    self.usage.hidden = NO;
    [box addSubview:self.usage];
    [NSLayoutConstraint activateConstraints:@[
      [self.usage.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:16],
      [self.usage.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-16],
      [self.usage.topAnchor constraintEqualToAnchor:box.topAnchor constant:12],
      [self.usage.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-12],
      [box.widthAnchor constraintEqualToConstant:620],
    ]];
    NSViewController* c = [NSViewController new];
    c.view = box;
    self.usagePopover = [NSPopover new];
    self.usagePopover.contentViewController = c;
    self.usagePopover.behavior = NSPopoverBehaviorTransient;
  }
  [self.usagePopover showRelativeToRect:self.headUsage.bounds ofView:self.headUsage preferredEdge:NSRectEdgeMaxY];
}
- (void)usageMenu:(NSButton*)sender {
  NSMenu* m = [NSMenu new];
  const NSInteger style = [NSUserDefaults.standardUserDefaults integerForKey:@"UsageStyle"];
  NSArray* names = @[ @"Progress Bars", @"Line Charts", @"Speedometers", @"Cores and Load", @"Cores, Threads and Memory Pressure" ];
  for (NSUInteger i = 0; i < names.count; i++) {
    NSMenuItem* item = [m addItemWithTitle:names[i] action:@selector(usageStyleChosen:) keyEquivalent:@""];
    item.target = self;
    item.tag = NSInteger(i);
    item.state = NSInteger(i) == style ? NSControlStateValueOn : NSControlStateValueOff;
  }
  [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4) inView:sender];
}
- (void)usageStyleChosen:(NSMenuItem*)item {
  [NSUserDefaults.standardUserDefaults setInteger:item.tag forKey:@"UsageStyle"];
  for (MacAndreasMeter* m in @[ self.cpuMeter, self.gpuMeter, self.memoryMeter ]) {
    m.style = item.tag;
    m.needsDisplay = YES;
  }
}
- (void)showUsage {
  if (!self.usage) return;
  const BOOL onBuild = self.tabBar.selectedSegment == kBuildTab;
  const BOOL building = self.task && ([self.taskKind isEqualToString:@"convert"] || [self.taskKind isEqualToString:@"downgrade"]);
  const BOOL footTaken = (building || self.footFailed) && !onBuild;
  if (self.bottom.hidden == footTaken) self.bottom.hidden = !footTaken;
  const BOOL show = building;
  self.headUsage.hidden = NO;
  if ((self.headUsage.alphaValue > 0.5) != show) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0 : 0.3;
      self.headUsage.animator.alphaValue = show ? 1 : 0;
    }];
    if (!show && self.usagePopover.shown) [self.usagePopover close];
  }
  if (show && !self.usageTimer) {
    self.usageTimer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(sampleUsage) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:self.usageTimer forMode:NSRunLoopCommonModes];
    [self sampleUsage];
  } else if (!show && self.usageTimer) {
    [self.usageTimer invalidate];
    self.usageTimer = nil;
  }
}
- (void)sampleUsage {
  static UsageSampler sampler;
  sampler.ownGpu = ![NSUserDefaults.standardUserDefaults boolForKey:kWholeMacGpuKey];
  const Usage u = sampler.Sample();
  const double ram = double(NSProcessInfo.processInfo.physicalMemory);
  auto bytes = [](double b, BOOL whole) {
    if (b < 1073741824.0) return [NSString stringWithFormat:@"%.0f MB", b / 1048576.0];
    return whole ? [NSString stringWithFormat:@"%.0f GB", b / 1073741824.0]
                 : [NSString stringWithFormat:@"%.1f GB", b / 1073741824.0];
  };
  NSString* cpu = [NSString stringWithFormat:@"%.0f%%", u.cpu * 100];
  NSString* memory = [NSString stringWithFormat:@"%@ of %@", bytes(double(u.memory), NO), bytes(ram, YES)];
  const double share = ram > 0 ? double(u.memory) / ram : 0;
  NSArray* cores = CoreLoads();
  double load[3] = {0, 0, 0};
  const BOOL loaded = getloadavg(load, 3) > 0;
  const double mhz = CpuClockMHz();
  int level = 0;
  double full = 0;
  unsigned long long swap = 0;
  MemoryPressure(&level, &full, &swap);
  for (MacAndreasMeter* m in @[ self.cpuMeter, self.headCpu ]) {
    m.cores = cores;
    m.detail = mhz > 0 ? [NSString stringWithFormat:@"%.1f GHz", mhz / 1000] : nil;
    m.low = @"0";
    m.high = @"100%";
    m.load = m.style == 4 ? [NSString stringWithFormat:@"%lu cores · %d threads", (unsigned long)cores.count, u.threads]
             : loaded     ? [NSString stringWithFormat:@"load %.1f", load[0]]
                          : nil;
    [m add:u.cpu text:cpu];
  }
  self.headCpu.detail = mhz > 0 ? [NSString stringWithFormat:@"%.0f GHz", mhz / 1000] : nil;
  double gpuBusy = 0;
  unsigned long long gpuMemory = 0;
  GpuUsage(&gpuBusy, &gpuMemory);
  if (sampler.ownGpu) gpuBusy = u.gpu;
  const double gpuMHz = GpuClockMHz();
  for (MacAndreasMeter* m in @[ self.gpuMeter, self.headGpu ]) {
    m.detail = gpuMHz > 0 ? [NSString stringWithFormat:@"%.0f MHz", gpuMHz] : bytes(double(gpuMemory), m == self.headGpu);
    m.low = @"0";
    m.high = @"100%";
    [m add:gpuBusy text:[NSString stringWithFormat:@"%.0f%% · %@", gpuBusy * 100, bytes(double(gpuMemory), NO)]];
  }
  for (MacAndreasMeter* m in @[ self.memoryMeter, self.headMemory ]) {
    m.detail = bytes(double(u.memory), NO);
    m.low = @"0 MB";
    m.high = bytes(ram, YES);
    m.pressureLevel = level;
    m.pressureValue = full;
    m.pressure = [NSString stringWithFormat:@"%@ · swap %@", level >= 4 ? @"Critical" : level >= 2 ? @"Warning" : @"Normal",
                                            bytes(double(swap), NO)];
    [m add:share text:memory];
  }
  const BOOL gpuWorks = gpuBusy > 0.05 && gpuBusy > u.cpu;
  for (MacAndreasMeter* m in @[ self.headCpu, self.cpuMeter ]) m.dimmed = gpuWorks;
  for (MacAndreasMeter* m in @[ self.headGpu, self.gpuMeter ]) m.dimmed = !gpuWorks;
  self.headMemory.detail = bytes(double(u.memory), YES);
  self.headMemory.high = bytes(ram, YES);
}

- (void)showFoot {
  [self showUsage];
  if (!self.foot) return;
  const BOOL running = self.task && ([self.taskKind isEqualToString:@"convert"] || [self.taskKind isEqualToString:@"downgrade"]);
  const BOOL onBuild = self.tabBar.selectedSegment == kBuildTab;
  const BOOL show = (running || self.footFailed) && !onBuild;
  if (running) {
    self.footTask.stringValue = @"Overall progress";
    self.footTask.textColor = NSColor.labelColor;
    self.footStep.stringValue = self.stepBox.step.stringValue;
    self.footElapsed.stringValue = self.elapsedText ?: @"";
    self.footEstimate.stringValue = self.estimateText ?: @"";
    self.footStepEstimate.stringValue = self.stepEstimateText ?: @"";
    self.footCancel.toolTip = [self.taskKind isEqualToString:@"downgrade"] ? @"Cancels the downgrade (asked first)."
                                                                            : @"Cancels the build (asked first).";
  } else if (self.footFailed) {
    self.footTask.stringValue = @"Compiling stopped with an error";
    self.footTask.textColor = NSColor.systemRedColor;
  }
  self.footBar.hidden = self.footPercent.hidden = self.footElapsed.hidden = self.footEstimate.hidden =
      self.footStep.hidden = self.footCancel.hidden = !running;
  self.footStepBar.hidden = self.footStepEstimate.hidden = self.footStepPercent.hidden =
      !running || self.stepBox.bar.hidden;
  self.footGo.hidden = running;
  if (show != !self.foot.hidden) {
    if (show) {
      self.foot.alphaValue = 0;
      self.foot.hidden = NO;
      self.stepLabel.hidden = YES;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0 : 0.25;
      self.foot.animator.alphaValue = show ? 1 : 0;
    } completionHandler:^{
      if (!show) self.foot.hidden = YES;
    }];
  }
}

- (void)makeStepLabel {
  self.stepLabel = [NSTextField labelWithString:@""];
  self.stepLabel.textColor = NSColor.secondaryLabelColor;
  self.stepLabel.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  self.stepLabel.lineBreakMode = NSLineBreakByTruncatingTail;
}

- (void)credit:(NSString*)name repo:(NSString*)repo authors:(NSArray<NSArray<NSString*>*>*)authors
          note:(NSString*)note to:(NSStackView*)list width:(CGFloat)width {
  NSMutableArray<NSView*>* parts = [NSMutableArray new];
  NSImageView* mark = [NSImageView imageViewWithImage:GitHubMark()];
  mark.contentTintColor = NSColor.labelColor;
  mark.hidden = !repo;
  [mark.widthAnchor constraintEqualToConstant:15].active = YES;
  [mark.heightAnchor constraintEqualToConstant:15].active = YES;
  NSView* slot = [NSView new];
  mark.translatesAutoresizingMaskIntoConstraints = NO;
  [slot addSubview:mark];
  [NSLayoutConstraint activateConstraints:@[
    [slot.widthAnchor constraintEqualToConstant:15], [slot.heightAnchor constraintEqualToConstant:15],
    [mark.centerXAnchor constraintEqualToAnchor:slot.centerXAnchor],
    [mark.centerYAnchor constraintEqualToAnchor:slot.centerYAnchor],
  ]];
  [parts addObject:slot];
  NSFont* bold = [NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightSemibold];
  NSFont* plain = [NSFont systemFontOfSize:NSFont.systemFontSize];
  [parts addObject:[self linkText:repo ? [name stringByAppendingString:@" ↗"] : name
                              url:repo ? [@"https://github.com/" stringByAppendingString:repo] : nil
                             font:bold
                            color:NSColor.labelColor]];
  NSMutableSet<NSView*>* tight = [NSMutableSet new];
  for (NSUInteger i = 0; i < authors.count; i++) {
    NSTextField* sep = [NSTextField labelWithString:i ? @"," : @"–"];
    sep.textColor = NSColor.secondaryLabelColor;
    if (i) [tight addObject:parts.lastObject];
    [parts addObject:sep];
    [parts addObject:[self linkText:authors[i][0]
                                url:[@"https://github.com/" stringByAppendingString:authors[i][1]]
                               font:plain
                              color:NSColor.linkColor]];
  }
  if (note.length) {
    NSTextField* n = [NSTextField labelWithString:[(repo || authors.count ? @"· " : @"– ") stringByAppendingString:note]];
    n.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    n.textColor = NSColor.secondaryLabelColor;
    n.lineBreakMode = NSLineBreakByTruncatingTail;
    [n setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                forOrientation:NSLayoutConstraintOrientationHorizontal];
    n.toolTip = note;
    [parts addObject:n];
  }
  NSStackView* row = [NSStackView stackViewWithViews:parts];
  row.alignment = NSLayoutAttributeCenterY;
  row.spacing = 5;
  [row setCustomSpacing:8 afterView:parts[0]];
  for (NSView* v in tight) [row setCustomSpacing:0 afterView:v];
  [row.widthAnchor constraintLessThanOrEqualToConstant:width].active = YES;
  [list addArrangedSubview:row];
  [list setCustomSpacing:12 afterView:row];
}

- (void)creditName:(NSString*)name licence:(NSString*)licence by:(NSString*)by url:(NSString*)url
             about:(NSString*)about to:(NSStackView*)list width:(CGFloat)width {
  NSMutableAttributedString* line = [[NSMutableAttributedString alloc]
      initWithString:name
          attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightSemibold],
                       NSForegroundColorAttributeName : NSColor.labelColor}];
  NSDictionary* quiet = @{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.smallSystemFontSize],
                          NSForegroundColorAttributeName : NSColor.secondaryLabelColor};
  if (licence.length)
    [line appendAttributedString:[[NSAttributedString alloc] initWithString:[@"  ·  Licence: " stringByAppendingString:licence]
                                                                 attributes:quiet]];
  if (by.length) {
    NSFont* italic = [NSFontManager.sharedFontManager convertFont:quiet[NSFontAttributeName] toHaveTrait:NSItalicFontMask];
    [line appendAttributedString:[[NSAttributedString alloc]
                                     initWithString:[NSString stringWithFormat:@"  by %@", by]
                                         attributes:@{NSFontAttributeName : italic,
                                                      NSForegroundColorAttributeName : NSColor.secondaryLabelColor}]];
  }
  NSString* formula = ComponentFormulae()[name];
  NSString* version = formula ? BrewVersion(formula) : [name hasPrefix:@"SwARc"] ? SwarcPin(self.kit) : nil;
  if (version.length) {
    NSAttributedString* v = [[NSAttributedString alloc]
        initWithString:[@"  " stringByAppendingString:formula ? [@"v" stringByAppendingString:version] : version]
            attributes:@{NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium],
                         NSForegroundColorAttributeName : NSColor.tertiaryLabelColor}];
    [line insertAttributedString:v atIndex:name.length];
  }
  NSTextField* title = [NSTextField labelWithAttributedString:line];
  title.lineBreakMode = NSLineBreakByTruncatingTail;
  [title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSView* gap = [NSView new];
  [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSMutableArray<NSView*>* top = [NSMutableArray arrayWithObjects:title, gap, nil];
  if (formula || [name hasPrefix:@"SwARc"]) {
    NSTextField* status = [MacAndreasAutoLabel labelWithString:@""];
    status.hidden = YES;
    status.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    status.textColor = NSColor.secondaryLabelColor;
    MacAndreasButton* update = [MacAndreasButton buttonWithTitle:@"Download Update" symbol:@"arrow.down.circle" large:NO
                                                          target:self action:@selector(componentPressed:)];
    update.fill = ButtonBlueColor();
    update.identifier = formula ?: @"";
    update.hidden = YES;
    [top addObject:status];
    [top addObject:update];
    if (!self.componentRows) self.componentRows = [NSMutableDictionary new];
    self.componentRows[name] = @{@"status" : status, @"update" : update, @"title" : title, @"name" : name,
                                 @"plain" : line, @"shown" : version.length ? (formula ? [@"v" stringByAppendingString:version] : version) : @""};
  }
  if (url.length) {
    const BOOL github = [url hasPrefix:@"https://github.com/"];
    NSImageView* mark = [NSImageView imageViewWithImage:github ? GitHubMark()
                                                               : [NSImage imageWithSystemSymbolName:@"globe"
                                                                           accessibilityDescription:nil]];
    mark.contentTintColor = NSColor.secondaryLabelColor;
    [mark.widthAnchor constraintEqualToConstant:13].active = YES;
    [mark.heightAnchor constraintEqualToConstant:13].active = YES;
    [top addObject:mark];
    [top addObject:[self linkText:@"Repository ↗" url:url font:[NSFont systemFontOfSize:NSFont.smallSystemFontSize]
                            color:NSColor.linkColor]];
  }
  NSStackView* first = [NSStackView stackViewWithViews:top];
  first.alignment = NSLayoutAttributeCenterY;
  first.spacing = 5;
  FluidC(first, width).active = YES;
  [list addArrangedSubview:first];
  if (about.length) {
    NSTextField* what = Note(about, width);
    what.maximumNumberOfLines = 1;
    what.lineBreakMode = NSLineBreakByTruncatingTail;
    [list setCustomSpacing:2 afterView:first];
    [list addArrangedSubview:what];
    [list setCustomSpacing:12 afterView:what];
  } else {
    [list setCustomSpacing:12 afterView:first];
  }
}

- (NSButton*)linkText:(NSString*)text url:(NSString*)url font:(NSFont*)font color:(NSColor*)color {
  NSButton* b = [NSButton buttonWithTitle:text target:url ? self : nil action:url ? @selector(openLink:) : nil];
  b.bordered = NO;
  b.attributedTitle = [[NSAttributedString alloc]
      initWithString:text
          attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : color}];
  b.identifier = url;
  b.toolTip = url;
  [b setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
  if (!url) b.enabled = YES, b.refusesFirstResponder = YES;
  return b;
}

- (NSTextField*)paragraph:(NSString*)text in:(NSStackView*)list width:(CGFloat)width {
  NSTextField* t = [NSTextField wrappingLabelWithString:text];
  FluidWrap(t, width);
  t.selectable = NO;
  if (list.views.count) [list setCustomSpacing:10 afterView:list.views.lastObject];
  [list addArrangedSubview:t];
  [list setCustomSpacing:12 afterView:t];
  return t;
}

- (NSButton*)link:(NSString*)title to:(NSString*)url {
  NSButton* b = [NSButton buttonWithTitle:title target:self action:@selector(openLink:)];
  b.image = [NSImage imageWithSystemSymbolName:@"arrow.up.right.square" accessibilityDescription:nil];
  b.imagePosition = NSImageTrailing;
  b.identifier = url;
  b.toolTip = url;
  return b;
}

- (void)openLink:(NSButton*)sender {
  if (NSURL* u = [NSURL URLWithString:sender.identifier]) [NSWorkspace.sharedWorkspace openURL:u];
}

- (NSTextField*)detail:(NSString*)text under:(NSStackView*)list {
  NSStackView* below = self.lastBelow;
  below.hidden = NO;
  NSTextField* t = [NSTextField labelWithString:text];
  t.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  t.textColor = NSColor.secondaryLabelColor;
  t.lineBreakMode = NSLineBreakByTruncatingMiddle;
  [t setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                              forOrientation:NSLayoutConstraintOrientationHorizontal];
  [t.widthAnchor constraintLessThanOrEqualToConstant:self.textWidth].active = YES;
  [below addArrangedSubview:t];
  return t;
}

- (void)tabView:(NSTabView*)tabView didSelectTabViewItem:(NSTabViewItem*)item {
  self.bannerGo.hidden = [tabView indexOfTabViewItem:item] == kBuildTab;
  self.banner.hidden = !self.bannerText.stringValue.length || [tabView indexOfTabViewItem:item] == kBuildTab;
  RefreshPointers(item.view);
  [self showFoot];
  if ([item.identifier isEqual:@"App Settings"]) [self fillSettings];
  [self.servers tabShown:[item.identifier isEqual:@"Multiplayer"]];
  if (self.modsSelected) [self selectAllMods:NO];
  NSString* name = item.identifier;
  if (!name || [self.shownTabs containsObject:name]) return;
  [self.shownTabs addObject:name];
  NSScrollView* sv = nil;
  for (NSView* v in item.view.subviews) {
    if ([v isKindOfClass:NSScrollView.class]) sv = (NSScrollView*)v;
    for (NSView* w in v.subviews)
      if (!sv && [w isKindOfClass:NSScrollView.class]) sv = (NSScrollView*)w;
  }
  if (!sv) return;
  NSString* to = [NSUserDefaults.standardUserDefaults stringForKey:@"ScrollTo"];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{
    [sv.window makeFirstResponder:nil];
    [sv.window layoutIfNeeded];
    [sv.documentView layoutSubtreeIfNeeded];
    const CGFloat end = std::max<CGFloat>(0, NSHeight(sv.documentView.frame) - NSHeight(sv.contentView.bounds));
    [sv.contentView scrollToPoint:NSMakePoint(0, [to isEqualToString:@"bottom"] ? end
                                                  : std::min<CGFloat>(end, std::max(0.0, to.doubleValue)))];
    [sv reflectScrolledClipView:sv.contentView];
  });
}

- (void)refresh {
  [self noteInstalledMods];
  [self showFinderButtons];
  if (self.modsToApply && !self.task && !self.gameRunning) [self applyModsSoon:NO];
  if (self.foundShownBuilt != self.isBuilt || self.foundShownTask != (self.task != nil)) {
    self.foundShownBuilt = self.isBuilt;
    self.foundShownTask = self.task != nil;
    for (NSString* pack in self.downloadRows) [self showFound:pack];
  }
  [self findInstalls];
  NSString* gp = self.gameProblem;
  const BOOL gameOK = self.gameDir.length && gp == nil;
  const BOOL clt = self.hasCommandLineTools, brew = self.hasHomebrew;
  NSArray* missing = brew ? self.missingPackages : Packages();
  const BOOL running = self.task != nil;
  const BOOL converting = running && [self.taskKind isEqualToString:@"convert"];
  const BOOL installing = running && [self.taskKind isEqualToString:@"packs"];
  const BOOL built = self.isBuilt;
  const BOOL changed = (self.codeChanged || self.modsNeedBuild || self.choiceChanged) && !converting && !installing;

  [self setBadge:self.gameBadge ok:gameOK && !self.needsDowngrade bad:self.gameDir.length && gp != nil];
  self.gameState.stringValue = self.gameDir.stringByAbbreviatingWithTildeInPath ?: @"";
  self.gameState.textColor = NSColor.secondaryLabelColor;
  self.gameState.hidden = !self.gameDir.length;
  self.gameNotes.stringValue = gp ? @"" : self.gameNotesText;
  self.gameNotes.hidden = !self.gameNotes.stringValue.length;
  [self.gameError setMessage:gp];
  self.drop.enabled = !converting && !(running && [self.taskKind isEqualToString:@"downgrade"]);
  [self fillInstalls];
  const BOOL downgrading = self.download || self.downgradeStep;
  const BOOL downgradingCopy = running && [self.taskKind isEqualToString:@"downgrade"];
  const BOOL patchesReady = PatchesManifest() != nil;
  self.downgradeRow.hidden = converting || !self.needsDowngrade;
  MacAndreasButton* db = self.downgradeButton;
  db.busy = downgrading || downgradingCopy;
  db.enabled = !downgrading && !running;
  db.fillWhenOff = downgrading || downgradingCopy;
  db.fill = patchesReady ? CompileGreenColor() : ButtonBlueColor();
  db.symbolName = patchesReady ? @"arrow.down" : @"arrow.down.circle";
  db.title = downgradingCopy                       ? @"Downgrading"
             : self.download                       ? @"Downloading"
             : self.downgradeStep                  ? @"Checking"
             : patchesReady                        ? @"Downgrade"
                                                   : @"Download";
  db.toolTip = patchesReady ? @"Copies your game into MacAndreas's caches and downgrades that copy (your folder "
                              @"isn't changed); Compile SA then builds from it."
                            : @"Downloads Open Downgrader's patches (839 MB) once.";
  [self setBadge:self.toolsBadge ok:clt bad:!clt];
  self.toolsState.stringValue = clt ? @"Installed" : @"";
  self.toolsState.hidden = !clt;
  [self.toolsError setMessage:clt ? nil : @"Needed to compile the game: Apple's free Command Line Tools."];
  self.toolsButton.hidden = clt;
  [self setBadge:self.brewBadge ok:brew && !missing.count bad:!brew || missing.count];
  if (!brew) {
    [self.brewError setMessage:@"Homebrew is needed for them: install it from brew.sh, then reopen MacAndreas."];
    self.brewButton.title = @"Open brew.sh";
  } else if (missing.count) {
    [self.brewError setMessage:[@"Missing: " stringByAppendingString:[missing componentsJoinedByString:@", "]]];
    self.brewButton.title = @"Install Them";
  } else {
    [self.brewError setMessage:nil];
  }
  self.brewState.stringValue = brew && !missing.count ? @"Installed" : @"";
  self.brewState.hidden = !(brew && !missing.count);
  self.brewButton.hidden = brew && !missing.count;
  self.brewButton.enabled = !running;
  self.toolsButton.enabled = !running;
  const BOOL ready = gameOK && clt && brew && !missing.count && !self.needsDowngrade;
  self.buildTitle.stringValue = converting ? (built ? @"Recompiling Your Game" : @"Compiling Your Game")
                                : installing ? @"Installing Your Mods"
                                : changed  ? self.changeHeadline
                                : built    ? @"Your Game Is Built"
                                           : @"Recompile";
  self.buildSubtitle.stringValue = changed ? self.changeNext
                                   : built ? self.gameMadeText
                                           : @"";
  self.buildSubtitle.hidden = !self.buildSubtitle.stringValue.length;
  self.buildIcon.image = changed ? AlertImage(20)
                                 : [[NSImage imageWithSystemSymbolName:@"hammer" accessibilityDescription:@"Build"]
                                       imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                                        configurationWithPointSize:20
                                                                                            weight:NSFontWeightSemibold]];
  NSString* busy = !self.task || converting ? nil
                   : [self.taskKind isEqualToString:@"packs"]
                       ? @"MacAndreas is putting your mods into the game (Build tab): Recompile and Play wait "
                         @"until it's done."
                   : [self.taskKind isEqualToString:@"tools"]
                       ? @"MacAndreas is installing its build tools (the line at the window's foot): Recompile "
                         @"and Play wait until it's done."
                       : nil;
  self.buildDetail.stringValue =
      installing ? @""
      : busy ? busy
      : changed && self.modsOnly
          ? @"Install Mods puts them in your game: their files at once, and only plugin mods compiled with it."
      : changed ? @""
      : converting ? @""
      : built      ? @"Recompiling picks up MacAndreas's updates: only what changed is compiled again. Your settings, "
                     @"mods and saves stay as they are."
                   : @"";
  self.buildDetail.hidden = !self.buildDetail.stringValue.length;
  self.buildChanges.stringValue = changed ? self.changeDetail : @"";
  self.buildChanges.hidden = !changed;
  [self fitBuildText];
  NSString* failure = self.buildOutcome && self.buildFailed ? self.buildOutcome
                      : self.downgradeFailed && !(self.download || self.downgradeStep)
                          ? [NSString stringWithFormat:PatchesManifest() ? @"Couldn't downgrade your copy: %@. Try again."
                                                                         : @"Couldn't get Open Downgrader's patches: %@. Try again.",
                                                       [self.downgradeFailed stringByTrimmingCharactersInSet:
                                                           [NSCharacterSet characterSetWithCharactersInString:@". "]]]
                          : nil;
  if (!failure && gp && self.gameDir.length) failure = gp;
  const BOOL failed = !converting && !self.finishing && !(self.download || self.downgradeStep) && failure;
  [self.otherApp setMessage:self.gameExists && !built && !converting && !self.finishing && !failed
                               ? [NSString stringWithFormat:@"The %@ in %@ wasn't built by MacAndreas on this Mac, or "
                                                            @"was changed since: Compile SA to build your game.",
                                                            self.gameApp.lastPathComponent,
                                                            self.gameApp.stringByDeletingLastPathComponent
                                                                .stringByAbbreviatingWithTildeInPath]
                               : nil];
  const BOOL resumable = !converting && self.buildResume != nil;
  const BOOL modsOnly = !converting && !resumable && self.modsOnly;
  self.buildButton.title = converting || installing ? @"Cancel" : resumable ? @"Resume Compiling" : modsOnly ? @"Install Mods"
                           : built ? @"Recompile" : @"Compile SA";
  self.buildButton.image = [NSImage imageWithSystemSymbolName:converting || installing ? @"stop.fill" : resumable ? @"play.fill"
                                                             : modsOnly ? @"puzzlepiece.extension.fill" : @"hammer.fill"
                                     accessibilityDescription:nil];
  self.buildButton.enabled = converting || installing || (!running && ready && !self.download && !self.downgradeStep && !self.upscaleTask &&
                                            !self.translateKind);
  self.upscaleButton.enabled = self.upscaleTask == nil && !self.translateKind && self.isBuilt && !running && !self.gameRunning;
  self.buildButton.toolTip = !converting && self.needsDowngrade ? @"Downgrade first"
                             : !running && self.translateKind  ? @"Wait for the translation to end, or cancel it (Mods)."
                             : busy                            ? busy
                                                               : nil;
  self.buildButton.fill = converting || installing || self.justStopped ? StopRed() : CompileGreenColor();
  self.buildButton.fillWhenOff = self.justStopped && !converting && !installing;
  if (self.justStopped && !converting) {
    self.buildButton.title = @"Cancelled";
    self.buildButton.image = [NSImage imageWithSystemSymbolName:@"stop.fill" accessibilityDescription:nil];
    self.buildButton.enabled = NO;
  }
  self.play.fill = self.isBuilt ? ButtonBlueColor() : nil;
  self.progress.hidden = !converting && !installing && !self.finishing && !(self.download || self.downgradeStep) &&
                         !(running && [self.taskKind isEqualToString:@"downgrade"]);
  self.progressRow.hidden = self.progress.hidden;
  self.buildButton.keyEquivalent = built ? @"" : @"\r";
  self.play.keyEquivalent = built ? @"\r" : @"";

  [self.tabBar setImage:changed ? AlertImage(14) : nil forSegment:kBuildTab];
  self.bannerText.stringValue = changed ? [NSString stringWithFormat:@"%@. %@", self.changeHeadline, self.changeNext] : @"";
  self.banner.hidden = !changed || self.onBuildTab;

  for (NSControl* c in self.needsGame) {
    c.enabled = built;
    NSString* own = [self.tips objectForKey:c];
    c.toolTip = built ? (own.length ? own : nil) : @"Compile SA first (Build tab).";
  }
  for (NSButton* p in @[ self.play ?: NSNull.null ]) {
    if (![p isKindOfClass:NSButton.class]) continue;
    p.hidden = !built || converting;
    self.recompileMenu.hidden = !built || converting || self.justStopped;
    self.buildButton.menuRoom = self.recompileMenu.hidden ? 0 : 34;
    p.enabled = built && !running;
    p.toolTip = busy;
  }
  [self showTranslation];
  if (self.translateQueued && !self.translateKind && !running && !self.upscaleTask)
    dispatch_async(dispatch_get_main_queue(), ^{ [self translateWhenFree]; });
  self.stepBox.hidden = !converting && !installing && !self.finishing && !downgrading && !downgradingCopy;
  if (downgrading && !converting) {
    self.stepBox.step.stringValue = self.downgradeStep ?: @"";
    self.stepBox.count.stringValue = self.downgradeCount ?: @"";
  }
  [self showCredit];
  [self.stepBox setSubline:HasFan() && converting ? @"Your Mac's fan may spin up while it compiles: that's normal."
                                                       : nil];
  [self.failBox setMessage:failed ? failure : nil];
  self.stepLabel.hidden = !running || converting || installing || [self.taskKind isEqualToString:@"downgrade"];
  NSString* problem = self.problem.stringValue;
  if (!running && self.gameDir.length && gp && built) problem = gp;
  self.problem.stringValue = problem ?: @"";
  self.problemBox.hidden = self.problem.stringValue.length == 0;
  [self applyGameLock];
  for (NSButton* b in self.updateButtons.allValues)
    if (b.enabled == (self.task != nil)) {
      [self showUpdates];
      break;
    }
  [self showAppUpdate];
  [self showFoot];
  [self showRowBars];
  RefreshPointers(self.window.contentView);
  if (self.window.visible && self.tabs) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0 : 0.2;
      ctx.allowsImplicitAnimation = YES;
      [self.window.contentView layoutSubtreeIfNeeded];
    }];
  }
  [self fitWindow];
}

- (void)applyGameLock {
  const NSInteger lock = !self.isBuilt ? 1 : self.gameRunning ? 2 : 0;
  NSString* const why = lock == 1 ? @"Compile SA first (Build tab): no mod goes in before the game is built."
                                  : @"Quit the game to change this: it takes effect the next time the game starts.";
  if (!self.locked) self.locked = [NSMapTable strongToStrongObjectsMapTable];
  if (lock == 0 || lock != self.lockShown) {
    for (NSControl* c in self.locked) {
      NSArray* was = [self.locked objectForKey:c];
      c.enabled = [was[0] boolValue];
      c.toolTip = [was[1] length] ? was[1] : nil;
      if ([c isKindOfClass:MacAndreasToggle.class]) ((MacAndreasToggle*)c).lock = 0;
    }
    const BOOL had = self.locked.count > 0;
    [self.locked removeAllObjects];
    self.lockShown = 0;
    if (lock == 0) {
      if (had) [self extraChanged:nil];
      return;
    }
  }
  self.lockShown = lock;
  NSMutableArray<NSView*>* todo = [NSMutableArray new];
  for (NSInteger i = 0; i < self.tabs.numberOfTabViewItems; i++) {
    NSString* tab = [self.tabs tabViewItemAtIndex:i].identifier;
    if (![@[ @"Mods", @"Patches", @"Game Settings" ] containsObject:tab]) continue;
    [todo addObject:[self.tabs tabViewItemAtIndex:i].view];
  }
  while (todo.count) {
    NSView* v = todo.lastObject;
    [todo removeLastObject];
    [todo addObjectsFromArray:v.subviews];
    if (![v isKindOfClass:NSControl.class] || [v isKindOfClass:NSScroller.class]) continue;
    NSControl* c = (NSControl*)v;
    if ([v isKindOfClass:NSTextField.class] && !((NSTextField*)v).editable &&
        ![[self.valueFields valueForKey:@"self"] containsObject:v])
      continue;
    if ([v isKindOfClass:NSSearchField.class] || ([v isKindOfClass:NSPopUpButton.class] && ((NSPopUpButton*)v).pullsDown))
      continue;
    const SEL action = [c isKindOfClass:NSButton.class] ? ((NSButton*)c).action : nullptr;
    if ([self.needsGame containsObject:c] || action == @selector(openBuildTab:) || action == @selector(openModPage:) ||
        action == @selector(getSkyGfx:) || action == @selector(openCleoFolder:) || action == @selector(checkOrUpdate:) ||
        action == @selector(chooseGameLanguage:) ||
        action == @selector(gameLanguagePopped:) ||
        action == @selector(recompileMod:) || [c isKindOfClass:MacAndreasLink.class])
      continue;
    if (![self.locked objectForKey:c]) [self.locked setObject:@[ @(c.enabled), c.toolTip ?: @"" ] forKey:c];
    c.enabled = NO;
    c.toolTip = why;
    if ([c isKindOfClass:MacAndreasToggle.class]) ((MacAndreasToggle*)c).lock = lock;
  }
}

- (id)needingGame:(NSControl*)c {
  if (!self.needsGame) {
    self.needsGame = [NSMutableArray new];
    self.tips = [NSMapTable strongToStrongObjectsMapTable];
  }
  [self.needsGame addObject:c];
  [self.tips setObject:c.toolTip ?: @"" forKey:c];
  return c;
}

NSString* LogGap(long s) {
  if (s < 60) return [NSString stringWithFormat:@"%lds", s];
  if (s < 3600) return [NSString stringWithFormat:@"%ldm%lds", s / 60, s % 60];
  return [NSString stringWithFormat:@"%ldh%ldm", s / 3600, (s % 3600) / 60];
}

- (void)makeLogView {
  if (self.logView) return;
  self.logScroll = [MacAndreasLogScroll new];
  self.logScroll.hasVerticalScroller = YES;
  self.logScroll.scrollerStyle = NSScrollerStyleLegacy;
  self.logScroll.autohidesScrollers = NO;
  self.logScroll.hasHorizontalScroller = NO;
  self.logScroll.borderType = NSLineBorder;
  NSTextView* text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 160)];
  text.minSize = NSZeroSize;
  text.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
  text.verticallyResizable = YES;
  text.autoresizingMask = NSViewWidthSizable;
  self.logScroll.documentView = text;
  self.logView = text;
  MacAndreasButton* newer = [MacAndreasButton buttonWithTitle:@"Newest" symbol:@"arrow.down" large:YES target:self
                                                       action:@selector(logToNewest:)];
  newer.refusesFirstResponder = YES;
  [(NSButtonCell*)newer.cell setHighlightsBy:NSNoCellMask];
  newer.hidden = YES;
  self.logNewer = newer;
  self.logScroll.contentView.postsBoundsChangedNotifications = YES;
  __weak MacAndreasLauncher* weak = self;
  [NSNotificationCenter.defaultCenter addObserverForName:NSViewBoundsDidChangeNotification object:self.logScroll.contentView
                                                   queue:nil usingBlock:^(NSNotification*) {
    if (weak.logAtEnd) weak.logNewer.hidden = YES;
  }];
  self.logView.editable = NO;
  self.logView.richText = NO;
  self.logView.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
  self.logView.horizontallyResizable = NO;
  self.logView.textContainer.widthTracksTextView = YES;
  self.logView.textContainerInset = NSMakeSize(2, 3);
}

NSDictionary* LogAttributes() {
  static NSDictionary* a = [] {
    NSMutableParagraphStyle* p = [NSMutableParagraphStyle new];
    p.headIndent = 18;
    p.lineBreakMode = NSLineBreakByCharWrapping;
    return @{
      NSFontAttributeName : [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular],
      NSForegroundColorAttributeName : NSColor.textColor,
      NSParagraphStyleAttributeName : p
    };
  }();
  return a;
}

- (BOOL)logAtEnd {
  NSClipView* clip = self.logScroll.contentView;
  if (!clip) return YES;
  return NSMaxY(clip.bounds) >= NSHeight(self.logView.frame) - 6;
}
- (void)logToNewest:(id)sender {
  [self scrollLogToEnd];
  self.logNewer.hidden = YES;
}
- (void)scrollLogToEnd {
  NSClipView* clip = self.logScroll.contentView;
  if (!clip) return;
  [self.logView.layoutManager ensureLayoutForTextContainer:self.logView.textContainer];
  const CGFloat end = std::max<CGFloat>(0, NSHeight(self.logView.frame) - NSHeight(clip.bounds));
  [clip scrollToPoint:NSMakePoint(0, end)];
  [self.logScroll reflectScrolledClipView:clip];
}

- (void)flushLog {
  if (!self.logHeld.length) return;
  [self makeLogView];
  const BOOL follow = self.logAtEnd;
  NSTextStorage* ts = self.logView.textStorage;
  [ts appendAttributedString:[[NSAttributedString alloc] initWithString:self.logHeld attributes:LogAttributes()]];
  if (ts.length > 400000) [ts deleteCharactersInRange:NSMakeRange(0, ts.length - 300000)];
  if (follow) [self scrollLogToEnd];
  else if (self.detailsOpen) self.logNewer.hidden = NO;
  [self.logHeld setString:@""];
}
- (NSString*)timedLog:(NSString*)s {
  if (!self.logPartial) self.logPartial = [NSMutableString new];
  [self.logPartial appendString:s];
  NSMutableString* out = [NSMutableString new];
  const double now = NSDate.timeIntervalSinceReferenceDate;
  for (NSRange nl; (nl = [self.logPartial rangeOfString:@"\n"]).location != NSNotFound;) {
    NSString* line = [self.logPartial substringToIndex:nl.location];
    [self.logPartial deleteCharactersInRange:NSMakeRange(0, NSMaxRange(nl))];
    const BOOL words = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length > 0;
    if (words) {
      static NSDateFormatter* clock = [] {
        NSDateFormatter* f = [NSDateFormatter new];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.dateFormat = @"HH:mm:ss";
        return f;
      }();
      [out appendFormat:@"%@ ", [clock stringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:now]]];
    }
    [out appendString:line];
    if (words) {
      const long gap = self.logLineAt > 0 ? std::lround(now - self.logLineAt) : 0;
      if (gap >= 1) [out appendFormat:@" (%@)", LogGap(gap)];
      self.logLineAt = now;
    }
    [out appendString:@"\n"];
  }
  return out;
}
- (void)endLogLine {
  if (!self.logPartial.length) return;
  if (!self.logHeld) self.logHeld = [NSMutableString new];
  [self.logHeld appendString:self.logPartial];
  [self.logPartial setString:@""];
}
- (void)logActive {
  if (!self.logSpinner) return;
  [self.logSpinner startAnimation:nil];
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(logQuiet) object:nil];
  [self performSelector:@selector(logQuiet) withObject:nil afterDelay:2];
}
- (void)logQuiet {
  [self.logSpinner stopAnimation:nil];
}
- (void)copyLog:(id)sender {
  [self flushLog];
  [self.window makeFirstResponder:self.logView];
  [self.logView selectAll:nil];
  NSPasteboard* pb = NSPasteboard.generalPasteboard;
  [pb clearContents];
  [pb setString:self.logView.string ?: @"" forType:NSPasteboardTypeString];
  self.logCopyButton.symbolName = @"checkmark";
  __weak MacAndreasLauncher* weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(),
                 ^{ weak.logCopyButton.symbolName = @"doc.on.doc"; });
}
- (void)appendLog:(NSString*)s {
  self.lineAt = NSDate.timeIntervalSinceReferenceDate;
  if (self.taskRecord) {
    [self.taskRecord write:s];
  } else {
    if (!self.recordBefore) self.recordBefore = [NSMutableString new];
    [self.recordBefore appendString:s];
    if (self.recordBefore.length > 8192) [self.recordBefore deleteCharactersInRange:NSMakeRange(0, self.recordBefore.length - 8192)];
  }
  if (!self.logHeld) self.logHeld = [NSMutableString new];
  [self.logHeld appendString:[self timedLog:s]];
  [self logActive];
  if (!self.phaseKey) [self flushLog];
  for (NSString* line in [s componentsSeparatedByString:@"\n"]) {
    if ([line hasPrefix:@"== "]) {
      NSString* head = [line substringFromIndex:3];
      self.stepLabel.stringValue = head;
      [self showStep:head];
      [self.stepBox setNow:nil];
      [self beginPhase:PhaseKey(head)];
      self.stepTool = [head hasPrefix:@"SwARc"]                  ? kSwarcCredit
                      : [head hasPrefix:@"Translating the game"] ? kGhidraCredit
                                                                 : nil;
      [self showCredit];
    } else if ([line hasPrefix:@"Ghidra: analysing"]) {
      [self beginPhase:PhaseKey(line)];
      self.stepTool = kGhidraCredit;
      [self showCredit];
    } else if ([line isEqualToString:@"Lifting"]) {
      [self beginPhase:@"Lifting"];
    } else if (NSString* note = LineNote(line)) {
      self.phaseNote = note;
      [self tickPhase];
    }
    int n = 0, total = 0;
    const BOOL recheck = [line containsString:@"Re-checking globbed"] || [line containsString:@"Re-running CMake"];
    if (NSString* now = CompilingText(line)) [self.stepBox setNow:now];
    const NSRange hd = [line rangeOfString:@"] files made HD: "];
    if (hd.location != NSNotFound)
      [self.stepBox setNow:[NSString stringWithFormat:@"Making %@ HD", [line substringFromIndex:NSMaxRange(hd)]]];
    const NSRange learning = [line rangeOfString:@"] plugin sets learnt: now "];
    if (learning.location != NSNotFound)
      [self.stepBox setNow:[NSString stringWithFormat:@"The game started with %@", [line substringFromIndex:NSMaxRange(learning)]]];
    if (!recheck && std::sscanf(line.UTF8String, "[%d/%d]", &n, &total) == 2 && total > 0) {
      self.phaseCounted = YES;
      self.stepBox.bar.indeterminate = NO;
      self.stepBox.bar.doubleValue = double(n) / double(total);
      self.stepLabel.stringValue = [NSString stringWithFormat:@"%@: %d of %d", self.stepBox.step.stringValue, n, total];
      NSString* format = [self.taskKind isEqualToString:@"downgrade"]  ? @"%d of %d files"
                         : [line containsString:@"functions translated"] ? @"%d of %d functions translated"
                         : [line containsString:@"files made HD"]        ? @"%d of %d files made HD"
                         : [line containsString:@"plugin sets learnt"]   ? @"%d of %d plugin sets learnt"
                                                                         : @"%d of %d files compiled";
      NSTextField* countLabel = self.stepBox.count;
      const double totalCount = total;
      const int doneCount = n;
      self.stepBox.bar.eased = ^(double f) {
        countLabel.stringValue = [NSString localizedStringWithFormat:format, std::min(doneCount, int(f * totalCount + 0.5)),
                                                                     int(totalCount)];
      };
      self.stepBox.bar.eased(std::min(self.stepBox.bar.percentShown, self.stepBox.bar.doubleValue));
      self.countUnit = [line containsString:@"functions translated"] ? @"functions"
                       : [line containsString:@"plugin sets learnt"]   ? @"sets"
                                                                       : @"files";
      [self noteProgress:n of:total];
      [self showFoot];
    }
  }
}

NSString* CompilingText(NSString* line) {
  if (![line hasPrefix:@"["]) return nil;
  const NSRange close = [line rangeOfString:@"] "];
  if (close.location == NSNotFound) return nil;
  NSString* what = [line substringFromIndex:NSMaxRange(close)];
  if ([what hasPrefix:@"Linking"]) return @"Putting the game together (linking)";
  if (![what hasPrefix:@"Building"]) return nil;
  NSString* file = what.lastPathComponent;
  while (file.pathExtension.length) file = file.stringByDeletingPathExtension;
  if ([file hasPrefix:@"gen_"]) {
    NSArray<NSString*>* parts = [[file substringFromIndex:4] componentsSeparatedByString:@"_"];
    if (parts.count == 1) return [NSString stringWithFormat:@"Compiling the game's code at %@", parts[0]];
    NSString* mod = [[parts subarrayWithRange:NSMakeRange(0, parts.count - 1)] componentsJoinedByString:@"_"];
    NSDictionary<NSString*, NSString*>* names = @{
      @"silentpatchsa" : @"SilentPatch", @"cleo" : @"CLEO", @"cleo+" : @"CLEO+", @"framerate" : @"FramerateVigilante",
      @"frameratevigilante" : @"FramerateVigilante", @"mixsets" : @"SA-MixSets", @"pedfuncs" : @"PedFuncs",
      @"vehfuncs" : @"VehFuncs", @"realtraffic" : @"Real Traffic Fix", @"wheeldetach" : @"Wheel Detach", @"skygfx" : @"SkyGfx",
      @"skygfxextended" : @"SkyGfx Extended", @"ogg" : @"the game's Ogg audio",
      @"vorbis" : @"the game's Vorbis audio", @"vorbisfile" : @"the game's Vorbis audio",
    };
    NSString* name = names[mod.lowercaseString] ?: mod;
    return [NSString stringWithFormat:@"Compiling %@'s code at %@", name, parts.lastObject];
  }
  if ([file isEqualToString:@"table"]) return @"Compiling the table of the game's functions";
  if ([what containsString:@"game.dir/src/"]) return [NSString stringWithFormat:@"Compiling MacAndreas's own code (%@)", file];
  return [NSString stringWithFormat:@"Compiling SwARc's runtime (%@)", file];
}

NSString* LineNote(NSString* line) {
  auto number = ^NSString*(NSString* after) {
    const NSRange r = [line rangeOfString:after];
    const long n = r.location == NSNotFound ? 0 : [line substringFromIndex:NSMaxRange(r)].integerValue;
    return n > 0 ? [NSString localizedStringWithFormat:@"%ld", n] : nil;
  };
  if ([line hasPrefix:@"SwARc is at the pinned version"]) return @"SwARc is ready";
  if ([line hasPrefix:@"Cloning into"]) return @"Cloning SwARc";
  if ([line hasPrefix:@"functions: "] && number(@"functions: "))
    return [NSString stringWithFormat:@"Translating %@ functions", number(@"functions: ")];
  if ([line hasPrefix:@"instructions: "] && number(@"files: "))
    return [NSString stringWithFormat:@"Writing %@ files", number(@"files: ")];
  if ([line hasPrefix:@"Done: "] && [line containsString:@"files in generated"] && number(@"Done: "))
    return [NSString stringWithFormat:@"%@ files translated", number(@"Done: ")];
  if ([line hasPrefix:@"Checking "] && [line hasSuffix:@" files."])
    return [line substringToIndex:line.length - 1];
  if ([line hasPrefix:@"Radio left as"]) return @"The radio left as it is";
  if ([line hasPrefix:@"Game data in "]) return @"Its files found";
  if ([line hasPrefix:@"HD World Textures"]) return @"Making HD World Textures";
  if ([line hasPrefix:@"HD artwork in "]) return @"HD artwork made";
  if ([line hasPrefix:@"Your game's files in the app"]) return @"Your game's files added";
  if ([line hasPrefix:@"Made "] && [line hasSuffix:@")."]) return @"The app is made";
  if ([line hasPrefix:@"Installed "]) return @"Put in Applications";
  return nil;
}

NSString* PhaseKey(NSString* head) {
  NSString* k = [head stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  const NSRange paren = [k rangeOfString:@" ("];
  if (paren.location != NSNotFound) k = [k substringToIndex:paren.location];
  while ([k hasSuffix:@"."] || [k hasSuffix:@"…"]) k = [k substringToIndex:k.length - 1];
  return k;
}

struct PhaseGuess {
  NSString* kind;
  NSString* prefix;
  double seconds;
  int scale;
  int when;
  NSString* note;
};
const PhaseGuess kPhaseGuesses[] = {
    {@"convert", @"Starting", 5, 0, 0, @"Starting"},
    {@"convert", @"Copying your game for the build", 30, 0, 0, @"Copying its files"},
    {@"convert", @"Using MacAndreas's copy of your game", 2, 0, 0, @"Made before"},
    {@"convert", @"Downgrading MacAndreas's copy of your game", 40, 0, 1, @"Checking its files"},
    {@"convert", @"Your .exe is the common", 3, 0, 1, @"Adding the intro-skip patch"},
    {@"convert", @"Checking this Mac", 5, 0, 0, @"Its tools, memory and cores"},
    {@"convert", @"Checking your game", 15, 0, 0, @"Its files and your .exe"},
    {@"convert", @"SwARc", 240, 2, 0, @"Getting SwARc ready"},
    {@"convert", @"Gathering every plugin MacAndreas has", 60, 0, 0, @"So mods switch on and off with no compile"},
    {@"convert", @"Translating the game to C++", 60, 0, 0, @"Reading the game's symbols"},
    {@"convert", @"Ghidra: analysing your .exe", 900, 1, 2, @"Starting Ghidra"},
    {@"convert", @"Lifting", 600, 2, 0, @"Translating the game's functions"},
    {@"convert", @"Compiling for Apple silicon", 10800, 2, 0, @"Getting ready to compile"},
    {@"convert", @"Upscaling the textures", 300, 0, 0, @"Putting the app together"},
    {@"convert", @"Building the game with SilentPatch", 900, 0, 1, @"Building with the plugins"},
    {@"packs", @"Starting", 3, 0, 0, @"Starting"},
    {@"packs", @"Copying your game for the build", 30, 0, 0, @"Copying its files"},
    {@"packs", @"Using MacAndreas's copy of your game", 2, 0, 0, @"Made before"},
    {@"packs", @"Downgrading MacAndreas's copy of your game", 40, 0, 1, @"Checking its files"},
    {@"packs", @"Installing the enhancements you chose", 120, 0, 0, @"Putting the mods' files in the game"},
    {@"packs", @"Gathering every plugin MacAndreas has", 30, 0, 1, @"Gathering the plugins"},
    {@"packs", @"The plugins' changes learnt before", 5, 0, 1, @"Reading the changes learnt before"},
    {@"packs", @"Building the game with", 300, 2, 1, @"Building with the plugins"},
    {@"packs", @"Learning how the plugins change the game", 600, 0, 1, @"Running the game with the plugins"},
    {@"packs", @"Making SA.app again", 60, 0, 0, @"Putting the app together"},
    {@"downgrade", @"Starting", 3, 0, 0, @"Starting"},
    {@"downgrade", @"Copying your game for the build", 15, 0, 0, @"Copying its files"},
    {@"downgrade", @"Downgrading MacAndreas's copy of your game", 40, 0, 0, @"Checking its files"},
    {@"patches", @"Checking and unpacking its patches", 25, 0, 0, @"Checking the archive"},
};
const PhaseGuess* PhaseEntry(NSString* kind, NSString* key) {
  for (const PhaseGuess& g : kPhaseGuesses)
    if ((!kind || [g.kind isEqualToString:kind]) && [key hasPrefix:g.prefix]) return &g;
  return nullptr;
}
BOOL GhidraKept(NSString* workspace) {
  NSFileManager* fm = NSFileManager.defaultManager;
  for (NSString* f in @[ @"symbols/functions.tsv", @"symbols/jumptables.tsv" ]) {
    NSDictionary* a = [fm attributesOfItemAtPath:[workspace stringByAppendingPathComponent:f] error:nil];
    if (!a || a.fileSize == 0) return NO;
  }
  return YES;
}
NSString* PhaseRecordKey(NSString* key) {
  const PhaseGuess* g = PhaseEntry(nil, key);
  return g ? g->prefix : key;
}
void RecordPhase(NSString* key, double seconds) {
  if (!key.length || seconds <= 0) return;
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSMutableDictionary* all = [[d dictionaryForKey:@"PhaseSeconds"] mutableCopy] ?: [NSMutableDictionary new];
  all[PhaseRecordKey(key)] = @(std::round(seconds));
  [d setObject:all forKey:@"PhaseSeconds"];
}
NSNumber* PhaseRecord(NSString* key) {
  NSNumber* n = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"PhaseSeconds"][PhaseRecordKey(key)];
  return [n isKindOfClass:NSNumber.class] ? n : nil;
}
double PhaseExpected(NSString* key) {
  if (NSNumber* n = PhaseRecord(key)) return std::max(3.0, n.doubleValue);
  const PhaseGuess* g = PhaseEntry(nil, key);
  if (!g) return 60;
  const double ram = NSProcessInfo.processInfo.physicalMemory / 1073741824.0;
  const double cores = std::max<NSUInteger>(1, NSProcessInfo.processInfo.activeProcessorCount);
  const double f = g->scale == 1 ? std::clamp(std::sqrt(8 / std::max(ram, 1.0)), 0.5, 1.5)
                   : g->scale == 2 ? std::clamp(8 / cores, 0.4, 2.0)
                                   : 1;
  return g->seconds * f;
}
double PhaseLater(NSString* kind, NSString* key, NSString* workspace) {
  const PhaseGuess* at = PhaseEntry(kind, key);
  if (!at) return 0;
  double sum = 0;
  for (const PhaseGuess* g = at + 1; g < std::end(kPhaseGuesses) && [g->kind isEqualToString:kind]; g++) {
    if (g->when == 1 && !PhaseRecord(g->prefix)) continue;
    if (g->when == 2 && GhidraKept(workspace)) continue;
    sum += PhaseExpected(g->prefix);
  }
  return sum;
}
NSString* Span(double s) {
  if (s < 60) return [NSString stringWithFormat:@"%ld s", lround(s)];
  long m = lround(s / 60);
  if (m < 60) return [NSString stringWithFormat:@"%ld min", m];
  return m % 60 ? [NSString stringWithFormat:@"%ld h %ld min", m / 60, m % 60]
                : [NSString stringWithFormat:@"%ld h", m / 60];
}
NSString* AboutSpan(double s) {
  if (s < 60) return [NSString stringWithFormat:@"about %ld s", std::max(5L, lround(s / 5) * 5)];
  long m = lround(s / 60);
  if (m < 60) return [NSString stringWithFormat:@"about %ld min", m];
  long h = m / 60, r = lround((m % 60) / 5.0) * 5;
  if (r == 60) h++, r = 0;
  return r ? [NSString stringWithFormat:@"about %ld h %ld min", h, r] : [NSString stringWithFormat:@"about %ld h", h];
}

NSInteger CountFiles(NSString* dir) {
  NSInteger n = 0;
  NSDirectoryEnumerator* e = [NSFileManager.defaultManager enumeratorAtPath:dir];
  for (NSString* f = e.nextObject; f; f = e.nextObject)
    if ([e.fileAttributes.fileType isEqualToString:NSFileTypeRegular]) n++;
  return n;
}
BOOL NinjaCount(NSString* log, double since, long* n, long* total) {
  NSDictionary* a = [NSFileManager.defaultManager attributesOfItemAtPath:log error:nil];
  if (!a || a.fileModificationDate.timeIntervalSinceReferenceDate < since) return NO;
  NSFileHandle* h = [NSFileHandle fileHandleForReadingAtPath:log];
  const unsigned long long size = a.fileSize;
  [h seekToFileOffset:size > 4096 ? size - 4096 : 0];
  NSString* tail = [[NSString alloc] initWithData:[h readDataToEndOfFile] encoding:NSUTF8StringEncoding] ?: @"";
  [h closeFile];
  for (NSString* line in [tail componentsSeparatedByString:@"\n"].reverseObjectEnumerator) {
    int a1 = 0, b1 = 0;
    if (std::sscanf(line.UTF8String, "[%d/%d]", &a1, &b1) == 2 && b1 > 0) {
      *n = a1, *total = b1;
      return YES;
    }
  }
  return NO;
}
NSString* GhidraStage(NSString* workspace, double since) {
  NSString* work = [workspace stringByAppendingPathComponent:@"work"];
  NSString* newest = nil;
  double at = since;
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:work error:nil]) {
    if (![f hasPrefix:@"ghidra"] || ![f hasSuffix:@".log"]) continue;
    NSString* p = [work stringByAppendingPathComponent:f];
    const double m = [[NSFileManager.defaultManager attributesOfItemAtPath:p error:nil] fileModificationDate]
                         .timeIntervalSinceReferenceDate;
    if (m >= at) at = m, newest = p;
  }
  if (!newest) return nil;
  NSString* file = newest.lastPathComponent.stringByDeletingPathExtension;
  NSString* name = [file isEqualToString:@"ghidra"] ? @"your .exe"
                   : [file isEqualToString:@"ghidra-asi"] ? @"a plugin"
                   : [file isEqualToString:@"ghidra-instr"] ? @"your .exe's instructions"
                                                           : [[file substringFromIndex:7] stringByAppendingString:@".dll"];
  if (![file isEqualToString:@"ghidra"]) return [@"Analysing " stringByAppendingString:name];
  NSFileHandle* h = [NSFileHandle fileHandleForReadingAtPath:newest];
  const unsigned long long size = [h seekToEndOfFile];
  [h seekToFileOffset:size > 8192 ? size - 8192 : 0];
  NSString* tail = [[NSString alloc] initWithData:[h readDataToEndOfFile] encoding:NSUTF8StringEncoding] ?: @"";
  [h closeFile];
  for (NSString* line in [tail componentsSeparatedByString:@"\n"].reverseObjectEnumerator) {
    if ([line containsString:@"Save succeeded"] || [line containsString:@"Import succeeded"] ||
        [line containsString:@"file created"])
      return @"Saving the analysis";
    if ([line containsString:@"ExportJumpTables"]) return @"Exporting its jump tables";
    if ([line containsString:@"ExportFunctions"]) {
      int count = 0;
      const NSRange r = [line rangeOfString:@"ExportFunctions: "];
      if (r.location != NSNotFound) count = [line substringFromIndex:NSMaxRange(r)].intValue;
      return count > 0 ? [NSString localizedStringWithFormat:@"%d functions found", count] : @"Exporting its functions";
    }
    if ([line containsString:@"(DecompileCallback)"]) return @"Decompiling functions";
    if ([line containsString:@"(CreateFunctionCmd)"] || [line containsString:@"Function"]) return @"Mapping functions";
    if ([line containsString:@"ANALYZING"] || [line containsString:@"Analyzer)"]) return @"Analysing your .exe";
    if ([line containsString:@"IMPORTING"] || [line containsString:@"Searching"] || [line containsString:@"Loader"])
      return @"Loading your .exe";
  }
  return @"Starting Ghidra";
}

NSInteger CountGenerated(NSString* workspace, double since) {
  NSString* dir = [workspace stringByAppendingPathComponent:@"generated"];
  NSInteger n = 0;
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
    if (![f hasPrefix:@"gen_"] || ![f hasSuffix:@".cpp"]) continue;
    if (since > 0 && [[NSFileManager.defaultManager attributesOfItemAtPath:[dir stringByAppendingPathComponent:f] error:nil]
                         fileModificationDate].timeIntervalSinceReferenceDate < since)
      continue;
    n++;
  }
  return n;
}
double LogsWritten(NSString* workspace) {
  NSString* work = [workspace stringByAppendingPathComponent:@"work"];
  double at = 0;
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:work error:nil]) {
    if (![f hasSuffix:@".log"]) continue;
    at = std::max(at, [[NSFileManager.defaultManager attributesOfItemAtPath:[work stringByAppendingPathComponent:f] error:nil]
                          fileModificationDate].timeIntervalSinceReferenceDate);
  }
  return at;
}

- (NSString*)buildSignature {
  return [NSString stringWithFormat:@"%@|%@|%@", self.devWorkspace ? @"dev" : self.kitHash, self.gameDir ?: @"",
                                    PackChoice(NSUserDefaults.standardUserDefaults)];
}
- (NSDictionary*)buildResume {
  NSDictionary* r = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"BuildResume"];
  return [r[@"signature"] isEqual:self.buildSignature] ? r : nil;
}
- (void)startPhases:(NSString*)kind first:(NSString*)key {
  self.taskBegan = NSDate.timeIntervalSinceReferenceDate;
  self.overallShown = 0;
  self.restShown = 0;
  self.restAt = 0;
  self.progress.indeterminate = NO;
  self.progress.doubleValue = 0;
  self.phaseKind = kind;
  self.phaseKey = nil;
  self.stepTool = nil;
  self.resumeUntil = nil;
  self.cancelledBuild = NO;
  if ([kind isEqualToString:@"convert"]) {
    if (NSDictionary* r = self.buildResume) {
      self.taskBegan -= [r[@"spent"] doubleValue];
      self.overallShown = [r[@"overall"] doubleValue];
      self.progress.doubleValue = self.overallShown;
      self.resumeUntil = r[@"step"];
      [self appendLog:[NSString stringWithFormat:@"Carrying on from where it was cancelled (%ld%% done).\n",
                                                 lround(self.overallShown * 100)]];
    }
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"BuildResume"];
  }
  [self beginPhase:key];
  if (!self.phaseTimer) {
    self.phaseTimer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(tickPhase) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:self.phaseTimer forMode:NSRunLoopCommonModes];
  }
}
- (void)beginPhase:(NSString*)key {
  if (!self.phaseKind) return;
  const double now = NSDate.timeIntervalSinceReferenceDate;
  if (self.phaseKey && self.phaseStart > 0 && !self.resumeUntil) RecordPhase(self.phaseKey, now - self.phaseStart);
  if (self.resumeUntil && [self.phaseKey isEqualToString:self.resumeUntil]) self.resumeUntil = nil;
  self.phaseKey = key;
  self.phaseStart = now;
  self.phaseExpected = PhaseExpected(key);
  self.phaseCounted = NO;
  const PhaseGuess* g = PhaseEntry(self.phaseKind, key);
  self.phaseNote = g ? g->note : nil;
  if ([key hasPrefix:@"Copying your game"] && self.cloneFrom) self.cloneTotal = CountFiles(self.cloneFrom);
  self.countStartTime = 0;
  self.pushAt = 0;
  self.stepRestShown = 0;
  self.stepEstimateText = nil;
  self.genSeen = 0;
  self.genSeenAt = 0;
  self.fileCountAt = 0;
  self.fileCountFirst = 0;
  self.stepBox.speed.stringValue = @"";
  self.liftTotal = [key hasPrefix:@"Translating the game"] ? CountGenerated(self.workspace, 0) : 0;
  self.stepBox.bar.indeterminate = NO;
  [self.stepBox.bar completeThenRestart];
  self.stepBox.bar.doubleValue = 0;
  [self tickPhase];
}
- (void)endPhases:(BOOL)completed {
  [self flushLog];
  if (completed && self.phaseKey && self.phaseStart > 0 && !self.resumeUntil)
    RecordPhase(self.phaseKey, NSDate.timeIntervalSinceReferenceDate - self.phaseStart);
  self.resumeUntil = nil;
  self.phaseKind = nil;
  self.phaseKey = nil;
  self.stepTool = nil;
  self.stepBox.bar.hidden = YES;
  self.stepBox.speed.stringValue = @"";
  [self.stepBox setElapsed:nil];
  self.elapsedText = self.estimateText = nil;
  [self.stepBox setNow:nil];
  [self.phaseTimer invalidate];
  self.phaseTimer = nil;
}
- (void)tickPhase {
  [self showFoot];
  [self showRowBars];
  if (!self.phaseKey) return;
  const double now = NSDate.timeIntervalSinceReferenceDate;
  self.elapsedText = self.taskBegan > 0 ? Elapsed(now - self.taskBegan) : nil;
  double activity = std::max(self.lineAt, LogsWritten(self.workspace));
  if (self.liftTotal > 0) {
    const NSInteger n = CountGenerated(self.workspace, self.phaseStart);
    if (n != self.genSeen) self.genSeen = n, self.genSeenAt = now;
    activity = std::max(activity, self.genSeenAt);
  }
  if (self.pushAt == 0 || (activity > self.pushedActivity && now - self.pushAt >= 3)) {
    self.pushAt = now;
    self.pushedActivity = activity;
    [self movePhase:now];
  }
  NSString* remaining = self.estimateText ?: @"";
  [self.stepBox setElapsed:self.elapsedText];
  [self.stepBox setEstimate:remaining];
  [self showFoot];
}
- (void)movePhase:(double)now {
  [self flushLog];
  const double elapsed = now - self.phaseStart;
  const double expected = std::max(1.0, self.phaseExpected);
  double left = std::max(expected - elapsed, std::min(0.1 * expected, 600.0));
  if (self.phaseCounted) {
    const BOOL enough = self.countDone - self.countStart >= 20 || now - self.countStartTime >= 60;
    const double average = self.countStartTime > 0 && now > self.countStartTime
                               ? double(self.countDone - self.countStart) / (now - self.countStartTime)
                               : 0;
    if (enough && average > 0) left = (self.countTotal - self.countDone) / average;
    self.stepBox.speed.stringValue = @"";
    (void)enough;
    if (self.countTotal > 0 && self.rate > 0 && self.countTime > 0) {
      const double partial = std::min(0.9, (now - self.countTime) * self.rate);
      self.stepBox.bar.indeterminate = NO;
      self.stepBox.bar.doubleValue = std::min(1.0, (self.countDone + partial) / double(self.countTotal));
    }
  } else {
    double fraction = std::min(0.95, elapsed / expected);
    NSString* text = self.phaseNote ?: @"";
    NSString* key = self.phaseKey, *ws = self.workspace;
    long n = 0, total = 0;
    if ([key hasPrefix:@"Copying your game"] && self.cloneTo && self.cloneTotal > 0) {
      n = std::min<long>(CountFiles(self.cloneTo), self.cloneTotal), total = self.cloneTotal;
      text = [NSString localizedStringWithFormat:@"%ld of %ld files copied", n, total];
    } else if (([key hasPrefix:@"SwARc"] && NinjaCount([ws stringByAppendingPathComponent:@"work/swarc-build.log"],
                                                       self.phaseStart, &n, &total)) ||
               ([key hasPrefix:@"Building the game"] &&
                NinjaCount([ws stringByAppendingPathComponent:@"work/asi-build.log"], self.phaseStart, &n, &total))) {
      text = [NSString localizedStringWithFormat:@"%ld of %ld files compiled", n, total];
    } else if (self.liftTotal > 0 && self.genSeen > 0) {
      n = std::min<long>(self.genSeen, self.liftTotal), total = self.liftTotal;
      text = [NSString localizedStringWithFormat:@"%ld of %ld files translated", n, total];
    } else if (self.stepTool == kGhidraCredit) {
      text = GhidraStage(ws, self.stepStart) ?: text;
    }
    if (total > 0) {
      fraction = double(n) / double(total);
      if (n > 0 && self.fileCountAt == 0) self.fileCountAt = now, self.fileCountFirst = n;
      if (n - self.fileCountFirst >= 5 && now > self.fileCountAt)
        left = (now - self.fileCountAt) * double(total - n) / double(n - self.fileCountFirst);
    }
    self.stepBox.speed.stringValue = @"";
    self.stepBox.bar.indeterminate = NO;
    self.stepBox.bar.doubleValue = fraction;
    self.stepBox.count.stringValue = text;
    if ([self.phaseKind isEqualToString:@"patches"]) self.downgradeCount = text;
  }
  const double rest = left + PhaseLater(self.phaseKind, self.phaseKey, self.workspace);
  const double dt = self.restAt > 0 ? now - self.restAt : 0;
  self.restAt = now;
  auto settle = [dt](double shown, double fresh) {
    return shown > 0 ? std::min(shown, 0.7 * std::max(0.0, shown - dt) + 0.3 * fresh) : fresh;
  };
  self.restShown = settle(self.restShown, rest);
  self.stepRestShown = settle(self.stepRestShown, left);
  self.estimateText = TimeLeft(self.restShown);
  self.stepEstimateText = TimeLeft(self.stepRestShown);
  if (self.taskBegan > 0) {
    const double spent = now - self.taskBegan;
    self.overallShown = std::max(self.overallShown, std::min(0.99, spent / std::max(1.0, spent + self.restShown)));
    self.progress.indeterminate = NO;
    self.progress.doubleValue = self.overallShown;
  }
  self.stepBox.bar.hidden = NO;
}

- (void)showCredit {
  const BOOL downgrading = self.download || self.downgradeStep || (self.task && [self.taskKind isEqualToString:@"downgrade"]);
  const BOOL converting = self.task && [self.taskKind isEqualToString:@"convert"];
  NSArray<NSString*>* c = downgrading ? kDowngraderCredit : converting ? self.stepTool : nil;
  [self.stepBox setCredit:c[0] by:c[1] repo:c[2]];
}

- (void)showStopped {
  self.justStopped = YES;
  [self refresh];
  __weak MacAndreasLauncher* weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    weak.justStopped = NO;
    [weak refresh];
  });
}

- (void)noteProgress:(long long)done of:(long long)total {
  const double now = NSDate.timeIntervalSinceReferenceDate;
  if (done != self.countDone) self.countTime = now;
  self.countDone = done;
  if (total != self.countTotal || done < self.rateDone || self.countStartTime == 0) {
    self.countTotal = total;
    self.countStart = self.rateDone = done;
    self.countStartTime = self.rateTime = now;
    self.rate = 0;
    if (!self.phaseKey) [self.stepBox setEstimate:nil];
    return;
  }
  const double dt = now - self.rateTime;
  if (dt >= 2) {
    const double inst = (done - self.rateDone) / dt;
    self.rate = self.rate > 0 ? 0.2 * inst + 0.8 * self.rate : (done - self.countStart) / (now - self.countStartTime);
    self.rateTime = now;
    self.rateDone = done;
  }
  const BOOL enough = done - self.countStart >= 20 || now - self.countStartTime >= 60;
  if (!enough || self.rate <= 0) return;
  if (self.phaseKey) return;
  self.estimateText = TimeLeft((total - done) / self.rate);
  [self.stepBox setEstimate:self.estimateText];
}

- (void)showStep:(NSString*)head {
  NSString* text = head;
  const NSRange paren = [text rangeOfString:@" (" options:NSBackwardsSearch];
  if (paren.location != NSNotFound && [text hasSuffix:@")"]) text = [text substringToIndex:paren.location];
  self.stepBox.step.stringValue = text;
  self.stepBox.count.stringValue = @"";
  self.countStartTime = 0;
  self.stepStart = NSDate.timeIntervalSinceReferenceDate;
}

- (void)run:(NSString*)kind args:(NSArray<NSString*>*)args in:(NSString*)dir done:(void (^)(int))done {
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:args[0]];
  t.arguments = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];
  if (dir) t.currentDirectoryURL = [NSURL fileURLWithPath:dir];
  NSMutableDictionary* env = [NSProcessInfo.processInfo.environment mutableCopy];
  env[@"PATH"] = [kBrew stringByAppendingString:@":/usr/bin:/bin:/usr/sbin:/sbin"];
  env[@"HOMEBREW_NO_AUTO_UPDATE"] = @"1";
  env[@"HOMEBREW_NO_INSTALL_CLEANUP"] = @"1";
  env[@"MACANDREAS_MODS"] = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"mods"];
  env[@"MACANDREAS_THREADS"] = @(std::min(ChosenOf(kCoresKey, MacCores()), ChosenOf(kThreadsKey, MacThreads()))).stringValue;
  env[@"MACANDREAS_MEMORY_GB"] = @(ChosenOf(kMemoryGBKey, MemoryForBuildGB())).stringValue;
  env[@"MACANDREAS_VERSION"] = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
  env[@"MACANDREAS_BUILD"] = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"";
  if (!self.devWorkspace) env[@"MACANDREAS_KIT_SHA"] = self.kitHash;
  StampKey(YES);
  t.environment = env;
  NSPipe* pipe = [NSPipe pipe];
  t.standardOutput = pipe;
  t.standardError = pipe;
  self.logLineAt = NSDate.timeIntervalSinceReferenceDate;
  [self.logPartial setString:@""];
  __weak MacAndreasLauncher* weak = self;
  pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle* h) {
    NSData* data = h.availableData;
    if (!data.length) return;
    NSString* s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{ [weak appendLog:s]; });
  };
  t.terminationHandler = ^(NSTask* finished) {
    dispatch_async(dispatch_get_main_queue(), ^{
      pipe.fileHandleForReading.readabilityHandler = nil;
      MacAndreasLauncher* me = weak;
      if (!me) return;
      [me endLogLine];
      [me flushLog];
      me.task = nil;
      if (me.relayoutPending) dispatch_async(dispatch_get_main_queue(), ^{ [me relayout]; });
      me.taskKind = nil;
      const int status = finished.terminationReason == NSTaskTerminationReasonUncaughtSignal ? -1
                                                                                             : finished.terminationStatus;
      [me.taskRecord end:status];
      me.taskRecord = nil;
      me.recordBefore = nil;
      [me fillLogs];
      [me showUpdates];
      [me fillBuilds];
      [me showUsage];
      if (me.phaseKind && ![me.phaseKind isEqualToString:@"patches"]) [me endPhases:status == 0];
      done(status);
      [me refresh];
    });
  };
  NSError* e = nil;
  if (![t launchAndReturnError:&e]) {
    self.problem.stringValue = e.localizedDescription;
    [self refresh];
    return;
  }
  self.task = t;
  self.taskKind = kind;
  self.taskRecord = [MacAndreasLogRecord start:kind with:self.recordBefore];
  self.recordBefore = nil;
  [self fillLogs];
  [self showUpdates];
  [self fillBuilds];
  [self showUsage];
  self.problem.stringValue = @"";
  if ([kind isEqualToString:@"convert"] || [kind isEqualToString:@"downgrade"] || [kind isEqualToString:@"packs"]) {
    [self startPhases:kind first:@"Starting"];
  } else {
    self.progress.indeterminate = YES;
    [self.progress startAnimation:nil];
  }
  [self refresh];
}

- (void)installTools:(id)sender {
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/xcode-select"];
  t.arguments = @[ @"--install" ];
  [t launchAndReturnError:nil];
  self.toolsState.stringValue = @"Follow Apple's installer; then MacAndreas carries on (reopen it if it doesn't).";
}

- (void)installBrew:(id)sender {
  if (!self.hasHomebrew) {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://brew.sh"]];
    return;
  }
  NSMutableArray* args = [@[ [kBrew stringByAppendingPathComponent:@"brew"], @"install" ] mutableCopy];
  [args addObjectsFromArray:self.missingPackages];
  self.stepLabel.stringValue = @"Installing the build tools";
  [self run:@"tools" args:args in:nil done:^(int status) {
    if (status != 0) self.problem.stringValue = @"Homebrew couldn't install everything: Logs has its messages.";
  }];
}

- (BOOL)prepareWorkspace {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* ws = self.workspace;
  if (![fm createDirectoryAtPath:ws withIntermediateDirectories:YES attributes:nil error:nil]) {
    self.problem.stringValue = [NSString stringWithFormat:@"Couldn't make %@.", ws];
    return NO;
  }
  if (self.devWorkspace) return YES;
  if ([fm fileExistsAtPath:[ws stringByAppendingPathComponent:@".git"]]) {
    self.problem.stringValue = [NSString stringWithFormat:@"%@ is a development checkout: start MacAndreas with "
                                                          @"-DevWorkspace YES to build there.", ws];
    return NO;
  }
  if (![fm fileExistsAtPath:[self.kit stringByAppendingPathComponent:@"scripts/build.sh"]]) {
    self.problem.stringValue = @"This MacAndreas has no build kit (its Resources/project): download it again.";
    return NO;
  }
  for (NSString* item in [fm contentsOfDirectoryAtPath:self.kit error:nil]) {
    NSString* dst = [ws stringByAppendingPathComponent:item];
    [fm removeItemAtPath:dst error:nil];
    NSError* e = nil;
    if (![fm copyItemAtPath:[self.kit stringByAppendingPathComponent:item] toPath:dst error:&e]) {
      self.problem.stringValue = e.localizedDescription;
      return NO;
    }
  }
  return YES;
}

- (void)showRecompileMenu:(NSButton*)sender {
  NSMenu* m = [NSMenu new];
  NSMenuItem* full = [m addItemWithTitle:@"Full Recompile" action:@selector(fullRecompile:) keyEquivalent:@""];
  full.target = self;
  full.toolTip = @"Everything compiled again from MacAndreas's copy of your game, with your mods: hours. For when a "
                 @"build went wrong.";
  NSMenuItem* fresh = [m addItemWithTitle:@"Fresh Recompile" action:@selector(freshRecompile:) keyEquivalent:@""];
  fresh.target = self;
  fresh.toolTip = @"MacAndreas's copy of your game made again from your game folder (downgraded again if it's a "
                  @"Steam or RGL copy), then everything compiled: hours. Your folder is only read.";
  [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4) inView:sender];
}
- (void)recompileFromScratch:(BOOL)fresh {
  NSFileManager* fm = NSFileManager.defaultManager;
  for (NSString* d in @[ @"out", @"generated", @"work/asi/built.id" ])
    [fm removeItemAtPath:[self.workspace stringByAppendingPathComponent:d] error:nil];
  if (fresh)
    for (NSString* p in @[ GameCopyDir(), [GameCopyDir() stringByAppendingString:@".new"],
                           [GameCopyDir() stringByAppendingString:@"-exe"] ])
      [fm removeItemAtPath:p error:nil];
  [NSUserDefaults.standardUserDefaults removeObjectForKey:@"BuildResume"];
  [self appendLog:fresh ? @"\n== Fresh recompile: MacAndreas's copy of your game and the compiled game cleared\n"
                        : @"\n== Full recompile: the compiled and translated game cleared\n"];
  [self convert:nil];
}
- (void)fullRecompile:(id)sender {
  if (self.task || self.translateKind) return;
  NSAlert* a = [NSAlert new];
  a.messageText = @"Recompile everything from MacAndreas's copy of your game?";
  a.informativeText = @"The compiled game is cleared and built again with your mods: that takes hours. Recompile is "
                      @"enough unless a build went wrong.";
  [a addButtonWithTitle:@"Full Recompile"];
  [a addButtonWithTitle:@"Keep It"];
  [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
    if (r != NSAlertFirstButtonReturn || self.task) return;
    [self recompileFromScratch:NO];
  }];
}
- (void)freshRecompile:(id)sender {
  if (self.task || self.translateKind) return;
  NSAlert* a = [NSAlert new];
  a.messageText = @"Make MacAndreas's copy of your game again, then recompile everything?";
  a.informativeText = @"Its copy is taken again from your game folder (downgraded again if it's a Steam or RGL "
                      @"copy) and the game is compiled from scratch: that takes hours. Your game folder is only read.";
  [a addButtonWithTitle:@"Fresh Recompile"];
  [a addButtonWithTitle:@"Keep It"];
  [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
    if (r != NSAlertFirstButtonReturn || self.task) return;
    [self recompileFromScratch:YES];
  }];
}

- (void)convert:(id)sender {
  if (self.task) {
    [self confirmStop];
    return;
  }
  if (self.translateKind) return;
  if (self.modsOnly && !self.buildResume && [sender isKindOfClass:NSButton.class]) {
    [self prepareThen:nil];
    return;
  }
  [self save];
  if (self.gameProblem) {
    self.problem.stringValue = self.gameProblem;
    [self refresh];
    return;
  }
  if (![self prepareWorkspace]) {
    [self refresh];
    return;
  }
  NSString* build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"0";
  NSString* copy = self.gameCopy;
  NSMutableArray* line = [@[ @"/usr/bin/env", [@"MACANDREAS_BUILD=" stringByAppendingString:build] ] mutableCopy];
  [line addObjectsFromArray:self.packsEnv];
  [line addObjectsFromArray:@[ @"/bin/bash", @"scripts/build.sh", copy, @"--exe", [self exeForBuild:copy] ]];
  NSArray* args = [self copyingGameTo:copy then:line];
  self.stepBox.step.stringValue = @"Starting";
  self.stepBox.count.stringValue = @"";
  [self.stepBox setEstimate:nil];
  self.countStartTime = 0;
  self.buildOutcome = nil;
  self.buildFailed = NO;
  NSString* kitHash = self.devWorkspace ? nil : self.kitHash;
  [self run:@"convert" args:args in:self.workspace done:^(int status) {
    RemoveCopy(copy);
    if (status == 0) {
      if (kitHash) [kitHash writeToFile:self.stampPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
      [self buildSucceeded];
    } else {
      self.buildOutcome = status < 0 ? nil : @"Compiling stopped with an error: Logs has what went wrong.";
      self.buildFailed = status >= 0;
      if (status < 0) [self showStopped];
      if (status >= 0) {
        self.footFailed = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
          self.footFailed = NO;
          [self showFoot];
        });
      }
    }
  }];
}

- (void)buildSucceeded {
  [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ModsNeedBuild"];
  [NSUserDefaults.standardUserDefaults removeObjectForKey:@"UseBuild"];
  self.finishing = YES;
  self.stepBox.step.stringValue = @"Compiled";
  self.stepBox.count.stringValue = @"";
  [self.stepBox setEstimate:nil];
  [self.stepBox.bar finish];
  [self.progress finish];
  [self refresh];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 900 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    self.finishing = NO;
      [self checkGameThen:^{
        if (!self.gameKnown) {
          [self selectTab:kBuildTab];
          self.buildOutcome = @"Compiled, but MacAndreas doesn't find the game it made in Applications: Logs "
                              @"has what happened.";
          self.buildFailed = YES;
          [self refresh];
          return;
        }
        if (self.tabBar.selectedSegment == kBuildTab) [self selectTab:kGeneralTab];
        self.buildOutcome = nil;
        [self refresh];
        [self translateGameIfSwitched];
      }];
  });
}

- (NSString*)gameCopy {
  return GameCopyDir();
}

- (NSArray*)copyingGameTo:(NSString*)copy then:(NSArray*)command {
  NSString* source = self.gameDir;
  const BOOL downgrade = self.willDowngrade && !ReadyCopy(source);
  self.cloneFrom = source, self.cloneTo = [copy stringByAppendingString:@".new"];
  NSMutableArray* a = [@[
    @"/bin/bash", @"-c", kMakeCopy, @"make-copy", copy, source, CopyMark(source), downgrade ? PatchesDir() : @"",
    kExeSHA256
  ] mutableCopy];
  NSString* common10 = nil;
  NSString* exe = [self exeForBuild:copy normaliseFrom:&common10];
  if (common10)
    [a addObjectsFromArray:@[ @"/bin/bash", @"-c", kNormaliseExe, @"normalise", common10, exe ]];
  [a addObjectsFromArray:command];
  return a;
}

- (void)confirmStop {
  if (!self.task || self.window.attachedSheet) return;
  const BOOL downgrade = [self.taskKind isEqualToString:@"downgrade"];
  const BOOL mods = [self.taskKind isEqualToString:@"packs"];
  [MacAndreasAsk ask:self.window
               title:downgrade ? @"Are you sure you want to *cancel* the downgrade?"
                     : mods    ? @"Are you sure you want to *cancel* installing your mods?"
                               : @"Are you sure you want to *cancel* the build?"
                text:downgrade ? @"Downgrading again starts over; your game folder isn't changed."
                     : mods    ? @"Your game stays as it was; your mods' switches go in at the next install."
                               : @"Compiling again carries on from what's done."
                left:@"No"
          leftSymbol:nil
            leftFill:StopRed()
               right:@"Yes"
         rightSymbol:nil
           rightFill:CompileGreenColor()
           safeRight:NO
                done:^(BOOL yes) {
                  if (yes && self.task)
                    [self stopTaskBy:downgrade ? @"Cancel Downgrade" : mods ? @"Cancel Install" : @"Cancel Build"];
                }];
}

- (void)stopTaskBy:(NSString*)why {
  if ([self.taskKind isEqualToString:@"convert"] && self.phaseKey && self.taskBegan > 0) {
    [NSUserDefaults.standardUserDefaults setObject:@{
      @"signature" : self.buildSignature,
      @"spent" : @(NSDate.timeIntervalSinceReferenceDate - self.taskBegan),
      @"overall" : @(self.overallShown),
      @"step" : self.phaseKey,
    } forKey:@"BuildResume"];
    self.cancelledBuild = YES;
  }
  NSDateFormatter* f = [NSDateFormatter new];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.dateFormat = @"HH:mm:ss";
  [self appendLog:[NSString stringWithFormat:@"\n== Cancelled by you (%@ pressed at %@)\n", why,
                                             [f stringFromDate:NSDate.date]]];
  [self stopTask];
}

void StopTree(pid_t top) {
  std::vector<pid_t> all;
  std::vector<pid_t> todo{top};
  while (!todo.empty()) {
    pid_t p = todo.back();
    todo.pop_back();
    all.push_back(p);
    NSTask* pg = [NSTask new];
    pg.executableURL = [NSURL fileURLWithPath:@"/usr/bin/pgrep"];
    pg.arguments = @[ @"-P", [NSString stringWithFormat:@"%d", p] ];
    NSPipe* o = [NSPipe pipe];
    pg.standardOutput = o;
    [pg launchAndReturnError:nil];
    [pg waitUntilExit];
    NSString* out = [[NSString alloc] initWithData:o.fileHandleForReading.readDataToEndOfFile
                                          encoding:NSUTF8StringEncoding];
    for (NSString* l in [out componentsSeparatedByString:@"\n"])
      if (l.intValue > 0) todo.push_back(l.intValue);
  }
  for (auto it = all.rbegin(); it != all.rend(); ++it) kill(*it, SIGTERM);
}
- (void)stopTask {
  StopTree(self.task.processIdentifier);
}

- (void)save {
  if (!self.tabs) return;
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  [d setBool:self.display.indexOfSelectedItem == 1 forKey:kWindowKey];
  [d setBool:self.cloud.state != NSControlStateValueOn forKey:kCloudKey];
  for (MacAndreasToggle* b in self.extraBoxes)
    ForEachExtra([&](const Extra& x) {
      if (x.key && !x.missing && !b.needsDownload && [b.identifier isEqualToString:x.key]) {
        const BOOL on = b.state == NSControlStateValueOn;
        [d setBool:x.optional ? on : !on forKey:x.key];
      }
    });
  for (NSView* v in [self settingControls]) {
    if ([v isKindOfClass:NSPopUpButton.class])
      [d setInteger:((NSPopUpButton*)v).indexOfSelectedItem forKey:v.identifier];
    else if ([v isKindOfClass:NSSlider.class])
      [d setDouble:((NSSlider*)v).doubleValue forKey:v.identifier];
  }
  [self writeSkyGfxIni];
  [self writeRainFxIni];
  [self writeNightSkyIni];
  [d setInteger:self.aspect.indexOfSelectedItem forKey:kAspectKey];
  if (self.msaa) [d setInteger:self.msaa.indexOfSelectedItem + 1 forKey:kMsaaKey];
  if (self.renderScale) [d setInteger:self.renderScale.indexOfSelectedItem + 1 forKey:kRenderScaleKey];
  if (self.language) [d setInteger:self.language.indexOfSelectedItem forKey:kLanguageKey];
  [d setInteger:self.npu.indexOfSelectedItem + 1 forKey:@"NeuralEngineMode"];
  [d setInteger:self.npuToggle.state == NSControlStateValueOn ? self.npu.indexOfSelectedItem + 1 : 0 forKey:kNpuKey];
  [self streamChanged:self.streamField];
  [self writePlaySettings];
}

NSScrollView* TaskLogView(CGFloat width) {
  MacAndreasLogScroll* scroll = [MacAndreasLogScroll new];
  scroll.hasVerticalScroller = YES;
  scroll.scrollerStyle = NSScrollerStyleLegacy;
  scroll.borderType = NSLineBorder;
  NSTextView* log = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, width, 140)];
  log.minSize = NSZeroSize;
  log.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
  log.verticallyResizable = YES;
  log.autoresizingMask = NSViewWidthSizable;
  log.editable = NO;
  log.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
  scroll.documentView = log;
  FluidC(scroll, width).active = YES;
  [scroll.heightAnchor constraintEqualToConstant:140].active = YES;
  scroll.hidden = YES;
  return scroll;
}
void AddToTaskLog(NSScrollView* scroll, NSString* text) {
  NSTextView* log = scroll.documentView;
  NSTextStorage* ts = log.textStorage;
  const BOOL atEnd = NSMaxY(scroll.contentView.bounds) >= NSHeight(log.frame) - 6;
  [ts appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:LogAttributes()]];
  if (ts.length > 300000) [ts deleteCharactersInRange:NSMakeRange(0, ts.length - 200000)];
  if (atEnd) [log scrollRangeToVisible:NSMakeRange(ts.length, 0)];
}

- (void)addUpscaleTo:(NSStackView*)card width:(CGFloat)width {
  self.upscaleStatus = Note(@"", width - 280);
  self.upscaleStatus.maximumNumberOfLines = 1;
  self.upscaleStatus.lineBreakMode = NSLineBreakByTruncatingTail;
  self.upscaleButton = [MacAndreasButton buttonWithTitle:@"Upscale Now" symbol:@"sparkles" large:NO target:self
                                                  action:@selector(upscale:)];
  self.upscaleButton.fill = ButtonBlueColor();
  [self needingGame:self.upscaleButton];
  self.upscaleLogsButton = [self logsButton:@selector(toggleUpscaleLog:)];
  NSView* gap = [NSView new];
  [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* line = [NSStackView stackViewWithViews:@[ self.upscaleLogsButton, self.upscaleStatus, gap, self.upscaleButton ]];
  line.alignment = NSLayoutAttributeCenterY;
  line.spacing = 12;
  FluidC(line, width).active = YES;
  self.upscaleBar = [MacAndreasProgress new];
  FluidC(self.upscaleBar, width).active = YES;
  [self.upscaleBar.heightAnchor constraintEqualToConstant:6].active = YES;
  self.upscaleBar.hidden = YES;
  self.upscaleLogScroll = TaskLogView(width);
  self.upscaleLog = self.upscaleLogScroll.documentView;
  if ([card.identifier isEqualToString:@"boxed"]) card = [self modBoxIn:card width:width + 36];
  for (NSView* v in @[ line, self.upscaleBar, self.upscaleLogScroll ]) [card addArrangedSubview:v];
  [card setCustomSpacing:8 afterView:line];
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  self.upscaleApplied = [d stringForKey:@"UpscaleApplied"];
  NSDate* at = [d objectForKey:@"UpscaledAt"];
  self.upscaleStatus.stringValue = [at isKindOfClass:NSDate.class]
                                       ? [NSString stringWithFormat:@"Upscaled %@.", DateTimeText(at)]
                                       : @"Upscaled when you turn Artwork or World on, or with Upscale Now.";
}
- (void)toggleUpscaleLog:(id)sender {
  self.upscaleLogScroll.hidden = !self.upscaleLogScroll.hidden;
  self.upscaleLogsButton.symbolName = self.upscaleLogScroll.hidden ? @"chevron.right" : @"chevron.down";
}
- (NSString*)upscaleChoice {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  return [NSString stringWithFormat:@"%d,%d", ![d boolForKey:@"NoHDArtwork"], [d boolForKey:@"HDWorld"]];
}
- (void)upscale:(id)sender {
  if (self.upscaleTask || self.task || self.translateKind) return;
  NSString* game = self.gameDir;
  if (!game.length) {
    self.upscaleStatus.stringValue = @"Choose your game first (Build tab).";
    return;
  }
  if (![self prepareWorkspace]) return;
  NSString* choice = self.upscaleChoice;
  NSArray* parts = [choice componentsSeparatedByString:@","];
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
  NSMutableArray* args = [@[ @"scripts/upscale.sh", game ] mutableCopy];
  if ([NSFileManager.defaultManager fileExistsAtPath:self.gameApp]) [args addObject:self.gameApp];
  t.arguments = args;
  t.currentDirectoryURL = [NSURL fileURLWithPath:self.workspace];
  NSMutableDictionary* env = [NSProcessInfo.processInfo.environment mutableCopy];
  env[@"PATH"] = [kBrew stringByAppendingString:@":/usr/bin:/bin:/usr/sbin:/sbin"];
  env[@"MACANDREAS_HD_ART"] = parts[0];
  env[@"MACANDREAS_HD_WORLD"] = parts[1];
  t.environment = env;
  NSPipe* pipe = [NSPipe pipe];
  t.standardOutput = pipe;
  t.standardError = pipe;
  __weak MacAndreasLauncher* weak = self;
  pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle* h) {
    NSData* data = h.availableData;
    if (!data.length) return;
    NSString* text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{ [weak upscaleSaid:text]; });
  };
  t.terminationHandler = ^(NSTask* done) {
    dispatch_async(dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      pipe.fileHandleForReading.readabilityHandler = nil;
      me.upscaleTask = nil;
      [me.upscaleRecord end:done.terminationReason == NSTaskTerminationReasonUncaughtSignal ? -1 : done.terminationStatus];
      me.upscaleRecord = nil;
      [me fillLogs];
      [me.upscaleButton setBusy:NO];
      me.upscaleButton.title = @"Upscale Now";
      me.upscaleBar.hidden = YES;
      if (done.terminationStatus == 0) {
        [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:@"UpscaledAt"];
        [NSUserDefaults.standardUserDefaults setObject:choice forKey:@"UpscaleApplied"];
        me.upscaleApplied = choice;
        me.upscaleStatus.stringValue = [NSString stringWithFormat:@"Upscaled %@.", DateTimeText(NSDate.date)];
      } else {
        me.upscaleStatus.stringValue = @"Upscaling stopped with an error: Logs has what went wrong.";
        me.upscaleLogScroll.hidden = NO;
      }
      [me refresh];
    });
  };
  [self.upscaleLog.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:@""]];
  if (![t launchAndReturnError:nil]) return;
  self.upscaleTask = t;
  self.upscaleRecord = [MacAndreasLogRecord start:@"upscale" with:nil];
  [self fillLogs];
  [self.upscaleButton setBusy:YES];
  self.upscaleButton.title = @"Upscaling";
  self.upscaleBar.hidden = NO;
  self.upscaleBar.indeterminate = YES;
  self.upscaleStatus.stringValue = @"Upscaling your game's textures";
  [self refresh];
}
- (void)upscaleSaid:(NSString*)text {
  [self.upscaleRecord write:text];
  AddToTaskLog(self.upscaleLogScroll, text);
  for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
    int n = 0, total = 0;
    if (std::sscanf(line.UTF8String, "[%d/%d]", &n, &total) == 2 && total > 0) {
      self.upscaleBar.indeterminate = NO;
      self.upscaleBar.doubleValue = double(n) / total;
      const NSRange on = [line rangeOfString:@"files made HD: "];
      NSString* file = on.location != NSNotFound ? [line substringFromIndex:NSMaxRange(on)] : @"";
      self.upscaleStatus.stringValue = [NSString localizedStringWithFormat:@"%d of %d files made HD%@", n, total,
                                                                          file.length ? [@" · " stringByAppendingString:file] : @""];
    } else if ([line hasPrefix:@"HD World Textures"]) {
      self.upscaleStatus.stringValue = @"Upscaling the city's textures (about 45 minutes the first time)";
    }
  }
}
- (void)upscaleIfSwitched {
  [self save];
  if (!self.upscaleButton || [self.upscaleChoice isEqualToString:self.upscaleApplied ?: @""]) return;
  if (!self.isBuilt || self.task || self.upscaleTask || self.translateKind || self.gameRunning) return;
  __weak MacAndreasLauncher* weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    MacAndreasLauncher* me = weak;
    if (![me.upscaleChoice isEqualToString:me.upscaleApplied ?: @""]) [me upscale:nil];
  });
}

- (void)addTranslationsTo:(NSStackView*)card width:(CGFloat)width {
  if (!self.translateOutcomes) self.translateOutcomes = [NSMutableDictionary new];
  self.translateWidth = width;
  [self addExtra:kTranslation[0] to:card width:width];
  self.gameLanguageButton = [[MacAndreasSearchPopUp alloc] initWithFrame:NSZeroRect pullsDown:NO];
  NSArray* own = @[ @"en", @"fr", @"de", @"it", @"es" ];
  for (NSString* code in own) {
    [self.gameLanguageButton addItemWithTitle:ListName(code)];
    self.gameLanguageButton.lastItem.representedObject = code;
  }
  [self.gameLanguageButton.menu addItem:NSMenuItem.separatorItem];
  for (NSDictionary* l in TranslatableLanguages()) {
    if ([own containsObject:l[@"code"]]) continue;
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:ListName(l[@"code"]) action:nil keyEquivalent:@""];
    item.representedObject = l[@"code"];
    [self.gameLanguageButton.menu addItem:item];
  }
  self.gameLanguageButton.target = self;
  self.gameLanguageButton.action = @selector(gameLanguagePopped:);
  [self.gameLanguageButton.widthAnchor constraintEqualToConstant:kPopupWidth + 50].active = YES;
  self.translateButton = [MacAndreasButton buttonWithTitle:@"Translate" symbol:@"translate" large:NO target:self
                                                    action:@selector(translate:)];
  self.translateButton.fill = ButtonBlueColor();
  [self needingGame:self.translateButton];
  NSStackView* control = [NSStackView stackViewWithViews:@[ self.gameLanguageButton, self.translateButton ]];
  control.spacing = 10;
  control.alignment = NSLayoutAttributeCenterY;
  [self addRow:@"Game Language" credit:nil about:nil control:control indent:22 to:card width:width];
  NSStackView* box = [card.identifier isEqualToString:@"boxed"] ? self.lastBoxRows : card;
  self.translateStatus = Note(@"", width - kPopupWidth - 200);
  self.translateStatus.maximumNumberOfLines = 2;
  [self.lastBelow addArrangedSubview:self.translateStatus];
  self.lastBelow.hidden = NO;
  self.translateLogsButton = [self logsButton:@selector(toggleTranslateLog:)];
  self.translateBar = [MacAndreasProgress new];
  FluidC(self.translateBar, width).active = YES;
  [self.translateBar.heightAnchor constraintEqualToConstant:6].active = YES;
  self.translateBar.hidden = YES;
  self.translateLogScroll = TaskLogView(width);
  self.translateLog = self.translateLogScroll.documentView;
  self.translateLogScroll.hidden = YES;
  self.gameLanguagesList = [self list];
  for (NSView* v in @[ self.translateBar, self.gameLanguagesList ]) [box addArrangedSubview:v];
  [box setCustomSpacing:14 afterView:self.translateBar];
  [self fillGameLanguages];
  [self showTranslation];
}
- (void)toggleTranslateLog:(id)sender {
  self.translateLogScroll.hidden = !self.translateLogScroll.hidden;
  self.translateLogsButton.symbolName = self.translateLogScroll.hidden ? @"chevron.right" : @"chevron.down";
}
- (MacAndreasButton*)logsButton:(SEL)action {
  MacAndreasButton* b = [MacAndreasButton buttonWithTitle:@"Logs" symbol:@"chevron.right" large:NO target:self
                                                   action:action];
  b.refusesFirstResponder = YES;
  [(NSButtonCell*)b.cell setHighlightsBy:NSNoCellMask];
  [b.widthAnchor constraintEqualToConstant:76].active = YES;
  return b;
}
- (void)gameLanguagePopped:(NSPopUpButton*)sender {
  NSString* code = sender.selectedItem.representedObject;
  if ([code isKindOfClass:NSString.class] && ![code isEqualToString:GameLanguageChosen()]) [self gameLanguageChosen:code];
}
- (NSString*)gameLanguageState {
  NSString* code = GameLanguageChosen();
  if (!ExtraOn(NSUserDefaults.standardUserDefaults, kTranslation[0])) return @"Off: the game's own text.";
  if (GameLanguageReady(code)) {
    NSDate* when = [NSFileManager.defaultManager attributesOfItemAtPath:GameLanguageFile(code) error:nil].fileModificationDate;
    return [NSString stringWithFormat:@"In the game: translated %@.", DateTimeText(when ?: NSDate.date)];
  }
  if ([code isEqualToString:@"en"]) return @"The game's own text.";
  if (GameOwnLanguage(code)) return @"The game's own: choose it in the game's Options.";
  return @"Not translated yet.";
}
- (void)showTranslation {
  if (!self.translateButton) return;
  NSString* code = GameLanguageChosen();
  const BOOL on = ExtraOn(NSUserDefaults.standardUserDefaults, kTranslation[0]);
  NSString* waiting = @"Queued: translating starts when the task running ends.";
  const BOOL inGame = on ? GameLanguageReady(code) || GameOwnLanguage(code) : [code isEqualToString:@"en"];
  for (NSMenuItem* item in self.gameLanguageButton.itemArray) {
    NSString* c = item.representedObject;
    if (![c isKindOfClass:NSString.class]) continue;
    NSString* title = [c isEqual:code] && inGame ? [NSString stringWithFormat:@"%@ (Current)", ListName(c)] : ListName(c);
    if (![item.title isEqualToString:title]) item.title = title;
    if ([c isEqual:code]) [self.gameLanguageButton selectItem:item];
  }
  const BOOL gameRuns = [self.translateKind isEqualToString:@"game"];
  const BOOL gameWaits = [self.translateQueued.firstObject isEqualToString:@"game"];
  if (!gameRuns) self.translateStatus.stringValue = gameWaits ? waiting : self.translateOutcomes[@"game"] ?: self.gameLanguageState;
  self.translateBar.hidden = !gameRuns;
  MacAndreasButton* b = self.translateButton;
  const BOOL stop = gameRuns || gameWaits;
  b.hidden = !stop && !(on && !GameOwnLanguage(code) && !GameLanguageReady(code));
  b.title = stop ? @"Cancel" : @"Translate";
  b.symbolName = stop ? @"stop.fill" : @"translate";
  b.fill = stop ? StopRed() : ButtonBlueColor();
  b.enabled = stop || self.isBuilt;
  const BOOL appRuns = [self.translateKind isEqualToString:@"app"];
  const BOOL appWaits = [self.translateQueued.firstObject isEqualToString:@"app"];
  if (!appRuns) self.appLanguageStatus.stringValue = appWaits ? waiting : self.translateOutcomes[@"app"] ?: @"";
  self.appLanguageLine.hidden = !appRuns && !self.appLanguageStatus.stringValue.length;
  self.appLanguageBar.hidden = !appRuns;
  self.appLanguageCancel.hidden = !appRuns && !appWaits;
}
- (void)chooseGameLanguage:(id)sender {
  __weak MacAndreasLauncher* weak = self;
  [MacAndreasLanguagePicker pick:self.window
                           title:@"The Game's Language"
                            text:@"Those not in the game yet are translated on your Mac. English, French, German, Italian "
                                 @"and Spanish are the game's own."
                          chosen:GameLanguageChosen()
                          status:^NSString*(NSString* code, BOOL* ready) {
                            if (GameLanguageReady(code)) {
                              *ready = YES;
                              return @"In the game";
                            }
                            return GameOwnLanguage(code) ? @"The game's own" : nil;
                          }
                            done:^(NSString* code) {
                              if (code) [weak gameLanguageChosen:code];
                            }];
}
- (void)gameLanguageChosen:(NSString*)code {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  [d setObject:code forKey:kGameLanguageKey];
  const NSUInteger i = [kLanguageCodes indexOfObject:code];
  [d setInteger:i == NSNotFound ? 0 : NSInteger(i) forKey:kLanguageKey];
  [self.translateOutcomes removeObjectForKey:@"game"];
  if ([self.translateQueued.firstObject isEqualToString:@"game"]) self.translateQueued = nil;
  [self writePlaySettings];
  [self fillGameLanguages];
  [self refresh];
}
- (void)translationsSwitched {
  [self save];
  [self fillGameLanguages];
  [self showTranslation];
}
- (void)translate:(id)sender {
  NSString* kind = sender == self.appLanguageCancel ? @"app" : @"game";
  if ([self.translateKind isEqualToString:kind]) {
    [self confirmStopTranslation];
    return;
  }
  if ([self.translateQueued.firstObject isEqualToString:kind]) {
    self.translateQueued = nil;
    [self showTranslation];
    return;
  }
  if (![kind isEqualToString:@"game"]) return;
  [NSUserDefaults.standardUserDefaults removeObjectForKey:@"GameLanguageDeclined"];
  [self startTranslation:kind code:GameLanguageChosen()];
}
- (void)translateGameIfSwitched {
  NSString* code = GameLanguageChosen();
  if (!self.translateButton || !ExtraOn(NSUserDefaults.standardUserDefaults, kTranslation[0])) return;
  if (GameOwnLanguage(code) || GameLanguageReady(code) || self.translateKind) return;
  if ([[NSUserDefaults.standardUserDefaults stringForKey:@"GameLanguageDeclined"] isEqualToString:code]) return;
  [self startTranslation:@"game" code:code];
}
- (void)startTranslation:(NSString*)kind code:(NSString*)code {
  [self.translateOutcomes removeObjectForKey:kind];
  if (self.translateKind || self.task || self.upscaleTask) {
    self.translateQueued = @[ kind, code ];
    [self showTranslation];
    return;
  }
  if ([kind isEqualToString:@"game"] && !self.gameDir.length) {
    self.translateOutcomes[kind] = @"Choose your game first (Build tab).";
    [self showTranslation];
    return;
  }
  if (![self prepareWorkspace]) {
    [self refresh];
    return;
  }
  self.translateQueued = nil;
  self.translateKind = kind;
  self.translateCode = code;
  self.translateFetched = [NSMutableSet new];
  self.translateStopped = NO;
  self.translateRecord = [MacAndreasLogRecord start:kind with:nil];
  [self fillLogs];
  if ([kind isEqualToString:@"game"]) [self.translateLog.textStorage setAttributedString:[NSAttributedString new]];
  [self translateScript];
  [self refresh];
}
- (NSTextField*)translateLine {
  return [self.translateKind isEqualToString:@"app"] ? self.appLanguageStatus : self.translateStatus;
}
- (MacAndreasProgress*)translateProgress {
  return [self.translateKind isEqualToString:@"app"] ? self.appLanguageBar : self.translateBar;
}
- (void)translateScript {
  const BOOL game = [self.translateKind isEqualToString:@"game"];
  NSString* name = LanguageName(self.translateCode);
  self.translateLine.stringValue = game ? [NSString stringWithFormat:@"Translating the game into %@", name]
                                        : [NSString stringWithFormat:@"Translating MacAndreas into %@", name];
  self.translateProgress.doubleValue = 0;
  self.translateProgress.indeterminate = YES;
  NSMutableArray* args = [@[ @"/bin/bash", game ? @"scripts/game-language.sh" : @"scripts/app-language.sh",
                             self.translateCode ] mutableCopy];
  if (game) [args addObject:self.gameDir];
  __weak MacAndreasLauncher* weak = self;
  [self runTranslation:args then:^(int status) {
    MacAndreasLauncher* me = weak;
    NSString* needs = me.translateNeeds;
    if (status == 2 && needs.length && ![me.translateFetched containsObject:needs]) {
      [me askTranslateDownload:needs];
      return;
    }
    [me endTranslation:status outcome:nil];
  }];
}
- (void)askTranslateDownload:(NSString*)needs {
  if (!self.translateKind) return;
  if (!self.window || self.window.attachedSheet) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      [self askTranslateDownload:needs];
    });
    return;
  }
  const BOOL apple = [needs isEqualToString:@"apple-download"];
  if (!apple && ![needs isEqualToString:@"madlad-setup"]) {
    [self endTranslation:2 outcome:nil];
    return;
  }
  const BOOL game = [self.translateKind isEqualToString:@"game"];
  NSString* name = LanguageName(self.translateCode);
  NSString* title = apple ? [NSString stringWithFormat:@"Download Apple's language pack for %@?", name]
                          : [NSString stringWithFormat:@"Download MADLAD-400 to translate into %@?", name];
  NSString* text =
      apple ? (game ? @"About 1.3 GB the first time, less for later languages; then translating the whole game takes "
                      @"about 5 minutes. macOS shows its own window to download it."
                    : @"About 1.3 GB the first time, less for later languages; then translating MacAndreas takes a few "
                      @"minutes. macOS shows its own window to download it.")
            : (game ? @"Google's translation model, run on your Mac: about 2.3 GB, downloaded once for all its languages. "
                      @"Translating the whole game then takes 20 to 80 minutes on a Mac with 8 GB of memory."
                    : @"Google's translation model, run on your Mac: about 2.3 GB, downloaded once for all its languages. "
                      @"Translating MacAndreas then takes several minutes.");
  [MacAndreasAsk ask:self.window
               title:title
                text:text
                left:@"Not Now"
          leftSymbol:nil
               right:@"Download"
         rightSymbol:@"arrow.down.circle"
                done:^(BOOL yes) {
                  if (!self.translateKind) return;
                  if (!yes || self.translateStopped) {
                    if (game) [NSUserDefaults.standardUserDefaults setObject:self.translateCode forKey:@"GameLanguageDeclined"];
                    [self endTranslation:-1 outcome:@"Not translated: it needs that download first."];
                    return;
                  }
                  [self.translateFetched addObject:needs];
                  [self translateDownload:apple];
                }];
}
- (void)translateDownload:(BOOL)apple {
  self.translateLine.stringValue = apple ? @"Waiting for macOS to download the language pack"
                                         : @"Downloading MADLAD-400 (about 2.3 GB)";
  self.translateProgress.doubleValue = 0;
  self.translateProgress.indeterminate = YES;
  NSArray* args = apple ? @[ [self.workspace stringByAppendingPathComponent:@"tools/translate/translate"], @"--download",
                             @"--to", self.translateCode ]
                        : @[ @"/bin/sh", @"tools/madlad/madlad", @"--setup" ];
  __weak MacAndreasLauncher* weak = self;
  [self runTranslation:args then:^(int status) {
    MacAndreasLauncher* me = weak;
    if (status == 0) {
      [me translateScript];
      return;
    }
    [me endTranslation:status outcome:status > 0 && status != 3 ? @"The download didn't finish: Logs has what happened." : nil];
  }];
}
- (void)runTranslation:(NSArray<NSString*>*)args then:(void (^)(int status))then {
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:args[0]];
  t.arguments = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];
  t.currentDirectoryURL = [NSURL fileURLWithPath:self.workspace];
  NSMutableDictionary* env = [NSProcessInfo.processInfo.environment mutableCopy];
  env[@"PATH"] = [kBrew stringByAppendingString:@":/usr/bin:/bin:/usr/sbin:/sbin"];
  NSString* translator = [NSUserDefaults.standardUserDefaults stringForKey:@"Translator"];
  env[@"MACANDREAS_TRANSLATOR"] = translator.length ? translator : @"auto";
  [env removeObjectForKey:@"HF_TOKEN"];
  if ([args containsObject:@"--setup"])
    if (NSString* token = HFToken()) env[@"HF_TOKEN"] = token;
  t.environment = env;
  NSPipe* pipe = [NSPipe pipe];
  t.standardOutput = pipe;
  t.standardError = pipe;
  self.translateNeeds = self.translateLast = nil;
  self.translateHeld = @"";
  self.translateCountAt = 0;
  __weak MacAndreasLauncher* weak = self;
  pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle* h) {
    NSData* data = h.availableData;
    if (!data.length) return;
    NSString* text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{ [weak translateSaid:text]; });
  };
  t.terminationHandler = ^(NSTask* done) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      pipe.fileHandleForReading.readabilityHandler = nil;
      if (!me) return;
      [me translateRead:@"\n"];
      me.translateTask = nil;
      then(done.terminationReason == NSTaskTerminationReasonUncaughtSignal || me.translateStopped ? -1
                                                                                                 : done.terminationStatus);
    });
  };
  [self.translateRecord write:[NSString stringWithFormat:@"\n== %@\n", [args componentsJoinedByString:@" "]]];
  NSError* e = nil;
  if (![t launchAndReturnError:&e]) {
    pipe.fileHandleForReading.readabilityHandler = nil;
    self.translateLast = e.localizedDescription;
    [self.translateRecord write:[self.translateLast stringByAppendingString:@"\n"]];
    dispatch_async(dispatch_get_main_queue(), ^{ then(1); });
    return;
  }
  self.translateTask = t;
}
- (void)translateSaid:(NSString*)text {
  if (!self.translateKind) return;
  [self.translateRecord write:text];
  if ([self.translateKind isEqualToString:@"game"]) AddToTaskLog(self.translateLogScroll, text);
  [self translateRead:text];
}
- (void)translateRead:(NSString*)text {
  NSArray<NSString*>* lines = [[self.translateHeld ?: @"" stringByAppendingString:text]
      componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
  self.translateHeld = lines.lastObject;
  NSTextField* said = self.translateLine;
  MacAndreasProgress* bar = self.translateProgress;
  for (NSUInteger i = 0; i + 1 < lines.count; i++) {
    NSString* line = [lines[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!line.length) continue;
    self.translateLast = line;
    long n = 0, total = 0;
    const NSRange counted = [line rangeOfString:@"translated "], fetched = [line rangeOfString:@"downloaded "];
    if ([line hasPrefix:@"needs: "]) {
      self.translateNeeds = [[line substringFromIndex:7] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    } else if (counted.location != NSNotFound &&
               std::sscanf([line substringFromIndex:counted.location].UTF8String, "translated %ld of %ld", &n, &total) == 2 &&
               total > 0) {
      bar.indeterminate = NO;
      bar.doubleValue = double(n) / total;
      NSString* count = [NSString localizedStringWithFormat:@"%ld of %ld texts translated", n, total];
      const double now = NSDate.timeIntervalSinceReferenceDate;
      if (!self.translateCountAt || n < self.translateCountFrom) {
        self.translateCountAt = now;
        self.translateCountFrom = n;
      } else if (now - self.translateCountAt > 10 && n > self.translateCountFrom) {
        const double left = (now - self.translateCountAt) / (n - self.translateCountFrom) * (total - n);
        count = [NSString stringWithFormat:@"%@ · %@", count, TimeLeft(left)];
      }
      said.stringValue = count;
    } else if (fetched.location != NSNotFound &&
               std::sscanf([line substringFromIndex:fetched.location].UTF8String, "downloaded %ld of %ld", &n, &total) == 2 &&
               total > 0) {
      bar.indeterminate = NO;
      bar.doubleValue = double(n) / total;
      said.stringValue = [NSString localizedStringWithFormat:@"Downloading MADLAD-400: %ld of %ld MB", n, total];
    } else if ([line hasPrefix:@"== "]) {
      said.stringValue = [line substringFromIndex:3];
    }
  }
}
- (void)confirmStopTranslation {
  if (!self.translateKind || self.window.attachedSheet) return;
  [MacAndreasAsk ask:self.window
               title:@"Are you sure you want to *cancel* translating?"
                text:@"You can translate it again later."
                left:@"No"
          leftSymbol:nil
            leftFill:StopRed()
               right:@"Yes"
         rightSymbol:nil
           rightFill:CompileGreenColor()
           safeRight:NO
                done:^(BOOL yes) {
                  if (yes) [self stopTranslation];
                }];
}
- (void)stopTranslation {
  if (!self.translateKind) return;
  self.translateStopped = YES;
  [self.translateRecord write:[NSString stringWithFormat:@"\n== Cancelled by you (Cancel pressed at %@)\n", LogClock(NSDate.date)]];
  if (self.translateTask) StopTree(self.translateTask.processIdentifier);
  else [self endTranslation:-1 outcome:nil];
}
- (void)endTranslation:(int)status outcome:(NSString*)outcome {
  NSString* kind = self.translateKind, *code = self.translateCode;
  if (!kind) return;
  const BOOL game = [kind isEqualToString:@"game"];
  [self.translateRecord end:status];
  self.translateRecord = nil;
  self.translateKind = self.translateCode = nil;
  self.translateTask = nil;
  if (status == 0 && !game)
    outcome = [NSString stringWithFormat:@"Translated into %@: MacAndreas shows it when it opens again.", LanguageName(code)];
  else if (status == 0 && self.gameRunning)
    outcome = [NSString stringWithFormat:@"Translated into %@: in the game the next time you play.", LanguageName(code)];
  else if (status != 0 && !outcome)
    outcome = status < 0    ? @"Translating cancelled."
              : status == 3 ? [NSString stringWithFormat:@"%@ can't be translated on this Mac.", LanguageName(code)]
              : status == 2 ? @"Its translator isn't ready: Logs has what happened."
              : self.translateLast.length ? [NSString stringWithFormat:@"Couldn't translate: %@", self.translateLast]
                                          : @"Translating stopped with an error: Logs has what went wrong.";
  if (outcome) self.translateOutcomes[kind] = outcome;
  else [self.translateOutcomes removeObjectForKey:kind];
  if (game && status > 0) self.translateLogScroll.hidden = NO;
  [self fillLogs];
  if (game) {
    [self writePlaySettings];
    [self fillGameLanguages];
  } else if (status == 0) {
    [NSUserDefaults.standardUserDefaults setObject:AppLanguageCode(code) forKey:kAppLanguageKey];
    [self showAppLanguage];
    [self offerReopen];
  }
  [self refresh];
}
- (void)translateWhenFree {
  NSArray* q = self.translateQueued;
  if (!q || self.translateKind || self.task || self.upscaleTask) return;
  self.translateQueued = nil;
  [self startTranslation:q[0] code:q[1]];
}
- (void)fillGameLanguages {
  NSStackView* list = self.gameLanguagesList;
  if (!list) return;
  for (NSView* v in [list.arrangedSubviews copy]) [v removeFromSuperview];
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* inGame = ExtraOn(NSUserDefaults.standardUserDefaults, kTranslation[0]) ? GameLanguageChosen() : nil;
  for (NSString* f in [[fm contentsOfDirectoryAtPath:GameLanguagesDir() error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
    if (![f hasSuffix:@".json"] || [f hasPrefix:@"_"] || [f hasPrefix:@"."]) continue;
    NSString* code = f.stringByDeletingPathExtension;
    NSDate* when = [fm attributesOfItemAtPath:GameLanguageFile(code) error:nil].fileModificationDate ?: NSDate.date;
    MacAndreasButton* remove = [MacAndreasButton buttonWithTitle:@"Remove" symbol:@"trash" large:NO target:self
                                                          action:@selector(removeGameLanguage:)];
    remove.fill = StopRed();
    remove.identifier = code;
    [self addRow:ListName(code) credit:nil
           about:[code isEqualToString:inGame] ? [NSString stringWithFormat:@"In the game: translated %@.", DateTimeText(when)]
                                               : [NSString stringWithFormat:@"Translated %@.", DateTimeText(when)]
         control:remove indent:22 to:list width:self.translateWidth];
  }
  list.hidden = !list.arrangedSubviews.count;
}
- (void)removeGameLanguage:(NSButton*)sender {
  NSString* code = sender.identifier;
  if (!code.length || ([self.translateKind isEqualToString:@"game"] && [self.translateCode isEqualToString:code])) return;
  [MacAndreasAsk ask:self.window
               title:[NSString stringWithFormat:@"Remove %@ from the game?", LanguageName(code)]
                text:@"Its translation is deleted from this Mac: translating it again takes as long as the first time."
                left:@"Remove"
          leftSymbol:@"trash"
               right:@"Keep It"
         rightSymbol:nil
                done:^(BOOL keep) {
                  if (keep) return;
                  [NSFileManager.defaultManager removeItemAtPath:GameLanguageFile(code) error:nil];
                  [self writePlaySettings];
                  [self fillGameLanguages];
                  [self refresh];
                }];
}
- (void)addHuggingFaceCardTo:(NSStackView*)page width:(CGFloat)cardWidth {
  NSStackView* card = [self addCardTo:page title:@"Hugging Face"
                             subtitle:@"Optional. MADLAD-400, the translator for the languages Apple's doesn't have, "
                                      @"downloads from Hugging Face: as anyone can, or signed in, with your account."
                               symbol:@"person.crop.circle" width:cardWidth];
  self.hfButton = [MacAndreasButton buttonWithTitle:@"Sign In" symbol:@"person.crop.circle.badge.plus" large:NO
                                             target:self action:@selector(huggingFaceButton:)];
  [self addRow:@"Hugging Face Account" credit:nil
         about:@"Your account's limits for downloads, and a model page that asks for an account still downloads."
       control:self.hfButton indent:0 to:card width:cardWidth - 36];
  self.hfStatus = OneLine(Note(@"", self.textWidth));
  [self.lastBelow addArrangedSubview:self.hfStatus];
  self.lastBelow.hidden = NO;
  [self showHuggingFace];
}
- (void)showHuggingFace {
  if (!self.hfButton) return;
  const BOOL signedIn = HFToken() != nil;
  NSString* who = [NSUserDefaults.standardUserDefaults stringForKey:@"HuggingFaceUser"];
  self.hfStatus.textColor = signedIn ? [NSColor.systemGreenColor blendedColorWithFraction:0.25 ofColor:NSColor.blackColor]
                                     : NSColor.secondaryLabelColor;
  self.hfStatus.stringValue = signedIn ? (who.length ? [NSString stringWithFormat:@"Signed in as %@.", who] : @"Signed in.")
                                       : @"Not signed in: MADLAD-400 downloads without an account.";
  self.hfButton.title = signedIn ? @"Sign Out" : @"Sign In";
  self.hfButton.symbolName = signedIn ? @"person.crop.circle.badge.minus" : @"person.crop.circle.badge.plus";
  self.hfButton.fill = signedIn ? StopRed() : ButtonBlueColor();
}
- (void)huggingFaceButton:(id)sender {
  if (HFToken()) {
    SaveHFToken(nil);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"HuggingFaceUser"];
    [self showHuggingFace];
    return;
  }
  NSAlert* a = [NSAlert new];
  a.messageText = @"Sign in to Hugging Face";
  a.informativeText = @"Paste an access token from your Hugging Face account (Settings, Access Tokens): a read token "
                      @"is enough. MacAndreas keeps it on this Mac and uses it only to download MADLAD-400.";
  NSSecureTextField* field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
  field.placeholderString = @"hf_";
  NSButton* get = LinkButton(@"Make a token on huggingface.co", self, @selector(openHuggingFaceTokens:));
  NSStackView* box = [NSStackView stackViewWithViews:@[ field, get ]];
  box.orientation = NSUserInterfaceLayoutOrientationVertical;
  box.alignment = NSLayoutAttributeLeading;
  box.spacing = 8;
  box.frame = NSMakeRect(0, 0, 320, 56);
  a.accessoryView = box;
  [a addButtonWithTitle:@"Sign In"];
  [a addButtonWithTitle:@"Cancel"];
  a.window.initialFirstResponder = field;
  [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
    NSString* token = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (r != NSAlertFirstButtonReturn || !token.length) return;
    [self checkHuggingFaceToken:token];
  }];
}
- (void)openHuggingFaceTokens:(id)sender {
  [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://huggingface.co/settings/tokens"]];
}
- (void)checkHuggingFaceToken:(NSString*)token {
  self.hfStatus.textColor = NSColor.secondaryLabelColor;
  self.hfStatus.stringValue = @"Checking with Hugging Face";
  self.hfButton.enabled = NO;
  NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://huggingface.co/api/whoami-v2"]];
  [req setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
  req.timeoutInterval = 20;
  __weak MacAndreasLauncher* weak = self;
  [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData* data, NSURLResponse* resp, NSError* err) {
    const NSInteger code = [resp isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)resp).statusCode : 0;
    NSDictionary* j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString* name = [j isKindOfClass:NSDictionary.class] && [j[@"name"] isKindOfClass:NSString.class] ? j[@"name"] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      if (!me) return;
      me.hfButton.enabled = YES;
      if (code == 200 && name.length && SaveHFToken(token)) {
        [NSUserDefaults.standardUserDefaults setObject:name forKey:@"HuggingFaceUser"];
        [me showHuggingFace];
        return;
      }
      [me showHuggingFace];
      me.hfStatus.textColor = NSColor.systemRedColor;
      me.hfStatus.stringValue = err ? [@"Couldn't reach Hugging Face: " stringByAppendingString:err.localizedDescription]
                                    : @"Hugging Face didn't accept that token: check it, then Sign In again.";
    });
  }] resume];
}
- (void)moreLanguages {
  __weak MacAndreasLauncher* weak = self;
  [MacAndreasLanguagePicker pick:self.window
                           title:@"MacAndreas's Language"
                            text:@"Those MacAndreas doesn't have yet are translated on your Mac."
                          chosen:GameLanguageFor(ShownLanguage())
                          status:^NSString*(NSString* code, BOOL* ready) {
                            *ready = AppHasLanguage(code);
                            return *ready ? @"In MacAndreas" : nil;
                          }
                            done:^(NSString* code) {
                              if (code) dispatch_async(dispatch_get_main_queue(), ^{ [weak appLanguagePicked:code]; });
                            }];
}
- (void)appLanguagePicked:(NSString*)code {
  if (AppHasLanguage(code)) {
    [NSUserDefaults.standardUserDefaults setObject:AppLanguageCode(code) forKey:kAppLanguageKey];
    [self showAppLanguage];
    [self offerReopen];
    return;
  }
  [MacAndreasAsk ask:self.window
               title:[NSString stringWithFormat:@"Translate MacAndreas into %@?", LanguageName(code)]
                text:@"Its words are translated on your Mac; then it can open again in that language. If a translator "
                     @"must be downloaded first, MacAndreas asks you before."
                left:@"Not Now"
          leftSymbol:nil
               right:@"Translate"
         rightSymbol:@"translate"
                done:^(BOOL yes) {
                  if (yes) [self startTranslation:@"app" code:code];
                }];
}

- (void)extraChanged:(id)sender {
  if ([sender isKindOfClass:MacAndreasToggle.class] &&
      ([[sender identifier] isEqualToString:@"NoHDArtwork"] || [[sender identifier] isEqualToString:@"HDWorld"]))
    dispatch_async(dispatch_get_main_queue(), ^{ [self upscaleIfSwitched]; });
  if ([sender isKindOfClass:MacAndreasToggle.class] && [[sender identifier] isEqualToString:kTranslation[0].key])
    dispatch_async(dispatch_get_main_queue(), ^{ [self translationsSwitched]; });
  NSMutableDictionary<NSString*, MacAndreasToggle*>* by = [NSMutableDictionary new];
  for (MacAndreasToggle* b in self.extraBoxes)
    if (b.identifier.length) by[b.identifier] = b;
  if ([sender isKindOfClass:MacAndreasToggle.class] && [sender state] == NSControlStateValueOn) {
    NSString* key = [sender identifier];
    NSMutableArray* others = [NSMutableArray new];
    ForEachExtra([&](const Extra& x) {
      if (!x.pack || ![x.key isEqualToString:key]) return;
      for (NSString* p in x.without)
        if (OneOrTheOther(x, p))
          ForEachExtra([&](const Extra& y) {
            if (y.key && [y.pack isEqualToString:p]) [others addObject:y.key];
          });
    });
    for (NSString* k in others) by[k].state = NSControlStateValueOff;
  }
  if ([sender isKindOfClass:MacAndreasToggle.class]) {
    BOOL mod = NO;
    NSString* key = [sender identifier];
    ForEachExtra([&](const Extra& x) { mod = mod || (x.pack && [x.key isEqualToString:key]); });
    if (mod) {
      self.modsToApply = YES;
      [self applyModsSoon:YES];
    }
  }
  for (NSString* pack in self.downloadRows) [self showFound:pack];
  ForEachExtra([&](const Extra& x) {
    if (!x.parent || !x.key) return;
    const BOOL parentOn = by[x.parent].state == NSControlStateValueOn;
    by[x.key].enabled = parentOn;
    if (!by[x.key].lock || by[x.key].lock == 3) by[x.key].lock = parentOn ? 0 : 3;
  });
  BOOL (^packOn)(NSString*) = ^BOOL(NSString* pack) {
    MacAndreasToggle* t = nil;
    ForEachExtra([&](const Extra& y) {
      if (!t && y.key && [y.pack isEqualToString:pack]) t = by[y.key];
    });
    return t && t.state == NSControlStateValueOn && !t.needsDownload && (t.enabled || t.lock == 1 || t.lock == 2) &&
           ModDownloaded(pack) && (![pack isEqualToString:@"skygfx"] || InstalledRelease(@"skygfx-"));
  };
  if (!self.heldTips) self.heldTips = [NSMutableDictionary new];
  ForEachExtra([&](const Extra& x) {
    if (!x.key || x.missing || (!x.needs.count && !x.without.count)) return;
    MacAndreasToggle* t = by[x.key];
    if (!t || t.needsDownload) return;
    if (NSString* why = HeldWhy(x, packOn)) {
      t.enabled = NO;
      if (!t.lock || t.lock == 3) t.lock = 3;
      t.toolTip = why;
      self.heldTips[x.key] = why;
    } else if (self.heldTips[x.key]) {
      [self.heldTips removeObjectForKey:x.key];
      if (t.lock == 3) {
        t.lock = 0;
        t.enabled = !x.parent || by[x.parent].state == NSControlStateValueOn;
      }
      t.toolTip = self.foundTips[x.pack];
    }
  });
  self.npu.enabled = self.npuToggle.state == NSControlStateValueOn;
  const BOOL translations = by[kTranslation[0].key].state == NSControlStateValueOn;
  self.gameLanguageButton.enabled = translations;
  self.gameLanguageButton.toolTip = translations ? nil : @"Turn Translations on first.";
  const BOOL skyGot = InstalledRelease(@"skygfx-") != nil;
  NSString* skyWhy = skyGot ? nil : @"Get SkyGfx first";
  MacAndreasToggle* skyToggle = by[@"PackSkyGfx"];
  skyToggle.enabled = skyGot;
  skyToggle.toolTip = skyWhy;
  MacAndreasToggle* extToggle = nil;
  ForEachExtra([&](const Extra& y) {
    if (!extToggle && y.key && [y.pack isEqualToString:kSkyGfxExtPack]) extToggle = by[y.key];
  });
  const BOOL ext = extToggle && extToggle.state == NSControlStateValueOn && !extToggle.hidden;
  const BOOL sky = (skyGot && skyToggle.state == NSControlStateValueOn) || ext;
  NSString* settingsWhy = ext ? nil : skyWhy;
  for (const Extra& x : kSkyGfx)
    if (x.parent && x.key) {
      by[x.key].enabled = sky;
      by[x.key].toolTip = settingsWhy;
      if (!by[x.key].lock || by[x.key].lock == 3) by[x.key].lock = sky ? 0 : 3;
    }
  for (NSView* v in self.skyControls)
    if ([v isKindOfClass:NSControl.class]) {
      ((NSControl*)v).enabled = sky;
      v.toolTip = settingsWhy;
    }
  [self showSkyGet];
  const BOOL rain = by[kRainFX[0].key].state == NSControlStateValueOn;

  for (NSView* v in self.rainControls)
    if ([v isKindOfClass:NSControl.class]) {
      ((NSControl*)v).enabled = rain;
      v.toolTip = rain ? nil : @"Turn RainFX on first.";
    }
  if (MacAndreasToggle* t = by[kScreenDrops[0].key]) {
    t.enabled = rain;
    t.toolTip = rain ? nil : @"Turn RainFX on first.";
    if (!t.lock || t.lock == 3) t.lock = rain ? 0 : 3;
    for (size_t i = 1; i < std::size(kScreenDrops); i++)
      if (MacAndreasToggle* k = by[kScreenDrops[i].key]) {
        const BOOL on = rain && t.state == NSControlStateValueOn;
        k.enabled = on;
        if (!k.lock || k.lock == 3) k.lock = on ? 0 : 3;
      }
  }
  if (self.locked.count && !self.isBuilt)
    for (NSControl* c in self.locked) {
      c.enabled = NO;
      c.toolTip = @"Compile SA first (Build tab).";
    }
  for (NSString* pack in self.modSettings) {
    NSArray* e = self.modSettings[pack];
    MacAndreasToggle* t = by[[pack isEqualToString:@"skygfx"] ? @"PackSkyGfx" : kRainFX[0].key];
    const BOOL on = [pack isEqualToString:@"skygfx"] ? sky && (t.enabled || (ext && extToggle.enabled)) : rain && t.enabled;
    ((NSView*)e[0]).hidden = !on;
    if (!on) ((NSView*)e[1]).hidden = YES;
  }
  [self showToggleAll];
  [self showModDetails];
}

- (void)writeSkyGfxIni {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSMutableString* ini = [NSMutableString stringWithString:
      @"keySwitch=0\r\nkeyReload=0\r\ngrassFixPlacement=1\r\ngrassBackfaceCull=0\r\ndetailMaps=0\r\n"
      @"envMapSize=256\r\nenvPower=10.0\r\nradiosity=Shader\r\nblurLeft=0\r\nblurTop=0\r\nblurRight=0\r\n"
      @"blurBottom=0\r\ndisableGamma=1\r\ntransparentLockon=1\r\nfixPcCarLight=1\r\ncoronaZtest=0\r\n"
      @"fixShadows=0\r\nexplicitBuildingPipe=0\r\nneoWaterDrops=0\r\nneoBloodDrops=0\r\n"];
  int modulate = 0, dual = 0;
  for (const Extra& x : kSkyGfx) {
    if (!x.parent) continue;
    NSString* k = [x.key componentsSeparatedByString:@"."].lastObject;
    const int on = ExtraOn(d, x) ? 1 : 0;
    [ini appendFormat:@"%@=%d\r\n", k, on];
    if ([k isEqualToString:@"ps2Modulate"]) modulate = on;
    if ([k isEqualToString:@"dualPass"]) dual = on;
  }
  [ini appendFormat:@"ps2ModulateBuilding=%d\r\nps2ModulateGrass=%d\r\n", modulate, modulate];
  [ini appendFormat:@"dualPassBuilding=%d\r\ndualPassVehicle=%d\r\ndualPassGrass=%d\r\ndualPassDefault=%d\r\n"
                    @"dualPassPed=%d\r\n", dual, dual, dual, dual, dual];
  [ini appendString:@"usePCTimecyc=0\r\nvcsTrails=0\r\ntrailsLimit=80\r\ntrailsIntensity=38\r\n"
                    @"radiosityFilterPasses=2\r\nradiosityRenderPasses=1\r\nradiosityIntensity=35\r\n"
                    @"zwriteThreshold=128\r\nYCbCrCorrection=0\r\nlumaScale=0.858824\r\nlumaOffset=0.062745\r\n"
                    @"CbScale=1.23\r\nCbOffset=0.0\r\nCrScale=1.23\r\nCrOffset=0.0\r\nprivateHooks=0\r\n"];
  NSString* buildings = @"PS2";
  for (const SkyChoice& ch : kSkyChoices) {
    NSString* k = [@"SkyGfx." stringByAppendingString:ch.key];
    NSInteger v = [d objectForKey:k] ? [d integerForKey:k] : ch.def;
    NSString* value = ch.values[std::min<NSInteger>(v, NSInteger(ch.values.count) - 1)];
    [ini appendFormat:@"%@=%@\r\n", ch.key, value];
    if ([ch.key isEqualToString:@"buildingPipe"]) buildings = value;
  }
  for (const SkySlider& sl : kSkySliders) {
    NSString* k = [@"SkyGfx." stringByAppendingString:sl.key];
    [ini appendFormat:@"%@=%.2f\r\n", sl.key, [d objectForKey:k] ? [d doubleForKey:k] : sl.def];
  }
  NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/overrides"];
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  [[@"; Written by MacAndreas (Game Settings, SkyGfx).\r\n[SkyGfx]\r\n" stringByAppendingString:ini]
      writeToFile:[dir stringByAppendingPathComponent:@"skygfx.ini"] atomically:YES encoding:NSUTF8StringEncoding
            error:nil];
  [ini appendFormat:@"stochasticTexturing=0\r\nforceWindShader=0\r\ntagsBuildingPipe=%@\r\nzwriteThresholdGrass=128\r\n"
                    @"zwriteThresholdPed=128\r\nrgb1Mult=1.0\r\nrgb2Mult=1.0\r\ntrailsResolution=1\r\n"
                    @"envMapFarClipMult=1.0\r\nenvMapUseLODs=0\r\n",
                    buildings];
  [[@"; Written by MacAndreas (Game Settings, SkyGfx).\r\n[SkyGfx]\r\n" stringByAppendingString:ini]
      writeToFile:[dir stringByAppendingPathComponent:@"SkyGfxExtended.ini"] atomically:YES
         encoding:NSUTF8StringEncoding
            error:nil];
}

- (void)writeRainFxIni {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  auto on = [&](NSString* key) {
    for (const Extra& x : kRainFX)
      if ([x.key isEqualToString:key]) return ExtraOn(d, x) ? 1 : 0;
    return 1;
  };
  auto amount = [&](NSString* key) {
    for (const SkySlider& sl : kRainSliders)
      if ([sl.key isEqualToString:key]) {
        NSString* k = [@"RainFX." stringByAppendingString:key];
        return [d objectForKey:k] ? [d doubleForKey:k] : sl.def;
      }
    return 0.0;
  };
  const BOOL drops = ExtraOn(d, kScreenDrops[0]);
  const int blood = drops && ExtraOn(d, kScreenDrops[1]) ? 1 : 0, water = drops && ExtraOn(d, kScreenDrops[2]) ? 1 : 0;
  NSString* ini = [NSString
      stringWithFormat:@"; Written by MacAndreas (Game Settings, RainFX).\r\n[Puddles]\r\nEnabled=%d\r\nCount=%ld\r\n"
                       @"Reflection=%.2f\r\nRipples=%d\r\n\r\n[Drops]\r\nEnabled=%d\r\nAmount=%.2f\r\nSize=%.2f\r\n"
                       @"\r\n[Blood]\r\nEnabled=%d\r\n\r\n[Test]\r\nForceRain=0\r\n",
                       on(@"NoRainFX.puddles"), std::lround(amount(@"count")), amount(@"reflection"),
                       on(@"NoRainFX.ripples"), water, amount(@"amount"), amount(@"size"), blood];
  NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/overrides"];
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  [ini writeToFile:[dir stringByAppendingPathComponent:@"RainFX.ini"] atomically:YES encoding:NSUTF8StringEncoding
             error:nil];
}

- (void)writeNightSkyIni {
  NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/overrides"];
  NSString* path = [dir stringByAppendingPathComponent:@"NightSky.ini"];
  if ([NSUserDefaults.standardUserDefaults integerForKey:kNightSkyStyleKey] != 1) {
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    return;
  }
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  [@"; Written by MacAndreas (Mods, Night Sky).\r\n[NightSky]\r\nStyle=SA\r\n"
      writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
- (void)nightSkyStyleChosen:(NSPopUpButton*)sender {
  [NSUserDefaults.standardUserDefaults setInteger:sender.indexOfSelectedItem forKey:kNightSkyStyleKey];
  [self writeNightSkyIni];
}

- (void)liveMaxChanged:(NSPopUpButton*)sender {
  [NSUserDefaults.standardUserDefaults setInteger:sender.indexOfSelectedItem forKey:kLiveMaxKey];
  [self writePlaySettings];
}

- (NSDictionary<NSString*, NSString*>*)playSettings {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSMutableDictionary* env = [NSMutableDictionary new];
  env[@"SA_FULLSCREEN"] = [d boolForKey:kWindowKey] ? @"window" : @"desktop";
  env[@"SA_MODS"] = @"0";
  ForEachExtra([&](const Extra& x) {
    if (x.env) env[x.env] = ExtraOn(d, x) ? @"1" : @"0";
  });
  const NSInteger aspect = [d integerForKey:kAspectKey];
  if (aspect == 1 || aspect == 2) env[@"SA_ASPECT"] = aspect == 1 ? @"16:10" : @"16:9";
  const NSInteger msaa = MsaaChoice(d);
  env[@"SA_MSAA"] = msaa == 1 ? @"0" : msaa == 2 ? @"2" : @"4";
  const NSInteger scale = [d integerForKey:kRenderScaleKey];
  if (scale >= 2 && scale <= NSInteger(kRenderScales.count)) env[@"SA_RENDER_SCALE"] = kRenderScales[scale - 1];
  NSString* built = self.builtChoice;
  BOOL hdTextures = NO;
  ForEachExtra([&](const Extra& x) {
    if (x.pack && [HDTexturePacks() containsObject:x.pack] && ChoiceHas(built, x)) hdTextures = YES;
  });
  env[@"SA_ULTRA"] = hdTextures ? @"1" : @"0";
  const NSInteger npu = [d integerForKey:kNpuKey];
  if (npu == 1 || npu == 2) env[@"SA_NPU_UPSCALE"] = npu == 1 ? @"1.5" : @"2";
  if (npu == 3) env[@"SA_NPU_FRAMEGEN"] = @"1";
  env[@"SA_HD_LIVE_CACHE"] =
      [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas/hdlive"];
  if (const NSInteger m = std::min<NSInteger>(2, std::max<NSInteger>(0, [d integerForKey:kLiveMaxKey]))) {
    const long long quarterMB = (long long)(NSProcessInfo.processInfo.physicalMemory >> 22);
    env[@"SA_HD_LIVE_MAX"] = m == 1 ? @"512" : @"1024";
    env[@"SA_HD_LIVE_MB"] = [NSString stringWithFormat:@"%lld", std::min<long long>(m == 1 ? 1536 : 2048, quarterMB)];
    env[@"SA_HD_LIVE_CACHE_MB"] = m == 1 ? @"4096" : @"8192";
  }
  env[@"SA_SHADER_CACHE"] =
      [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacAndreas/shaders"];
  NSString* language = GameLanguageChosen();
  if (ExtraOn(d, kTranslation[0]) && GameLanguageReady(language)) env[@"MACANDREAS_GAME_LANGUAGE"] = language;
  if (![d boolForKey:kCloudKey]) env[@"MACANDREAS_LAUNCHER"] = NSBundle.mainBundle.executablePath;
  env[@"MACANDREAS_APP"] = NSBundle.mainBundle.bundlePath;
  return env;
}

- (void)writePlaySettings {
  NSMutableString* out = [NSMutableString stringWithString:@"# MacAndreas's settings for the game (rewritten by MacAndreas).\n"];
  NSDictionary* env = self.playSettings;
  for (NSString* k in [env.allKeys sortedArrayUsingSelector:@selector(compare:)])
    [out appendFormat:@"%@='%@'\n", k, [env[k] stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
  NSString* path = PlayEnvPath();
  [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                          withIntermediateDirectories:YES
                                           attributes:nil
                                                error:nil];
  [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

- (void)play:(id)sender {
  [self save];
  if (!self.isBuilt) return;
  [self startGameAndQuit:!self.task && !self.translateKind];
}

NSString* BuildsDir() {
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/Builds"];
}
NSArray<NSString*>* KeptBuilds() {
  NSMutableArray* out = [NSMutableArray new];
  for (NSString* f in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:BuildsDir() error:nil]
           sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator)
    if ([f hasPrefix:@"SA-"] && [f hasSuffix:@".app"]) [out addObject:[BuildsDir() stringByAppendingPathComponent:f]];
  return out;
}
NSString* BuildMade(NSString* app) {
  return ReadStamp([app stringByAppendingPathComponent:@"Contents/Resources/MacAndreas"])[@"made"];
}
- (NSString*)playApp {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* chosen = [NSUserDefaults.standardUserDefaults stringForKey:@"UseBuild"];
  if (chosen.length && [fm fileExistsAtPath:chosen]) return chosen;
  if (self.task && [self.taskKind isEqualToString:@"convert"]) {
    NSString* made = BuildMade(self.gameApp);
    for (NSString* kept in KeptBuilds())
      if (made && [BuildMade(kept) isEqualToString:made]) return kept;
  }
  return self.gameApp;
}
NSString* MadeWith(NSDictionary* st) {
  return [st[@"built_with"] integerValue] > 0
             ? [NSString stringWithFormat:@"MacAndreas %@ (Build %@)", st[@"macandreas"], st[@"built_with"]]
             : [NSString stringWithFormat:@"MacAndreas %@", st[@"macandreas"] ?: @""];
}
- (void)fillBuilds {
  if (!self.buildsList) return;
  for (NSView* v in [self.buildsList.arrangedSubviews copy]) [v removeFromSuperview];
  NSString* playing = self.playApp, *playingMade = BuildMade(playing);
  NSMutableArray* apps = [NSMutableArray new];
  if (self.isBuilt) [apps addObject:self.gameApp];
  [apps addObjectsFromArray:KeptBuilds()];
  NSMutableSet* seen = [NSMutableSet new];
  NSISO8601DateFormatter* iso = [NSISO8601DateFormatter new];
  int n = 0;
  for (NSString* app in apps) {
    NSDictionary* st = ReadStamp([app stringByAppendingPathComponent:@"Contents/Resources/MacAndreas"]);
    NSString* made = st[@"made"];
    if (![made length] || [seen containsObject:made]) continue;
    [seen addObject:made];
    NSDate* when = [iso dateFromString:made];
    const BOOL newest = [app isEqualToString:self.gameApp];
    const BOOL inUse = playingMade && [made isEqualToString:playingMade];
    NSString* with = MadeWith(st);
    MacAndreasButton* use = [MacAndreasButton buttonWithTitle:inUse ? @"Using" : @"Use"
                                                       symbol:inUse ? @"checkmark" : @"play.circle" large:NO
                                                       target:self action:@selector(useBuild:)];
    use.fill = inUse ? nil : ButtonBlueColor();
    use.enabled = !inUse;
    use.identifier = newest ? @"" : app;
    [self addRow:when ? DateTimeText(when) : made credit:nil
           about:newest ? [with stringByAppendingString:Tr(@" · the newest")] : with
         control:use indent:0 to:self.buildsList width:self.buildsRowWidth];
    n++;
  }
  if (!n)
    [self.buildsList addArrangedSubview:Note(@"None yet: each build is kept here when the next replaces it.", self.buildsRowWidth)];
  NSDictionary* made = playingMade ? ReadStamp([playing stringByAppendingPathComponent:@"Contents/Resources/MacAndreas"]) : nil;
  self.play.subtitle = made ? [@"Using " stringByAppendingString:MadeWith(made)] : nil;
}
- (void)fitBuildText {
  self.buildTextRow.hidden = self.buildDetail.hidden && self.buildChanges.hidden;
}
- (void)useBuild:(NSButton*)sender {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  if (sender.identifier.length) [d setObject:sender.identifier forKey:@"UseBuild"];
  else [d removeObjectForKey:@"UseBuild"];
  [self fillBuilds];
}

- (NSArray<NSString*>*)packsEnv {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSString *off = @"", *on = @"", *lang = @"american", *mods = @"", *raw = @"";
  for (NSString* part in [PackChoice(d) componentsSeparatedByString:@";"]) {
    if ([part hasPrefix:@"off="]) off = [part substringFromIndex:4];
    else if ([part hasPrefix:@"on="]) on = [part substringFromIndex:3];
    else if ([part hasPrefix:@"lang="]) lang = [part substringFromIndex:5];
    else if ([part hasPrefix:@"mods="]) mods = [part substringFromIndex:5];
    else if ([part hasPrefix:@"raw="]) raw = [part substringFromIndex:4];
  }
  return @[ [@"MACANDREAS_PACKS_OFF=" stringByAppendingString:off], [@"MACANDREAS_PACKS_ON=" stringByAppendingString:on],
            [@"MACANDREAS_LANGUAGE=" stringByAppendingString:lang], [@"MACANDREAS_MODS_SIG=" stringByAppendingString:mods],
            [@"MACANDREAS_PACKS_UNCOMPRESSED=" stringByAppendingString:raw],
            @"MACANDREAS_USER_MODS=1", [NSString stringWithFormat:@"MACANDREAS_STREAM_MB=%d", StreamMB(d)],
            [@"MACANDREAS_PACKS_PINNED=" stringByAppendingString:
                [[d stringArrayForKey:@"PinnedPacks"] ?: @[] componentsJoinedByString:@","]] ];
}

- (void)prepareThen:(void (^)(void))then {
  NSString* choice = PackChoice(NSUserDefaults.standardUserDefaults);
  NSString* copy = self.gameCopy;
  NSString* stamp = [self.workspace stringByAppendingPathComponent:@"dist/packs/.choice"];
  NSMutableArray* args = [@[ @"/usr/bin/env" ] mutableCopy];
  [args addObjectsFromArray:self.packsEnv];
  [args addObjectsFromArray:@[
    @"MACANDREAS_HD_SKIP=1",
    [@"MACANDREAS_STAMP_SOURCES=" stringByAppendingString:
        self.codeChanged ? [self.gameApp stringByAppendingPathComponent:@"Contents/Resources/MacAndreas/sources.sha256"]
                         : @""],
    @"/bin/bash", @"scripts/prepare-play.sh", copy, [self exeForBuild:copy]
  ]];
  NSArray* run = [self copyingGameTo:copy then:args];
  self.stepLabel.hidden = NO;
  self.stepLabel.stringValue = @"Installing the enhancements you chose";
  self.play.enabled = NO;
  StashArchives();
  [self run:@"packs" args:run in:self.workspace done:^(int status) {
    RemoveCopy(copy);
    KeepReplacedArchives();
    if (status == 0) {
      [choice writeToFile:stamp atomically:YES encoding:NSUTF8StringEncoding error:nil];
      [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ModsNeedBuild"];
      self.stepLabel.stringValue = @"";
      if (then) then();
    } else {
      self.problem.stringValue = @"The enhancements couldn't be installed: Logs (Build tab) has why.";
    }
  }];
}

- (void)updateMods:(id)sender {
  [self save];
  if (!self.gameDir.length || self.task || !self.isBuilt) return;
  if (![self prepareWorkspace]) {
    [self refresh];
    return;
  }
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  [d removeObjectForKey:@"PinnedPacks"];
  NSMutableArray* names = [[d stringArrayForKey:@"ModsNeedBuild"] mutableCopy] ?: [NSMutableArray new];
  for (const Followed& f : kFollowed) {
    NSString* latest = [d dictionaryForKey:[@"Latest." stringByAppendingString:f.repo]][@"tag"];
    if (NewerVersion(latest, [self installedOf:f]) && ![names containsObject:f.name]) [names addObject:f.name];
  }
  NSString* choice = PackChoice(d);
  NSString *off = @"", *on = @"", *lang = @"american", *mods = @"", *raw = @"";
  for (NSString* part in [choice componentsSeparatedByString:@";"]) {
    if ([part hasPrefix:@"off="]) off = [part substringFromIndex:4];
    else if ([part hasPrefix:@"on="]) on = [part substringFromIndex:3];
    else if ([part hasPrefix:@"lang="]) lang = [part substringFromIndex:5];
    else if ([part hasPrefix:@"mods="]) mods = [part substringFromIndex:5];
    else if ([part hasPrefix:@"raw="]) raw = [part substringFromIndex:4];
  }
  NSString* copy = self.gameCopy;
  NSArray* args = @[ @"/usr/bin/env", [@"MACANDREAS_PACKS_OFF=" stringByAppendingString:off],
                     [@"MACANDREAS_PACKS_ON=" stringByAppendingString:on],
                     [@"MACANDREAS_LANGUAGE=" stringByAppendingString:lang],
                     [@"MACANDREAS_MODS_SIG=" stringByAppendingString:mods],
                     [@"MACANDREAS_PACKS_UNCOMPRESSED=" stringByAppendingString:raw],
                     @"MACANDREAS_HD_SKIP=1",
                     [NSString stringWithFormat:@"MACANDREAS_STREAM_MB=%d", StreamMB(d)],
                     @"/bin/bash", @"scripts/make-packs.sh", copy ];
  args = [self copyingGameTo:copy then:args];
  self.stepLabel.hidden = NO;
  self.stepLabel.stringValue = @"Updating the mods";
  StashArchives();
  NSMutableArray* updating = [NSMutableArray new];
  for (const Followed& f : kFollowed) {
    NSString* latest = [d dictionaryForKey:[@"Latest." stringByAppendingString:f.repo]][@"tag"];
    if (NewerVersion(latest, [self installedOf:f])) [updating addObject:f.repo];
  }
  self.updating = updating;
  for (NSString* repo in updating) {
    MacAndreasProgress* bar = self.updateBars[repo];
    bar.doubleValue = 0;
    bar.alphaValue = 1;
  }
  [self.updateTimer invalidate];
  self.updateTimer = [NSTimer timerWithTimeInterval:0.5 target:self selector:@selector(tickUpdates) userInfo:nil repeats:YES];
  [NSRunLoop.mainRunLoop addTimer:self.updateTimer forMode:NSRunLoopCommonModes];
  [self showUpdates];
  [self run:@"packs" args:args in:self.workspace done:^(int status) {
    [self.updateTimer invalidate];
    self.updateTimer = nil;
    for (NSString* repo in self.updating) {
      MacAndreasProgress* bar = self.updateBars[repo];
      if (status == 0) [bar finish];
      [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
        ctx.duration = 0.4;
        bar.animator.alphaValue = 0;
      }];
    }
    self.updating = nil;
    RemoveCopy(copy);
    KeepReplacedArchives();
    if (status == 0) {
      self.stepLabel.stringValue = @"";
      [d setObject:names forKey:@"ModsNeedBuild"];
      [NSFileManager.defaultManager removeItemAtPath:[self.workspace stringByAppendingPathComponent:@"dist/packs/.choice"]
                                               error:nil];
    } else {
      self.problem.stringValue = @"The mods couldn't be updated: Logs (Build tab) has why.";
    }
    [d removeObjectForKey:@"LatestCheckedAt"];
    [self checkUpdates:nil];
    [self fillSettings];
    [self refresh];
  }];
}

- (void)writeStreamIni {
  NSString* ini = [NSString stringWithContentsOfFile:[self.gameDir stringByAppendingPathComponent:@"stream.ini"]
                                            encoding:NSISOLatin1StringEncoding
                                               error:nil];
  if (!ini) return;
  const int mb = StreamMB(NSUserDefaults.standardUserDefaults), kb = std::min(mb, kStreamIniMaxMB) * 1024;
  NSMutableArray* out = [NSMutableArray new];
  for (NSString* line in [ini componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
    NSString* first = [[line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
        componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet].firstObject;
    if ([first isEqualToString:@"memory"] || [first isEqualToString:@"devkit_memory"])
      [out addObject:[NSString stringWithFormat:@"%@\t\t%d", first, kb]];
    else if ([first isEqualToString:@"vehicles"])
      [out addObject:[NSString stringWithFormat:@"%@\t\t%d", first, StreamCars(mb)]];
    else if (line.length)
      [out addObject:line];
  }
  NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/overrides"];
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  [[[out componentsJoinedByString:@"\r\n"] stringByAppendingString:@"\r\n"]
      writeToFile:[dir stringByAppendingPathComponent:@"stream.ini"]
       atomically:YES
         encoding:NSISOLatin1StringEncoding
            error:nil];
}

- (void)startGameAndQuit:(BOOL)quit {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  for (NSRunningApplication* r in
       [NSRunningApplication runningApplicationsWithBundleIdentifier:@"io.github.mac-andreas.MacAndreas.game"]) {
    [r activateWithOptions:0];
    if (quit) [NSApp terminate:nil];
    return;
  }
  const BOOL cloud = ![d boolForKey:kCloudKey];
  if (cloud) SyncSaves(NO);
  [self writePlaySettings];
  [self writeStreamIni];
  NSMutableDictionary* env = [NSProcessInfo.processInfo.environment mutableCopy];
  [env addEntriesFromDictionary:self.playSettings];
  env[@"MACANDREAS_FROM_LAUNCHER"] = @"1";
  NSWorkspaceOpenConfiguration* cfg = [NSWorkspaceOpenConfiguration configuration];
  cfg.environment = env;
  [NSWorkspace.sharedWorkspace
      openApplicationAtURL:[NSURL fileURLWithPath:self.playApp]
             configuration:cfg
         completionHandler:^(NSRunningApplication* app, NSError* error) {
           dispatch_async(dispatch_get_main_queue(), ^{
             if (error) {
               if (!self.window) [self buildLauncher];
               self.problem.stringValue = [@"Couldn't start the game: " stringByAppendingString:error.localizedDescription];
               [self refresh];
               [self.window makeKeyAndOrderFront:nil];
             } else if (quit) {
               [NSApp terminate:nil];
             }
           });
         }];
}

- (NSButton*)finderButton:(NSString*)pack {
  MacAndreasButton* b = [MacAndreasButton buttonWithTitle:@"Show in Finder" symbol:@"arrow.up.right.square" large:NO
                                                   target:self action:@selector(showInstalled:)];
  b.fill = ButtonBlueColor();
  b.identifier = pack;
  b.toolTip = [pack isEqualToString:@"cleo"] ? @"Your CLEO scripts' folder (the Mods folder's CLEO folder): what is in "
                                               @"it goes into the game."
              : [ModSources()[pack][@"cache"] length] ? @"The file you downloaded, selected in Finder."
                                                      : @"Where it is installed: its files in the game, selected in Finder.";
  b.hidden = YES;
  if (!self.finderButtons) self.finderButtons = [NSMutableArray new];
  [self.finderButtons addObject:b];
  return b;
}
- (NSString*)gamePacks {
  return [self.gameApp stringByAppendingPathComponent:@"Contents/Resources/packs"];
}
- (void)showFinderButtons {
  NSDictionary<NSString*, NSArray<NSString*>*>* installed = self.isBuilt ? InstalledPacks(self.gamePacks) : nil;
  for (NSButton* b in self.finderButtons) {
    b.hidden = [ModSources()[b.identifier][@"cache"] length] ? DownloadedFile(b.identifier) == nil
                                                             : ![installed[b.identifier] count];
    if (!b.hidden) b.superview.hidden = NO;
  }
}
- (void)showInstalled:(NSButton*)sender {
  if ([sender.identifier isEqualToString:@"cleo"]) {
    [self openCleoFolder:sender];
    return;
  }
  if (NSString* file = DownloadedFile(sender.identifier)) {
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:file] ]];
    return;
  }
  NSString* packs = self.gamePacks;
  NSMutableOrderedSet<NSURL*>* urls = [NSMutableOrderedSet new];
  for (NSString* rel in InstalledPacks(packs)[sender.identifier]) {
    NSArray* parts = rel.pathComponents;
    NSString* p = [packs stringByAppendingPathComponent:[NSString pathWithComponents:
                                                                     [parts subarrayWithRange:NSMakeRange(0, MIN(parts.count, 2u))]]];
    if ([NSFileManager.defaultManager fileExistsAtPath:p]) [urls addObject:[NSURL fileURLWithPath:p]];
  }
  if (urls.count) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:urls.array];
}

- (void)openCleoFolder:(id)sender {
  NSString* cleo = [UserModsDir() stringByAppendingPathComponent:@"CLEO"];
  [NSFileManager.defaultManager createDirectoryAtPath:cleo withIntermediateDirectories:YES attributes:nil error:nil];
  [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:cleo]];
}

NSDictionary<NSString*, NSArray<NSString*>*>* InstalledPacks(NSString* packs) {
  static NSString* path;
  static NSDate* when;
  static NSDictionary* all;
  NSString* tsv = [packs stringByAppendingPathComponent:@"installed.tsv"];
  NSDate* now = [NSFileManager.defaultManager attributesOfItemAtPath:tsv error:nil].fileModificationDate;
  if ([tsv isEqualToString:path] && (now == when || [now isEqualToDate:when])) return all;
  NSMutableDictionary<NSString*, NSMutableArray*>* m = [NSMutableDictionary new];
  for (NSString* line in [[NSString stringWithContentsOfFile:tsv encoding:NSUTF8StringEncoding error:nil]
           componentsSeparatedByString:@"\n"]) {
    NSArray* f = [line componentsSeparatedByString:@"\t"];
    if (f.count < 2 || [f[1] containsString:@".."]) continue;
    NSString* pack = [f[0] isEqualToString:@"cleo"] && [f[1] containsString:@"CLEO+"] ? @"cleoplus" : f[0];
    if (!m[pack]) m[pack] = [NSMutableArray new];
    [m[pack] addObject:f[1]];
  }
  path = tsv, when = now, all = m;
  return all;
}

- (void)listMod:(const Extra&)x shipped:(BOOL)shipped {
  NSString* link = nil;
  if (x.follow) link = GitHubPage(x.follow);
  else if (x.pack && ModPage(x.pack)) link = ModPage(x.pack).absoluteString;
  else if (NSString* repo = @{@"mixsets" : @"JuniorDjjr/SA-MixSets", @"pedfuncs" : @"JuniorDjjr/PedFuncs",
                              @"vehfuncs" : @"JuniorDjjr/VehFuncs", @"realtraffic" : @"JuniorDjjr/real-traffic-fix",
                              @"wheeldetach" : @"JuniorDjjr/wheel-detach"}[x.pack ?: @""])
    link = [@"https://github.com/" stringByAppendingString:repo];
  else link = @"https://github.com/Mac-Andreas/app";
  NSString* by = x.credit ?: @"";
  for (NSString* cut in @[ @"; recompiled for MacAndreas", @", recompiled for MacAndreas", @", shipped with MacAndreas" ]) {
    const NSRange r = [by rangeOfString:cut];
    if (r.location != NSNotFound) by = [by substringToIndex:r.location];
  }
  [self.modTable addObject:@{
    @"name" : x.title ?: @"", @"about" : x.about ?: @"", @"by" : by, @"link" : link, @"shipped" : shipped ? @"Yes" : @"No"
  }];
}

- (BOOL)onModsTab {
  return [self.tabs.selectedTabViewItem.identifier isEqual:@"Mods"];
}
- (BOOL)onBuildTab {
  NSTabViewItem* item = self.tabs.selectedTabViewItem;
  return item && [self.tabs indexOfTabViewItem:item] == kBuildTab;
}

- (void)selectAllMods:(BOOL)on {
  self.modsSelected = on;
  for (NSTextField* t in self.modNames) {
    t.drawsBackground = on;
    t.backgroundColor = on ? NSColor.selectedTextBackgroundColor : NSColor.clearColor;
  }
}

- (void)copyMods {
  NSString* (^esc)(NSString*) = ^NSString*(NSString* v) {
    return [[[v stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"] stringByReplacingOccurrencesOfString:@"<"
                                                                                                         withString:@"&lt;"]
        stringByReplacingOccurrencesOfString:@">"
                                  withString:@"&gt;"];
  };
  NSString* (^cell)(NSString*) = ^NSString*(NSString* v) {
    return [[v stringByReplacingOccurrencesOfString:@"\t" withString:@" "] stringByReplacingOccurrencesOfString:@"\n"
                                                                                                      withString:@" "];
  };
  NSMutableString* tsv = [NSMutableString stringWithString:@"Mod\tDescription\tAuthor(s)\tLink\tShipped with app\n"];
  NSMutableString* html = [NSMutableString stringWithString:
      @"<html><head><meta charset=\"utf-8\"></head><body><table><tr><th>Mod</th><th>Description</th>"
      @"<th>Author(s)</th><th>Link</th><th>Shipped with app</th></tr>"];
  for (NSDictionary<NSString*, NSString*>* m in self.modTable) {
    [tsv appendFormat:@"%@\t%@\t%@\t%@\t%@\n", cell(m[@"name"]), cell(m[@"about"]), cell(m[@"by"]), m[@"link"], m[@"shipped"]];
    [html appendFormat:@"<tr><td><a href=\"%@\">%@</a></td><td>%@</td><td>%@</td><td><a href=\"%@\">%@</a></td>"
                       @"<td>%@</td></tr>",
                       esc(m[@"link"]), esc(m[@"name"]), esc(m[@"about"]), esc(m[@"by"]), esc(m[@"link"]),
                       esc(m[@"link"]), m[@"shipped"]];
  }
  [html appendString:@"</table></body></html>"];
  if (NSString* test = [NSUserDefaults.standardUserDefaults stringForKey:@"TestModsTable"]) {
    [[html stringByAppendingFormat:@"\n<!--\n%@-->\n", tsv] writeToFile:test atomically:YES encoding:NSUTF8StringEncoding
                                                                      error:nil];
    return;
  }
  NSPasteboard* pb = NSPasteboard.generalPasteboard;
  [pb clearContents];
  [pb setString:html forType:NSPasteboardTypeHTML];
  [pb setString:tsv forType:NSPasteboardTypeTabularText];
  [pb setString:tsv forType:NSPasteboardTypeString];
}

- (NSEvent*)modsKey:(NSEvent*)e {
  if (!self.onModsTab || e.window != self.window) return e;
  if (e.type == NSEventTypeLeftMouseDown) {
    if (self.modsSelected) [self selectAllMods:NO];
    return e;
  }
  const NSEventModifierFlags mods = e.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
  if (mods != NSEventModifierFlagCommand) return e;
  NSString* key = e.charactersIgnoringModifiers.lowercaseString;
  if ([key isEqualToString:@"a"]) {
    [self.window makeFirstResponder:nil];
    [self selectAllMods:YES];
    return nil;
  }
  if ([key isEqualToString:@"c"] && self.modsSelected) {
    [self copyMods];
    return nil;
  }
  return e;
}

- (void)openMods:(id)sender {
  NSString* mods = UserModsDir();
  [NSFileManager.defaultManager createDirectoryAtPath:mods withIntermediateDirectories:YES attributes:nil error:nil];
  [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:mods]];
}

- (void)openSaves:(id)sender {
  NSString* dir = SavesDir();
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:dir]];
}

- (void)openLogs:(id)sender {
  NSString* logs = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/MacAndreas"];
  [NSFileManager.defaultManager createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
  [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:logs]];
}

- (void)revealBuild:(id)sender {
  [NSFileManager.defaultManager createDirectoryAtPath:self.workspace withIntermediateDirectories:YES attributes:nil error:nil];
  [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:self.workspace]];
}

- (void)quit:(id)sender {
  [self save];
  [NSApp terminate:nil];
}

- (void)showAppUpdate {
  MacAndreasButton* b = self.appUpdateButton;
  if (!b) return;
  NSString* st = self.appUpdateState;
  const BOOL appReady = [st isEqualToString:@"ready"], installing = [st isEqualToString:@"installing"];
  const BOOL toolsReady = self.toolsDownloaded.count > 0 && !self.appDownload && ![st isEqualToString:@"checking"];
  const BOOL ready = appReady || toolsReady;
  const BOOL available = [st isEqualToString:@"available"] && !self.appDownload && !toolsReady;
  const BOOL busy = self.task && ([self.taskKind isEqualToString:@"convert"] || [self.taskKind isEqualToString:@"downgrade"] ||
                                  [self.taskKind isEqualToString:@"packs"]);
  const BOOL current = [st isEqualToString:@"current"] && !self.appDownload;
  const BOOL checking = [st isEqualToString:@"checking"];
  const BOOL justChecked = current && self.appUpToDateUntil.timeIntervalSinceNow > 0;
  NSDate* at = [NSUserDefaults.standardUserDefaults objectForKey:@"AppCheckedAt"];
  const BOOL checkedToday =
      current && !justChecked && [at isKindOfClass:NSDate.class] && [NSCalendar.currentCalendar isDateInToday:at];
  NSString* last = [at isKindOfClass:NSDate.class] ? [NSString stringWithFormat:@"Last checked: %@", DateTimeText(at)] : @"";
  if (last.length) self.appCheckedLine.stringValue = last;
  const BOOL newer = self.appUpdateBuild > ThisBuild() && ThisBuild() > 0 &&
                     ([st isEqualToString:@"available"] || [st isEqualToString:@"ready"] ||
                      [st isEqualToString:@"installing"] || self.appDownload);
  if (newer)
    self.appAvailableLine.stringValue = [NSString stringWithFormat:@"Update available: v%@ (Build %ld)",
                                                                   self.appUpdateVersion.length ? self.appUpdateVersion : @"1.0",
                                                                   (long)self.appUpdateBuild];
  self.appAvailableLine.alphaValue = newer ? 1 : 0;
  b.busy = checking || installing || self.appDownload != nil;
  b.title = installing                  ? @"Restarting"
            : ready                     ? @"Restart to Update"
            : self.appDownload  ? [NSString stringWithFormat:@"Downloading (%ld%%)", (long)self.appUpdatePercent]
            : checking          ? @"Checking"
            : available         ? @"Download Update"
            : justChecked       ? @"Up to Date"
                                : @"Check for Updates";
  b.symbolName = available ? @"arrow.down.circle" : justChecked || checkedToday ? @"checkmark" : nil;
  b.fill = ready || installing || available ? ButtonBlueColor()
           : checkedToday       ? nil
           : checking           ? [AppUpdateGreen() colorWithAlphaComponent:0.45]
                                : AppUpdateGreen();
  b.fillWhenOff = justChecked || checking;
  b.enabled = !installing && !(ready && busy) && !checking && !justChecked;
  b.toolTip = ready && busy ? @"Restart to Update after the build."
              : appReady    ? [NSString stringWithFormat:@"MacAndreas v%@ (Build %ld) is ready: installs it (this one is kept: "
                                                         @"Settings can go back to it) and opens it again.",
                                                         self.appUpdateVersion, (long)self.appUpdateBuild]
              : ready       ? @"The tools' updates are downloaded: installs them and opens MacAndreas again."
              : available ? [NSString stringWithFormat:@"MacAndreas v%@ (Build %ld) is out: downloads it, then Restart to "
                                                       @"Update installs it.", self.appUpdateVersion, (long)self.appUpdateBuild]
              : installing                      ? @"Installing the update"
              : [st isEqualToString:@"failed"]  ? [(self.appUpdateNote ?: @"The update couldn't be checked")
                                                     stringByAppendingString:@". Click to try again."]
              : justChecked || checkedToday ? @"MacAndreas is up to date. Click to check again (and the mods)."
                                                : @"Checks for a newer MacAndreas and newer versions of its mods.";
}

- (void)checkComponents {
  if (!self.componentRows.count) return;
  for (NSDictionary* row in self.componentRows.allValues) {
    ((NSTextField*)row[@"status"]).stringValue = @"Checking";
    ((NSButton*)row[@"update"]).hidden = YES;
  }
  NSArray* formulae = ComponentFormulae().allValues;
  NSString* pin = [NSString stringWithContentsOfFile:[self.kit stringByAppendingPathComponent:@"swarc.pin"]
                                            encoding:NSUTF8StringEncoding error:nil];
  NSArray* pinParts = [pin componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSString* commit = pinParts.count > 1 ? pinParts[1] : nil;
  __weak MacAndreasLauncher* weak = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSMutableDictionary<NSString*, NSString*>* newer = [NSMutableDictionary new];
    NSTask* t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:[kBrew stringByAppendingPathComponent:@"brew"]];
    t.arguments = [@[ @"outdated", @"--json=v2", @"--formula" ] arrayByAddingObjectsFromArray:formulae];
    NSPipe* out = [NSPipe pipe];
    t.standardOutput = out;
    t.standardError = [NSFileHandle fileHandleWithNullDevice];
    BOOL brewOK = [t launchAndReturnError:nil];
    NSData* data = brewOK ? out.fileHandleForReading.readDataToEndOfFile : nil;
    if (brewOK) [t waitUntilExit];
    NSDictionary* j = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    for (NSDictionary* f in [j isKindOfClass:NSDictionary.class] ? j[@"formulae"] : @[])
      if ([f isKindOfClass:NSDictionary.class] && [f[@"name"] isKindOfClass:NSString.class])
        newer[f[@"name"]] = [f[@"current_version"] description] ?: @"";
    __block NSInteger ahead = -1;
    if (commit.length) {
      NSData* repo = [NSData dataWithContentsOfURL:[NSURL URLWithString:@"https://api.github.com/repos/JTM-rootstorm/SwARc"]];
      NSDictionary* r = repo ? [NSJSONSerialization JSONObjectWithData:repo options:0 error:nil] : nil;
      NSString* branch = [r isKindOfClass:NSDictionary.class] ? r[@"default_branch"] : nil;
      if ([branch isKindOfClass:NSString.class]) {
        NSString* url = [NSString stringWithFormat:@"https://api.github.com/repos/JTM-rootstorm/SwARc/compare/%@...%@", commit, branch];
        NSData* cmp = [NSData dataWithContentsOfURL:[NSURL URLWithString:url]];
        NSDictionary* c = cmp ? [NSJSONSerialization JSONObjectWithData:cmp options:0 error:nil] : nil;
        if ([c isKindOfClass:NSDictionary.class] && c[@"ahead_by"]) ahead = [c[@"ahead_by"] integerValue];
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      for (NSString* name in me.componentRows.allKeys) {
        NSDictionary* row = me.componentRows[name];
        NSTextField* status = row[@"status"];
        NSString* formula = ComponentFormulae()[name];
        if (formula) {
          NSString* v = brewOK ? newer[formula] : nil;
          if (!me.componentStates) me.componentStates = [NSMutableDictionary new];
          if (!me.componentNewer) me.componentNewer = [NSMutableDictionary new];
          me.componentNewer[formula] = v;
          if (v && !me.componentStates[formula]) me.componentStates[formula] = @"available";
          if (!v && brewOK) [me.componentStates removeObjectForKey:formula];
          status.stringValue = !brewOK ? @"Homebrew didn't answer" : v ? @"" : @"Up to date";
          [me showComponent:name];
        } else {
          status.stringValue = ahead < 0  ? @"GitHub didn't answer"
                               : ahead == 0 ? @"Up to date"
                                            : [NSString stringWithFormat:@"%ld newer on GitHub: with MacAndreas's updates",
                                                                         (long)ahead];
        }
      }
      if (me.componentsChecked) {
        void (^then)(void) = me.componentsChecked;
        me.componentsChecked = nil;
        then();
      }
    });
  });
}

- (void)showComponent:(NSString*)name {
  NSDictionary* row = self.componentRows[name];
  NSString* formula = ComponentFormulae()[name];
  if (!row || !formula) return;
  NSString* state = self.componentStates[formula], *v = self.componentNewer[formula];
  NSTextField* title = row[@"title"];
  title.attributedStringValue = state && v ? MarkNewer(row[@"plain"], row[@"shown"], [@"v" stringByAppendingString:v])
                                           : row[@"plain"];
  MacAndreasButton* b = row[@"update"];
  const BOOL downloaded = [state isEqualToString:@"downloaded"] || [state isEqualToString:@"installing"];
  b.hidden = !state;
  b.busy = [state isEqualToString:@"downloading"] || [state isEqualToString:@"installing"];
  b.title = [state isEqualToString:@"downloading"] ? @"Downloading"
            : [state isEqualToString:@"installing"] ? @"Installing"
            : downloaded                             ? @"Install Update"
                                                     : @"Download Update";
  b.symbolName = downloaded ? @"checkmark.circle" : @"arrow.down.circle";
  b.fill = downloaded ? DarkerColor(NSColor.systemGreenColor, 0.25) : ButtonBlueColor();
  b.enabled = !self.task || b.busy;
  b.toolTip = downloaded ? [NSString stringWithFormat:@"Installs %@ %@ (Homebrew keeps the one it replaces).", name, v ?: @""]
                         : [NSString stringWithFormat:@"Downloads %@ %@; Install Update then puts it in place.", name, v ?: @""];
  ((NSTextField*)row[@"status"]).hidden = state != nil || !((NSTextField*)row[@"status"]).stringValue.length;
}
- (void)componentPressed:(NSButton*)sender {
  NSString* formula = sender.identifier;
  NSString* state = self.componentStates[formula];
  if ([state isEqualToString:@"downloaded"]) [self updateComponent:sender];
  else if ([state isEqualToString:@"available"]) [self downloadComponent:formula then:nil];
}
- (NSString*)componentNameOf:(NSString*)formula {
  for (NSString* name in ComponentFormulae())
    if ([ComponentFormulae()[name] isEqualToString:formula]) return name;
  return formula;
}
- (void)downloadComponent:(NSString*)formula then:(void (^)(BOOL))then {
  if (!formula.length || self.task) return;
  self.componentStates[formula] = @"downloading";
  [self showComponent:[self componentNameOf:formula]];
  self.stepLabel.stringValue = [NSString stringWithFormat:@"Downloading %@", formula];
  __weak MacAndreasLauncher* weak = self;
  [self run:@"tools" args:@[ [kBrew stringByAppendingPathComponent:@"brew"], @"fetch", formula ] in:nil done:^(int status) {
    MacAndreasLauncher* me = weak;
    me.componentStates[formula] = status == 0 ? @"downloaded" : @"available";
    if (status != 0) me.problem.stringValue = @"Homebrew couldn't download it: Logs has its messages.";
    [me showComponent:[me componentNameOf:formula]];
    if (then) then(status == 0);
  }];
}
- (void)updateComponent:(NSButton*)sender {
  [self installComponent:sender.identifier then:nil];
}
- (void)installComponent:(NSString*)formula then:(void (^)(BOOL))then {
  if (!formula.length || self.task) return;
  self.stepLabel.stringValue = [NSString stringWithFormat:@"Updating %@", formula];
  if (!self.componentStates) self.componentStates = [NSMutableDictionary new];
  self.componentStates[formula] = @"installing";
  [self showComponent:[self componentNameOf:formula]];
  __weak MacAndreasLauncher* weak = self;
  [self run:@"tools" args:@[ [kBrew stringByAppendingPathComponent:@"brew"], @"upgrade", formula ] in:nil done:^(int status) {
    MacAndreasLauncher* me = weak;
    if (status != 0) me.problem.stringValue = @"Homebrew couldn't update it: Logs has its messages.";
    if (status == 0) {
      [me.componentStates removeObjectForKey:formula];
      [me.componentNewer removeObjectForKey:formula];
    } else {
      me.componentStates[formula] = @"downloaded";
    }
    for (NSString* name in me.componentRows.allKeys) {
      if (![ComponentFormulae()[name] isEqualToString:formula]) continue;
      NSDictionary* row = me.componentRows[name];
      NSString* v = BrewVersion(formula);
      NSMutableAttributedString* line = [row[@"plain"] mutableCopy];
      NSRange old = [line.string rangeOfString:@"  v"];
      if (old.location != NSNotFound && v.length) {
        NSRange end = [line.string rangeOfString:@"  " options:0 range:NSMakeRange(NSMaxRange(old), line.length - NSMaxRange(old))];
        const NSUInteger stop = end.location == NSNotFound ? line.length : end.location;
        [line replaceCharactersInRange:NSMakeRange(old.location + 3, stop - old.location - 3) withString:v];
        NSMutableDictionary* now = [row mutableCopy];
        now[@"plain"] = line;
        now[@"shown"] = [@"v" stringByAppendingString:v];
        me.componentRows[name] = now;
      }
      ((NSTextField*)row[@"status"]).stringValue = status == 0 ? @"Up to date" : @"";
      [me showComponent:name];
    }
    if (then) then(status == 0);
  }];
}

- (void)appUpdatePressed:(id)sender {
  if (self.appDownload) return;
  if ([self.appUpdateState isEqualToString:@"ready"] || self.toolsDownloaded.count) {
    [self installAppUpdate:sender];
    return;
  }
  if ([self.appUpdateState isEqualToString:@"available"] && self.appUpdateURL.length) {
    [self downloadAppUpdate:[NSURL URLWithString:self.appUpdateURL]];
    return;
  }
  [self checkAppUpdate:YES];
  [self checkUpdates:sender];
  [self checkComponents];
}

- (void)checkAppUpdate:(BOOL)now {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  if (self.appDownload || [self.appUpdateState isEqualToString:@"installing"]) return;
  self.appCheckManual = now;
  NSDictionary* known = [d dictionaryForKey:@"AppUpdateReady"];
  if ([known[@"build"] integerValue] > ThisBuild() && ThisBuild() > 0 &&
      [NSFileManager.defaultManager fileExistsAtPath:known[@"dmg"] ?: @""]) {
    self.appUpdateBuild = [known[@"build"] integerValue];
    self.appUpdateVersion = known[@"version"];
    self.appUpdateDMG = known[@"dmg"];
    self.appUpdateState = @"ready";
    [self showAppUpdate];
    if (!now) return;
  }
  NSDate* at = [d objectForKey:@"AppCheckedAt"];
  if (!now && [at isKindOfClass:NSDate.class] && [NSCalendar.currentCalendar isDateInToday:at] &&
      [d integerForKey:@"AppCurrentBuild"] == ThisBuild() && ThisBuild() > 0) {
    if (!self.appUpdateState) {
      self.appUpdateState = @"current";
      [self showAppUpdate];
    }
    return;
  }
  self.appCheckStarted = NSDate.date;
  self.appUpdateNote = nil;
  self.appUpToDateUntil = nil;
  if (![self.appUpdateState isEqualToString:@"ready"]) self.appUpdateState = @"checking";
  [self showAppUpdate];
  NSString* feed = [d stringForKey:@"UpdateFeed"];
  NSURL* url = feed.length ? ([feed hasPrefix:@"/"] ? [NSURL fileURLWithPath:feed] : [NSURL URLWithString:feed])
                           : [NSURL URLWithString:@"https://api.github.com/repos/Mac-Andreas/app/releases/tags/latest"];
  __weak MacAndreasLauncher* weak = self;
  if (url.isFileURL) {
    NSData* data = [NSData dataWithContentsOfURL:url];
    dispatch_async(dispatch_get_main_queue(), ^{ [weak gotAppRelease:data]; });
    return;
  }
  void (^api)(void) = ^{
    NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"MacAndreas" forHTTPHeaderField:@"User-Agent"];
    [[NSURLSession.sharedSession dataTaskWithRequest:req
                                   completionHandler:^(NSData* data, NSURLResponse* r, NSError* e) {
      const NSInteger code = [r isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)r).statusCode : 0;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (code == 403 || code == 429) weak.appUpdateNote = @"GitHub asks to wait before checking again (its hourly limit)";
        [weak gotAppRelease:data];
      });
    }] resume];
  };
  if (feed.length) return api();
  NSString* base = @"https://github.com/Mac-Andreas/app/releases/download/latest/";
  NSURLRequest* small = [NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:@"release.json"]]
                                         cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                     timeoutInterval:20];
  [[NSURLSession.sharedSession dataTaskWithRequest:small
                                 completionHandler:^(NSData* data, NSURLResponse* r, NSError* e) {
    const NSInteger code = [r isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)r).statusCode : 0;
    NSDictionary* j = code == 200 && data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![j isKindOfClass:NSDictionary.class] || [j[@"build"] integerValue] <= 0 || ![j[@"dmg"] isKindOfClass:NSString.class])
      return api();
    NSDictionary* asApi = @{
      @"name" : [NSString stringWithFormat:@"MacAndreas %@", j[@"version"] ?: @""],
      @"body" : [NSString stringWithFormat:@"Build: %@", j[@"build"]],
      @"assets" : @[ @{@"name" : j[@"dmg"], @"browser_download_url" : [base stringByAppendingString:j[@"dmg"]]} ],
    };
    NSData* as = [NSJSONSerialization dataWithJSONObject:asApi options:0 error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ [weak gotAppRelease:as]; });
  }] resume];
}

- (void)gotAppRelease:(NSData*)data {
  const NSTimeInterval wait = self.appCheckStarted ? 3 + self.appCheckStarted.timeIntervalSinceNow : 0;
  self.appCheckStarted = nil;
  if (wait > 0) {
    __weak MacAndreasLauncher* weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(),
                   ^{ [weak gotAppRelease:data]; });
    return;
  }
  NSDictionary* r = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  NSString* body = [r isKindOfClass:NSDictionary.class] && [r[@"body"] isKindOfClass:NSString.class] ? r[@"body"] : nil;
  const NSRange m = body ? [body rangeOfString:@"Build:\\s*[0-9]+" options:NSRegularExpressionSearch]
                         : NSMakeRange(NSNotFound, 0);
  if (m.location == NSNotFound) {
    if ([self.appUpdateState isEqualToString:@"ready"]) return;
    self.appUpdateState = @"failed";
    if (![self.appUpdateNote hasPrefix:@"GitHub asks"]) self.appUpdateNote = @"Couldn't check for updates (offline?)";
    [self showAppUpdate];
    return;
  }
  [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:@"AppCheckedAt"];
  NSString* digits = [[body substringWithRange:m] substringFromIndex:6];
  const NSInteger build = [digits stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].integerValue;
  NSDictionary* dmg = nil;
  for (NSDictionary* a in [r[@"assets"] isKindOfClass:NSArray.class] ? r[@"assets"] : @[])
    if ([a isKindOfClass:NSDictionary.class] && [a[@"name"] hasSuffix:@".dmg"]) dmg = a;
  NSString* version = [dmg[@"name"] stringByDeletingPathExtension];
  if ([version hasPrefix:@"MacAndreas-"]) version = [version substringFromIndex:11];
  if (!version.length) version = [r[@"name"] isKindOfClass:NSString.class] ? r[@"name"] : @"";
  const BOOL failed = build == [NSUserDefaults.standardUserDefaults integerForKey:@"BadBuild"] && !self.appCheckManual;
  if (ThisBuild() == 0 || build <= ThisBuild() || !dmg[@"browser_download_url"] || failed) {
    self.appUpdateState = @"current";
    [NSUserDefaults.standardUserDefaults setInteger:ThisBuild() forKey:@"AppCurrentBuild"];
    self.appUpToDateUntil = [NSDate dateWithTimeIntervalSinceNow:10];
    __weak MacAndreasLauncher* weakMe = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10.05 * NSEC_PER_SEC)), dispatch_get_main_queue(),
                   ^{ [weakMe showAppUpdate]; });
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"AppUpdateReady"];
    for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:UpdatesDir() error:nil])
      [NSFileManager.defaultManager removeItemAtPath:[UpdatesDir() stringByAppendingPathComponent:f] error:nil];
    [self showAppUpdate];
    return;
  }
  if ([self.appUpdateState isEqualToString:@"ready"] && self.appUpdateBuild == build) {
    [self showAppUpdate];
    return;
  }
  self.appUpdateBuild = build;
  self.appUpdateVersion = version;
  if (self.appCheckManual || [NSUserDefaults.standardUserDefaults boolForKey:kNoAutoUpdateKey]) {
    self.appUpdateURL = dmg[@"browser_download_url"];
    self.appUpdateState = @"available";
    [self showAppUpdate];
    return;
  }
  self.appAutoInstall = YES;
  [self downloadAppUpdate:[NSURL URLWithString:dmg[@"browser_download_url"]]];
}

- (void)downloadAppUpdate:(NSURL*)url {
  NSFileManager* fm = NSFileManager.defaultManager;
  [fm createDirectoryAtPath:UpdatesDir() withIntermediateDirectories:YES attributes:nil error:nil];
  NSString* dmg = [UpdatesDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"MacAndreas-%ld.dmg",
                                                                                          (long)self.appUpdateBuild]];
  self.appUpdatePercent = 0;
  self.appUpdateState = @"downloading";
  MacAndreasDownload* dl = [MacAndreasDownload new];
  dl.destination = dmg;
  __weak MacAndreasLauncher* weak = self;
  dl.progress = ^(int64_t done, int64_t total) {
    weak.appUpdatePercent = total > 0 ? (NSInteger)(100 * done / total) : 0;
    [weak showAppUpdate];
  };
  dl.done = ^(NSString* path, NSString* error) {
    MacAndreasLauncher* me = weak;
    me.appDownload = nil;
    if (!path) {
      me.appUpdateState = @"failed";
      me.appUpdateNote = @"The update couldn't be downloaded (offline?)";
      [me showAppUpdate];
      return;
    }
    const NSInteger want = me.appUpdateBuild;
    NSString* bundleID = NSBundle.mainBundle.bundleIdentifier;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      NSTask* t = [NSTask new];
      t.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
      t.arguments = @[ @"-c", kReadUpdate, @"read-update", path ];
      NSPipe* out = [NSPipe pipe];
      t.standardOutput = out;
      t.standardError = [NSFileHandle fileHandleWithNullDevice];
      NSString* said = @"";
      if ([t launchAndReturnError:nil]) {
        said = [[NSString alloc] initWithData:[out.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
        [t waitUntilExit];
      }
      NSArray* lines = [said componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
      const BOOL ok = lines.count >= 2 && [lines[0] integerValue] == want && [lines[1] isEqualToString:bundleID];
      dispatch_async(dispatch_get_main_queue(), ^{
        if (!ok) {
          [NSFileManager.defaultManager removeItemAtPath:path error:nil];
          me.appUpdateState = @"failed";
          me.appUpdateNote = @"The update didn't check out: not installed";
        } else {
          me.appUpdateDMG = path;
          me.appUpdateState = @"ready";
          [NSUserDefaults.standardUserDefaults
              setObject:@{@"build" : @(want), @"version" : me.appUpdateVersion ?: @"", @"dmg" : path}
                 forKey:@"AppUpdateReady"];
        }
        [me showAppUpdate];
        me.appAutoInstall = NO;
      });
    });
  };
  self.appDownload = dl;
  [dl start:url];
  [self showAppUpdate];
}

- (void)installAppUpdate:(id)sender {
  if ((!self.appUpdateDMG && !self.toolsDownloaded.count) || self.appDownload) return;
  if (self.task) {
    [self showAppUpdate];
    return;
  }
  self.updateAndReopen = YES;
  self.appUpdateState = self.appUpdateDMG ? @"installing" : self.appUpdateState;
  [self showAppUpdate];
  [NSApp terminate:nil];
}
- (NSArray<NSString*>*)toolsDownloaded {
  NSMutableArray* out = [NSMutableArray new];
  for (NSString* formula in self.componentStates)
    if ([self.componentStates[formula] isEqualToString:@"downloaded"]) [out addObject:formula];
  return [out sortedArrayUsingSelector:@selector(compare:)];
}
- (void)updateOnQuit {
  if (self.updatesOnQuitStarted) return;
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  const BOOL all = self.updateAndReopen;
  const BOOL appReady = self.appUpdateDMG.length &&
                        ([self.appUpdateState isEqualToString:@"ready"] || [self.appUpdateState isEqualToString:@"installing"]) &&
                        [NSFileManager.defaultManager fileExistsAtPath:self.appUpdateDMG];
  NSString* dmg = appReady && (all || ![d boolForKey:kNoAutoUpdateKey]) ? self.appUpdateDMG : @"";
  NSArray* tools = all || [d boolForKey:kAutoUpdateToolsKey] ? self.toolsDownloaded : @[];
  if (!dmg.length && !tools.count) {
    if (all) [self relaunch:NSBundle.mainBundle.bundlePath];
    return;
  }
  self.updatesOnQuitStarted = YES;
  NSFileManager* fm = NSFileManager.defaultManager;
  [fm createDirectoryAtPath:TaskLogsDir() withIntermediateDirectories:YES attributes:nil error:nil];
  NSString* stamp = [LogClock(NSDate.date) stringByReplacingOccurrencesOfString:@":" withString:@"."];
  NSString* log = [TaskLogsDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@.log", stamp, TaskName(@"update")]];
  NSDictionary* info = NSBundle.mainBundle.infoDictionary;
  NSString* head = [NSString stringWithFormat:@"MacAndreas %@ (Build %@): %@, started %@\n",
                                              info[@"CFBundleShortVersionString"] ?: @"", info[@"CFBundleVersion"] ?: @"",
                                              TaskName(@"update"), LogClock(NSDate.date)];
  [head writeToFile:log atomically:NO encoding:NSUTF8StringEncoding error:nil];
  NSString* name = [NSString stringWithFormat:@"MacAndreas-%@-%@.app", info[@"CFBundleShortVersionString"] ?: @"0",
                                              info[@"CFBundleVersion"] ?: @"0"];
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
  t.arguments = @[ @"-c", kUpdateOnQuit, @"update", [NSString stringWithFormat:@"%d", getpid()], AppPathForUpdate(),
                   all ? @"1" : @"0", log, [tools componentsJoinedByString:@" "], dmg,
                   [NSString stringWithFormat:@"%ld", (long)self.appUpdateBuild], AppBackupsDir(), name ];
  NSMutableDictionary* env = [NSProcessInfo.processInfo.environment mutableCopy];
  env[@"INSTALL"] = kInstallApp;
  env[@"PATH"] = [kBrew stringByAppendingString:@":/usr/bin:/bin:/usr/sbin:/sbin"];
  t.environment = env;
  t.standardOutput = t.standardError = [NSFileHandle fileHandleWithNullDevice];
  [t launchAndReturnError:nil];
  if (dmg.length) [d removeObjectForKey:@"AppUpdateReady"];
}

- (void)installApp:(NSString*)source build:(NSInteger)build {
  NSDictionary* info = NSBundle.mainBundle.infoDictionary;
  NSString* name = [NSString stringWithFormat:@"MacAndreas-%@-%@.app", info[@"CFBundleShortVersionString"] ?: @"0",
                                              info[@"CFBundleVersion"] ?: @"0"];
  NSString* app = AppPathForUpdate();
  self.appUpdateState = @"installing";
  [self showAppUpdate];
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
  t.arguments = @[ @"-c", kInstallApp, @"install", app, source, [NSString stringWithFormat:@"%ld", (long)build],
                   AppBackupsDir(), name ];
  NSPipe* err = [NSPipe pipe];
  t.standardError = err;
  t.standardOutput = [NSFileHandle fileHandleWithNullDevice];
  __weak MacAndreasLauncher* weak = self;
  t.terminationHandler = ^(NSTask* done) {
    NSData* said = [err.fileHandleForReading readDataToEndOfFile];
    dispatch_async(dispatch_get_main_queue(), ^{
      MacAndreasLauncher* me = weak;
      if (done.terminationStatus != 0) {
        NSString* why = [[[NSString alloc] initWithData:said encoding:NSUTF8StringEncoding]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        me.appUpdateState = @"failed";
        me.appUpdateNote = why.length ? [why componentsSeparatedByString:@"\n"].lastObject : @"The update couldn't be installed";
        [me showAppUpdate];
        [me fillSettings];
        return;
      }
      [NSUserDefaults.standardUserDefaults removeObjectForKey:@"AppUpdateReady"];
      [me relaunch:app];
    });
  };
  if (![t launchAndReturnError:nil]) {
    self.appUpdateState = @"failed";
    self.appUpdateNote = @"The update couldn't be installed";
    [self showAppUpdate];
  }
}

- (void)relaunch:(NSString*)app {
  NSString* marker = [NSUserDefaults.standardUserDefaults stringForKey:@"UpdateRelaunchMarker"];
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
  t.arguments = @[ @"-c", @"while kill -0 \"$1\" 2> /dev/null; do sleep 0.2; done; exec \"$2\" \"$3\"", @"relaunch",
                   [NSString stringWithFormat:@"%d", getpid()], marker.length ? @"/usr/bin/touch" : @"/usr/bin/open",
                   marker.length ? marker : app ];
  t.standardOutput = t.standardError = [NSFileHandle fileHandleWithNullDevice];
  [t launchAndReturnError:nil];
  [NSApp terminate:nil];
}

- (void)goToFirstModUpdate:(id)sender {
  NSView* row = self.followRows[self.firstModUpdate ?: @""];
  if (!row) return;
  for (NSInteger i = 0; i < self.tabs.numberOfTabViewItems; i++)
    if ([row isDescendantOf:[self.tabs tabViewItemAtIndex:i].view]) [self selectTab:i];
  for (MacAndreasPageSearch* s in self.pageSearches.allValues)
    if ([row isDescendantOf:s.page] && row.hiddenOrHasHiddenAncestor) [s clear];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
    [row.window layoutIfNeeded];
    NSRect r = NSInsetRect(row.bounds, 0, -24);
    [row scrollRectToVisible:r];
    row.wantsLayer = YES;
    row.layer.cornerRadius = 6;
    CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"backgroundColor"];
    a.fromValue = (id)[NSColor.controlAccentColor colorWithAlphaComponent:0.28].CGColor;
    a.toValue = (id)NSColor.clearColor.CGColor;
    a.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0.8 : 1.6;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
    [row.layer addAnimation:a forKey:@"lit"];
  });
}

NSString* UpdatePartFile(NSString* repo) {
  NSDictionary* names = @{
    @"CookiePLMonster/SilentPatch" : @".silentpatchsa.zip", @"aap/skygfx" : @".skygfx.zip",
    @"cleolibrary/CLEO5" : @".cleo.zip", @"JuniorDjjr/CLEOPlus" : @".cleoplus.cleo",
  };
  if (NSString* n = names[repo]) return [PacksCache() stringByAppendingPathComponent:n];
  for (const Extra& x : kGitHubMods)
    if ([x.follow isEqualToString:repo] && x.pack)
      return [PacksCache() stringByAppendingPathComponent:[NSString stringWithFormat:@".github-%@.zip", x.pack]];
  return nil;
}
- (void)tickUpdates {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  for (NSString* repo in self.updating) {
    MacAndreasProgress* bar = self.updateBars[repo];
    const double size = [[d dictionaryForKey:[@"Latest." stringByAppendingString:repo]][@"size"] doubleValue];
    NSString* part = UpdatePartFile(repo);
    NSDictionary* at = part ? [NSFileManager.defaultManager attributesOfItemAtPath:part error:nil] : nil;
    if (size > 0 && at) {
      bar.indeterminate = NO;
      bar.doubleValue = std::min(0.9, 0.9 * [at[NSFileSize] doubleValue] / size);
    } else if (size > 0 && bar.doubleValue > 0) {
      bar.indeterminate = NO;
      bar.doubleValue = std::max(bar.doubleValue, 0.92);
    } else {
      bar.indeterminate = YES;
    }
  }
}

- (void)updateAllMods:(id)sender {
  if (self.task) return;
  [self updateMods:sender];
}

struct CacheKind {
  NSString* dir;
  NSString* title;
  NSString* about;
  NSString* warning;
  NSString* ask;
};
const CacheKind kCaches[] = {
    {@"packs", @"Downloaded mods", @"The mods' archives: downloaded again when they're needed.", nil,
     @"Clear the downloaded mods?"},
    {@"downgrader", @"The downgrader's patches", @"Open Downgrader's patches: downloaded again to downgrade.",
     nil, @"Clear the downgrader's patches?"},
    {@"xwin", @"The Windows toolchain", @"Microsoft's C++ runtime and SDK for the plugins: downloaded again.", nil,
     @"Clear the Windows toolchain?"},
    {@"game", @"The downgraded copy", @"Your game's downgraded copy: Downgrade makes it again before Compile SA.", nil,
     @"Clear the downgraded copy?"},
    {@"updates", @"Updates", @"MacAndreas updates downloaded: downloaded again when one is out.", nil,
     @"Clear the updates?"},
    {@"unpacked", @"Unpacked mods", @"The mods' archives as unpacked to build their packs: unpacked again when needed.",
     nil, @"Clear the unpacked mods?"},
    {@"kept-builds", @"Older builds", @"The builds kept from before the newest (Build tab, Builds): Play starts the newest.",
     nil, @"Clear the older builds?"},
    {@"build", @"The build", @"The translated and compiled game.",
     @"The next Compile SA starts from scratch: that takes hours.", @"Clear the build?"},
};
NSString* BuildsDir();
NSString* CacheKindPath(NSString* name) {
  if ([name isEqualToString:@"unpacked"]) return [CachesDir() stringByAppendingPathComponent:@"build/work/packs"];
  if ([name isEqualToString:@"kept-builds"]) return BuildsDir();
  return [CachesDir() stringByAppendingPathComponent:name];
}

int SysctlInt(const char* name) {
  int v = 0;
  size_t n = sizeof v;
  return sysctlbyname(name, &v, &n, nullptr, 0) == 0 ? v : 0;
}
int MacCores() {
  return std::max(1, SysctlInt("hw.physicalcpu"));
}
int MacThreads() {
  return std::max(MacCores(), SysctlInt("hw.logicalcpu"));
}
int MacMemoryGB() {
  return int(NSProcessInfo.processInfo.physicalMemory / 1073741824ull);
}
int MemoryForBuildGB() {
  return std::max(1, MacMemoryGB() - 2);
}
int ChosenOf(NSString* key, int most) {
  const NSInteger v = [NSUserDefaults.standardUserDefaults integerForKey:key];
  return v > 0 && v < most ? int(v) : most;
}
- (void)addCompilerCardTo:(NSStackView*)page width:(CGFloat)cardWidth {
  const CGFloat rowWidth = cardWidth - 36;
  NSStackView* card = [self addCardTo:page title:@"Compiler Settings" subtitle:@" " symbol:@"cpu" width:cardWidth];
  self.compileSummary = [self part:@"subtitle" ofCard:card];
  const int cores = MacCores(), threads = MacThreads(), memory = MemoryForBuildGB();
  const int fast = SysctlInt("hw.perflevel0.physicalcpu"), slow = SysctlInt("hw.perflevel1.physicalcpu");
  NSPopUpButton* (^menu)(NSString*, int, NSString*, NSString*) = ^NSPopUpButton*(NSString* key, int most, NSString* all,
                                                                               NSString* unit) {
    NSPopUpButton* m = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (int n = most; n >= 1; n--) {
      [m addItemWithTitle:n == most ? all : [NSString stringWithFormat:unit, n]];
      m.lastItem.tag = n == most ? 0 : n;
    }
    [m selectItemWithTag:ChosenOf(key, most) == most ? 0 : ChosenOf(key, most)];
    m.target = self;
    m.action = @selector(compilerChanged:);
    return m;
  };
  self.coresMenu = menu(kCoresKey, cores,
                        fast && slow ? [NSString stringWithFormat:@"All %d (%d performance, %d efficiency)", cores, fast, slow]
                                     : [NSString stringWithFormat:@"All %d", cores],
                        @"%d");
  [self addRow:@"Cores" credit:nil about:@"How many of your Mac's cores the build may use."
       control:self.coresMenu indent:0 to:card width:rowWidth];
  self.threadsMenu = menu(kThreadsKey, threads, [NSString stringWithFormat:@"All %d", threads], @"%d");
  [self addRow:@"Threads" credit:nil about:@"How many files are translated and compiled at once."
       control:self.threadsMenu indent:0 to:card width:rowWidth];
  self.memoryMenu = menu(kMemoryGBKey, memory, [NSString stringWithFormat:@"%d GB (the most)", memory], @"%d GB");
  [self addRow:@"Memory" credit:nil
         about:[NSString stringWithFormat:@"What the compiles may use of your Mac's %d GB; macOS keeps the rest.", MacMemoryGB()]
       control:self.memoryMenu indent:0 to:card width:rowWidth];
  self.gpuMenu = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  [self.gpuMenu addItemsWithTitles:@[ @"MacAndreas's Own", @"The Whole Mac" ]];
  [self.gpuMenu selectItemAtIndex:[NSUserDefaults.standardUserDefaults boolForKey:kWholeMacGpuKey] ? 1 : 0];
  self.gpuMenu.target = self;
  self.gpuMenu.action = @selector(gpuShownChanged:);
  [self addRow:@"GPU" credit:nil about:@"What the GPU dial counts: MacAndreas's and the game's own GPU time, or all the Mac's."
       control:self.gpuMenu indent:0 to:card width:rowWidth];
  [self showCompilerSettings];
}
- (void)gpuShownChanged:(NSPopUpButton*)sender {
  [NSUserDefaults.standardUserDefaults setBool:sender.indexOfSelectedItem == 1 forKey:kWholeMacGpuKey];
}
- (void)showCompilerSettings {
  const int threads = std::min(ChosenOf(kCoresKey, MacCores()), ChosenOf(kThreadsKey, MacThreads()));
  const int memory = ChosenOf(kMemoryGBKey, MemoryForBuildGB());
  const int jobs = std::max(1, std::min(threads, memory * 2));
  self.compileSummary.stringValue =
      [NSString stringWithFormat:threads == 1 ? jobs == 1 ? @"Translates on %d thread and compiles %d file at a time."
                                                          : @"Translates on %d thread and compiles %d files at a time."
                                              : jobs == 1 ? @"Translates on %d threads and compiles %d file at a time."
                                                          : @"Translates on %d threads and compiles %d files at a time.",
                                 threads, jobs];
}
- (void)compilerChanged:(NSPopUpButton*)sender {
  NSString* key = sender == self.coresMenu ? kCoresKey : sender == self.threadsMenu ? kThreadsKey : kMemoryGBKey;
  [NSUserDefaults.standardUserDefaults setInteger:sender.selectedTag forKey:key];
  [self showCompilerSettings];
}

- (void)addDateCardTo:(NSStackView*)page width:(CGFloat)cardWidth {
  const CGFloat rowWidth = cardWidth - 36;
  NSStackView* card = [self addCardTo:page title:@"Language & Region" subtitle:@" " symbol:@"globe" width:cardWidth];
  self.dateSample = [self part:@"subtitle" ofCard:card];
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  self.languageMenu = [[MacAndreasSearchPopUp alloc] initWithFrame:NSZeroRect pullsDown:NO];
  NSString* macs = nil;
  for (NSString* l in NSLocale.preferredLanguages) {
    NSString* code = [[l componentsSeparatedByString:@"-"].firstObject lowercaseString];
    if ([code isEqualToString:@"en"] || Languages()[code]) {
      macs = [code isEqualToString:@"en"] ? (Languages()[l] ?: @"English") : Languages()[code];
      break;
    }
  }
  [self.languageMenu addItemWithTitle:[NSString stringWithFormat:@"Your Mac's (%@)", macs ?: @"English"]];
  self.languageMenu.lastItem.representedObject = @"";
  [self.languageMenu.menu addItem:NSMenuItem.separatorItem];
  NSLocale* english = [NSLocale localeWithLocaleIdentifier:@"en_GB"];
  NSMutableArray<NSArray*>* langs = [NSMutableArray arrayWithObject:@[ @"English (UK)", @"en" ]];
  [Languages() enumerateKeysAndObjectsUsingBlock:^(NSString* code, NSString* name, BOOL*) {
    if ([code hasPrefix:@"en-"]) {
      [langs addObject:@[ name, code ]];
      return;
    }
    NSString* en = [code isEqualToString:@"pt"] ? @"Portuguese, Brazil"
                                                 : CommaName([english localizedStringForLocaleIdentifier:code] ?: code);
    [langs addObject:@[ [NSString stringWithFormat:@"%@ (%@)", en, CommaName(name)], code ]];
  }];
  [langs sortUsingComparator:^NSComparisonResult(NSArray* a, NSArray* b) { return [a[0] localizedStandardCompare:b[0]]; }];
  for (NSArray* l in langs) {
    NSMenuItem* item = [[NSMenuItem alloc] init];
    item.attributedTitle = [[NSAttributedString alloc] initWithString:l[0]];
    item.representedObject = l[1];
    [self.languageMenu.menu addItem:item];
  }
  [self.languageMenu.menu addItem:NSMenuItem.separatorItem];
  [self.languageMenu addItemWithTitle:@"More Languages"];
  self.languageMenu.lastItem.representedObject = @"more";
  [self showAppLanguage];
  self.languageMenu.target = self;
  self.languageMenu.action = @selector(languageChanged:);
  [self addRow:@"Language" credit:nil about:nil control:self.languageMenu indent:0 to:card width:rowWidth];
  self.appLanguageStatus = OneLine(Note(@"", rowWidth - 120));
  self.appLanguageCancel = [MacAndreasButton buttonWithTitle:@"Cancel" symbol:@"stop.fill" large:NO target:self
                                                      action:@selector(translate:)];
  self.appLanguageCancel.fill = StopRed();
  NSView* gap = [NSView new];
  [gap setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.appLanguageLine = [NSStackView stackViewWithViews:@[ self.appLanguageStatus, gap, self.appLanguageCancel ]];
  self.appLanguageLine.alignment = NSLayoutAttributeCenterY;
  self.appLanguageLine.spacing = 12;
  FluidC(self.appLanguageLine, rowWidth).active = YES;
  self.appLanguageBar = [MacAndreasProgress new];
  FluidC(self.appLanguageBar, rowWidth).active = YES;
  [self.appLanguageBar.heightAnchor constraintEqualToConstant:6].active = YES;
  NSStackView* box = [card.identifier isEqualToString:@"boxed"] ? self.lastBoxRows : card;
  for (NSView* v in @[ self.appLanguageLine, self.appLanguageBar ]) {
    v.hidden = YES;
    [box addArrangedSubview:v];
  }
  [box setCustomSpacing:8 afterView:self.appLanguageLine];
  [box setCustomSpacing:14 afterView:self.appLanguageBar];
  NSPopUpButton* (^menu)(void) = ^NSPopUpButton* {
    NSPopUpButton* m = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    m.target = self;
    m.action = @selector(datesChanged:);
    return m;
  };
  self.regionMenu = menu();
  NSLocale* here = NSLocale.currentLocale;
  NSString* mine = here.countryCode ?: @"";
  [self.regionMenu addItemWithTitle:[NSString stringWithFormat:@"Your Mac's (%@)",
                                                               [here localizedStringForCountryCode:mine] ?: mine]];
  self.regionMenu.lastItem.representedObject = @"";
  NSMutableArray<NSArray*>* regions = [NSMutableArray new];
  for (NSString* cc in NSLocale.ISOCountryCodes) {
    NSString* name = [here localizedStringForCountryCode:cc];
    if (name.length) [regions addObject:@[ name, cc ]];
  }
  [regions sortUsingComparator:^NSComparisonResult(NSArray* a, NSArray* b) { return [a[0] localizedStandardCompare:b[0]]; }];
  [self.regionMenu.menu addItem:NSMenuItem.separatorItem];
  for (NSArray* r in regions) {
    [self.regionMenu addItemWithTitle:r[0]];
    self.regionMenu.lastItem.representedObject = r[1];
  }
  NSString* region = [d stringForKey:kRegionKey] ?: @"";
  for (NSMenuItem* i in self.regionMenu.itemArray)
    if ([i.representedObject isEqual:region]) [self.regionMenu selectItem:i];
  [self addRow:@"Region" credit:nil about:nil control:self.regionMenu indent:0 to:card width:rowWidth];
  self.dateFormatMenu = menu();
  [self addRow:@"Date" credit:nil about:nil control:self.dateFormatMenu indent:0 to:card width:rowWidth];
  self.dateJoinMenu = menu();
  for (NSString* j in @[ @"at", @"@" ]) {
    NSString* shown = j;
    if ([j isEqualToString:@"at"]) {
      NSString* t = [[Tr(@"{1} at {2}") stringByReplacingOccurrencesOfString:@"{1}" withString:@""]
          stringByReplacingOccurrencesOfString:@"{2}" withString:@""];
      t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
      if (t.length || ![Tr(@"{1} at {2}") isEqualToString:@"{1} at {2}"]) shown = t.length ? t : @"–";
    }
    [self.dateJoinMenu addItemWithTitle:shown];
    self.dateJoinMenu.lastItem.representedObject = j;
  }
  [self.dateJoinMenu selectItemAtIndex:[[d stringForKey:kDateJoinKey] isEqualToString:@"@"] ? 1 : 0];
  [self addRow:@"Between Date and Time" credit:nil about:nil control:self.dateJoinMenu indent:0 to:card width:rowWidth];
  self.clockMenu = menu();
  [self addRow:@"Time" credit:nil about:nil control:self.clockMenu indent:0 to:card width:rowWidth];
  [self fillDateMenus];
}

- (void)fillDateMenus {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSDate* now = NSDate.date;
  NSString* chosen = [d stringForKey:kDateFormatKey] ?: kDateFormats[0];
  [self.dateFormatMenu removeAllItems];
  for (NSString* f in kDateFormats) {
    const BOOL region = [f isEqualToString:@"region"];
    NSString* pattern = region ? RegionDateFormat(RegionLocale()) : f;
    NSString* sample = [Formatter(pattern) stringFromDate:now];
    [self.dateFormatMenu addItemWithTitle:region ? [NSString stringWithFormat:@"Your region's (%@)", sample] : sample];
    self.dateFormatMenu.lastItem.representedObject = f;
    if (region) [self.dateFormatMenu.menu insertItem:NSMenuItem.separatorItem atIndex:self.dateFormatMenu.numberOfItems - 1];
    if ([f isEqualToString:chosen]) [self.dateFormatMenu selectItem:self.dateFormatMenu.lastItem];
  }
  [self.clockMenu removeAllItems];
  for (NSNumber* h in @[ @12, @24 ]) {
    [self.clockMenu addItemWithTitle:[NSString stringWithFormat:@"%@-hour (%@)", h,
                                                                [Formatter(h.intValue == 24 ? @"HH:mm" : @"h:mma")
                                                                    stringFromDate:now]]];
    self.clockMenu.lastItem.representedObject = h;
  }
  [self.clockMenu selectItemAtIndex:[d integerForKey:kClockKey] == 24 ? 1 : 0];
  self.dateSample.stringValue = [@"Shown as: " stringByAppendingString:DateTimeText(now)];
}

- (void)offerMacLanguage {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  if (self.languageOffer || !self.updatesColumn || [d boolForKey:@"LanguageOfferOff"] || self.translateKind) return;
  NSString* code = MacLanguage();
  if (!code || [ShownLanguage() isEqualToString:AppLanguageCode(code)]) return;
  NSString* english = TranslatableLanguage(code)[@"name"] ?: code;
  NSString* native = NativeName(code);
  NSString* name = native.length ? [NSString stringWithFormat:@"%@ (%@)", native, english] : english;
  NSTextField* line = [NSTextField labelWithString:@"Detected a supported language. Change?"];
  line.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  line.textColor = NSColor.secondaryLabelColor;
  MacAndreasButton* change = [MacAndreasButton buttonWithTitle:[NSString stringWithFormat:@"Change to %@", name]
                                                         symbol:nil large:NO target:nil action:nil];
  change.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium];
  change.fill = ButtonBlueColor();
  NSButton* never = [NSButton checkboxWithTitle:@"Don't show again" target:nil action:nil];
  never.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  NSButton* close = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"xmark.circle.fill"
                                                       accessibilityDescription:@"Close"]
                                       target:nil
                                       action:nil];
  close.bordered = NO;
  close.contentTintColor = NSColor.secondaryLabelColor;
  close.toolTip = @"Closes it: offered again when MacAndreas opens next, unless Don't show again is ticked.";
  NSStackView* top = [NSStackView stackViewWithViews:@[ line, close ]];
  top.spacing = 6;
  top.alignment = NSLayoutAttributeCenterY;
  NSStackView* row = [NSStackView stackViewWithViews:@[ change, never ]];
  row.orientation = NSUserInterfaceLayoutOrientationVertical;
  row.alignment = NSLayoutAttributeTrailing;
  row.spacing = 4;
  NSStackView* offer = [NSStackView stackViewWithViews:@[ top, row ]];
  offer.orientation = NSUserInterfaceLayoutOrientationVertical;
  offer.alignment = NSLayoutAttributeTrailing;
  offer.spacing = 4;
  [offer setCustomSpacing:4 afterView:row];
  __weak MacAndreasLauncher* weak = self;
  void (^gone)(void) = ^{
    MacAndreasLauncher* me = weak;
    [me.updatesColumn removeView:me.languageOffer];
    me.languageOffer = nil;
    me.offerActions = nil;
    [me fitWindow];
  };
  self.offerActions = @[
    [MacAndreasBlockTarget with:^{
      MacAndreasLauncher* me = weak;
      gone();
      if (AppHasLanguage(code)) {
        [NSUserDefaults.standardUserDefaults setObject:AppLanguageCode(code) forKey:kAppLanguageKey];
        [me showAppLanguage];
        [me offerReopen];
      } else {
        [me startTranslation:@"app" code:code];
      }
    }],
    [MacAndreasBlockTarget with:^{
      MacAndreasLauncher* me = weak;
      if (never.state != NSControlStateValueOn) {
        gone();
        return;
      }
      [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"LanguageOfferOff"];
      line.stringValue = @"It won't show from the next opening. You can change the language in App Settings.";
      row.hidden = YES;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (weak.languageOffer == offer) gone();
      });
      (void)me;
    }],
  ];
  change.target = self.offerActions[0];
  change.action = @selector(fire:);
  close.target = self.offerActions[1];
  close.action = @selector(fire:);
  self.languageOffer = offer;
  [self.updatesColumn insertArrangedSubview:offer atIndex:0];
  [self.updatesColumn setCustomSpacing:8 afterView:offer];
  [self fitWindow];
}

- (void)languageChanged:(NSPopUpButton*)sender {
  NSString* code = sender.selectedItem.representedObject;
  if ([code isEqual:@"more"]) {
    [self showAppLanguage];
    [self moreLanguages];
    return;
  }
  if ([code length]) [NSUserDefaults.standardUserDefaults setObject:code forKey:kAppLanguageKey];
  else [NSUserDefaults.standardUserDefaults removeObjectForKey:kAppLanguageKey];
  [self offerReopen];
}
- (void)showAppLanguage {
  NSString* chosen = [NSUserDefaults.standardUserDefaults stringForKey:kAppLanguageKey] ?: @"";
  NSMenuItem* found = nil;
  for (NSMenuItem* i in self.languageMenu.itemArray)
    if ([i.representedObject isEqual:chosen]) found = i;
  if (!found && chosen.length) {
    found = [[NSMenuItem alloc] init];
    found.attributedTitle = [[NSAttributedString alloc] initWithString:ListName(chosen)];
    found.representedObject = chosen;
    [self.languageMenu.menu insertItem:found atIndex:self.languageMenu.numberOfItems - 2];
  }
  if (found) [self.languageMenu selectItem:found];
}
- (void)offerReopen {
  if (self.task || self.translateKind) {
    NSAlert* a = [NSAlert new];
    a.messageText = @"The language changes the next time MacAndreas opens.";
    [a addButtonWithTitle:@"OK"];
    [a beginSheetModalForWindow:self.window completionHandler:nil];
    return;
  }
  [MacAndreasAsk ask:self.window
               title:@"Open MacAndreas again in this language?"
                text:@"The language changes when MacAndreas opens again."
                left:@"Later"
          leftSymbol:@"clock"
               right:@"Open Again"
         rightSymbol:@"arrow.clockwise"
                done:^(BOOL now) {
                  if (now && !self.task) [self relaunch:NSBundle.mainBundle.bundlePath];
                }];
}

- (void)launchUpdates {
  static BOOL once = NO;
  if (once) return;
  once = YES;
  self.launchStep = 0;
  self.launchStepAt = NSDate.timeIntervalSinceReferenceDate;
  self.launchTimer = [NSTimer timerWithTimeInterval:0.5 target:self selector:@selector(launchTick) userInfo:nil repeats:YES];
  [NSRunLoop.mainRunLoop addTimer:self.launchTimer forMode:NSRunLoopCommonModes];
}
- (void)launchNext:(NSInteger)step {
  self.launchStep = step;
  self.launchStepAt = NSDate.timeIntervalSinceReferenceDate;
}
- (void)launchTick {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  const NSTimeInterval waited = NSDate.timeIntervalSinceReferenceDate - self.launchStepAt;
  if (self.launchSkipped) return [self endLaunchUpdates];
  switch (self.launchStep) {
    case 0:
      return [self launchNext:1];
    case 1: {
      if ([d boolForKey:kNoAutoUpdateModsKey] || !self.isBuilt || !self.gameDir.length) return [self launchNext:3];
      if (self.modChecksLeft > 0 && waited < 20) return;
      NSMutableArray* names = [NSMutableArray new];
      for (const Followed& f : kFollowed)
        if (NewerVersion([d dictionaryForKey:[@"Latest." stringByAppendingString:f.repo]][@"tag"], [self installedOf:f]))
          [names addObject:f.name];
      if (!names.count || self.task) return [self launchNext:3];
      [self updateMods:nil];
      return [self launchNext:2];
    }
    case 2:
      if (self.task || self.updating.count) return;
      return [self launchNext:3];
    case 3: {
      if (![d boolForKey:kAutoUpdateToolsKey] || !self.componentRows.count) return [self launchNext:5];
      if (!self.launchToolsAsked) {
        self.launchToolsAsked = YES;
        __weak MacAndreasLauncher* weak = self;
        self.componentsChecked = ^{
          MacAndreasLauncher* me = weak;
          me.launchTools = [NSMutableArray new];
          for (NSString* formula in me.componentNewer)
            if (me.componentNewer[formula].length) [me.launchTools addObject:formula];
          [me launchNext:4];
        };
        [self checkComponents];
      } else if (waited > 120) {
        [self launchNext:5];
      }
      return;
    }
    case 4: {
      if (self.task) return;
      NSString* next = self.launchTools.firstObject;
      if (!next) return [self launchNext:5];
      [self.launchTools removeObjectAtIndex:0];
      __weak MacAndreasLauncher* weak = self;
      [self downloadComponent:next then:^(BOOL) { [weak showAppUpdate]; }];
      return;
    }
    default:
      return [self endLaunchUpdates];
  }
}
- (void)showSplash:(NSString*)status progress:(double)fraction {
  if (!self.splash) {
    NSPanel* p = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 440, 250) styleMask:NSWindowStyleMaskBorderless
                                              backing:NSBackingStoreBuffered defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.hasShadow = YES;
    p.level = NSFloatingWindowLevel;
    p.releasedWhenClosed = NO;
    p.movableByWindowBackground = YES;
    p.hidesOnDeactivate = NO;
    NSVisualEffectView* back = [NSVisualEffectView new];
    back.material = NSVisualEffectMaterialHUDWindow;
    back.state = NSVisualEffectStateActive;
    back.wantsLayer = YES;
    back.layer.cornerRadius = 18;
    back.layer.masksToBounds = YES;
    p.contentView = back;
    NSImageView* icon = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    [icon.widthAnchor constraintEqualToConstant:72].active = YES;
    [icon.heightAnchor constraintEqualToConstant:72].active = YES;
    NSTextField* name = [NSTextField labelWithString:@"MacAndreas"];
    name.font = [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold];
    self.splashStatus = [NSTextField wrappingLabelWithString:@""];
    self.splashStatus.alignment = NSTextAlignmentCenter;
    self.splashStatus.textColor = NSColor.secondaryLabelColor;
    [self.splashStatus.widthAnchor constraintEqualToConstant:380].active = YES;
    self.splashBar = [NSProgressIndicator new];
    self.splashBar.style = NSProgressIndicatorStyleBar;
    self.splashBar.minValue = 0;
    self.splashBar.maxValue = 1;
    [self.splashBar.widthAnchor constraintEqualToConstant:340].active = YES;
    MacAndreasButton* skip = [MacAndreasButton buttonWithTitle:@"Skip" symbol:@"forward.end" large:NO target:self
                                                        action:@selector(skipLaunchUpdates:)];
    NSStackView* all = [NSStackView stackViewWithViews:@[ icon, name, self.splashStatus, self.splashBar, skip ]];
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    all.alignment = NSLayoutAttributeCenterX;
    all.spacing = 10;
    [all setCustomSpacing:4 afterView:name];
    [all setCustomSpacing:14 afterView:self.splashBar];
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [back addSubview:all];
    [NSLayoutConstraint activateConstraints:@[
      [all.centerXAnchor constraintEqualToAnchor:back.centerXAnchor],
      [all.centerYAnchor constraintEqualToAnchor:back.centerYAnchor],
    ]];
    self.splash = p;
  }
  self.splashStatus.stringValue = status;
  self.splashBar.indeterminate = fraction < 0;
  if (fraction < 0) [self.splashBar startAnimation:nil];
  else {
    [self.splashBar stopAnimation:nil];
    self.splashBar.doubleValue = fraction;
  }
  if (!self.splash.visible) {
    const NSRect w = self.window.frame, f = self.splash.frame;
    [self.splash setFrameOrigin:NSMakePoint(NSMidX(w) - NSWidth(f) / 2, NSMidY(w) - NSHeight(f) / 2)];
    self.splash.alphaValue = 0;
    [self.splash orderFront:nil];
    self.splash.animator.alphaValue = 1;
  }
}
- (void)skipLaunchUpdates:(id)sender {
  self.launchSkipped = YES;
  [self endLaunchUpdates];
}
- (void)endLaunchUpdates {
  [self.launchTimer invalidate];
  self.launchTimer = nil;
  if (!self.splash.visible) return;
  NSPanel* p = self.splash;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
    ctx.duration = 0.3;
    p.animator.alphaValue = 0;
  } completionHandler:^{ [p orderOut:nil]; }];
}

- (void)autoUpdateChanged:(NSButton*)sender {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSString* key = sender.identifier;
  const BOOL on = sender.state == NSControlStateValueOn;
  const BOOL inverted = ![key isEqualToString:kAutoUpdateToolsKey];
  if (on != inverted) [d setBool:YES forKey:key];
  else [d removeObjectForKey:key];
  if ([key isEqualToString:kNoAutoRecompileKey] || [key isEqualToString:kNoAutoEnableKey]) {
    for (NSString* pack in self.downloadRows) [self showFound:pack];
    [self showToggleAll];
    [self scanSoon];
  }
}

- (void)datesChanged:(NSPopUpButton*)sender {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  id v = sender.selectedItem.representedObject;
  if (sender == self.regionMenu) {
    if ([v length]) [d setObject:v forKey:kRegionKey];
    else [d removeObjectForKey:kRegionKey];
  } else if (sender == self.dateFormatMenu) {
    [d setObject:v forKey:kDateFormatKey];
  } else if (sender == self.dateJoinMenu) {
    [d setObject:v forKey:kDateJoinKey];
  } else if (sender == self.clockMenu) {
    [d setInteger:[v integerValue] forKey:kClockKey];
  }
  [self fillDateMenus];
  for (NSTextField* name in self.dateNames) {
    NSArray* row = [self.dateNames objectForKey:name];
    name.attributedStringValue = TitleLine(row[0], row[1], [row[2] length] ? row[2] : nil, row[3]);
  }
  [self showAppUpdate];
  [self refresh];
}

- (NSView*)makeSettingsPage:(CGFloat)cardWidth {
  const CGFloat rowWidth = cardWidth - 36;
  self.settingsRowWidth = rowWidth;
  NSStackView* page = [self list];
  page.spacing = 26;
  self.sectionStyle = YES;
  self.cacheSizes = [NSMutableDictionary new];
  self.cacheButtons = [NSMutableDictionary new];
  NSStackView* updates = [self addCardTo:page title:@"Automatic Updates"
                                subtitle:@"Checked when MacAndreas opens and downloaded in the background; installed when "
                                         @"you quit it, or now with Restart to Update. Off: Download Update, when you choose."
                                  symbol:@"arrow.down.circle" width:cardWidth];
  struct { NSString* title; NSString* about; NSString* key; BOOL inverted; } autos[] = {
    {@"MacAndreas", @"Its newer builds, from its GitHub releases; if one fails to open, the build before it opens instead.",
     kNoAutoUpdateKey, YES},
    {@"Mods", @"The mods it follows on GitHub: downloaded, then in the game when you next recompile.", kNoAutoUpdateModsKey, YES},
    {@"Supporting Tools", @"Homebrew's tools the build uses (About's Made With): installed as MacAndreas quits.",
     kAutoUpdateToolsKey, NO},
    {@"Recompile Downloaded Mods", @"A mod found in your Downloads, switched on: recompiled into the game by itself.",
     kNoAutoRecompileKey, YES},
    {@"Install and Enable Recompiled Mods", @"A mod found in your Downloads: switched on, so it goes into the game.",
     kNoAutoEnableKey, YES},
  };
  self.wrapAbout = YES;
  for (const auto& a : autos) {
    MacAndreasToggle* t = [MacAndreasToggle new];
    t.target = self;
    t.action = @selector(autoUpdateChanged:);
    t.identifier = a.key;
    const BOOL set = [NSUserDefaults.standardUserDefaults boolForKey:a.key];
    t.state = set != a.inverted ? NSControlStateValueOn : NSControlStateValueOff;
    [self addRow:a.title credit:nil about:a.about control:t indent:0 to:updates width:rowWidth];
  }
  self.wrapAbout = NO;
  [self addCompilerCardTo:page width:cardWidth];
  [self addDateCardTo:page width:cardWidth];
  [self addHuggingFaceCardTo:page width:cardWidth];
  NSStackView* folders = [self addCardTo:page title:@"Folders"
                                subtitle:@"Your saves, and what the game wrote as it ran."
                                  symbol:@"folder" width:cardWidth];
  NSButton* savesFolder = [NSButton buttonWithTitle:@"Open Saves Folder" target:self action:@selector(openSaves:)];
  [self addRow:@"Saves" credit:nil about:SavesDir().stringByAbbreviatingWithTildeInPath control:savesFolder indent:0
            to:folders width:rowWidth];
  NSButton* logs = [NSButton buttonWithTitle:@"Open Game Logs" target:self action:@selector(openLogs:)];
  [self addRow:@"Game Logs" credit:nil about:@"~/Library/Logs/MacAndreas" control:logs indent:0 to:folders
         width:rowWidth];
  self.logsList = [self addCardTo:page title:@"Logs"
                         subtitle:@"The last five tasks' logs: compiling, upscaling, translating, installing mods or tools."
                           symbol:@"doc.text" width:cardWidth];
  NSStackView* card = [self addCardTo:page title:@"Clear Cache"
                             subtitle:@"Your game folder, saves, settings and the recompiled game are never touched."
                               symbol:@"internaldrive" width:cardWidth];
  for (const CacheKind& c : kCaches) {
    MacAndreasButton* clear = [MacAndreasButton buttonWithTitle:@"Clear" symbol:@"trash" large:NO target:self
                                                         action:@selector(clearCache:)];
    clear.fill = StopRed();
    clear.identifier = c.dir;
    self.cacheButtons[c.dir] = clear;
    [self addRow:c.title credit:nil about:c.about control:clear indent:0 to:card width:rowWidth];
    NSTextField* size = Note(@"", self.textWidth);
    [self.lastBelow addArrangedSubview:size];
    self.lastBelow.hidden = NO;
    self.cacheSizes[c.dir] = size;
  }
  self.revertModsList = [self addCardTo:page title:@"Revert Mod Update"
                               subtitle:@"A mod's two versions from before its updates, kept: back to one, and the "
                                        @"game built with it."
                                 symbol:@"arrow.uturn.backward" width:cardWidth];
  self.revertAppList = [self addCardTo:page title:@"Revert App Update"
                              subtitle:@"The MacAndreas from before its last update, kept: back to it."
                                symbol:@"clock.arrow.circlepath" width:cardWidth];
  self.sectionStyle = NO;
  [self fillSettings];
  return [self settingsSearch:@"App Settings" page:page placeholder:@"Search app settings" width:cardWidth];
}

BOOL BuildFolderBusy() {
  NSString* pid = [NSString stringWithContentsOfFile:[CachesDir() stringByAppendingPathComponent:@"build/work/.converting/pid"]
                                            encoding:NSUTF8StringEncoding
                                               error:nil];
  const int p = pid.intValue;
  return p > 0 && (kill(p, 0) == 0 || errno != ESRCH);
}

- (void)fillSettings {
  if (!self.cacheSizes) return;
  [self fillLogs];
  const BOOL busy = self.task || self.download || self.downgradeStep || self.skyTask || self.appDownload;
  for (const CacheKind& c : kCaches) {
    NSString* dir = CacheKindPath(c.dir);
    NSTextField* size = self.cacheSizes[c.dir];
    NSButton* clear = self.cacheButtons[c.dir];
    const BOOL there = [NSFileManager.defaultManager fileExistsAtPath:dir];
    const BOOL locked = busy || (([c.dir isEqualToString:@"build"] || [c.dir isEqualToString:@"unpacked"]) &&
                                 BuildFolderBusy());
    clear.enabled = there && !locked;
    clear.toolTip = locked ? @"Not while MacAndreas is compiling, downgrading or downloading." : nil;
    if (!there) {
      size.stringValue = @"Empty";
      continue;
    }
    NSString* key = c.dir;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      NSString* s = SizeOnDisk(dir) ?: @"";
      dispatch_async(dispatch_get_main_queue(), ^{ self.cacheSizes[key].stringValue = s; });
    });
  }
  for (NSView* v in [self.revertModsList.arrangedSubviews copy]) [v removeFromSuperview];
  NSMutableOrderedSet* prefixes = [NSMutableOrderedSet new];
  for (NSString* f in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:PreviousDir() error:nil]
           sortedArrayUsingSelector:@selector(compare:)])
    if (![f hasPrefix:@"."] && ArchivePrefix(f)) [prefixes addObject:ArchivePrefix(f)];
  int n = 0;
  for (NSString* prefix in prefixes) {
    NSArray* kept = KeptVersions(prefix);
    NSMutableArray* buttons = [NSMutableArray new];
    for (NSString* f in [kept subarrayWithRange:NSMakeRange(0, std::min<NSUInteger>(2, kept.count))]) {
      NSButton* back = [NSButton buttonWithTitle:[NSString stringWithFormat:@"Revert to %@", QuoteVersion(ArchiveVersion(f))]
                                          target:self
                                          action:@selector(revertMod:)];
      back.identifier = f;
      back.enabled = !self.task;
      [buttons addObject:back];
    }
    NSStackView* control = [NSStackView stackViewWithViews:buttons];
    control.spacing = 8;
    NSString* now = InstalledRelease(prefix);
    [self addRow:ModNameOf(prefix) credit:nil
           about:now ? [NSString stringWithFormat:@"%@ now.", QuoteVersion(now)] : nil
         control:control indent:0 to:self.revertModsList width:self.settingsRowWidth];
    n++;
  }
  if (!n)
    [self addLine:Note(@"No mod has an earlier version kept yet: one is kept when an update replaces it.",
                       self.settingsRowWidth)
               to:self.revertModsList
            width:self.settingsRowWidth];
  for (NSView* v in [self.revertAppList.arrangedSubviews copy]) [v removeFromSuperview];
  n = 0;
  for (NSString* f in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:AppBackupsDir() error:nil]
           sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator) {
    if (![f hasPrefix:@"MacAndreas-"] || ![f hasSuffix:@".app"]) continue;
    NSDictionary* info = [NSDictionary dictionaryWithContentsOfFile:
        [[AppBackupsDir() stringByAppendingPathComponent:f] stringByAppendingPathComponent:@"Contents/Info.plist"]];
    NSString* v = info[@"CFBundleShortVersionString"], *b = info[@"CFBundleVersion"];
    if (!v || !b || [b integerValue] == ThisBuild()) continue;
    NSButton* back = [NSButton buttonWithTitle:[NSString stringWithFormat:@"Revert to v%@ (Build %@)", v, b]
                                        target:self
                                        action:@selector(revertApp:)];
    back.identifier = f;
    back.enabled = !self.task;
    [self addRow:[NSString stringWithFormat:@"MacAndreas v%@ (Build %@)", v, b] credit:nil
           about:@"Kept when MacAndreas was updated from it." control:back indent:0 to:self.revertAppList
           width:self.settingsRowWidth];
    n++;
  }
  if (!n)
    [self addLine:Note(@"No earlier MacAndreas kept yet: one is kept when it updates.", self.settingsRowWidth)
               to:self.revertAppList
            width:self.settingsRowWidth];
  [self.pageSearches[@"App Settings"] show];
}

- (void)fillLogs {
  if (!self.logsList) return;
  for (NSView* v in [self.logsList.arrangedSubviews copy]) [v removeFromSuperview];
  NSArray* logs = TaskLogs();
  if (logs.count > kKeptLogs) logs = [logs subarrayWithRange:NSMakeRange(0, kKeptLogs)];
  NSDateFormatter* named = [NSDateFormatter new];
  named.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  named.dateFormat = @"yyyy-MM-dd HH.mm.ss";
  for (NSString* path in logs) {
    NSString* name = path.lastPathComponent.stringByDeletingPathExtension;
    NSArray* words = [name componentsSeparatedByString:@" "];
    NSString* task = words.count > 2 ? [[words subarrayWithRange:NSMakeRange(2, words.count - 2)] componentsJoinedByString:@" "]
                                     : name;
    NSDate* when = words.count > 2 ? [named dateFromString:[NSString stringWithFormat:@"%@ %@", words[0], words[1]]] : nil;
    if (task.length > 2 && [task characterAtIndex:task.length - 2] == ' ' &&
        [NSCharacterSet.decimalDigitCharacterSet characterIsMember:[task characterAtIndex:task.length - 1]])
      task = [task substringToIndex:task.length - 2];
    const BOOL writing = [path isEqualToString:self.taskRecord.path] || [path isEqualToString:self.upscaleRecord.path] ||
                         [path isEqualToString:self.translateRecord.path];
    NSString* end = writing ? @"Running" : TaskLogEnd(path) ?: @"Unfinished";
    MacAndreasButton* open = [MacAndreasButton buttonWithTitle:@"Open" symbol:@"arrow.up.right.square" large:NO
                                                        target:self action:@selector(openTaskLog:)];
    open.fill = AppUpdateGreen();
    open.identifier = path;
    NSString* status = [NSString stringWithFormat:Tr(@"Status: %@"), Tr(end)];
    if (![task isEqualToString:@"Compiling"]) status = [NSString stringWithFormat:@"%@ · %@", Tr(task), status];
    [self addRow:when ? DateTimeText(when) : task credit:nil about:status control:open indent:0 to:self.logsList
           width:self.settingsRowWidth];
  }
  if (!logs.count)
    [self addLine:Note(@"No logs yet: a task's log is kept here once it runs.", self.settingsRowWidth)
               to:self.logsList
            width:self.settingsRowWidth];
  [self.pageSearches[@"App Settings"] show];
}
- (void)openTaskLog:(NSButton*)sender {
  if (sender.identifier.length) [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:sender.identifier]];
}

NSString* ModNameOf(NSString* prefix) {
  if ([prefix isEqualToString:@"silentpatchsa-"]) return @"SilentPatch";
  if ([prefix isEqualToString:@"skygfx-"]) return @"SkyGfx";
  if ([prefix isEqualToString:@"cleo-"]) return @"CLEO 5";
  if ([prefix isEqualToString:@"cleoplus-"]) return @"CLEO+";
  NSString* pack = ArchivePack(prefix);
  for (const Extra& x : kGitHubMods)
    if ([x.pack isEqualToString:pack]) return x.title;
  return pack;
}

- (void)clearCache:(NSButton*)sender {
  for (const CacheKind& c : kCaches) {
    if (![c.dir isEqualToString:sender.identifier]) continue;
    NSAlert* a = [NSAlert new];
    a.messageText = c.ask;
    a.informativeText = [NSString stringWithFormat:@"%@%@", c.about, c.warning ? [@"\n\n" stringByAppendingString:c.warning] : @""];
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"Clear"];
    a.buttons[1].hasDestructiveAction = YES;
    NSString* dir = c.dir;
    [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
      if (r == NSAlertSecondButtonReturn) [self clearCacheConfirmed:dir];
    }];
  }
}
- (void)clearCacheConfirmed:(NSString*)name {
  if (self.task || self.download || self.downgradeStep || self.skyTask || self.appDownload) return;
  if (([name isEqualToString:@"build"] || [name isEqualToString:@"unpacked"]) && BuildFolderBusy()) return;
  BOOL listed = NO;
  for (const CacheKind& c : kCaches) listed = listed || [c.dir isEqualToString:name];
  if (!listed) return;
  NSString* dir = CacheKindPath(name);
  if ([name isEqualToString:@"kept-builds"]) [NSUserDefaults.standardUserDefaults removeObjectForKey:@"UseBuild"];
  self.cacheSizes[name].stringValue = @"Clearing";
  if ([name isEqualToString:@"updates"]) [NSUserDefaults.standardUserDefaults removeObjectForKey:@"AppUpdateReady"];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
      if ([name isEqualToString:@"updates"] && [self.appUpdateState isEqualToString:@"ready"]) self.appUpdateState = nil;
      [self showAppUpdate];
      [self fillSettings];
      [self fillBuilds];
      [self refresh];
    });
  });
}

- (void)revertMod:(NSButton*)sender {
  [self revertModNow:sender.identifier];
}
- (void)revertModNow:(NSString*)file {
  if (self.task) return;
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* prefix = ArchivePrefix(file);
  NSString* kept = [PreviousDir() stringByAppendingPathComponent:file];
  if (!prefix || ![fm fileExistsAtPath:kept]) return;
  for (NSString* f in [fm contentsOfDirectoryAtPath:PacksCache() error:nil])
    if ([f hasPrefix:prefix]) [fm removeItemAtPath:[PacksCache() stringByAppendingPathComponent:f] error:nil];
  [fm moveItemAtPath:kept toPath:[PacksCache() stringByAppendingPathComponent:file] error:nil];
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSMutableArray* pins = [[d stringArrayForKey:@"PinnedPacks"] mutableCopy] ?: [NSMutableArray new];
  if (![pins containsObject:ArchivePack(prefix)]) [pins addObject:ArchivePack(prefix)];
  [d setObject:pins forKey:@"PinnedPacks"];
  [fm removeItemAtPath:[self.workspace stringByAppendingPathComponent:@"dist/packs/.choice"] error:nil];
  [self fillSettings];
  [self showUpdates];
  NSAlert* a = [NSAlert new];
  a.messageText = [NSString stringWithFormat:@"%@ is back to %@.", ModNameOf(prefix), QuoteVersion(ArchiveVersion(file))];
  a.informativeText = @"Build Now makes the game with it; or later, from the Build tab.";
  [a addButtonWithTitle:@"Build Now"];
  [a addButtonWithTitle:@"Later"];
  [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
    if (r == NSAlertFirstButtonReturn && self.isBuilt && !self.task) [self prepareThen:nil];
  }];
}

- (void)revertApp:(NSButton*)sender {
  if (self.task) return;
  NSString* app = [AppBackupsDir() stringByAppendingPathComponent:sender.identifier];
  NSDictionary* info = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]];
  NSAlert* a = [NSAlert new];
  a.messageText = [NSString stringWithFormat:@"Go back to MacAndreas v%@ (Build %@)?", info[@"CFBundleShortVersionString"],
                                             info[@"CFBundleVersion"]];
  a.informativeText = @"This one is kept, so you can come back to it here. MacAndreas opens again.";
  [a addButtonWithTitle:@"Revert and Restart"];
  [a addButtonWithTitle:@"Cancel"];
  [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
    if (r == NSAlertFirstButtonReturn) [self installApp:app build:[info[@"CFBundleVersion"] integerValue]];
  }];
}

- (void)applicationWillTerminate:(NSNotification*)n {
  [self updateOnQuit];
  LaunchEnded();
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication*)sender {
  if (!self.task && self.translateKind) {
    if (!self.window || self.window.attachedSheet) {
      [self stopTranslation];
      return NSTerminateNow;
    }
    [MacAndreasAsk ask:self.window
                 title:@"Cancel translating and quit?"
                  text:@"Quitting cancels it; you can translate it again later."
                  left:@"Cancel and Quit"
            leftSymbol:@"xmark"
                 right:@"Keep Going"
           rightSymbol:@"play.fill"
                  done:^(BOOL keep) {
                    if (!keep) [self stopTranslation];
                    [NSApp replyToApplicationShouldTerminate:!keep];
                  }];
    return NSTerminateLater;
  }
  if (!self.task) return NSTerminateNow;
  [MacAndreasAsk ask:self.window
               title:[self.taskKind isEqualToString:@"convert"]     ? @"Cancel the build and quit?"
                     : [self.taskKind isEqualToString:@"downgrade"] ? @"Cancel the downgrade and quit?"
                                                                    : @"Cancel installing the tools and quit?"
                text:@"Quitting cancels it; doing it again carries on from what is done."
                left:@"Cancel and Quit"
          leftSymbol:@"xmark"
               right:@"Keep Going"
         rightSymbol:@"play.fill"
                done:^(BOOL keep) {
                  if (!keep && self.task) [self stopTaskBy:@"Cancel and Quit"];
                  [NSApp replyToApplicationShouldTerminate:!keep];
                }];
  return self.window ? NSTerminateLater : NSTerminateNow;
}

- (void)windowDidDeminiaturize:(NSNotification*)n {
  [self.progress viewDidMoveToWindow];
  [self tickPhase];
}

- (BOOL)windowShouldClose:(NSWindow*)window {
  [self quit:nil];
  return NO;
}

- (void)applicationDidBecomeActive:(NSNotification*)n {
  if (self.root) [self checkGameThen:nil];
  if (self.display) [self.display selectItemAtIndex:[NSUserDefaults.standardUserDefaults boolForKey:kWindowKey] ? 1 : 0];
}

- (void)addStatusItem {
  self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
  NSImage* icon = [NSApp.applicationIconImage copy];
  icon.size = NSMakeSize(18, 18);
  self.statusItem.button.image = icon;
  self.statusItem.button.toolTip = @"MacAndreas";
  NSMenu* menu = [NSMenu new];
  menu.delegate = self;
  menu.autoenablesItems = NO;
  NSArray* tabs = @[ @[ @"Build", @"hammer" ], @[ @"Mods", @"puzzlepiece.extension" ], @[ @"Multiplayer", @"person.2" ],
                     @[ @"Patches", @"bandage" ],
                     @[ @"Game Settings", @"gamecontroller" ], @[ @"App Settings", @"gearshape" ],
                     @[ @"About", @"info.circle" ] ];
  for (NSUInteger i = 0; i < tabs.count; i++) {
    NSMenuItem* item = [menu addItemWithTitle:tabs[i][0] action:@selector(openTabFromMenu:) keyEquivalent:@""];
    item.target = self;
    item.tag = NSInteger(i);
    item.image = [NSImage imageWithSystemSymbolName:tabs[i][1] accessibilityDescription:nil];
  }
  [menu addItem:NSMenuItem.separatorItem];
  NSMenuItem* quit = [menu addItemWithTitle:@"Quit MacAndreas" action:@selector(terminate:) keyEquivalent:@"q"];
  quit.target = NSApp;
  quit.image = [NSImage imageWithSystemSymbolName:@"power" accessibilityDescription:nil];
  self.statusItem.menu = menu;
}
- (void)menuNeedsUpdate:(NSMenu*)menu {
  if (menu != self.statusItem.menu) return;
  for (NSMenuItem* item in menu.itemArray) {
    if (item.action != @selector(openTabFromMenu:)) continue;
    item.state = self.tabBar && self.window.visible && self.tabBar.selectedSegment == item.tag ? NSControlStateValueOn
                                                                                             : NSControlStateValueOff;
  }
}
- (void)openTabFromMenu:(NSMenuItem*)item {
  [self selectTab:item.tag];
  [self.window makeKeyAndOrderFront:nil];
  [NSApp activate];
}

- (NSString*)scannerScript {
  NSString* k = [self.kit stringByAppendingPathComponent:@"scripts/scan-downloads.py"];
  return [NSFileManager.defaultManager fileExistsAtPath:k]
             ? k
             : [self.workspace stringByAppendingPathComponent:@"scripts/scan-downloads.py"];
}

- (void)startDownloadScanner {
  if (self.downloadWatches || [NSUserDefaults.standardUserDefaults boolForKey:@"NoDownloadScan"]) return;
  self.downloadWatches = [NSMutableArray new];
  self.pendingTitles = [NSMutableArray new];
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* dl = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
  NSMutableArray* dirs = [NSMutableArray arrayWithObject:dl];
  for (NSString* n in [fm contentsOfDirectoryAtPath:dl error:nil]) {
    BOOL dir = NO;
    NSString* p = [dl stringByAppendingPathComponent:n];
    if (![n hasPrefix:@"."] && ![n hasSuffix:@".download"] && [fm fileExistsAtPath:p isDirectory:&dir] && dir)
      [dirs addObject:p];
  }
  for (NSString* dir in dirs) {
    const int fd = open(dir.fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) continue;
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, uintptr_t(fd),
                                                   DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND,
                                                   dispatch_get_main_queue());
    __weak MacAndreasLauncher* weak = self;
    dispatch_source_set_event_handler(src, ^{ [weak scanSoon]; });
    dispatch_source_set_cancel_handler(src, ^{ close(fd); });
    dispatch_resume(src);
    [self.downloadWatches addObject:src];
  }
  [self scanDownloads];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scanSoon)
                                             name:NSApplicationDidBecomeActiveNotification object:nil];
}

- (void)scanSoon {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scanDownloads) object:nil];
  [self performSelector:@selector(scanDownloads) withObject:nil afterDelay:6];
}

- (void)scanDownloads {
  NSString* script = self.scannerScript;
  if (![NSFileManager.defaultManager fileExistsAtPath:script]) return;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSTask* t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
    t.arguments = @[ @"-I", script, @"--mods", KitCatalog(), @"--mods", FetchedCatalog() ];
    NSPipe* out = [NSPipe pipe];
    t.standardOutput = out;
    t.standardError = [NSFileHandle fileHandleWithNullDevice];
    if (![t launchAndReturnError:nil]) return;
    NSData* data = [out.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    NSDictionary* r = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSArray* found = [r isKindOfClass:NSDictionary.class] ? r[@"found"] : nil;
    NSArray* broken = [r isKindOfClass:NSDictionary.class] ? r[@"broken"] : nil;
    if (![broken isKindOfClass:NSArray.class]) broken = r ? @[] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (found.count) [self downloadsFound:found];
      if (broken) [self downloadsBroken:broken];
    });
  });
}

- (void)downloadsBroken:(NSArray<NSDictionary*>*)broken {
  NSMutableDictionary<NSString*, NSString*>* tips = [NSMutableDictionary new];
  for (NSDictionary* f in broken) {
    if (![f isKindOfClass:NSDictionary.class]) continue;
    NSString* pack = f[@"pack"];
    NSString* file = f[@"file"];
    if (![pack isKindOfClass:NSString.class] || ![file isKindOfClass:NSString.class]) continue;
    NSString* why = [f[@"why"] isKindOfClass:NSString.class] ? f[@"why"] : @"";
    const long long bytes = [f[@"size"] respondsToSelector:@selector(longLongValue)] ? [f[@"size"] longLongValue] : 0;
    NSString* size = [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
    NSString* what = [why isEqualToString:@"empty"]   ? @"is empty"
                     : [why isEqualToString:@"short"] ? [NSString stringWithFormat:@"is only %@", size]
                                                      : @"isn't an archive (often a web page saved under its name)";
    tips[pack] = [NSString stringWithFormat:@"Its download didn't finish: %@ in your Downloads %@. Download it again.",
                                            file, what];
  }
  NSMutableSet<NSString*>* packs = [NSMutableSet setWithArray:tips.allKeys];
  for (NSString* pack in self.brokenTips) {
    MacAndreasToggle* t = self.downloadRows[pack][@"toggle"];
    if (!tips[pack] && [t.toolTip isEqualToString:self.brokenTips[pack]])
      t.toolTip = t.needsDownload && ![pack isEqualToString:@"graphics"] ? kWaitingTip : nil;
    [packs addObject:pack];
  }
  self.brokenTips = tips;
  for (NSString* pack in packs) [self showBrokenSign:pack];
}
- (void)showBrokenSign:(NSString*)pack {
  MacAndreasToggle* t = self.downloadRows[pack][@"toggle"];
  NSImageView* sign = t ? [self.rowSigns objectForKey:t] : nil;
  NSString* tip = t.needsDownload ? self.brokenTips[pack] : nil;
  if (tip) t.toolTip = tip;
  sign.toolTip = tip;
  sign.hidden = tip == nil;
  [self showGetLinks:pack];
}

- (void)downloadsFound:(NSArray<NSDictionary*>*)found {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  const BOOL autoEnable = ![d boolForKey:kNoAutoEnableKey];
  const BOOL autoRecompile = ![d boolForKey:kNoAutoRecompileKey];
  NSMutableOrderedSet* seen = [NSMutableOrderedSet orderedSetWithArray:[d stringArrayForKey:@"ModsFound"] ?: @[]];
  NSMutableDictionary* tried = [[d dictionaryForKey:@"ModsAutoInstalled"] ?: @{} mutableCopy];
  NSMutableOrderedSet* enabled = [NSMutableOrderedSet orderedSetWithArray:[d stringArrayForKey:@"ModsAutoEnabled"] ?: @[]];
  NSMutableArray<NSString*>* autoPacks = [NSMutableArray new];
  for (NSDictionary* f in found) {
    NSString* pack = f[@"pack"];
    const BOOL isNew = [f[@"new"] boolValue];
    BOOL installable = NO, on = NO;
    ForEachExtra([&](const Extra& x) {
      if (!x.pack || ![x.pack isEqualToString:pack] || !x.key || x.missing) return;
      installable = YES;
      if (autoEnable && ![enabled containsObject:pack] && !ModWasInstalled(d, pack)) {
        if (x.optional) [d setBool:YES forKey:x.key];
        else [d removeObjectForKey:x.key];
      }
      [enabled addObject:pack];
      NSDictionary* row = self.downloadRows[pack];
      MacAndreasToggle* t = row[@"toggle"];
      if (t.needsDownload) {
        t.needsDownload = NO;
        t.enabled = YES;
        [(NSView*)row[@"note"] setHidden:YES];
      }
      on = ExtraOn(d, x);
      t.state = on ? NSControlStateValueOn : NSControlStateValueOff;
      [self showFound:pack];
    });
    [seen addObject:pack];
    if (!installable) continue;
    if (isNew && ![self.pendingTitles containsObject:f[@"title"]]) [self.pendingTitles addObject:f[@"title"]];
    NSString* file = [f[@"file"] isKindOfClass:NSString.class] ? f[@"file"] : @"";
    if (on && autoRecompile && !ModWasInstalled(d, pack) && ![tried[pack] isEqual:file]) {
      [autoPacks addObject:pack];
      tried[pack] = file;
    }
  }
  [d setObject:seen.array forKey:@"ModsFound"];
  [d setObject:enabled.array forKey:@"ModsAutoEnabled"];
  if (autoPacks.count && self.isBuilt && self.gameDir.length) {
    [d setObject:tried forKey:@"ModsAutoInstalled"];
    for (NSString* pack in autoPacks) {
      if (!self.task) continue;
      if (!self.queuedMods) self.queuedMods = [NSMutableSet new];
      [self.queuedMods addObject:pack];
    }
    self.autoInstalling = YES;
    self.modsToApply = YES;
    self.forceApply = YES;
    [self applyModsSoon:YES];
    for (NSString* pack in autoPacks) [self showFound:pack];
  }
  [self showToggleAll];
  [self installDownloads];
}

- (void)installDownloads {
  if (!self.pendingTitles.count) {
    self.autoInstalling = NO;
    return;
  }
  NSString* names = [self.pendingTitles componentsJoinedByString:@", "];
  [self.pendingTitles removeAllObjects];
  if (self.task) {
    self.autoInstalling = NO;
    return;
  }
  self.stepLabel.hidden = NO;
  self.stepLabel.stringValue =
      !self.isBuilt || !self.gameDir.length
          ? [NSString stringWithFormat:@"Found in Downloads: %@. Installed with the game when it is converted.", names]
      : self.autoInstalling
          ? [NSString stringWithFormat:@"Found in Downloads: %@. Recompiling it into the game", names]
          : [NSString stringWithFormat:@"Found in Downloads: %@. Recompile on its row (Mods tab) puts it in the game.", names];
  self.autoInstalling = NO;
}

- (NSArray<NSDictionary*>*)mountedImagesOfThisVersion {
  NSTask* t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/hdiutil"];
  t.arguments = @[ @"info", @"-plist" ];
  NSPipe* out = [NSPipe pipe];
  t.standardOutput = out;
  t.standardError = [NSFileHandle fileHandleWithNullDevice];
  if (![t launchAndReturnError:nil]) return @[];
  NSData* data = [out.fileHandleForReading readDataToEndOfFile];
  [t waitUntilExit];
  NSDictionary* info = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
  NSString* mine = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
  NSMutableArray* found = [NSMutableArray new];
  for (NSDictionary* image in info[@"images"]) {
    NSString* path = image[@"image-path"];
    if (![path.lastPathComponent.lowercaseString hasPrefix:@"macandreas"]) continue;
    for (NSDictionary* e in image[@"system-entities"]) {
      NSString* mount = e[@"mount-point"];
      if (!mount.length) continue;
      NSString* app = [mount stringByAppendingPathComponent:@"MacAndreas.app"];
      NSString* v = [NSBundle bundleWithPath:app].infoDictionary[@"CFBundleShortVersionString"];
      if (v && [v isEqualToString:mine]) [found addObject:@{@"image" : path, @"mount" : mount, @"app" : app}];
    }
  }
  return found;
}

- (BOOL)tidyInstall {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSString* me = NSBundle.mainBundle.bundlePath;
  const BOOL fromImage = [me hasPrefix:@"/Volumes/"] || [me containsString:@"/AppTranslocation/"];
  NSArray<NSDictionary*>* images = [self mountedImagesOfThisVersion];
  if (fromImage) {
    NSString* src = images.count ? images[0][@"app"] : me;
    NSAlert* a = [NSAlert new];
    a.messageText = @"Move MacAndreas to Applications?";
    a.informativeText = @"MacAndreas runs from your Applications folder. The disk image is ejected and put in the "
                        @"Trash afterwards: MacAndreas carries everything it installs.";
    [a addButtonWithTitle:@"Move to Applications"];
    [a addButtonWithTitle:@"Not Now"];
    if ([a runModal] != NSAlertFirstButtonReturn) return NO;
    for (NSString* apps in @[ @"/Applications", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"] ]) {
      NSString* dst = [apps stringByAppendingPathComponent:@"MacAndreas.app"];
      [fm createDirectoryAtPath:apps withIntermediateDirectories:YES attributes:nil error:nil];
      [fm removeItemAtPath:dst error:nil];
      if (![fm copyItemAtPath:src toPath:dst error:nil]) continue;
      NSWorkspaceOpenConfiguration* cfg = [NSWorkspaceOpenConfiguration configuration];
      cfg.createsNewApplicationInstance = YES;
      [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:dst]
                                          configuration:cfg
                                      completionHandler:^(NSRunningApplication*, NSError*) {
                                        dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
                                      }];
      return YES;
    }
    return NO;
  }
  if (!images.count) return NO;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    for (NSDictionary* im in images) {
      for (int tries = 0; tries < 10; tries++) {
        NSTask* t = [NSTask new];
        t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/hdiutil"];
        t.arguments = @[ @"detach", im[@"mount"], @"-quiet" ];
        if ([t launchAndReturnError:nil]) [t waitUntilExit];
        if (t.terminationStatus == 0) break;
        [NSThread sleepForTimeInterval:1.0];
      }
      if ([NSFileManager.defaultManager fileExistsAtPath:im[@"image"]])
        [NSWorkspace.sharedWorkspace recycleURLs:@[ [NSURL fileURLWithPath:im[@"image"]] ] completionHandler:nil];
    }
  });
  return NO;
}

- (void)applicationDidFinishLaunching:(NSNotification*)n {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ LaunchEnded(); });
  if ([self tidyInstall]) return;
  RemoveLeftCopies();
  RemoveOldLeftovers();
  [NSUserDefaults.standardUserDefaults removeObjectForKey:@"NoTrackpadPatch"];
  [self addStatusItem];
  [NSUserDefaults.standardUserDefaults removeObjectForKey:kExeKey];
  ApplyAppearance();
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    [self startDownloadScanner];
  });
  [NSUserDefaults.standardUserDefaults removeObjectForKey:kSkipKey];
  [self writeSkyGfxIni];
  [self writeRainFxIni];
  if (![NSUserDefaults.standardUserDefaults boolForKey:@"StreamMBUpTo4GB"]) {
    if ([NSUserDefaults.standardUserDefaults integerForKey:kStreamKey] == kStreamIniMaxMB)
      [NSUserDefaults.standardUserDefaults removeObjectForKey:kStreamKey];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"StreamMBUpTo4GB"];
  }
  self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 620, 560)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                      NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
  self.window.contentView.wantsLayer = YES;
  self.window.collectionBehavior |= NSWindowCollectionBehaviorFullScreenPrimary;
  self.window.acceptsMouseMovedEvents = YES;
  WatchPointer();
  self.window.backgroundColor = WindowColor();
  self.window.titlebarAppearsTransparent = YES;
  self.window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
  self.window.title = @"MacAndreas";
  self.window.releasedWhenClosed = NO;
  self.window.delegate = self;
  [NSFileManager.defaultManager createDirectoryAtPath:UserModsDir() withIntermediateDirectories:YES attributes:nil
                                               error:nil];
  NSString* const gameID = @"io.github.mac-andreas.MacAndreas.game";
  __weak MacAndreasLauncher* weakGame = self;
  self.gameRunning = [NSRunningApplication runningApplicationsWithBundleIdentifier:gameID].count > 0;
  for (NSNotificationName n in @[ NSWorkspaceDidLaunchApplicationNotification, NSWorkspaceDidTerminateApplicationNotification ])
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:n object:nil queue:NSOperationQueue.mainQueue
                                                            usingBlock:^(NSNotification* note) {
      NSRunningApplication* app = note.userInfo[NSWorkspaceApplicationKey];
      if (![app.bundleIdentifier isEqualToString:gameID]) return;
      MacAndreasLauncher* me = weakGame;
      me.gameRunning = [NSRunningApplication runningApplicationsWithBundleIdentifier:gameID].count > 0 &&
                       ![note.name isEqualToString:NSWorkspaceDidTerminateApplicationNotification];
      [me applyGameLock];
      [me showTranslation];
      [me translateWhenFree];
    }];
  __weak MacAndreasLauncher* weakSelf = self;
  if ([NSUserDefaults.standardUserDefaults stringForKey:@"TestModsTable"])
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      [weakSelf selectAllMods:YES];
      [weakSelf copyMods];
    });
  self.modsKeys = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskLeftMouseDown
                                                         handler:^NSEvent*(NSEvent* e) {
                                                           MacAndreasLauncher* me = weakSelf;
                                                           return me ? [me modsKey:e] : e;
                                                         }];
  self.titleClicks = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown
                                                           handler:^NSEvent*(NSEvent* e) {
                                                             MacAndreasLauncher* me = weakSelf;
                                                             return me ? [me titleBarClick:e] : e;
                                                           }];
  self.catalogPending = YES;
  FetchCatalog(^(BOOL changed) {
    if (changed) LoadCatalog();
    if (changed && self.window) [self relayout];
    self.catalogPending = NO;
    if (void (^build)(void) = self.buildWhenCatalog) {
      self.buildWhenCatalog = nil;
      build();
    }
  });
  [self checkGameThen:^{
    void (^build)(void) = ^{
      self.layoutWidth = kWindowWidth;
      [self buildLauncher];
      [self openSmallest];
      [self.window makeKeyAndOrderFront:nil];
      [NSApp activateIgnoringOtherApps:YES];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 3 / 2), dispatch_get_main_queue(),
                     ^{ [self offerMacLanguage]; });
    };
    if (!self.catalogPending) {
      build();
      return;
    }
    self.buildWhenCatalog = build;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      if (void (^late)(void) = self.buildWhenCatalog) {
        self.buildWhenCatalog = nil;
        late();
      }
    });
  }];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)app {
  return NO;
}

@end

NSString* const kLaunchRunningKey = @"LaunchRunning";
NSString* const kLaunchCrashesKey = @"LaunchCrashes";
BOOL CrashedSince(NSDate* at) {
  NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/DiagnosticReports"];
  for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
    if (![f hasPrefix:@"MacAndreas-"] || ![f hasSuffix:@".ips"]) continue;
    NSDate* when = [NSFileManager.defaultManager attributesOfItemAtPath:[dir stringByAppendingPathComponent:f]
                                                                  error:nil].fileModificationDate;
    if (when && [when compare:at] != NSOrderedAscending) return YES;
  }
  return NO;
}
void LaunchEnded() {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  [d removeObjectForKey:kLaunchRunningKey];
  [d removeObjectForKey:kLaunchCrashesKey];
  if ([d boolForKey:@"FailsafeUpdatesOff"] && ThisBuild() > [d integerForKey:@"BadBuild"]) {
    [d removeObjectForKey:kNoAutoUpdateKey];
    [d removeObjectForKey:@"FailsafeUpdatesOff"];
  }
}
BOOL LaunchBegan() {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  const NSInteger build = ThisBuild();
  if (build <= 0) return NO;
  NSDictionary* was = [d dictionaryForKey:kLaunchRunningKey];
  NSDictionary* crashes = [d dictionaryForKey:kLaunchCrashesKey];
  NSInteger count = [crashes[@"build"] integerValue] == build ? [crashes[@"count"] integerValue] : 0;
  if ([was[@"build"] integerValue] == build && [was[@"at"] isKindOfClass:NSDate.class] && CrashedSince(was[@"at"])) count++;
  if (count >= 2) {
    NSString *back = nil, *backBuild = nil;
    NSInteger best = 0;
    for (NSString* f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:AppBackupsDir() error:nil]) {
      NSString* app = [AppBackupsDir() stringByAppendingPathComponent:f];
      NSString* b = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]]
                        [@"CFBundleVersion"];
      if ([f hasSuffix:@".app"] && b.integerValue > best && b.integerValue < build) {
        best = b.integerValue;
        back = app;
        backBuild = b;
      }
    }
    if (back) {
      [d setInteger:build forKey:@"BadBuild"];
      if (![d boolForKey:kNoAutoUpdateKey]) {
        [d setBool:YES forKey:kNoAutoUpdateKey];
        [d setBool:YES forKey:@"FailsafeUpdatesOff"];
      }
      [d removeObjectForKey:kLaunchRunningKey];
      [d removeObjectForKey:kLaunchCrashesKey];
      [d synchronize];
      NSDictionary* info = NSBundle.mainBundle.infoDictionary;
      NSString* name = [NSString stringWithFormat:@"MacAndreas-%@-%@.app", info[@"CFBundleShortVersionString"] ?: @"0",
                                                  info[@"CFBundleVersion"] ?: @"0"];
      NSString* app = AppPathForUpdate();
      NSTask* put = [NSTask new];
      put.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
      put.arguments = @[ @"-c", kInstallApp, @"install", app, back, backBuild, AppBackupsDir(), name ];
      put.standardOutput = put.standardError = [NSFileHandle fileHandleWithNullDevice];
      const BOOL placed = [put launchAndReturnError:nil] && ([put waitUntilExit], put.terminationStatus == 0);
      NSTask* open = [NSTask new];
      open.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
      open.arguments = @[ @"-c", @"while kill -0 \"$1\" 2> /dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"",
                          @"failsafe", [NSString stringWithFormat:@"%d", getpid()], placed ? app : back ];
      open.standardOutput = open.standardError = [NSFileHandle fileHandleWithNullDevice];
      [open launchAndReturnError:nil];
      return YES;
    }
  }
  [d setObject:@{@"build" : @(build), @"count" : @(count)} forKey:kLaunchCrashesKey];
  [d setObject:@{@"build" : @(build), @"at" : NSDate.date} forKey:kLaunchRunningKey];
  [d synchronize];
  return NO;
}

int main(int argc, char** argv) {
  @autoreleasepool {
    LoadCatalog();
    if (argc == 3 && !std::strcmp(argv[1], "--sync-saves"))
      return SyncSaves(!std::strcmp(argv[2], "up"));
    if (argc == 2 && !std::strcmp(argv[1], "--print-choice")) {
      NSUserDefaults* d = NSBundle.mainBundle.bundleIdentifier
                              ? NSUserDefaults.standardUserDefaults
                              : [[NSUserDefaults alloc] initWithSuiteName:@"io.github.mac-andreas.MacAndreas"];
      std::printf("%s\n", PackChoice(d).UTF8String);
      return 0;
    }
    if (argc >= 3 && !std::strcmp(argv[1], "--game-check")) {
      NSString* kit = @(argv[2]);
      NSString* game = KitHashOf(kit, NotTheGame);
      std::printf("game %s\nearlier %s\n", game.UTF8String, KitHashOf(kit, KitDocument).UTF8String);
      if (argc >= 4) {
        NSString* made = @(argv[3]);
        std::printf("rebuild %s\n", ![made isEqualToString:game] && !SameGameKit(made, game) ? "yes" : "no");
      }
      return 0;
    }
    if (NSBundle.mainBundle.bundleIdentifier && LaunchBegan()) return 0;
    NSApplication* app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    InstallTipRule();
    InstallTranslation();
    NSMenu* bar = [NSMenu new];
    NSMenuItem* appItem = [NSMenuItem new];
    [bar addItem:appItem];
    NSMenu* appMenu = [NSMenu new];
    [appMenu addItemWithTitle:@"About MacAndreas" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:@"Hide MacAndreas" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:@"Quit MacAndreas" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    NSMenuItem* editItem = [NSMenuItem new];
    [bar addItem:editItem];
    NSMenu* edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = edit;
    app.mainMenu = bar;
    MacAndreasLauncher* launcher = [MacAndreasLauncher new];
    app.delegate = launcher;
    [app run];
  }
  return 0;
}
