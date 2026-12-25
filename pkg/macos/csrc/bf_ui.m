#import "bf.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <stdatomic.h>
#include <math.h>

#if !__has_feature(objc_arc)
#error "bf_ui.m requires ARC"
#endif

static _Atomic bool initialized, quitting;
static _Atomic int g_audio_level_milli;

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

/* Frameless floating crimson Blood-Cloud emblem that breathes & pulses at 30fps */
@interface BFEmblemView : NSView
@property NSImage *emblem;
@property NSInteger state; /* 0 = idle, 1 = listening, 2 = thinking/working */
@property (nonatomic, copy) dispatch_block_t onClick;
@end

@implementation BFEmblemView
- (void)mouseUp:(NSEvent *)event {
    if (event.clickCount >= 1 && _onClick) _onClick();
}
- (void)drawRect:(NSRect)dirtyRect {
    NSRectFillUsingOperation(dirtyRect, NSCompositingOperationClear);
    if (!_emblem) return;
    NSGraphicsContext.currentContext.shouldAntialias = YES;
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    double t = bf_now_ms() / 1000.0;
    double scale = 1.0;
    double glowAlpha = 0.28;
    double glowBlur = 10.0;
    CGFloat dy = 0;

    if (_state == 0) {
        scale = 0.98 + 0.03 * sin(t * 2.1);
        glowAlpha = 0.24 + 0.10 * (0.5 + 0.5 * sin(t * 2.1));
        glowBlur = 9.0;
    } else if (_state == 1) {
        double lvl = (double)atomic_load(&g_audio_level_milli) / 1000.0;
        if (lvl < 0.08) lvl = 0.08;
        if (lvl > 1.0) lvl = 1.0;
        scale = 0.99 + 0.05 * sin(t * 6.5) + 0.10 * lvl;
        glowAlpha = 0.45 + 0.40 * lvl;
        glowBlur = 14.0 + 10.0 * lvl;
        dy = 1.2 * sin(t * 5.0);
    } else {
        double pulse = 0.5 + 0.5 * sin(t * 7.5);
        scale = 0.97 + 0.09 * pulse;
        glowAlpha = 0.42 + 0.42 * pulse;
        glowBlur = 12.0 + 10.0 * pulse;
        dy = 1.8 * sin(t * 4.5);
    }

    CGFloat base = 58.0;
    CGFloat sz = MIN(NSWidth(self.bounds) - 10.0, base * scale);
    NSRect target = NSMakeRect(NSMidX(self.bounds) - sz * 0.5,
                               NSMidY(self.bounds) - sz * 0.5 + dy,
                               sz, sz);

    [NSGraphicsContext saveGraphicsState];
    NSShadow *glow = [NSShadow new];
    glow.shadowColor = [NSColor colorWithSRGBRed:0.94 green:0.15 blue:0.27 alpha:glowAlpha];
    glow.shadowBlurRadius = glowBlur;
    glow.shadowOffset = NSZeroSize;
    [glow set];
    [_emblem drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
}
@end

/* Compact 7-bar crimson waveform inside the Listening / Thinking capsule */
@interface BFMiniWaveView : NSView
@property NSInteger state; /* 0 = idle, 1 = listening, 2 = thinking/working */
@end

@implementation BFMiniWaveView
- (void)drawRect:(NSRect)dirtyRect {
    NSRectFillUsingOperation(dirtyRect, NSCompositingOperationClear);
    NSGraphicsContext.currentContext.shouldAntialias = YES;
    double t = bf_now_ms() / 1000.0;
    NSColor *crimson = [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:1];
    NSColor *bright = [NSColor colorWithSRGBRed:0.98 green:0.30 blue:0.40 alpha:1];
    CGFloat cy = NSMidY(self.bounds);
    const int count = 7;
    CGFloat barW = 2.4, gap = 2.4;
    CGFloat totalW = count * barW + (count - 1) * gap;
    CGFloat startX = NSMidX(self.bounds) - totalW * 0.5;
    for (int i = 0; i < count; i++) {
        double env = sin(M_PI * (double)(i + 1) / (double)(count + 1));
        CGFloat h = 4.0;
        if (_state == 0) {
            h = MAX(3.0, 8.0 * env * (0.7 + 0.3 * sin(t * 2.4 + i * 0.6)));
            [[crimson colorWithAlphaComponent:0.55 + 0.3 * env] setFill];
        } else if (_state == 1) {
            double lvl = (double)atomic_load(&g_audio_level_milli) / 1000.0;
            if (lvl < 0.16) lvl = 0.16;
            if (lvl > 1.0) lvl = 1.0;
            double w = 0.55 + 0.45 * sin(t * 13.5 + i * 0.95);
            h = MAX(4.0, 19.0 * env * lvl * w);
            [[bright colorWithAlphaComponent:0.65 + 0.35 * env] setFill];
        } else {
            double w = 0.5 + 0.5 * sin(t * 9.5 - i * 0.85);
            h = MAX(3.5, 16.0 * env * (0.3 + 0.7 * w));
            [[bright colorWithAlphaComponent:0.4 + 0.6 * w] setFill];
        }
        NSRect r = NSMakeRect(startX + i * (barW + gap), cy - h * 0.5, barW, h);
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:1.2 yRadius:1.2] fill];
    }
}
@end

