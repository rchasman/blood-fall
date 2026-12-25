#import "bf.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <stdatomic.h>

#if !__has_feature(objc_arc)
#error "bf_ui.m requires ARC"
#endif

static _Atomic bool initialized, quitting;
static NSString *decode(const uint8_t *text, size_t length) {
    if (!text && length) return nil;
    return [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
}

static void onMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool { @try { block(); } @catch (NSException *ex) { NSLog(@"HUD: %@", ex.name); } }
    });
}

@interface BFPanel : NSPanel
@property (nonatomic, copy) dispatch_block_t onEscape;
@end
@implementation BFPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)cancelOperation:(id)sender {
    if (_onEscape) _onEscape();
}
@end

@interface BFOverlay : NSView
@property NSMutableArray<NSDictionary *> *marks;
@property NSMutableArray<NSDictionary *> *ripples;
@property NSDictionary *confirmation;
@property NSPoint cursor;
@property BOOL hasCursor;
@end

static NSBezierPath *ring(NSPoint p, CGFloat radius) {
    NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - radius, p.y - radius, 2 * radius, 2 * radius)];
    path.lineWidth = 2.5;
    return path;
}

static void caption(NSString *text, NSPoint p) {
    if (!text.length) return;
    NSDictionary *style = @{NSForegroundColorAttributeName:NSColor.whiteColor,
        NSFontAttributeName:[NSFont systemFontOfSize:14 weight:NSFontWeightSemibold]};
    NSSize size = [text sizeWithAttributes:style];
    [[NSColor.blackColor colorWithAlphaComponent:0.86] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(p.x - 8, p.y - 4, size.width + 16, size.height + 8)
                                     xRadius:7 yRadius:7] fill];
    [text drawAtPoint:p withAttributes:style];
}

@implementation BFOverlay
- (NSPoint)pointX:(double)x y:(double)y {
    CGFloat primaryHeight = CGDisplayBounds(CGMainDisplayID()).size.height;
    return [self.window convertPointFromScreen:NSMakePoint(x, primaryHeight - y)];
}
- (void)drawRect:(NSRect)dirtyRect {
    NSRectFillUsingOperation(dirtyRect, NSCompositingOperationClear);
    CGFloat pulse = sin(bf_now_ms() / 180.0);
    NSColor *crimson = [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:1];
    NSColor *brightRed = [NSColor colorWithSRGBRed:0.957 green:0.278 blue:0.373 alpha:1];
    NSShadow *glow = [NSShadow new];
    glow.shadowColor = crimson;
    glow.shadowBlurRadius = 10;
    glow.shadowOffset = NSZeroSize;
    [glow set];
    NSGraphicsContext.currentContext.shouldAntialias = YES;
    [brightRed setStroke];
    if (_hasCursor) {
        [ring(_cursor, 10 + 2 * pulse) stroke];
        [crimson setFill];
        [ring(_cursor, 4) fill];
    }
    for (NSDictionary *mark in _marks) {
        NSPoint p = [mark[@"from"] pointValue], q = [mark[@"to"] pointValue];
        NSInteger kind = [mark[@"kind"] integerValue];
        if (kind == 2) {
            NSRect box = NSMakeRect(MIN(p.x, q.x), MIN(p.y, q.y), fabs(q.x - p.x), fabs(q.y - p.y));
            [[NSBezierPath bezierPathWithRoundedRect:box xRadius:6 yRadius:6] stroke];
        } else if (kind == 3) {
            CGFloat angle = atan2(q.y - p.y, q.x - p.x);
            [NSBezierPath strokeLineFromPoint:p toPoint:q];
            for (int side = -1; side <= 1; side += 2) {
                CGFloat a = angle + side * 0.48;
                [NSBezierPath strokeLineFromPoint:q toPoint:NSMakePoint(q.x - 15 * cos(a), q.y - 15 * sin(a))];
            }
        } else [ring(p, MAX(1.0, [mark[@"radius"] doubleValue])) stroke];
        caption(mark[@"label"], NSMakePoint(p.x + 12, p.y + 14));
    }
    for (NSDictionary *ripple in _ripples.copy) {
        double progress = (bf_now_ms() - [ripple[@"time"] unsignedLongLongValue]) / 450.0;
        if (progress >= 1) { [_ripples removeObjectIdenticalTo:ripple]; continue; }
        NSColor *color = [ripple[@"secondary"] boolValue] ? NSColor.whiteColor : brightRed;
        [[color colorWithAlphaComponent:1 - progress] setStroke];
        [ring([ripple[@"point"] pointValue], 6 + progress * 38) stroke];
    }
    if (_confirmation) {
        NSPoint p = NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
        if ([_confirmation[@"point"] boolValue]) p = [self pointX:[_confirmation[@"x"] doubleValue] y:[_confirmation[@"y"] doubleValue]];
        [brightRed setStroke];
        [ring(p, 34 + pulse * 4) stroke];
        caption(@"Ctrl + Option + Return to approve  /  Esc to cancel", NSMakePoint(p.x + 15, p.y + 42));
    }
}
@end

