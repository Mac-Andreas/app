#import <AppKit/AppKit.h>
#include <SDL3/SDL.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>

#include "win32/input_state.h"
#include "x86/runtime.h"

namespace {
NSString* const kMacAndreasId = @"io.github.mac-andreas.MacAndreas";
}
namespace macandreas {
void PauseGame();
}

@interface MacAndreasMenuTarget : NSObject <NSMenuDelegate>
@property(strong) NSMenuItem *windowedItem, *fullScreenItem;
@end

namespace macandreas {
namespace {
NSStatusItem* g_game = nil;
NSStatusItem* g_macandreas = nil;
MacAndreasMenuTarget* g_target = nil;

NSString* MacAndreasApp() {
  NSFileManager* fm = NSFileManager.defaultManager;
  if (const char* e = std::getenv("MACANDREAS_APP"); e && *e && [fm fileExistsAtPath:@(e)]) return @(e);
  for (NSString* p in @[ @"/Applications/MacAndreas.app",
                         [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/MacAndreas.app"] ])
    if ([fm fileExistsAtPath:p]) return p;
  return nil;
}

NSWindow* GameWindow() {
  NSWindow* best = nil;
  for (NSWindow* w in NSApp.windows)
    if (w.visible && w.canBecomeMainWindow && (!best || NSWidth(w.frame) * NSHeight(w.frame) > NSWidth(best.frame) * NSHeight(best.frame)))
      best = w;
  return best;
}
}

int ScreenRate() {
  static const int test = [] {
    const char* e = std::getenv("SA_TEST_SCREEN_HZ");
    return e ? std::atoi(e) : 0;
  }();
  if (test > 0) return test;
  static int rate = 60;
  static NSTimeInterval again = 0;
  if (!NSThread.isMainThread) return rate;
  const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
  if (now < again) return rate;
  again = now + 1;
  NSScreen* s = NSApp ? GameWindow().screen : nil;
  if (!s) s = NSScreen.screens.firstObject;
  if (const NSInteger hz = s.maximumFramesPerSecond; hz > 0) rate = int(hz);
  return rate;
}

namespace {
bool IsFullScreen() {
  NSWindow* w = GameWindow();
  return w && (w.styleMask & NSWindowStyleMaskFullScreen);
}

void Remember(bool full) {
  CFPreferencesSetAppValue(CFSTR("Window"), full ? kCFBooleanFalse : kCFBooleanTrue, (__bridge CFStringRef)kMacAndreasId);
  CFPreferencesAppSynchronize((__bridge CFStringRef)kMacAndreasId);
  NSString* path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/play.env"];
  NSString* text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
  if (!text) return;
  NSMutableArray* lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
  NSString* line = [NSString stringWithFormat:@"SA_FULLSCREEN='%@'", full ? @"desktop" : @"window"];
  BOOL found = NO;
  for (NSUInteger i = 0; i < lines.count; i++)
    if ([lines[i] hasPrefix:@"SA_FULLSCREEN="]) {
      lines[i] = line;
      found = YES;
    }
  if (!found) [lines insertObject:line atIndex:lines.count && ![lines.lastObject length] ? lines.count - 1 : lines.count];
  [[lines componentsJoinedByString:@"\n"] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

void ShowMacAndreasItem() {
  if (g_macandreas)
    g_macandreas.visible = [NSRunningApplication runningApplicationsWithBundleIdentifier:kMacAndreasId].count == 0;
}

NSMenuItem* Item(NSMenu* menu, NSString* title, SEL action, id object, NSString* symbol) {
  NSMenuItem* item = [menu addItemWithTitle:title action:action keyEquivalent:@""];
  item.target = g_target;
  item.representedObject = object;
  if (symbol) item.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
  return item;
}
NSImage* MacAndreasMark() {
  NSImage* icon = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:YES drawingHandler:^BOOL(NSRect) {
    NSBezierPath* p = [NSBezierPath bezierPath];
    [p moveToPoint:NSMakePoint(2.2, 13.2)];
    [p lineToPoint:NSMakePoint(2.2, 2.6)];
    [p lineToPoint:NSMakePoint(9, 9.2)];
    [p lineToPoint:NSMakePoint(15.8, 2.6)];
    [p lineToPoint:NSMakePoint(15.8, 13.2)];
    [p moveToPoint:NSMakePoint(4.6, 16)];
    [p lineToPoint:NSMakePoint(9, 7.6)];
    [p lineToPoint:NSMakePoint(13.4, 16)];
    [p moveToPoint:NSMakePoint(6.4, 12.8)];
    [p lineToPoint:NSMakePoint(11.6, 12.8)];
    p.lineWidth = 1.5;
    p.lineJoinStyle = NSLineJoinStyleRound;
    p.lineCapStyle = NSLineCapStyleRound;
    [NSColor.blackColor setStroke];
    [p stroke];
    return YES;
  }];
  [icon setTemplate:YES];
  return icon;
}
NSImage* GameMark() {
  NSImage* icon = [[NSImage imageWithSystemSymbolName:@"gamecontroller.fill" accessibilityDescription:@"Game"]
      imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightRegular]];
  [icon setTemplate:YES];
  return icon;
}
}
}

@implementation MacAndreasMenuTarget
- (void)openFolder:(NSMenuItem*)item {
  NSString* path = item.representedObject;
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
}
- (void)openTab:(NSMenuItem*)item {
  NSString* app = macandreas::MacAndreasApp();
  if (!app) return;
  NSWorkspaceOpenConfiguration* c = [NSWorkspaceOpenConfiguration configuration];
  c.activates = YES;
  if ([item.representedObject isKindOfClass:NSNumber.class])
    c.arguments = @[ @"-SelectTab", [item.representedObject stringValue] ];
  [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:app] configuration:c completionHandler:nil];
}
- (void)chooseWindowMode:(NSMenuItem*)item {
  const bool full = [item.representedObject boolValue];
  NSWindow* w = macandreas::GameWindow();
  if (w && macandreas::IsFullScreen() != full) [w toggleFullScreen:nil];
  macandreas::Remember(full);
}
- (void)pauseGame:(id)sender {
  macandreas::PauseGame();
}
- (void)quit:(NSMenuItem*)item {
  [NSApp terminate:nil];
}
- (void)menuNeedsUpdate:(NSMenu*)menu {
  const bool full = macandreas::IsFullScreen();
  self.windowedItem.state = full ? NSControlStateValueOff : NSControlStateValueOn;
  self.fullScreenItem.state = full ? NSControlStateValueOn : NSControlStateValueOff;
}
@end

namespace macandreas {

bool CloseWindowPauses() {
  NSMutableArray<NSMenu*>* menus = [NSMutableArray arrayWithObject:NSApp.mainMenu ?: [NSMenu new]];
  for (NSUInteger i = 0; i < menus.count; i++)
    for (NSMenuItem* item in menus[i].itemArray) {
      if (item.submenu) [menus addObject:item.submenu];
      const NSEventModifierFlags mods =
          item.keyEquivalentModifierMask & NSEventModifierFlagDeviceIndependentFlagsMask;
      if ([item.keyEquivalent isEqualToString:@"w"] && mods == NSEventModifierFlagCommand) {
        item.title = @"Pause";
        item.target = g_target;
        item.action = @selector(pauseGame:);
        return true;
      }
    }
  return false;
}

void ConfirmQuit() {
  NSWindow* w = GameWindow();
  if (!w || w.attachedSheet) return;
  NSAlert* alert = [NSAlert new];
  alert.messageText = @"Quit SA?";
  alert.informativeText = @"Progress since your last save will be lost.";
  [alert addButtonWithTitle:@"Quit"];
  [alert addButtonWithTitle:@"Cancel"].keyEquivalent = @"\033";
  [NSCursor.arrowCursor set];
  [alert beginSheetModalForWindow:w
                completionHandler:^(NSModalResponse r) {
                  if (r == NSAlertFirstButtonReturn) [NSApp terminate:nil];
                }];
  std::fprintf(stderr, "game: the quit question, as a sheet (the menus are a plugin's)\n");
}

bool NoCommandQ() {
  NSMutableArray<NSMenu*>* menus = [NSMutableArray arrayWithObject:NSApp.mainMenu ?: [NSMenu new]];
  bool found = false;
  for (NSUInteger i = 0; i < menus.count; i++)
    for (NSMenuItem* item in menus[i].itemArray) {
      if (item.submenu) [menus addObject:item.submenu];
      const NSEventModifierFlags mods =
          item.keyEquivalentModifierMask & NSEventModifierFlagDeviceIndependentFlagsMask;
      if ([item.keyEquivalent isEqualToString:@"q"] && mods == NSEventModifierFlagCommand) {
        item.keyEquivalent = @"";
        found = true;
        std::fprintf(stderr, "game: Cmd+Q does nothing (Quit stays in the menu)\n");
      }
    }
  return found;
}

void InstallTrackpad() {
  constexpr double kStep = 40, kSwipe = 50, kDecide = 12;
  [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskScrollWheel handler:^NSEvent*(NSEvent* e) {
    if (!e.hasPreciseScrollingDeltas) return e;
    if (e.phase == NSEventPhaseNone && e.momentumPhase == NSEventPhaseNone) return e;
    if (e.momentumPhase != NSEventPhaseNone) return nil;
    static double ax = 0, ay = 0, stepped = 0;
    static int axis = 0;
    static bool swiped = false;
    if (e.phase & (NSEventPhaseBegan | NSEventPhaseMayBegin)) {
      ax = ay = stepped = 0;
      axis = 0;
      swiped = false;
    }
    const double flip = e.isDirectionInvertedFromDevice ? 1 : -1;
    ax += flip * e.scrollingDeltaX;
    ay += e.scrollingDeltaY;
    if (!axis && std::max(std::fabs(ax), std::fabs(ay)) >= kDecide) axis = std::fabs(ax) > std::fabs(ay) ? 1 : 2;
    if (axis == 1 && !swiped && std::fabs(ax) >= kSwipe) {
      swiped = true;
      const uint32_t ped = recomp::Rd32(0x00B7CD98);
      if (ped && (recomp::Rd32(ped + 0x46C) & 0x100))
        recomp::EmitRawInput(recomp::RawInput::Wheel, 0, ax < 0 ? 120 : -120);
    } else if (axis == 2) {
      while (ay - stepped >= kStep) {
        stepped += kStep;
        recomp::EmitRawInput(recomp::RawInput::Wheel, 0, 120);
      }
      while (ay - stepped <= -kStep) {
        stepped -= kStep;
        recomp::EmitRawInput(recomp::RawInput::Wheel, 0, -120);
      }
    }
    return nil;
  }];
}

char TitleBarDoubleClick() {
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  NSString* a = [d stringForKey:@"AppleActionOnDoubleClick"];
  if ([a isEqualToString:@"Minimize"]) return 'm';
  if ([a isEqualToString:@"None"]) return 0;
  if (!a && [d boolForKey:@"AppleMiniaturizeOnDoubleClick"]) return 'm';
  return 'z';
}

static bool g_test_held = false;

SDL_Window* SdlWindow(NSWindow* w, bool* held) {
  int n = 0;
  SDL_Window** list = SDL_GetWindows(&n);
  SDL_Window* found = nullptr;
  for (int i = 0; list && i < n && !found; i++)
    if (SDL_GetPointerProperty(SDL_GetWindowProperties(list[i]), SDL_PROP_WINDOW_COCOA_WINDOW_POINTER, nullptr) ==
        (__bridge void*)w)
      found = list[i];
  SDL_free(list);
  if (held) *held = g_test_held || (found && SDL_GetWindowRelativeMouseMode(found));
  return found;
}

void ZoomGameWindow(NSWindow* w) {
  static NSRect own = NSZeroRect;
  NSScreen* screen = w.screen ?: NSScreen.mainScreen;
  if (!screen) return;
  const NSRect vis = screen.visibleFrame, f = w.frame;
  const bool filled = f.size.width >= vis.size.width - 4 && f.size.height >= vis.size.height - 4;
  NSRect to = vis;
  if (!filled) {
    own = f;
  } else if (!NSIsEmptyRect(own) && NSContainsRect(vis, own)) {
    to = own;
  } else {
    const NSRect c = [w contentRectForFrameRect:f];
    to = [w frameRectForContentRect:NSMakeRect(0, 0, std::round(c.size.width * 0.75), std::round(c.size.height * 0.75))];
    to.origin = NSMakePoint(std::round(NSMidX(vis) - to.size.width / 2), std::round(NSMidY(vis) - to.size.height / 2));
  }
  [w setFrame:to display:YES animate:YES];
}

void InstallTitleBarClicks() {
  [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown |
                                                NSEventMaskOtherMouseDown
                                        handler:^NSEvent*(NSEvent* e) {
    NSWindow* w = e.window;
    if (!w || e.clickCount < 2 || (w.styleMask & NSWindowStyleMaskFullScreen)) return e;
    const NSPoint p = e.locationInWindow;
    if (p.y < NSMaxY(w.contentLayoutRect)) return e;
    for (NSNumber* b in @[ @(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton) ])
      if (NSButton* button = [w standardWindowButton:NSWindowButton(b.integerValue)];
          button && NSPointInRect(p, [button convertRect:button.bounds toView:nil]))
        return e;
    bool held = false;
    if (!SdlWindow(w, &held)) return e;
    const bool left = e.type == NSEventTypeLeftMouseDown && !(e.modifierFlags & NSEventModifierFlagControl);
    if (!left || held || e.clickCount != 2) return nil;
    switch (TitleBarDoubleClick()) {
      case 'z': ZoomGameWindow(w); break;
      case 'm': [w miniaturize:nil]; break;
    }
    return nil;
  }];
}

void InstallResizeWatch() {
  static NSMutableArray<NSString*>* last = [NSMutableArray new];
  auto note = ^(NSString* what) {
    [last addObject:what];
    if (last.count > 6) [last removeObjectAtIndex:0];
  };
  const NSEventMask gestures = NSEventMaskMagnify | NSEventMaskSmartMagnify | NSEventMaskRotate | NSEventMaskSwipe;
  [NSEvent addLocalMonitorForEventsMatchingMask:gestures | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown |
                                                NSEventMaskOtherMouseDown
                                        handler:^NSEvent*(NSEvent* e) {
    const bool gesture = (NSEventMaskFromType(e.type) & gestures) != 0;
    note(gesture ? [NSString stringWithFormat:@"gesture %d", int(e.type)]
                 : [NSString stringWithFormat:@"down %d x%d at %.0f,%.0f", int(e.type), int(e.clickCount),
                                              e.locationInWindow.x, e.locationInWindow.y]);
    static const bool debug = std::getenv("SA_RESIZE_DEBUG") != nullptr;
    if (debug)
      std::fprintf(stderr, "window debug: %s, window %s, frame %s, active %d\n", last.lastObject.UTF8String,
                   e.window ? (SdlWindow(e.window, nullptr) ? "game" : "other") : "none",
                   NSStringFromRect(e.window.frame).UTF8String, int(NSApp.active));
    if (!gesture || !e.window || !SdlWindow(e.window, nullptr)) return e;
    if (e.type == NSEventTypeMagnify || e.type == NSEventTypeSmartMagnify) return nil;
    return e;
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidResizeNotification object:nil queue:nil
                                              usingBlock:^(NSNotification* n) {
    NSWindow* w = n.object;
    if (std::getenv("SA_RESIZE_DEBUG") && [w isKindOfClass:NSWindow.class])
      std::fprintf(stderr, "window debug: resize step %s %s\n", NSStringFromRect(w.frame).UTF8String,
                   NSStringFromClass(w.class).UTF8String);
    if (![w isKindOfClass:NSWindow.class] || !SdlWindow(w, nullptr)) return;
    static int generation = 0;
    const int mine = ++generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      static NSSize was = NSZeroSize;
      if (mine != generation || NSEqualSizes(was, w.frame.size)) return;
      std::fprintf(stderr, "window: size %.0fx%.0f -> %.0fx%.0f%s, before it: %s\n", was.width, was.height,
                   w.frame.size.width, w.frame.size.height,
                   (w.styleMask & NSWindowStyleMaskFullScreen) ? " (full screen)" : "",
                   [last componentsJoinedByString:@"; "].UTF8String);
      was = w.frame.size;
    });
  }];
}

void KeepHeldPointerInPicture() {
  NSWindow* w = GameWindow();
  bool held = false;
  if (!w || !NSApp.active || !w.keyWindow || !SdlWindow(w, &held) || !held || g_test_held) return;
  const NSRect picture = [w convertRectToScreen:w.contentLayoutRect];
  const NSPoint at = NSEvent.mouseLocation;
  if (NSPointInRect(at, NSInsetRect(picture, 60, 60))) return;
  const CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
  CGWarpMouseCursorPosition(CGPointMake(NSMidX(picture), top - NSMidY(picture)));
  CGAssociateMouseAndMouseCursorPosition(false);
  static bool said = false;
  if (!said) std::fprintf(stderr, "mouse: the held pointer moved to the picture's middle (it was at %.0f,%.0f)\n", at.x, at.y);
  said = true;
}

void TestTitleClicks() {
  static const char* steps = std::getenv("SA_TEST_TITLE_CLICKS");
  static double start = 0;
  static int at = -1;
  static NSArray<NSString*>* list = nil;
  if (!steps || !*steps) return;
  const double now = NSDate.timeIntervalSinceReferenceDate;
  if (!list) {
    list = [@(steps) componentsSeparatedByString:@","];
    start = now;
  }
  NSWindow* w = GameWindow();
  if (!w) return;
  const int due = int((now - start - 12) / 2);
  if (due <= at || at + 1 > int(list.count)) return;
  if (at >= 0)
    std::fprintf(stderr, "game: test title clicks %d %s: %s zoomed-out %s\n", at, list[at].UTF8String,
                 NSStringFromRect(w.frame).UTF8String, NSEqualRects(w.frame, w.screen.visibleFrame) ? "no" : "yes");
  else
    std::fprintf(stderr, "game: test title clicks: opened %s, screen %s\n", NSStringFromRect(w.frame).UTF8String,
                 NSStringFromRect(w.screen.visibleFrame).UTF8String);
  at++;
  if (at >= int(list.count)) return;
  NSString* step = list[at];
  g_test_held = [step isEqualToString:@"H"];
  if ([step isEqualToString:@"-"]) return;
  const bool game = [step isEqualToString:@"G"];
  const bool right = game || [step isEqualToString:@"R"], control = [step isEqualToString:@"C"];
  const NSPoint p = game ? NSMakePoint(w.frame.size.width / 2, NSMaxY(w.contentLayoutRect) / 2)
                         : NSMakePoint(w.frame.size.width / 2, (NSMaxY(w.contentLayoutRect) + w.frame.size.height) / 2);
  for (NSInteger click = 1; click <= 2; click++)
    for (NSEventType t : {right ? NSEventTypeRightMouseDown : NSEventTypeLeftMouseDown,
                          right ? NSEventTypeRightMouseUp : NSEventTypeLeftMouseUp})
      [NSApp postEvent:[NSEvent mouseEventWithType:t location:p modifierFlags:control ? NSEventModifierFlagControl : 0
                                         timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber
                                           context:nil eventNumber:0 clickCount:click pressure:1]
               atStart:NO];
}

void MenuBarFrame() {
  if (!NSApp) return;
  if (!g_target) g_target = [MacAndreasMenuTarget new];
  static bool close_pauses = false;
  if (!close_pauses) close_pauses = CloseWindowPauses();
  static bool no_command_q = false;
  if (!no_command_q) no_command_q = NoCommandQ();
  TestTitleClicks();
  KeepHeldPointerInPicture();
  static bool tried = false;
  if (tried) return;
  tried = true;
  InstallTrackpad();
  InstallTitleBarClicks();
  InstallResizeWatch();
  NSString* home = NSHomeDirectory();
  const char* uf = std::getenv("SA_USER_FILES");
  NSString* userFiles = uf && *uf ? @(uf) : [home stringByAppendingPathComponent:@"Documents/MacAndreas"];

  if (NSString* app = MacAndreasApp()) {
    g_macandreas = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    g_macandreas.button.image = MacAndreasMark();
    g_macandreas.button.toolTip = @"MacAndreas";
    NSMenu* menu = [NSMenu new];
    Item(menu, @"Open MacAndreas", @selector(openTab:), nil, nil);
    [menu addItem:NSMenuItem.separatorItem];
    NSArray* tabs = @[ @[ @"Build", @"hammer" ], @[ @"Mods", @"puzzlepiece.extension" ], @[ @"Patches", @"bandage" ],
                       @[ @"Game Settings", @"gamecontroller" ], @[ @"App Settings", @"gearshape" ],
                       @[ @"Analytics", @"chart.bar" ], @[ @"About", @"info.circle" ] ];
    for (NSUInteger i = 0; i < tabs.count; i++) Item(menu, tabs[i][0], @selector(openTab:), @(i), tabs[i][1]);
    [menu addItem:NSMenuItem.separatorItem];
    Item(menu, @"Mods Folder", @selector(openFolder:),
         [home stringByAppendingPathComponent:@"Library/Application Support/MacAndreas/Mods"], @"folder");
    Item(menu, @"Saves Folder", @selector(openFolder:), userFiles, @"externaldrive");
    Item(menu, @"Gallery (Photos You Took)", @selector(openFolder:), [userFiles stringByAppendingPathComponent:@"Gallery"],
         @"photo.on.rectangle");
    [menu addItem:NSMenuItem.separatorItem];
    Item(menu, @"Quit SA", @selector(quit:), nil, @"power");
    g_macandreas.menu = menu;
    ShowMacAndreasItem();
    NSNotificationCenter* wc = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSNotificationName n in @[ NSWorkspaceDidLaunchApplicationNotification, NSWorkspaceDidTerminateApplicationNotification ])
      [wc addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) {
        NSRunningApplication* a = note.userInfo[NSWorkspaceApplicationKey];
        if ([a.bundleIdentifier isEqualToString:kMacAndreasId]) ShowMacAndreasItem();
      }];
  }

  g_game = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
  g_game.button.image = GameMark();
  g_game.button.toolTip = @"SA";
  NSMenu* menu = [NSMenu new];
  menu.delegate = g_target;
  g_target.windowedItem = Item(menu, @"Windowed", @selector(chooseWindowMode:), @NO, @"macwindow");
  g_target.fullScreenItem = Item(menu, @"Full Screen", @selector(chooseWindowMode:), @YES, @"arrow.up.left.and.arrow.down.right");
  [menu addItem:NSMenuItem.separatorItem];
  Item(menu, @"Quit SA", @selector(quit:), nil, @"power");
  g_game.menu = menu;
}

}