/* Crisp Skydive-style white circle with dark stop square inside */
@interface BFStopCircleButton : NSButton
@end
@implementation BFStopCircleButton
- (void)drawRect:(NSRect)dirtyRect {
    NSGraphicsContext.currentContext.shouldAntialias = YES;
    NSRect circle = NSInsetRect(self.bounds, 1.5, 1.5);
    [[NSColor colorWithSRGBRed:0.96 green:0.95 blue:0.95 alpha:0.96] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
    CGFloat sq = 7.0;
    NSRect inner = NSMakeRect(NSMidX(self.bounds) - sq * 0.5, NSMidY(self.bounds) - sq * 0.5, sq, sq);
    [[NSColor colorWithSRGBRed:0.12 green:0.11 blue:0.12 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:inner xRadius:1.8 yRadius:1.8] fill];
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
    NSDictionary *style = @{
        NSForegroundColorAttributeName: NSColor.whiteColor,
        NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
    };
    NSSize size = [text sizeWithAttributes:style];
    [[NSColor colorWithSRGBRed:0.06 green:0.06 blue:0.06 alpha:0.92] setFill];
    NSRect box = NSMakeRect(p.x - 9, p.y - 5, size.width + 18, size.height + 10);
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:box xRadius:8 yRadius:8];
    [bg fill];
    [[NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:0.75] setStroke];
    bg.lineWidth = 1.0;
    [bg stroke];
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
        [ring(_cursor, 9 + 2 * pulse) stroke];
        [crimson setFill];
        [ring(_cursor, 3.5) fill];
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
        } else {
            [ring(p, MAX(1.0, [mark[@"radius"] doubleValue])) stroke];
        }
        caption(mark[@"label"], NSMakePoint(p.x + 12, p.y + 14));
    }
    for (NSDictionary *ripple in _ripples.copy) {
        double progress = (bf_now_ms() - [ripple[@"time"] unsignedLongLongValue]) / 420.0;
        if (progress >= 1) { [_ripples removeObjectIdenticalTo:ripple]; continue; }
        NSColor *color = [ripple[@"secondary"] boolValue] ? NSColor.whiteColor : brightRed;
        [[color colorWithAlphaComponent:1 - progress] setStroke];
        [ring([ripple[@"point"] pointValue], 6 + progress * 34) stroke];
    }
    if (_confirmation) {
        NSPoint p = NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
        if ([_confirmation[@"point"] boolValue]) {
            p = [self pointX:[_confirmation[@"x"] doubleValue] y:[_confirmation[@"y"] doubleValue]];
        }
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
@property NSMenuItem *statusMenuItem, *toggleMenuItem;
@property NSMenu *hotkeyMenu, *permsMenu;
@property NSMenuItem *permAxItem, *permScreenItem, *permMicItem, *permSpeechItem;
@property EventHotKeyRef hotKeyRef;
@property NSInteger hotkeyIndex;

/* Floating Skydive-style Blood-Cloud + Waveform Listening Pill + Mission/Type Pill */
@property BFPanel *panel;
@property BFEmblemView *emblemView;
@property NSVisualEffectView *statusPill;
@property BFMiniWaveView *waveView;
@property NSTextField *pillStateLabel;
@property BFStopCircleButton *stopCircleBtn;
@property NSButton *kbBtn, *hideBtn;

@property NSVisualEffectView *missionPill;
@property NSTextField *missionLabel;
@property NSTextField *field;
@property BOOL typingMode;
@property BOOL working;
@property uint64_t missionHideAtMs;

/* Permissions setup card */
@property BFPanel *permPanel;
@property NSButton *cardAxBtn, *cardScreenBtn, *cardVoiceBtn;
@property NSTextField *cardAxState, *cardScreenState, *cardVoiceState;
@property BOOL userDismissedSetup;

/* Overlay & voice */
@property NSWindow *window;
@property BFOverlay *overlay;
@property NSMutableArray<NSDictionary *> *prompts;
@property AVAudioEngine *engine;
@property SFSpeechRecognizer *recognizer;
@property SFSpeechAudioBufferRecognitionRequest *request;
@property SFSpeechRecognitionTask *task;
@property AVSpeechSynthesizer *speaker;
- (void)setup;
- (void)show;
- (void)toggle;
- (void)showPermissionsCard;
- (void)updateRunningState:(NSString *)state active:(BOOL)active;
@end

static BFUI *ui;

static OSStatus hotKey(EventHandlerCallRef handler, EventRef event, void *context) {
    EventHotKeyID key = {0};
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key) != noErr ||
        key.signature != 'BFal' || key.id != 1) return eventNotHandledErr;
    if (initialized) onMain(^{ [ui toggle]; });
    return noErr;
}