typedef struct {
    const char *label;
    const char *shortLabel;
    UInt32 keyCode;
    UInt32 modifiers;
} BFHotkeyPreset;

static const BFHotkeyPreset kHotkeyPresets[] = {
    { "Option + Shift + Space", "⌥⇧Space", kVK_Space, optionKey | shiftKey },
    { "Control + Shift + Space", "⌃⇧Space", kVK_Space, controlKey | shiftKey },
    { "Command + Shift + Space", "⌘⇧Space", kVK_Space, cmdKey | shiftKey },
    { "Control + Option + Space", "⌃⌥Space", kVK_Space, controlKey | optionKey },
    { "Option + F", "⌥F", kVK_ANSI_F, optionKey },
};
static const NSInteger kHotkeyPresetCount = (NSInteger)(sizeof(kHotkeyPresets) / sizeof(kHotkeyPresets[0]));

@interface BFUI : NSObject <NSMenuDelegate>
@property NSStatusItem *item;
@property NSMenuItem *statusMenuItem;
@property NSMenuItem *toggleMenuItem;
@property NSMenu *hotkeyMenu;
@property NSMenu *permsMenu;
@property NSMenuItem *permAxItem, *permScreenItem, *permMicItem, *permSpeechItem;
@property EventHotKeyRef hotKeyRef;
@property NSInteger hotkeyIndex;
@property BFPanel *panel;
@property NSWindow *window;
@property BFOverlay *overlay;
@property NSView *orb;
@property NSTextField *field, *status, *telemetry;
@property NSButton *mic;
@property NSMutableArray<NSDictionary *> *prompts;
@property AVAudioEngine *engine;
@property SFSpeechRecognizer *recognizer;
@property SFSpeechAudioBufferRecognitionRequest *request;
@property SFSpeechRecognitionTask *task;
@property AVSpeechSynthesizer *speaker;
@property NSString *previousStatus;
- (void)setup;
- (void)show;
- (void)toggle;
- (void)updateRunningState:(NSString *)state active:(BOOL)active;
- (void)applyHotkeyIndex:(NSInteger)index;
@end
static BFUI *ui;

static OSStatus hotKey(EventHandlerCallRef handler, EventRef event, void *context) {
    EventHotKeyID key = {0};
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key) != noErr ||
        key.signature != 'BFal' || key.id != 1) return eventNotHandledErr;
    if (initialized) onMain(^{ [ui toggle]; });
    return noErr;
}

