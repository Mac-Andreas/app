#import <AppKit/AppKit.h>

#include <cstdlib>

namespace {
NSString* const kMacAndreasId = @"io.github.mac-andreas.MacAndreas";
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
NSImage* MenuIcon(NSImage* image) {
  NSImage* icon = [image copy];
  icon.size = NSMakeSize(18, 18);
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

void MenuBarFrame() {
  static bool tried = false;
  if (tried || !NSApp) return;
  tried = true;
  g_target = [MacAndreasMenuTarget new];
  NSString* home = NSHomeDirectory();
  const char* uf = std::getenv("SA_USER_FILES");
  NSString* userFiles = uf && *uf ? @(uf) : [home stringByAppendingPathComponent:@"Documents/MacAndreas"];

  if (NSString* app = MacAndreasApp()) {
    g_macandreas = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    g_macandreas.button.image = MenuIcon([NSWorkspace.sharedWorkspace iconForFile:app]);
    g_macandreas.button.toolTip = @"MacAndreas";
    NSMenu* menu = [NSMenu new];
    Item(menu, @"Open MacAndreas", @selector(openTab:), nil, nil);
    [menu addItem:NSMenuItem.separatorItem];
    NSArray* tabs = @[ @[ @"Build", @"hammer" ], @[ @"Mods", @"puzzlepiece.extension" ], @[ @"Patches", @"bandage" ],
                       @[ @"Game Settings", @"gamecontroller" ], @[ @"App Settings", @"gearshape" ],
                       @[ @"About", @"info.circle" ] ];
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
  g_game.button.image = MenuIcon(NSApp.applicationIconImage);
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