static NSButton *iconBtn(NSRect frame, NSString *symbol, NSString *fallback, NSColor *tint, id target, SEL action, NSString *tip) {
    NSButton *b = [NSButton buttonWithTitle:@"" target:target action:action];
    b.frame = frame;
    b.bordered = NO;
    b.bezelStyle = NSBezelStyleInline;
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tip];
    if (img) b.image = img; else b.title = fallback;
    b.contentTintColor = tint;
    b.toolTip = tip;
    return b;
}

static NSButton *allowButton(NSRect frame, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:@"Allow" target:target action:action];
    b.frame = frame;
    b.bordered = NO;
    b.wantsLayer = YES;
    b.layer.cornerRadius = 12;
    b.layer.backgroundColor = [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:1].CGColor;
    b.attributedTitle = [[NSAttributedString alloc] initWithString:@"Allow" attributes:@{
        NSForegroundColorAttributeName: NSColor.whiteColor,
        NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold],
    }];
    return b;
}

static NSVisualEffectView *makeCapsule(NSRect frame) {
    NSVisualEffectView *v = [[NSVisualEffectView alloc] initWithFrame:frame];
    v.material = NSVisualEffectMaterialPopover;
    v.state = NSVisualEffectStateActive;
    v.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    v.wantsLayer = YES;
    v.layer.cornerRadius = frame.size.height * 0.5;
    v.layer.backgroundColor = [NSColor colorWithSRGBRed:0.09 green:0.085 blue:0.09 alpha:0.86].CGColor;
    v.layer.borderWidth = 1;
    v.layer.borderColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:0.14].CGColor;
    v.layer.masksToBounds = YES;
    return v;
}

@implementation BFUI

- (void)syncCapsuleControls {
    BOOL live = (_engine != nil) || _working;
    _stopCircleBtn.hidden = !live;
    _kbBtn.hidden = live;
    _hideBtn.hidden = live;

    _field.hidden = !_typingMode;
    _missionLabel.hidden = _typingMode;
    if (_typingMode) {
        _missionPill.hidden = NO;
        _missionHideAtMs = 0;
    }
}

- (void)showMissionText:(NSString *)text error:(BOOL)isError autoHideMs:(uint64_t)hideMs {
    if (_typingMode) return;
    if (!text.length) {
        _missionPill.hidden = YES;
        _missionHideAtMs = 0;
        return;
    }
    _missionLabel.stringValue = text;
    _missionLabel.textColor = isError
        ? [NSColor colorWithSRGBRed:1.0 green:0.42 blue:0.50 alpha:1]
        : [NSColor colorWithSRGBRed:0.93 green:0.92 blue:0.90 alpha:1];
    _missionPill.layer.borderColor = (isError
        ? [NSColor colorWithSRGBRed:0.95 green:0.25 blue:0.35 alpha:0.55]
        : [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:0.14]).CGColor;
    _missionPill.hidden = NO;
    _missionHideAtMs = hideMs ? (bf_now_ms() + hideMs) : 0;
}

- (void)openTypingMode {
    _typingMode = YES;
    [self stopAudio];
    [self syncCapsuleControls];
    [_panel orderFrontRegardless];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_field];
}

- (void)onEmblemClick {
    if (_working) {
        [self stop];
    } else if (_engine) {
        [self stopAudio];
    } else {
        _typingMode = NO;
        [self listen];
    }
}

- (void)updateRunningState:(NSString *)state active:(BOOL)active {
    _working = active && !_engine;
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

    NSInteger visualState = _engine ? 1 : (active ? 2 : 0);
    _emblemView.state = visualState;
    _waveView.state = visualState;
    _emblemView.needsDisplay = YES;
    _waveView.needsDisplay = YES;

    _statusPill.layer.borderColor = (visualState > 0
        ? [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:0.58]
        : [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:0.14]).CGColor;

    if (visualState == 1) {
        _pillStateLabel.stringValue = @"Listening";
        if (_field.stringValue.length) [self showMissionText:_field.stringValue error:NO autoHideMs:0];
        else [self showMissionText:nil error:NO autoHideMs:0];
    } else if (visualState == 2) {
        _pillStateLabel.stringValue = @"Working";
        [self showMissionText:label error:NO autoHideMs:0];
    } else {
        _pillStateLabel.stringValue = @"Ready";
        if (![label isEqualToString:@"Ready"] && ![label isEqualToString:@"Stopped"]) {
            BOOL isErr = [label containsString:@"fail"] || [label containsString:@"Fail"] ||
                         [label containsString:@"error"] || [label containsString:@"Error"] ||
                         [label containsString:@"Blocked"] || [label containsString:@"Grant"];
            [self showMissionText:label error:isErr autoHideMs:3500];
        } else if (!_typingMode) {
            [self showMissionText:nil error:NO autoHideMs:0];
        }
    }
    [self syncCapsuleControls];
}