@implementation BFUI
- (void)updateRunningState:(NSString *)state active:(BOOL)active {
    NSString *label = state.length ? state : @"Ready";
    _statusMenuItem.title = [NSString stringWithFormat:@"BloodFall: Running (%@)", label];
    _item.button.toolTip = [NSString stringWithFormat:@"BloodFall (%@) - %s", label, kHotkeyPresets[_hotkeyIndex].label];
    NSImage *menuIcon = [NSImage imageWithSystemSymbolName:@"drop.fill" accessibilityDescription:@"BloodFall"];
    if (menuIcon) {
        menuIcon.template = NO;
        NSColor *tint = active
            ? [NSColor colorWithSRGBRed:1.0 green:0.25 blue:0.35 alpha:1]
            : [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:1];
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithHierarchicalColor:tint];
        _item.button.image = [menuIcon imageWithSymbolConfiguration:cfg] ?: menuIcon;
        _item.button.title = active ? @" ●" : @"";
    } else {
        _item.button.title = active ? @"BF ●" : @"BF";
    }
}
- (void)refreshPermissions {
    bf_perms p = {0};
    bf_get_permissions(&p);
    _permAxItem.title = [NSString stringWithFormat:@"%@ Accessibility (click & type)", p.accessibility ? @"✓" : @"✗"];
    _permScreenItem.title = [NSString stringWithFormat:@"%@ Screen Recording (see screen)", p.screen_recording ? @"✓" : @"✗"];
    _permMicItem.title = [NSString stringWithFormat:@"%@ Microphone (voice)", p.microphone ? @"✓" : @"✗"];
    _permSpeechItem.title = [NSString stringWithFormat:@"%@ Speech Recognition (on-device)", p.speech_recognition ? @"✓" : @"✗"];
    if (!p.accessibility && !p.screen_recording) {
        _status.stringValue = @"Grant Accessibility & Screen Recording (menu bar drop -> Permissions)";
    } else if (!p.accessibility) {
        _status.stringValue = @"Grant Accessibility in System Settings (menu bar drop -> Permissions)";
    } else if (!p.screen_recording) {
        _status.stringValue = @"Grant Screen Recording in System Settings (menu bar drop -> Permissions)";
    }
}
- (void)menuWillOpen:(NSMenu *)menu {
    [self refreshPermissions];
}
- (void)openPermAccessibility {
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{@"AXTrustedCheckOptionPrompt": @YES});
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)openPermScreen {
    CGRequestScreenCaptureAccess();
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
}
- (void)openPermMic {
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
        onMain(^{ [self refreshPermissions]; });
    }];
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]];
}
- (void)openPermSpeech {
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        onMain(^{ [self refreshPermissions]; });
    }];
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"]];
}
- (void)selectHotkey:(NSMenuItem *)sender {
    [self applyHotkeyIndex:sender.tag];
}
- (void)applyHotkeyIndex:(NSInteger)index {
    if (index < 0 || index >= kHotkeyPresetCount) index = 0;
    if (_hotKeyRef) {
        UnregisterEventHotKey(_hotKeyRef);
        _hotKeyRef = NULL;
    }
    _hotkeyIndex = index;
    [NSUserDefaults.standardUserDefaults setInteger:index forKey:@"BFHotkeyPresetIndex"];
    const BFHotkeyPreset *preset = &kHotkeyPresets[index];
    EventHotKeyID key = {'BFal', 1};
    OSStatus err = RegisterEventHotKey(preset->keyCode, preset->modifiers, key, GetApplicationEventTarget(), 0, &_hotKeyRef);
    for (NSMenuItem *mi in _hotkeyMenu.itemArray) {
        mi.state = (mi.tag == index) ? NSControlStateValueOn : NSControlStateValueOff;
    }
    _toggleMenuItem.title = [NSString stringWithFormat:@"Show / Hide Pill (%s)", preset->shortLabel];
    if (err == noErr) {
        _status.stringValue = [NSString stringWithFormat:@"%s to talk  /  Esc to hide", preset->label];
        [self updateRunningState:@"Ready" active:NO];
    } else {
        _status.stringValue = [NSString stringWithFormat:@"%s unavailable. Pick another shortcut in the menu bar.", preset->label];
        [self updateRunningState:@"Shortcut conflict" active:NO];
    }
}
- (void)toggle {
    if (_panel.isVisible) {
        [self hidePanel];
    } else {
        [self show];
    }
}
- (void)show {
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    [_panel setFrameOrigin:NSMakePoint(NSMidX(screen) - NSWidth(_panel.frame) * 0.5, NSMaxY(screen) - NSHeight(_panel.frame) - 18)];
    [_panel orderFrontRegardless];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_field];
    if (!_engine && !_task &&
        SFSpeechRecognizer.authorizationStatus == SFSpeechRecognizerAuthorizationStatusAuthorized &&
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized) {
        [self listen];
    }
}
- (void)hidePanel {
    [self stopAudio];
    [_panel orderOut:nil];
}
- (void)stopAudio {
    if (_engine) {
        [_engine stop];
        [_engine.inputNode removeTapOnBus:0];
        _engine = nil;
    }
    [_request endAudio];
    NSImage *micIcon = [NSImage imageWithSystemSymbolName:@"mic.fill" accessibilityDescription:@"Voice"];
    if (micIcon) { _mic.image = micIcon; _mic.title = @""; } else { _mic.title = @"Mic"; }
    _mic.contentTintColor = [NSColor colorWithSRGBRed:0.75 green:0.74 blue:0.72 alpha:1];
    _orb.layer.backgroundColor = [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:0.9].CGColor;
    [self updateRunningState:@"Ready" active:NO];
}
- (void)stop {
    bf_input_abort_all();
    [self stopAudio];
    [_task cancel];
    _task = nil;
    _request = nil;
    [_speaker stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    [_prompts removeAllObjects];
    _status.stringValue = @"Stopped";
    [self updateRunningState:@"Stopped" active:NO];
}
- (void)quit {
    [self stop];
    if (_hotKeyRef) { UnregisterEventHotKey(_hotKeyRef); _hotKeyRef = NULL; }
    quitting = true;
    [_panel orderOut:nil];
    [_window orderOut:nil];
}
- (void)submit {
    NSString *text = [_field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) return;
    [self stopAudio];
    [_prompts addObject:@{@"data":[text dataUsingEncoding:NSUTF8StringEncoding], @"mode":@(0)}];
    _field.stringValue = @"";
    _status.stringValue = @"Working...";
    [self updateRunningState:@"Working..." active:YES];
    [_panel makeFirstResponder:nil];
}
- (void)listen {
    if (_engine) { [self stopAudio]; return; }
    if (_task) return;
    NSBundle *bundle = NSBundle.mainBundle;
    if (![bundle objectForInfoDictionaryKey:@"NSSpeechRecognitionUsageDescription"] ||
        ![bundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"]) {
        _status.stringValue = @"Voice requires microphone and speech usage descriptions in the app bundle.";
        return;
    }
    if (SFSpeechRecognizer.authorizationStatus == SFSpeechRecognizerAuthorizationStatusNotDetermined) {
        [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
            onMain(^{ [self listen]; });
        }];
        return;
    }
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
            onMain(^{ [self listen]; });
        }];
        return;
    }
    if (SFSpeechRecognizer.authorizationStatus != SFSpeechRecognizerAuthorizationStatusAuthorized ||
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) {
        _status.stringValue = @"Allow microphone and speech recognition in System Settings.";
        return;
    }
    _recognizer = [SFSpeechRecognizer new];
    if (!_recognizer.available || !_recognizer.supportsOnDeviceRecognition) {
        _status.stringValue = @"On-device recognition is unavailable for this language.";
        return;
    }
    AVAudioEngine *engine = [AVAudioEngine new];
    AVAudioInputNode *input = engine.inputNode;
    AVAudioFormat *format = [input outputFormatForBus:0];
    if (!format.channelCount || !format.sampleRate) { _status.stringValue = @"No microphone available"; return; }
    SFSpeechAudioBufferRecognitionRequest *request = [SFSpeechAudioBufferRecognitionRequest new];
    request.requiresOnDeviceRecognition = YES;
    request.shouldReportPartialResults = YES;
    AVAudioNodeTapBlock receive = ^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
        [request appendAudioPCMBuffer:buffer];
    };
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
    if (@available(macOS 27.0, *)) {
        NSError *tapError;
        if (![input installTapOnBus:0 bufferSize:8192 format:format error:&tapError block:receive]) {
            _status.stringValue = tapError.localizedDescription ?: @"Microphone error";
            return;
        }
    }
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 270000
    else
#endif
#endif
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 270000
    {
        [input installTapOnBus:0 bufferSize:8192 format:format block:receive];
    }
#endif
    _request = request;
    _engine = engine;
    _task = [_recognizer recognitionTaskWithRequest:request resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
        onMain(^{
            if (self.request != request) return;
            if (result) self.field.stringValue = result.bestTranscription.formattedString;
            if (result.isFinal || error) {
                [self stopAudio];
                self.task = nil;
                self.request = nil;
                if (error) self.status.stringValue = error.localizedDescription;
                else [self submit];
            }
        });
    }];
    NSError *error;
    if (![_engine startAndReturnError:&error]) {
        [self stop];
        _status.stringValue = error.localizedDescription ?: @"Microphone error";
        return;
    }
    _status.stringValue = @"Listening...";
    NSImage *waveIcon = [NSImage imageWithSystemSymbolName:@"waveform" accessibilityDescription:@"Listening"];
    if (waveIcon) { _mic.image = waveIcon; _mic.title = @""; } else { _mic.title = @"Done"; }
    _mic.contentTintColor = [NSColor colorWithSRGBRed:0.957 green:0.278 blue:0.373 alpha:1];
    _orb.layer.backgroundColor = [NSColor colorWithSRGBRed:0.957 green:0.278 blue:0.373 alpha:1].CGColor;
    [self updateRunningState:@"Listening..." active:YES];
}
- (void)confirmation:(NSNotification *)note {
    NSDictionary *prompt = note.object;
    onMain(^{
        self.overlay.confirmation = prompt;
        self.overlay.needsDisplay = YES;
        if (prompt) {
            self.previousStatus = self.status.stringValue;
            self.status.stringValue = [NSString stringWithFormat:@"%@: %@", prompt[@"title"], prompt[@"reason"]];
            [self.panel orderFrontRegardless];
        } else {
            self.status.stringValue = self.previousStatus ?: @"Ready";
            self.previousStatus = nil;
        }
    });
}
- (void)setup {
    _prompts = [NSMutableArray array];
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSMenu *menu = [NSMenu new];
    _statusMenuItem = [[NSMenuItem alloc] initWithTitle:@"BloodFall: Running (Ready)" action:NULL keyEquivalent:@""];
    _statusMenuItem.enabled = NO;
    [menu addItem:_statusMenuItem];
    [menu addItem:NSMenuItem.separatorItem];
    _toggleMenuItem = [menu addItemWithTitle:@"Show / Hide Pill (⌥⇧Space)" action:@selector(toggle) keyEquivalent:@""];
    _toggleMenuItem.target = self;
    [menu addItemWithTitle:@"Stop Task (Esc twice)" action:@selector(stop) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *shortcutParent = [[NSMenuItem alloc] initWithTitle:@"Shortcut" action:NULL keyEquivalent:@""];
    _hotkeyMenu = [[NSMenu alloc] initWithTitle:@"Shortcut"];
    for (NSInteger i = 0; i < kHotkeyPresetCount; i++) {
        NSString *title = [NSString stringWithFormat:@"%s (%s)", kHotkeyPresets[i].label, kHotkeyPresets[i].shortLabel];
        NSMenuItem *mi = [_hotkeyMenu addItemWithTitle:title action:@selector(selectHotkey:) keyEquivalent:@""];
        mi.target = self;
        mi.tag = i;
    }
    shortcutParent.submenu = _hotkeyMenu;
    [menu addItem:shortcutParent];
    NSMenuItem *permsParent = [[NSMenuItem alloc] initWithTitle:@"Permissions" action:NULL keyEquivalent:@""];
    _permsMenu = [[NSMenu alloc] initWithTitle:@"Permissions"];
    _permAxItem = [_permsMenu addItemWithTitle:@"Accessibility" action:@selector(openPermAccessibility) keyEquivalent:@""];
    _permAxItem.target = self;
    _permScreenItem = [_permsMenu addItemWithTitle:@"Screen Recording" action:@selector(openPermScreen) keyEquivalent:@""];
    _permScreenItem.target = self;
    _permMicItem = [_permsMenu addItemWithTitle:@"Microphone" action:@selector(openPermMic) keyEquivalent:@""];
    _permMicItem.target = self;
    _permSpeechItem = [_permsMenu addItemWithTitle:@"Speech Recognition" action:@selector(openPermSpeech) keyEquivalent:@""];
    _permSpeechItem.target = self;
    permsParent.submenu = _permsMenu;
    [menu addItem:permsParent];
    menu.delegate = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Quit BloodFall" action:@selector(quit) keyEquivalent:@"q"].target = self;
    _item.menu = menu;
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    NSRect frame = NSMakeRect(NSMidX(screen) - 270, NSMaxY(screen) - 86, 540, 68);
    _panel = [[BFPanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    __weak BFUI *weakSelf = self;
    _panel.onEscape = ^{ [weakSelf hidePanel]; };
    _panel.level = NSFloatingWindowLevel;
    _panel.floatingPanel = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.movableByWindowBackground = YES;
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = YES;
    _panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    NSVisualEffectView *glass = [[NSVisualEffectView alloc] initWithFrame:_panel.contentView.bounds];
    glass.material = NSVisualEffectMaterialHUDWindow;
    glass.state = NSVisualEffectStateActive;
    glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    glass.wantsLayer = YES;
    glass.layer.cornerRadius = 22;
    glass.layer.borderWidth = 1;
    glass.layer.borderColor = [NSColor colorWithSRGBRed:0.20 green:0.18 blue:0.18 alpha:0.9].CGColor;
    glass.layer.masksToBounds = YES;
    _panel.contentView = glass;
    _orb = [[NSView alloc] initWithFrame:NSMakeRect(18, 34, 12, 12)];
    _orb.wantsLayer = YES;
    _orb.layer.cornerRadius = 6;
    _orb.layer.backgroundColor = [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:0.9].CGColor;
    _field = [NSTextField textFieldWithString:@""];
    _field.placeholderString = @"Talk or type anything...";
    _field.bordered = NO;
    _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.textColor = [NSColor colorWithSRGBRed:0.95 green:0.95 blue:0.95 alpha:1];
    _field.frame = NSMakeRect(38, 28, 386, 26);
    _field.font = [NSFont systemFontOfSize:15 weight:NSFontWeightMedium];
    _field.target = self;
    _field.action = @selector(submit);
    _mic = [NSButton buttonWithTitle:@"" target:self action:@selector(listen)];
    _mic.bordered = NO;
    _mic.bezelStyle = NSBezelStyleInline;
    NSImage *micIcon = [NSImage imageWithSystemSymbolName:@"mic.fill" accessibilityDescription:@"Voice"];
    if (micIcon) _mic.image = micIcon; else _mic.title = @"Mic";
    _mic.contentTintColor = [NSColor colorWithSRGBRed:0.75 green:0.74 blue:0.72 alpha:1];
    _mic.toolTip = @"Toggle voice listening";
    _mic.frame = NSMakeRect(430, 26, 30, 28);
    NSButton *stop = [NSButton buttonWithTitle:@"" target:self action:@selector(stop)];
    stop.bordered = NO;
    stop.bezelStyle = NSBezelStyleInline;
    NSImage *stopIcon = [NSImage imageWithSystemSymbolName:@"stop.circle.fill" accessibilityDescription:@"Stop"];
    if (stopIcon) stop.image = stopIcon; else stop.title = @"■";
    stop.contentTintColor = [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:1];
    stop.toolTip = @"Stop task (Esc twice)";
    stop.frame = NSMakeRect(464, 26, 30, 28);
    NSButton *closeBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(quit)];
    closeBtn.bordered = NO;
    closeBtn.bezelStyle = NSBezelStyleInline;
    NSImage *closeIcon = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close"];
    if (closeIcon) closeBtn.image = closeIcon; else closeBtn.title = @"×";
    closeBtn.contentTintColor = [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.55 alpha:1];
    closeBtn.toolTip = @"Quit BloodFall";
    closeBtn.frame = NSMakeRect(498, 26, 28, 28);
    _status = [NSTextField labelWithString:@"Option + Shift + Space to talk  /  Esc to hide"];
    _status.frame = NSMakeRect(38, 7, 300, 16);
    _status.font = [NSFont systemFontOfSize:11];
    _status.textColor = [NSColor colorWithSRGBRed:0.60 green:0.59 blue:0.57 alpha:1];
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    _telemetry = [NSTextField labelWithString:@""];
    _telemetry.frame = NSMakeRect(340, 7, 182, 16);
    _telemetry.alignment = NSTextAlignmentRight;
    _telemetry.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightMedium];
    _telemetry.textColor = [NSColor colorWithSRGBRed:0.82 green:0.74 blue:0.55 alpha:1];
    for (NSView *view in @[_orb, _field, _mic, stop, closeBtn, _status, _telemetry]) [glass addSubview:view];
    NSRect desktop = NSScreen.screens.firstObject.frame;
    for (NSScreen *display in NSScreen.screens) desktop = NSUnionRect(desktop, display.frame);
    _window = [[NSWindow alloc] initWithContentRect:desktop styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    _window.opaque = NO;
    _window.backgroundColor = NSColor.clearColor;
    _window.hasShadow = NO;
    _window.ignoresMouseEvents = YES;
    _window.level = NSStatusWindowLevel;
    _window.collectionBehavior = _panel.collectionBehavior | NSWindowCollectionBehaviorIgnoresCycle;
    _overlay = [[BFOverlay alloc] initWithFrame:_window.contentView.bounds];
    _overlay.marks = [NSMutableArray array];
    _overlay.ripples = [NSMutableArray array];
    _window.contentView = _overlay;
    [_window orderFrontRegardless];
    [NSTimer scheduledTimerWithTimeInterval:1.0/30 repeats:YES block:^(NSTimer *timer) {
        if (quitting) { [timer invalidate]; return; }
        BFOverlay *view = ui.overlay;
        if (view.hasCursor || view.ripples.count || view.confirmation) view.needsDisplay = YES;
    }];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(confirmation:) name:@"BFConfirmation" object:nil];
    EventTypeSpec type = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallApplicationEventHandler(hotKey, 1, &type, NULL, NULL);
    NSInteger saved = [NSUserDefaults.standardUserDefaults integerForKey:@"BFHotkeyPresetIndex"];
    [self applyHotkeyIndex:saved];
    bf_perms initialPerms = {0};
    bf_get_permissions(&initialPerms);
    if (!initialPerms.accessibility) {
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{@"AXTrustedCheckOptionPrompt": @YES});
    }
    if (!initialPerms.screen_recording) {
        CGRequestScreenCaptureAccess();
    }
    [self refreshPermissions];
    [self show];
}
@end