- (void)refreshPermissions {
    bf_perms p = {0};
    bf_get_permissions(&p);
    _permAxItem.title = [NSString stringWithFormat:@"%@ Accessibility (click & type)", p.accessibility ? @"✓" : @"✗"];
    _permScreenItem.title = [NSString stringWithFormat:@"%@ Screen Recording (see screen)", p.screen_recording ? @"✓" : @"✗"];
    _permMicItem.title = [NSString stringWithFormat:@"%@ Microphone (voice)", p.microphone ? @"✓" : @"✗"];
    _permSpeechItem.title = [NSString stringWithFormat:@"%@ Speech Recognition", p.speech_recognition ? @"✓" : @"✗"];

    NSColor *okColor = [NSColor colorWithSRGBRed:0.30 green:0.82 blue:0.48 alpha:1];
    _cardAxBtn.hidden = p.accessibility != 0;
    _cardAxState.hidden = p.accessibility == 0;
    _cardAxState.textColor = okColor;

    _cardScreenBtn.hidden = p.screen_recording != 0;
    _cardScreenState.hidden = p.screen_recording == 0;
    _cardScreenState.textColor = okColor;

    BOOL voiceOk = (p.microphone != 0 && p.speech_recognition != 0);
    _cardVoiceBtn.hidden = voiceOk;
    _cardVoiceState.hidden = !voiceOk;
    _cardVoiceState.textColor = okColor;

    if (p.accessibility && p.screen_recording && _permPanel.isVisible) {
        [_permPanel orderOut:nil];
        [self show];
    }
}

- (void)showPermissionsCard {
    _userDismissedSetup = NO;
    [self refreshPermissions];
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    [_permPanel setFrameOrigin:NSMakePoint(NSMidX(screen) - NSWidth(_permPanel.frame) * 0.5,
                                           NSMaxY(screen) - NSHeight(_permPanel.frame) - 148)];
    [_permPanel orderFrontRegardless];
    [_permPanel makeKeyAndOrderFront:nil];
}

- (void)dismissPermissionsCard {
    _userDismissedSetup = YES;
    [_permPanel orderOut:nil];
    [self show];
}

- (void)menuWillOpen:(NSMenu *)menu { [self refreshPermissions]; }

- (void)openPermAccessibility {
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{@"AXTrustedCheckOptionPrompt": @YES});
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)openPermScreen {
    CGRequestScreenCaptureAccess();
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
}
- (void)openPermVoice {
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
        [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
            onMain(^{ [self refreshPermissions]; });
        }];
    }];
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

- (void)selectHotkey:(NSMenuItem *)sender { [self applyHotkeyIndex:sender.tag]; }

- (void)applyHotkeyIndex:(NSInteger)index {
    if (index < 0 || index >= kHotkeyPresetCount) index = 0;
    if (_hotKeyRef) { UnregisterEventHotKey(_hotKeyRef); _hotKeyRef = NULL; }
    _hotkeyIndex = index;
    [NSUserDefaults.standardUserDefaults setInteger:index forKey:@"BFHotkeyPresetIndex"];
    const BFHotkeyPreset *preset = &kHotkeyPresets[index];
    EventHotKeyID key = {'BFal', 1};
    RegisterEventHotKey(preset->keyCode, preset->modifiers, key, GetApplicationEventTarget(), 0, &_hotKeyRef);
    for (NSMenuItem *mi in _hotkeyMenu.itemArray) {
        mi.state = (mi.tag == index) ? NSControlStateValueOn : NSControlStateValueOff;
    }
    _toggleMenuItem.title = [NSString stringWithFormat:@"Show / Hide HUD (%s)", preset->shortLabel];
    [self updateRunningState:@"Ready" active:NO];
}

- (void)toggle {
    if (_panel.isVisible) [self hidePanel];
    else [self show];
}