void bf_ui_init_app(void) {
    @autoreleasepool { @try {
        onMain(^{
            if (initialized) return;
            [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
            [NSApp finishLaunching];
            ui = [BFUI new];
            [ui setup];
            initialized = true;
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_status(const uint8_t *text, size_t len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(text, len);
        if (message) onMain(^{
            ui.status.stringValue = message;
            BOOL idle = [message isEqualToString:@"Ready"] || [message isEqualToString:@"Stopped"] ||
                        [message containsString:@"ms)"] || [message hasPrefix:@"Done"];
            [ui updateRunningState:idle ? @"Ready" : message active:!idle];
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_say(const uint8_t *text, size_t len, int32_t speak) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(text, len);
        if (!message) return;
        onMain(^{
            ui.status.stringValue = message;
            if (speak) {
                if (!ui.speaker) ui.speaker = [AVSpeechSynthesizer new];
                [ui.speaker speakUtterance:[AVSpeechUtterance speechUtteranceWithString:message]];
            }
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_cursor(double x, double y) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{
            ui.overlay.cursor = [ui.overlay pointX:x y:y];
            ui.overlay.hasCursor = YES;
            ui.overlay.needsDisplay = YES;
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_ripple(double x, double y, int32_t secondary) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{
            [ui.overlay.ripples addObject:@{@"point":[NSValue valueWithPoint:[ui.overlay pointX:x y:y]],
                @"time":@(bf_now_ms()), @"secondary":@(secondary)}];
            ui.overlay.needsDisplay = YES;
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_annotate(uint32_t kind, double x1, double y1, double x2, double y2, double radius,
                    const uint8_t *label, size_t label_len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *text = decode(label, label_len) ?: @"";
        onMain(^{
            [ui.overlay.marks addObject:@{@"kind":@(kind), @"radius":@(radius), @"label":text,
                @"from":[NSValue valueWithPoint:[ui.overlay pointX:x1 y:y1]],
                @"to":[NSValue valueWithPoint:[ui.overlay pointX:x2 y:y2]]}];
            ui.overlay.needsDisplay = YES;
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_clear_annotations(void) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{ [ui.overlay.marks removeAllObjects]; ui.overlay.needsDisplay = YES; });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_telemetry(const uint8_t *badge, size_t len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *text = decode(badge, len);
        if (text) onMain(^{ ui.telemetry.stringValue = text; });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_show_hud(void) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{ [ui show]; });
    } @catch (NSException *ex) { return; } }
}

int64_t bf_ui_poll_prompt(uint64_t timeout_ms, int32_t *mode_out, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        if (!initialized) return 0;
        if (!NSThread.isMainThread || !mode_out) return BF_ERR;
        uint64_t start = bf_now_ms();
        do {
            NSDictionary *prompt = ui.prompts.firstObject;
            if (prompt) {
                NSData *data = prompt[@"data"];
                if (data.length > cap) return -(int64_t)data.length;
                if (!out) return BF_ERR;
                memcpy(out, data.bytes, data.length);
                *mode_out = [prompt[@"mode"] intValue];
                [ui.prompts removeObjectAtIndex:0];
                return data.length;
            }
            uint64_t elapsed = bf_now_ms() - start;
            uint64_t remaining = timeout_ms > elapsed ? timeout_ms - elapsed : 0;
            NSDate *until = [NSDate dateWithTimeIntervalSinceNow:MIN(remaining, 16) / 1000.0];
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until inMode:NSDefaultRunLoopMode dequeue:YES];
            if (event) [NSApp sendEvent:event];
            [NSApp updateWindows];
        } while (!quitting && (ui.prompts.count || bf_now_ms() - start < timeout_ms));
        return 0;
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_ui_should_quit(void) {
    @autoreleasepool { @try { return quitting; } @catch (NSException *ex) { return BF_ERR; } }
}