- (void)show {
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    [_panel setFrameOrigin:NSMakePoint(NSMidX(screen) - NSWidth(_panel.frame) * 0.5,
                                       NSMaxY(screen) - NSHeight(_panel.frame) - 4)];
    [_panel orderFrontRegardless];
    bf_perms p = {0};
    bf_get_permissions(&p);
    if ((!p.accessibility || !p.screen_recording) && !_userDismissedSetup) {
        [self showPermissionsCard];
        return;
    }
    if (!_engine && !_task && p.microphone && p.speech_recognition) {
        _typingMode = NO;
        [self listen];
    } else if (!p.microphone || !p.speech_recognition) {
        [self openTypingMode];
    }
}

- (void)hidePanel {
    _typingMode = NO;
    [self stopAudio];
    [_panel orderOut:nil];
}

- (void)stopAudio {
    atomic_store(&g_audio_level_milli, 0);
    if (_engine) {
        [_engine stop];
        [_engine.inputNode removeTapOnBus:0];
        _engine = nil;
    }
    [_request endAudio];
    if (!_working) [self updateRunningState:@"Ready" active:NO];
}

- (void)stop {
    bf_input_abort_all();
    _working = NO;
    [self stopAudio];
    [_task cancel];
    _task = nil;
    _request = nil;
    [_speaker stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    [_prompts removeAllObjects];
    [self updateRunningState:@"Ready" active:NO];
}

- (void)quit {
    [self stop];
    if (_hotKeyRef) { UnregisterEventHotKey(_hotKeyRef); _hotKeyRef = NULL; }
    quitting = true;
    [_permPanel orderOut:nil];
    [_panel orderOut:nil];
    [_window orderOut:nil];
}

- (void)submit {
    NSString *text = [_field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) return;
    bf_perms p = {0};
    bf_get_permissions(&p);
    if (!p.accessibility) {
        [self showPermissionsCard];
        return;
    }
    _typingMode = NO;
    [self stopAudio];
    [_prompts addObject:@{@"data": [text dataUsingEncoding:NSUTF8StringEncoding], @"mode": @(0)}];
    _field.stringValue = @"";
    [self updateRunningState:text active:YES];
    [_panel makeFirstResponder:nil];
    bf_ui_pump();
}

- (void)listen {
    if (_engine) { [self stopAudio]; return; }
    if (_task) return;
    NSBundle *bundle = NSBundle.mainBundle;
    if (![bundle objectForInfoDictionaryKey:@"NSSpeechRecognitionUsageDescription"] ||
        ![bundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"]) return;
    if (SFSpeechRecognizer.authorizationStatus == SFSpeechRecognizerAuthorizationStatusNotDetermined) {
        [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
            onMain(^{ if (status == SFSpeechRecognizerAuthorizationStatusAuthorized) [self listen]; });
        }];
        return;
    }
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
            onMain(^{ if (granted) [self listen]; });
        }];
        return;
    }
    if (SFSpeechRecognizer.authorizationStatus != SFSpeechRecognizerAuthorizationStatusAuthorized ||
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) {
        [self showPermissionsCard];
        return;
    }
    _recognizer = [SFSpeechRecognizer new];
    if (!_recognizer.available || !_recognizer.supportsOnDeviceRecognition) return;
    AVAudioEngine *engine = [AVAudioEngine new];
    AVAudioInputNode *input = engine.inputNode;
    AVAudioFormat *format = [input outputFormatForBus:0];
    if (!format.channelCount || !format.sampleRate) return;
    SFSpeechAudioBufferRecognitionRequest *request = [SFSpeechAudioBufferRecognitionRequest new];
    request.requiresOnDeviceRecognition = YES;
    request.shouldReportPartialResults = YES;
    AVAudioNodeTapBlock receive = ^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
        if (buffer.floatChannelData && buffer.frameLength > 0) {
            const float *samples = buffer.floatChannelData[0];
            AVAudioFrameCount n = buffer.frameLength;
            double sum = 0;
            for (AVAudioFrameCount i = 0; i < n; i += 4) {
                double s = samples[i];
                sum += s * s;
            }
            double rms = sqrt(sum / MAX(1.0, (double)(n / 4)));
            int milli = (int)MIN(1000.0, rms * 8000.0);
            atomic_store(&g_audio_level_milli, milli);
        }
        [request appendAudioPCMBuffer:buffer];
    };
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
    if (@available(macOS 27.0, *)) {
        NSError *tapError;
        if (![input installTapOnBus:0 bufferSize:8192 format:format error:&tapError block:receive]) return;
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
            if (result) {
                NSString *spoken = result.bestTranscription.formattedString;
                self.field.stringValue = spoken;
                if (spoken.length) [self showMissionText:spoken error:NO autoHideMs:0];
            }
            if (result.isFinal || error) {
                [self stopAudio];
                self.task = nil;
                self.request = nil;
                if (!error) [self submit];
            }
        });
    }];
    NSError *error;
    if (![_engine startAndReturnError:&error]) {
        [self stop];
        return;
    }
    [self updateRunningState:@"Listening" active:YES];
}

- (void)confirmation:(NSNotification *)note {
    NSDictionary *prompt = note.object;
    onMain(^{
        self.overlay.confirmation = prompt;
        self.overlay.needsDisplay = YES;
        if (prompt) {
            [self updateRunningState:@"Confirm (Ctrl+Opt+Return)" active:YES];
            [self.panel orderFrontRegardless];
        } else {
            [self updateRunningState:@"Ready" active:NO];
        }
    });
}

- (void)buildPermissionsPanel {
    NSRect frame = NSMakeRect(0, 0, 360, 232);
    _permPanel = [[BFPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    __weak BFUI *weakSelf = self;
    _permPanel.onEscape = ^{ [weakSelf dismissPermissionsCard]; };
    _permPanel.level = NSFloatingWindowLevel;
    _permPanel.floatingPanel = YES;
    _permPanel.movableByWindowBackground = YES;
    _permPanel.opaque = NO;
    _permPanel.backgroundColor = NSColor.clearColor;
    _permPanel.hasShadow = YES;
    _permPanel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _permPanel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;

    NSView *card = [[NSView alloc] initWithFrame:frame];
    card.wantsLayer = YES;
    card.layer.backgroundColor = [NSColor colorWithSRGBRed:0.067 green:0.063 blue:0.067 alpha:0.96].CGColor;
    card.layer.cornerRadius = 18;
    card.layer.borderWidth = 1;
    card.layer.borderColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:0.13].CGColor;
    _permPanel.contentView = card;

    NSTextField *title = [NSTextField labelWithString:@"Set up BloodFall"];
    title.frame = NSMakeRect(20, 188, 260, 24);
    title.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    title.textColor = NSColor.whiteColor;

    NSButton *closeCard = iconBtn(NSMakeRect(322, 188, 22, 22), @"xmark", @"×",
        [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.55 alpha:1], self, @selector(dismissPermissionsCard), @"Close");

    NSTextField *sub = [NSTextField labelWithString:@"Allow access once in System Settings."];
    sub.frame = NSMakeRect(20, 166, 320, 18);
    sub.font = [NSFont systemFontOfSize:12];
    sub.textColor = [NSColor colorWithSRGBRed:0.62 green:0.61 blue:0.60 alpha:1];

    struct { NSString *name; NSString *desc; CGFloat y; SEL sel; } rows[3] = {
        { @"Accessibility", @"Click, type, and Esc stop", 118, @selector(openPermAccessibility) },
        { @"Screen Recording", @"Read screen pixels when needed", 70, @selector(openPermScreen) },
        { @"Microphone & Speech", @"On-device voice control", 22, @selector(openPermVoice) },
    };

    for (int i = 0; i < 3; i++) {
        NSTextField *n = [NSTextField labelWithString:rows[i].name];
        n.frame = NSMakeRect(20, rows[i].y + 14, 220, 18);
        n.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        n.textColor = NSColor.whiteColor;

        NSTextField *d = [NSTextField labelWithString:rows[i].desc];
        d.frame = NSMakeRect(20, rows[i].y - 2, 220, 15);
        d.font = [NSFont systemFontOfSize:11];
        d.textColor = [NSColor colorWithSRGBRed:0.55 green:0.54 blue:0.53 alpha:1];

        NSButton *btn = allowButton(NSMakeRect(272, rows[i].y + 4, 68, 24), self, rows[i].sel);
        NSTextField *ok = [NSTextField labelWithString:@"✓ Granted"];
        ok.frame = NSMakeRect(266, rows[i].y + 7, 74, 18);
        ok.alignment = NSTextAlignmentRight;
        ok.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
        ok.hidden = YES;

        [card addSubview:n];
        [card addSubview:d];
        [card addSubview:btn];
        [card addSubview:ok];

        if (i == 0) { _cardAxBtn = btn; _cardAxState = ok; }
        else if (i == 1) { _cardScreenBtn = btn; _cardScreenState = ok; }
        else { _cardVoiceBtn = btn; _cardVoiceState = ok; }
    }
    [card addSubview:title];
    [card addSubview:closeCard];
    [card addSubview:sub];
}

- (void)setup {
    _prompts = [NSMutableArray array];
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];

    NSMenu *menu = [NSMenu new];
    _statusMenuItem = [[NSMenuItem alloc] initWithTitle:@"BloodFall: Running (Ready)" action:NULL keyEquivalent:@""];
    _statusMenuItem.enabled = NO;
    [menu addItem:_statusMenuItem];
    [menu addItem:NSMenuItem.separatorItem];
    _toggleMenuItem = [menu addItemWithTitle:@"Show / Hide HUD (⌥⇧Space)" action:@selector(toggle) keyEquivalent:@""];
    _toggleMenuItem.target = self;
    [menu addItemWithTitle:@"Type a Command..." action:@selector(openTypingMode) keyEquivalent:@""].target = self;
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
    [_permsMenu addItemWithTitle:@"Open Setup Card..." action:@selector(showPermissionsCard) keyEquivalent:@""].target = self;
    [_permsMenu addItem:NSMenuItem.separatorItem];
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

    /* Transparent container hosting the 3 stacked Skydive elements:
     * Top (y=68..148):  78 x 78 frameless pulsing Blood-Cloud Emblem
     * Mid (y=40..74):  186 x 34 frosted capsule (live 7-bar crimson waveform + Listening + white-circle Stop)
     * Bot (y=0..34):   286 x 34 frosted mission / typing capsule (hidden when idle)
     */
    NSRect hostRect = NSMakeRect(0, 0, 296, 150);
    _panel = [[BFPanel alloc] initWithContentRect:hostRect
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    __weak BFUI *weakSelf = self;
    _panel.onEscape = ^{
        if (weakSelf.typingMode) {
            weakSelf.typingMode = NO;
            [weakSelf syncCapsuleControls];
            [weakSelf showMissionText:nil error:NO autoHideMs:0];
        } else {
            [weakSelf hidePanel];
        }
    };
    _panel.level = NSFloatingWindowLevel;
    _panel.floatingPanel = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.movableByWindowBackground = YES;
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = NO;
    _panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;

    NSView *root = [[NSView alloc] initWithFrame:hostRect];
    _panel.contentView = root;

    /* Middle frosted capsule: live waveform + Listening + white-circle Stop */
    _statusPill = makeCapsule(NSMakeRect(50, 42, 196, 34));
    _waveView = [[BFMiniWaveView alloc] initWithFrame:NSMakeRect(12, 6, 36, 22)];
    _waveView.state = 0;

    _pillStateLabel = [NSTextField labelWithString:@"Ready"];
    _pillStateLabel.frame = NSMakeRect(52, 8, 92, 18);
    _pillStateLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    _pillStateLabel.textColor = [NSColor colorWithSRGBRed:0.95 green:0.95 blue:0.95 alpha:1];

    _stopCircleBtn = [[BFStopCircleButton alloc] initWithFrame:NSMakeRect(160, 5, 24, 24)];
    _stopCircleBtn.bordered = NO;
    _stopCircleBtn.target = self;
    _stopCircleBtn.action = @selector(stop);
    _stopCircleBtn.toolTip = @"Stop (Esc twice)";
    _stopCircleBtn.hidden = YES;

    _kbBtn = iconBtn(NSMakeRect(142, 6, 22, 22), @"keyboard", @"Kb",
        [NSColor colorWithSRGBRed:0.72 green:0.71 blue:0.70 alpha:1], self, @selector(openTypingMode), @"Type a command");
    _hideBtn = iconBtn(NSMakeRect(167, 6, 20, 22), @"xmark", @"×",
        [NSColor colorWithSRGBRed:0.50 green:0.49 blue:0.48 alpha:1], self, @selector(hidePanel), @"Hide (Esc)");

    for (NSView *v in @[_waveView, _pillStateLabel, _stopCircleBtn, _kbBtn, _hideBtn]) [_statusPill addSubview:v];
    [root addSubview:_statusPill];

    /* Top floating Blood-Cloud emblem (added AFTER statusPill so it sits cleanly on top, overlapping slightly like Skydive) */
    NSString *emblemPath = [NSBundle.mainBundle pathForResource:@"Emblem" ofType:@"png"];
    NSImage *emblemImg = emblemPath ? [[NSImage alloc] initWithContentsOfFile:emblemPath] : NSApp.applicationIconImage;
    _emblemView = [[BFEmblemView alloc] initWithFrame:NSMakeRect(109, 68, 78, 78)];
    _emblemView.emblem = emblemImg;
    _emblemView.state = 0;
    _emblemView.onClick = ^{ [weakSelf onEmblemClick]; };
    [root addSubview:_emblemView];

    /* Bottom mission / typing capsule */
    _missionPill = makeCapsule(NSMakeRect(5, 2, 286, 32));
    _missionPill.hidden = YES;

    _missionLabel = [NSTextField labelWithString:@""];
    _missionLabel.frame = NSMakeRect(14, 7, 258, 18);
    _missionLabel.alignment = NSTextAlignmentCenter;
    _missionLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    _missionLabel.textColor = [NSColor colorWithSRGBRed:0.93 green:0.92 blue:0.90 alpha:1];
    _missionLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    _field = [NSTextField textFieldWithString:@""];
    _field.placeholderString = @"Type a command and press Return...";
    _field.bordered = NO;
    _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.textColor = NSColor.whiteColor;
    _field.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    _field.frame = NSMakeRect(14, 6, 258, 20);
    _field.target = self;
    _field.action = @selector(submit);
    _field.hidden = YES;

    [_missionPill addSubview:_missionLabel];
    [_missionPill addSubview:_field];
    [root addSubview:_missionPill];

    [self buildPermissionsPanel];

    NSRect desktop = NSScreen.screens.firstObject.frame;
    for (NSScreen *display in NSScreen.screens) desktop = NSUnionRect(desktop, display.frame);
    _window = [[NSWindow alloc] initWithContentRect:desktop styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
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
        if (ui.panel.isVisible) {
            ui.emblemView.needsDisplay = YES;
            ui.waveView.needsDisplay = YES;
        }
        if (ui.missionHideAtMs && bf_now_ms() >= ui.missionHideAtMs) {
            ui.missionHideAtMs = 0;
            if (!ui.typingMode) ui.missionPill.hidden = YES;
        }
        BFOverlay *view = ui.overlay;
        if (view.hasCursor || view.ripples.count || view.confirmation) view.needsDisplay = YES;
    }];
    [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        if (quitting) { [timer invalidate]; return; }
        if (ui.permPanel.isVisible) [ui refreshPermissions];
    }];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(confirmation:) name:@"BFConfirmation" object:nil];
    EventTypeSpec type = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallApplicationEventHandler(hotKey, 1, &type, NULL, NULL);
    NSInteger saved = [NSUserDefaults.standardUserDefaults integerForKey:@"BFHotkeyPresetIndex"];
    [self applyHotkeyIndex:saved];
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

void bf_ui_pump(void) {
    @autoreleasepool { @try {
        if (!initialized || !NSThread.isMainThread || !NSApp) return;
        for (int i = 0; i < 8; i++) {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES];
            if (!event) break;
            [NSApp sendEvent:event];
        }
        if (ui.panel.isVisible) {
            ui.emblemView.needsDisplay = YES;
            ui.waveView.needsDisplay = YES;
        }
        if (ui.overlay.hasCursor || ui.overlay.ripples.count || ui.overlay.confirmation) ui.overlay.needsDisplay = YES;
        [NSApp updateWindows];
    } @catch (NSException *ex) { return; } }
}

void bf_ui_status(const uint8_t *text, size_t len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(text, len);
        if (message) onMain(^{
            BOOL finished = [message isEqualToString:@"Ready"] || [message isEqualToString:@"Stopped"] ||
                            [message containsString:@"ms)"] || [message hasPrefix:@"Done"] ||
                            [message containsString:@"failed"] || [message containsString:@"Failed"] ||
                            [message containsString:@"error"] || [message containsString:@"Error"] ||
                            [message containsString:@"Blocked"];
            [ui updateRunningState:message active:!finished];
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_say(const uint8_t *text, size_t len, int32_t speak) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(text, len);
        if (!message) return;
        onMain(^{
            [ui updateRunningState:message active:NO];
            if (speak) {
                if (!ui.speaker) ui.speaker = [AVSpeechSynthesizer new];
                [ui.speaker speakUtterance:[AVSpeechUtterance speechUtteranceWithString:message]];
            }
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_cursor(double x, double y) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{
            ui.overlay.cursor = [ui.overlay pointX:x y:y];
            ui.overlay.hasCursor = YES;
            ui.overlay.needsDisplay = YES;
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_ripple(double x, double y, int32_t secondary) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{
            [ui.overlay.ripples addObject:@{
                @"point": [NSValue valueWithPoint:[ui.overlay pointX:x y:y]],
                @"time": @(bf_now_ms()),
                @"secondary": @(secondary),
            }];
            ui.overlay.needsDisplay = YES;
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_annotate(uint32_t kind, double x1, double y1, double x2, double y2, double radius,
                    const uint8_t *label, size_t label_len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *text = decode(label, label_len) ?: @"";
        onMain(^{
            [ui.overlay.marks addObject:@{
                @"kind": @(kind), @"radius": @(radius), @"label": text,
                @"from": [NSValue valueWithPoint:[ui.overlay pointX:x1 y:y1]],
                @"to": [NSValue valueWithPoint:[ui.overlay pointX:x2 y:y2]],
            }];
            ui.overlay.needsDisplay = YES;
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_clear_annotations(void) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{ [ui.overlay.marks removeAllObjects]; ui.overlay.needsDisplay = YES; bf_ui_pump(); });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_telemetry(const uint8_t *badge, size_t len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *text = decode(badge, len);
        if (text) onMain(^{ ui.item.button.toolTip = [NSString stringWithFormat:@"BloodFall (%@)", text]; });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_show_hud(void) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{ [ui show]; });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_show_permissions(void) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{ [ui showPermissionsCard]; });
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
    return quitting ? 1 : 0;
}
