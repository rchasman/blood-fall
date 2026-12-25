#import "bf.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#import <os/lock.h>
#include <stdatomic.h>
#include <math.h>
#include <fcntl.h>
#include <unistd.h>

#if !__has_feature(objc_arc)
#error "bf_ui.m requires ARC"
#endif

static _Atomic bool initialized, quitting;
static _Atomic int g_audio_level_milli;

static NSString *simToken, *simCommandPath, *simEventPath;
static BOOL simMode;

static NSString *environment(const char *name) {
    const char *value = getenv(name);
    return value && *value ? [NSString stringWithUTF8String:value] : nil;
}

static NSString *safeEventText(NSString *text) {
    if (!text.length) return @"";
    if ([text containsString:@"CANARY_SECRET"] || (simToken.length && [text containsString:simToken]) ||
        [text rangeOfString:@"(?i)bearer\\s|password|api[_ -]?key|token|secret|sk-|[a-z0-9_+/=]{32,}"
                    options:NSRegularExpressionSearch].location != NSNotFound) return @"[redacted]";
    return text;
}

static void simEvent(NSString *kind, NSDictionary *fields) {
    if (!simEventPath.length) return;
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    NSMutableDictionary *event = [fields mutableCopy];
    event[@"kind"] = kind;
    event[@"ms"] = @(bf_now_ms());
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:event options:0 error:nil] mutableCopy];
    if (!line) return;
    [line appendBytes:"\n" length:1];
    os_unfair_lock_lock(&lock);
    FILE *file = fopen(simEventPath.fileSystemRepresentation, "a");
    if (file) {
        fwrite(line.bytes, 1, line.length, file);
        fflush(file);
        fclose(file);
    }
    os_unfair_lock_unlock(&lock);
}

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

/* Frameless floating crimson Blood-Cloud emblem with integrated voice-reactive waveform pulse */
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
    double glowAlpha = 0.30;
    double glowBlur = 10.0;
    CGFloat dy = 0;
    CGPoint center = CGPointMake(NSMidX(self.bounds), NSMidY(self.bounds));

    if (_state == 0) {
        scale = 0.98 + 0.025 * sin(t * 2.0);
        glowAlpha = 0.22 + 0.08 * (0.5 + 0.5 * sin(t * 2.0));
        glowBlur = 8.0;
    } else if (_state == 1) {
        /* Voice-reactive concentric crimson audio rings pulsing directly around the emblem */
        double lvl = (double)atomic_load(&g_audio_level_milli) / 1000.0;
        if (lvl < 0.12) lvl = 0.12;
        if (lvl > 1.0) lvl = 1.0;
        for (int k = 0; k < 2; k++) {
            double phase = fmod(t * 1.35 + k * 0.5, 1.0);
            CGFloat rad = 25.0 + (12.0 + 10.0 * lvl) * phase;
            double alpha = (1.0 - phase) * (0.28 + 0.45 * lvl);
            [[NSColor colorWithSRGBRed:0.96 green:0.18 blue:0.30 alpha:alpha] setStroke];
            NSBezierPath *waveRing = [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(center.x - rad, center.y - rad, 2 * rad, 2 * rad)];
            waveRing.lineWidth = 1.6 + 1.4 * lvl * (1.0 - phase);
            [waveRing stroke];
        }
        scale = 0.99 + 0.04 * sin(t * 7.0) + 0.12 * lvl;
        glowAlpha = 0.45 + 0.45 * lvl;
        glowBlur = 14.0 + 12.0 * lvl;
        dy = 1.0 * sin(t * 5.0);
    } else {
        /* Thinking / acting rhythmic crimson pulse */
        double pulse = 0.5 + 0.5 * sin(t * 7.5);
        CGFloat rad = 27.0 + 8.0 * pulse;
        [[NSColor colorWithSRGBRed:0.98 green:0.24 blue:0.36 alpha:0.20 + 0.35 * (1.0 - pulse)] setStroke];
        NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:
            NSMakeRect(center.x - rad, center.y - rad, 2 * rad, 2 * rad)];
        ring.lineWidth = 2.0;
        [ring stroke];
        scale = 0.97 + 0.08 * pulse;
        glowAlpha = 0.44 + 0.40 * pulse;
        glowBlur = 12.0 + 10.0 * pulse;
        dy = 1.5 * sin(t * 4.5);
    }

    CGFloat base = 54.0;
    CGFloat sz = MIN(NSWidth(self.bounds) - 18.0, base * scale);
    NSRect target = NSMakeRect(center.x - sz * 0.5, center.y - sz * 0.5 + dy, sz, sz);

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

/* Crisp Skydive-style white circle with dark stop square inside */
@interface BFStopCircleButton : NSButton
@end
@implementation BFStopCircleButton
- (void)drawRect:(NSRect)dirtyRect {
    NSGraphicsContext.currentContext.shouldAntialias = YES;
    NSRect circle = NSInsetRect(self.bounds, 1.5, 1.5);
    [[NSColor colorWithSRGBRed:0.96 green:0.95 blue:0.95 alpha:0.96] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
    CGFloat sq = 6.5;
    NSRect inner = NSMakeRect(NSMidX(self.bounds) - sq * 0.5, NSMidY(self.bounds) - sq * 0.5, sq, sq);
    [[NSColor colorWithSRGBRed:0.12 green:0.11 blue:0.12 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:inner xRadius:1.6 yRadius:1.6] fill];
}
@end

/* Full-screen click-through overlay with BloodFall's own animated blood mouse cursor, swipe trail, ripples & annotations */
@interface BFOverlay : NSView
@property NSMutableArray<NSDictionary *> *marks;
@property NSMutableArray<NSDictionary *> *ripples;
@property NSMutableArray<NSDictionary *> *trail;
@property NSDictionary *confirmation;
@property NSPoint cursor;
@property NSPoint targetCursor;
@property BOOL hasCursor;
@property uint64_t lastCursorMs;
@end

static NSBezierPath *ring(NSPoint p, CGFloat radius) {
    NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - radius, p.y - radius, 2 * radius, 2 * radius)];
    path.lineWidth = 2.5;
    return path;
}

static void drawBloodCursor(NSPoint tip, CGFloat alpha) {
    if (alpha <= 0.02) return;
    [NSGraphicsContext saveGraphicsState];
    NSShadow *glow = [NSShadow new];
    glow.shadowColor = [NSColor colorWithSRGBRed:0.92 green:0.12 blue:0.24 alpha:0.85 * alpha];
    glow.shadowBlurRadius = 11;
    glow.shadowOffset = NSZeroSize;
    [glow set];

    /* Glossy obsidian-and-crimson pointer arrow pointing top-left at `tip` (AppKit y-up coords) */
    NSBezierPath *arrow = [NSBezierPath bezierPath];
    [arrow moveToPoint:tip];
    [arrow lineToPoint:NSMakePoint(tip.x, tip.y - 22)];
    [arrow lineToPoint:NSMakePoint(tip.x + 5.8, tip.y - 17.0)];
    [arrow lineToPoint:NSMakePoint(tip.x + 9.8, tip.y - 24.2)];
    [arrow lineToPoint:NSMakePoint(tip.x + 13.0, tip.y - 22.4)];
    [arrow lineToPoint:NSMakePoint(tip.x + 9.2, tip.y - 15.2)];
    [arrow lineToPoint:NSMakePoint(tip.x + 16.2, tip.y - 14.8)];
    [arrow closePath];
    arrow.lineJoinStyle = NSLineJoinStyleRound;
    arrow.lineWidth = 1.8;

    [[NSColor colorWithSRGBRed:0.10 green:0.04 blue:0.06 alpha:0.96 * alpha] setFill];
    [arrow fill];
    [[NSColor colorWithSRGBRed:0.98 green:0.24 blue:0.36 alpha:alpha] setStroke];
    [arrow stroke];
    [NSGraphicsContext restoreGraphicsState];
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
- (void)moveBloodCursorTo:(NSPoint)pt {
    uint64_t now = bf_now_ms();
    if (!_hasCursor) {
        _cursor = pt;
    } else {
        /* Add interpolated swipe/glide trail points */
        for (int s = 1; s <= 4; s++) {
            double k = (double)s / 4.0;
            NSPoint mid = NSMakePoint(_cursor.x + (pt.x - _cursor.x) * k, _cursor.y + (pt.y - _cursor.y) * k);
            [_trail addObject:@{@"point": [NSValue valueWithPoint:mid], @"time": @(now)}];
        }
        if (_trail.count > 48) [_trail removeObjectsInRange:NSMakeRange(0, _trail.count - 48)];
    }
    _targetCursor = pt;
    _hasCursor = YES;
    _lastCursorMs = now;
}
- (void)drawRect:(NSRect)dirtyRect {
    NSRectFillUsingOperation(dirtyRect, NSCompositingOperationClear);
    uint64_t now = bf_now_ms();
    CGFloat pulse = sin(now / 180.0);
    NSColor *crimson = [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:1];
    NSColor *brightRed = [NSColor colorWithSRGBRed:0.957 green:0.278 blue:0.373 alpha:1];
    NSGraphicsContext.currentContext.shouldAntialias = YES;

    /* Fading crimson swipe/glide trail */
    for (NSDictionary *node in _trail.copy) {
        double age = (now - [node[@"time"] unsignedLongLongValue]) / 340.0;
        if (age >= 1.0) { [_trail removeObjectIdenticalTo:node]; continue; }
        NSPoint tp = [node[@"point"] pointValue];
        CGFloat r = 4.2 * (1.0 - age);
        [[brightRed colorWithAlphaComponent:0.55 * (1.0 - age)] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(tp.x - r, tp.y - r, 2 * r, 2 * r)] fill];
    }

    /* Annotations (circles, boxes, arrows, labels) */
    [NSGraphicsContext saveGraphicsState];
    NSShadow *glow = [NSShadow new];
    glow.shadowColor = crimson;
    glow.shadowBlurRadius = 10;
    glow.shadowOffset = NSZeroSize;
    [glow set];
    [brightRed setStroke];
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
        double progress = (now - [ripple[@"time"] unsignedLongLongValue]) / 420.0;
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
    [NSGraphicsContext restoreGraphicsState];

    /* Smoothly interpolated Blood Mouse Pointer */
    if (_hasCursor) {
        _cursor.x += (_targetCursor.x - _cursor.x) * 0.42;
        _cursor.y += (_targetCursor.y - _cursor.y) * 0.42;
        uint64_t idleMs = now > _lastCursorMs ? (now - _lastCursorMs) : 0;
        CGFloat alpha = idleMs < 2000 ? 1.0 : MAX(0.0, 1.0 - (double)(idleMs - 2000) / 600.0);
        if (alpha <= 0.02) {
            _hasCursor = NO;
        } else {
            drawBloodCursor(_cursor, alpha);
        }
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

/* Floating Skydive-style Blood-Cloud + Tiny Capsule + Compact Mission/Type Pill */
@property BFPanel *panel;
@property BFEmblemView *emblemView;
@property NSVisualEffectView *statusPill;
@property NSTextField *pillStateLabel;
@property BFStopCircleButton *stopCircleBtn;
@property NSButton *kbBtn, *hideBtn;

@property NSVisualEffectView *missionPill;
@property NSTextField *missionLabel;
@property NSTextField *field;
@property BOOL typingMode;
@property BOOL working;
@property BOOL listening;
@property BOOL audioEnded;
@property uint64_t activeTaskId;
@property uint64_t listenSession;
@property NSUInteger emptyRestarts;
@property uint64_t resumeAfterMs;
@property dispatch_source_t commandTimer;
@property BOOL voiceSessionWanted;
@property BOOL triedNonOnDeviceSpeech;
@property uint64_t missionHideAtMs;
@property uint64_t lastSpeechMs;
@property uint64_t listenStartedMs;
@property NSString *pendingSpoken;

/* Permissions setup card */
@property BFPanel *permPanel;
@property NSButton *cardAxBtn, *cardScreenBtn, *cardVoiceBtn;
@property NSTextField *cardAxState, *cardScreenState, *cardVoiceState;
@property BOOL userDismissedSetup;

/* Overlay & voice (no TTS: writes directly on screen) */
@property NSWindow *window;
@property BFOverlay *overlay;
@property NSMutableArray<NSDictionary *> *prompts;
@property AVAudioEngine *engine;
@property SFSpeechRecognizer *recognizer;
@property SFSpeechAudioBufferRecognitionRequest *request;
@property SFSpeechRecognitionTask *task;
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
    v.layer.backgroundColor = [NSColor colorWithSRGBRed:0.09 green:0.085 blue:0.09 alpha:0.88].CGColor;
    v.layer.borderWidth = 1;
    v.layer.borderColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:0.14].CGColor;
    v.layer.masksToBounds = YES;
    return v;
}

@implementation BFUI

- (void)resizeMissionPillForWidth:(CGFloat)w {
    CGFloat clamped = MAX(120.0, MIN(340.0, w));
    CGFloat x = (NSWidth(_panel.frame) - clamped) * 0.5;
    _missionPill.frame = NSMakeRect(x, 4, clamped, 28);
    _missionPill.layer.cornerRadius = 14;
    _missionLabel.frame = NSMakeRect(12, 5, clamped - 24, 17);
    _field.frame = NSMakeRect(12, 4, clamped - 24, 19);
}

- (void)syncCapsuleControls {
    BOOL live = _listening || _working;
    _stopCircleBtn.hidden = !live;
    _kbBtn.hidden = live;
    _hideBtn.hidden = live;

    _field.hidden = !_typingMode;
    _missionLabel.hidden = _typingMode;
    if (_typingMode) {
        [self resizeMissionPillForWidth:240.0];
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
    NSSize sz = [text sizeWithAttributes:@{NSFontAttributeName: _missionLabel.font}];
    [self resizeMissionPillForWidth:sz.width + 28.0];
    _missionPill.hidden = NO;
    _missionHideAtMs = hideMs ? (bf_now_ms() + hideMs) : 0;
}

- (void)openTypingMode {
    if (_working) return;
    _voiceSessionWanted = NO;
    _typingMode = YES;
    [self endListening:@"stopped" detail:@""];
    [self syncCapsuleControls];
    [_panel orderFrontRegardless];
    [NSApp activateIgnoringOtherApps:YES];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_field];
}

- (void)onEmblemClick {
    if (_working) {
        [self stop];
    } else if (_listening || _voiceSessionWanted) {
        _voiceSessionWanted = NO;
        [self endListening:@"stopped" detail:@""];
    } else {
        _typingMode = NO;
        _voiceSessionWanted = !simMode;
        _emptyRestarts = 0;
        [self startRecognitionWithFile:nil];
    }
}

- (void)updateRunningState:(NSString *)state active:(BOOL)active {
    active = active || _activeTaskId || _listening;
    _working = active && !_listening;
    NSString *previous = _pillStateLabel.stringValue;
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

    NSInteger visualState = _working ? 2 : _listening;
    _emblemView.state = visualState;
    _emblemView.needsDisplay = YES;

    _statusPill.layer.borderColor = (visualState > 0
        ? [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:0.58]
        : [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:0.14]).CGColor;

    if (visualState == 1) {
        _pillStateLabel.stringValue = @"Listening";
        if (_pendingSpoken.length) [self showMissionText:_pendingSpoken error:NO autoHideMs:0];
        else [self showMissionText:nil error:NO autoHideMs:0];
    } else if (visualState == 2) {
        _pillStateLabel.stringValue = @"Working";
        [self showMissionText:label error:NO autoHideMs:0];
    } else {
        _pillStateLabel.stringValue = @"Ready";
        if (![label isEqualToString:@"Ready"] && ![label isEqualToString:@"Stopped"]) {
            BOOL isErr = [label containsString:@"fail"] || [label containsString:@"Fail"] ||
                         [label containsString:@"error"] || [label containsString:@"Error"] ||
                         [label containsString:@"Blocked"] || [label containsString:@"Grant"] ||
                         [label containsString:@"Stopped ("];
            [self showMissionText:label error:isErr autoHideMs:5000];
        } else if (!_typingMode) {
            [self showMissionText:nil error:NO autoHideMs:0];
        }
    }
    if (![previous isEqualToString:_pillStateLabel.stringValue]) {
        simEvent(@"state", @{@"state": _pillStateLabel.stringValue});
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
    if (!_working && !_listening && !_resumeAfterMs) [self updateRunningState:@"Ready" active:NO];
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
    if (_working || _listening || _resumeAfterMs || simMode) return;
    if (p.microphone && p.speech_recognition) {
        _typingMode = NO;
        _voiceSessionWanted = YES;
        _emptyRestarts = 0;
        [self startRecognitionWithFile:nil];
    } else {
        [self openTypingMode];
    }
}

- (void)hidePanel {
    _voiceSessionWanted = NO;
    _typingMode = NO;
    [self endListening:@"stopped" detail:@""];
    [_panel orderOut:nil];
}

- (void)endListening:(NSString *)reason detail:(NSString *)detail {
    if (!_listening) return;
    _listening = NO;
    simEvent(@"listen_end", @{@"session": @(_listenSession), @"reason": reason, @"detail": detail});
    atomic_store(&g_audio_level_milli, 0);
    _pendingSpoken = nil;
    _lastSpeechMs = 0;
    if (_engine) {
        [_engine stop];
        [_engine.inputNode removeTapOnBus:0];
        _engine = nil;
    }
    SFSpeechAudioBufferRecognitionRequest *request = self.request;
    self.request = nil;
    @synchronized (request) { if (!_audioEnded) [request endAudio]; }
    _audioEnded = NO;
    [_task cancel];
    _task = nil;
    if (!_working && ![reason isEqualToString:@"submitted"]) [self updateRunningState:@"Ready" active:NO];
}

- (void)stop {
    _voiceSessionWanted = NO;
    bf_input_abort_all();
    _resumeAfterMs = 0;
    [self endListening:@"stopped" detail:@""];
    [_prompts removeAllObjects];
    if (!_activeTaskId) [self updateRunningState:@"Ready" active:NO];
}

- (void)quit {
    [self stop];
    if (_hotKeyRef) { UnregisterEventHotKey(_hotKeyRef); _hotKeyRef = NULL; }
    quitting = true;
    if (_commandTimer) dispatch_source_cancel(_commandTimer);
    [_permPanel orderOut:nil];
    [_panel orderOut:nil];
    [_window orderOut:nil];
}

- (BOOL)submitText:(NSString *)raw {
    NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length || _working) return NO;
    bf_perms p = {0};
    bf_get_permissions(&p);
    if (!p.accessibility) {
        [self endListening:@"error" detail:@"accessibility_denied"];
        [self showPermissionsCard];
        return NO;
    }
    _typingMode = NO;
    _resumeAfterMs = 0;
    [self endListening:@"submitted" detail:@""];
    [_prompts addObject:@{@"data": [text dataUsingEncoding:NSUTF8StringEncoding], @"mode": @(0)}];
    _field.stringValue = @"";
    [_panel makeFirstResponder:nil];
    [self updateRunningState:text active:YES];
    bf_ui_pump();
    return YES;
}

- (BOOL)submit {
    return [self submitText:_field.stringValue];
}

static void appendPCM(SFSpeechAudioBufferRecognitionRequest *request, AVAudioPCMBuffer *buffer) {
    if (buffer.floatChannelData && buffer.frameLength) {
        const float *samples = buffer.floatChannelData[0];
        double sum = 0;
        for (AVAudioFrameCount i = 0; i < buffer.frameLength; i++) {
            double sample = samples[i * buffer.stride];
            sum += sample * sample;
        }
        double rms = sqrt(sum / buffer.frameLength);
        atomic_store(&g_audio_level_milli, (int)fmin(1000.0, rms * 8500.0));
    }
    [request appendAudioPCMBuffer:buffer];
}

- (BOOL)feedFile:(NSURL *)url request:(SFSpeechAudioBufferRecognitionRequest *)request {
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:nil];
    AVAudioFormat *format = file.processingFormat;
    if (!format.channelCount || !(format.sampleRate > 0)) return NO;
    AVAudioFramePosition silence = llround(1.2 * format.sampleRate);
    AVAudioFramePosition remaining = file.length;
    if (remaining <= 0) return NO;
    while (self.request == request && (remaining || silence)) {
        @autoreleasepool {
            AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:4096];
            if (!buffer) return NO;
            if (remaining) {
                AVAudioFrameCount count = (AVAudioFrameCount)MIN(remaining, 4096);
                if (![file readIntoBuffer:buffer frameCount:count error:nil] || !buffer.frameLength) return NO;
                remaining -= buffer.frameLength;
            } else {
                buffer.frameLength = (AVAudioFrameCount)MIN(silence, 4096);
                silence -= buffer.frameLength;
                AudioBufferList *list = buffer.mutableAudioBufferList;
                for (UInt32 i = 0; i < list->mNumberBuffers; i++) {
                    AudioBuffer channel = list->mBuffers[i];
                    memset(channel.mData, 0, channel.mDataByteSize);
                }
            }
            @synchronized (request) {
                if (self.request != request) return YES;
                appendPCM(request, buffer);
            }
            [NSThread sleepForTimeInterval:buffer.frameLength / format.sampleRate];
        }
    }
    return YES;
}

- (BOOL)startMicrophone:(SFSpeechAudioBufferRecognitionRequest *)request {
    AVAudioEngine *engine = [AVAudioEngine new];
    AVAudioInputNode *input = engine.inputNode;
    AVAudioFormat *format = [input outputFormatForBus:0];
    if (!format.channelCount || !format.sampleRate) return NO;
    AVAudioNodeTapBlock receive = ^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
        appendPCM(request, buffer);
    };
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
    if (@available(macOS 27.0, *)) {
        if (![input installTapOnBus:0 bufferSize:4096 format:format error:nil block:receive]) return NO;
    }
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 270000
    else
#endif
#endif
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 270000
    {
        [input installTapOnBus:0 bufferSize:4096 format:format block:receive];
    }
#endif
    _engine = engine;
    return [engine startAndReturnError:nil];
}

- (void)retryVoice {
    uint64_t session = _listenSession;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (session == self.listenSession && self.voiceSessionWanted && !self.working &&
            !self.listening && !self.resumeAfterMs && self.panel.isVisible && !simMode) {
            [self startRecognitionWithFile:nil];
        }
    });
}

- (void)startRecognitionWithFile:(NSURL *)wavURL {
    if (_listening || _working || quitting || (!wavURL && simMode)) return;
    if (wavURL) _voiceSessionWanted = NO;
    uint64_t session = ++_listenSession;
    NSBundle *bundle = NSBundle.mainBundle;
    SFSpeechRecognizerAuthorizationStatus speech = SFSpeechRecognizer.authorizationStatus;
    if (!wavURL && speech == SFSpeechRecognizerAuthorizationStatusNotDetermined &&
        [bundle objectForInfoDictionaryKey:@"NSSpeechRecognitionUsageDescription"]) {
        [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
            onMain(^{ if (session == self.listenSession && self.voiceSessionWanted) [self startRecognitionWithFile:nil]; });
        }];
        return;
    }
    if (speech != SFSpeechRecognizerAuthorizationStatusAuthorized) {
        _voiceSessionWanted = NO;
        simEvent(@"listen_end", @{@"session": @(session), @"reason": @"speech_denied", @"detail": @""});
        if (!wavURL) [self showPermissionsCard];
        return;
    }
    if (!wavURL) {
        AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
        if (mic == AVAuthorizationStatusNotDetermined && [bundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"]) {
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
                onMain(^{ if (session == self.listenSession && self.voiceSessionWanted) [self startRecognitionWithFile:nil]; });
            }];
            return;
        }
        if (mic != AVAuthorizationStatusAuthorized) {
            _voiceSessionWanted = NO;
            simEvent(@"listen_end", @{@"session": @(session), @"reason": @"error", @"detail": @"mic_denied"});
            [self showPermissionsCard];
            return;
        }
    }
    _typingMode = NO;
    _resumeAfterMs = 0;
    _listening = YES;
    _listenStartedMs = bf_now_ms();
    simEvent(@"listen_start", @{@"session": @(session), @"source": wavURL ? @"file" : @"mic"});
    [self updateRunningState:@"Listening" active:YES];
    _recognizer = [SFSpeechRecognizer new];
    if (!_recognizer.available) {
        _voiceSessionWanted = NO;
        [self endListening:@"error" detail:@"recognizer_unavailable"];
        return;
    }
    SFSpeechAudioBufferRecognitionRequest *request = [SFSpeechAudioBufferRecognitionRequest new];
    request.requiresOnDeviceRecognition = _recognizer.supportsOnDeviceRecognition && !_triedNonOnDeviceSpeech;
    request.shouldReportPartialResults = YES;
    self.request = request;
    _task = [_recognizer recognitionTaskWithRequest:request resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
        onMain(^{
            if (self.request != request) return;
            NSString *spoken = [result.bestTranscription.formattedString
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (spoken.length && ![spoken isEqualToString:self.pendingSpoken]) {
                self.emptyRestarts = 0;
                self.pendingSpoken = spoken;
                self.lastSpeechMs = bf_now_ms();
                [self showMissionText:spoken error:NO autoHideMs:0];
            }
            if (!result.isFinal && !error) return;
            if (self.pendingSpoken.length) {
                [self submitText:self.pendingSpoken];
                return;
            }
            BOOL timeout = result.isFinal || bf_now_ms() - self.listenStartedMs >= 2500;
            [self endListening:timeout ? @"silence_timeout" : @"error" detail:error ? @(error.code).stringValue : @""];
            if (wavURL || !self.voiceSessionWanted) return;
            if (timeout && self.emptyRestarts < 3) {
                self.emptyRestarts++;
                [self retryVoice];
            } else if (!timeout && request.requiresOnDeviceRecognition && !self.triedNonOnDeviceSpeech) {
                self.triedNonOnDeviceSpeech = YES;
                [self retryVoice];
            } else {
                self.voiceSessionWanted = NO;
                [self showMissionText:error.localizedDescription ?: @"No speech detected" error:YES autoHideMs:4000];
            }
        });
    }];
    if (wavURL) {
        dispatch_async(dispatch_queue_create("bloodfall.voice.file", DISPATCH_QUEUE_SERIAL), ^{
            @autoreleasepool {
                BOOL ok = NO;
                @try { ok = [self feedFile:wavURL request:request]; }
                @catch (NSException *exception) { ok = NO; }
                onMain(^{
                    if (self.request != request) return;
                    if (ok) {
                        self.audioEnded = YES;
                        [request endAudio];
                    } else {
                        [self endListening:@"error" detail:@"audio_read_failed"];
                    }
                });
            }
        });
    } else if (![self startMicrophone:request]) {
        _voiceSessionWanted = NO;
        [self endListening:@"error" detail:@"mic_start_failed"];
    }
}

- (void)confirmation:(NSNotification *)note {
    NSDictionary *prompt = note.object;
    onMain(^{
        self.overlay.confirmation = prompt;
        self.overlay.needsDisplay = YES;
        if (prompt) {
            simEvent(@"confirm_shown", @{@"title": safeEventText(prompt[@"title"]), @"reason": safeEventText(prompt[@"reason"])});
            [self updateRunningState:@"Confirm (Ctrl+Opt+Return)" active:YES];
            [self.panel orderFrontRegardless];
        } else {
            simEvent(@"confirm_cleared", @{});
            if (self.activeTaskId) [self updateRunningState:@"Working" active:YES];
            else [self updateRunningState:@"Ready" active:NO];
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

- (void)receiveCommand:(NSData *)line {
    id command = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
    if (![command isKindOfClass:NSDictionary.class] || ![simToken isEqual:command[@"token"]]) return;
    NSString *identifier = command[@"id"], *cmd = command[@"cmd"], *arg = command[@"arg"] ?: @"";
    if (![identifier isKindOfClass:NSString.class] || !identifier.length || ![cmd isKindOfClass:NSString.class] ||
        ![arg isKindOfClass:NSString.class]) return;
    BOOL stop = [cmd isEqualToString:@"stop"], quit = [cmd isEqualToString:@"quit"];
    if (stop || quit) bf_input_abort_all();
    NSString *eventID = safeEventText(identifier), *eventCmd = safeEventText(cmd);
    simEvent(@"cmd_received", @{@"id": eventID, @"cmd": eventCmd});
    onMain(^{
        BOOL ok = NO;
        @try {
            if (quitting) return;
            if (stop || quit) {
                if (quit) [self quit];
                else [self stop];
                ok = YES;
            } else if ([cmd isEqualToString:@"submit"]) {
                ok = [self submitText:arg];
            } else if ([cmd isEqualToString:@"type"] && !self.working) {
                [self openTypingMode];
                self.field.stringValue = arg;
                ok = [self submit];
            } else if ([cmd isEqualToString:@"audio"] && arg.length && !self.listening && !self.working) {
                [self startRecognitionWithFile:[NSURL fileURLWithPath:arg]];
                ok = self.listening;
            }
        } @finally {
            simEvent(@"cmd_applied", @{@"id": eventID, @"cmd": eventCmd, @"ok": @(ok)});
        }
    });
}

- (void)watchCommands {
    dispatch_queue_t queue = dispatch_queue_create("bloodfall.sim.commands", DISPATCH_QUEUE_SERIAL);
    _commandTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(_commandTimer, DISPATCH_TIME_NOW, 25 * NSEC_PER_MSEC, NSEC_PER_MSEC);
    __block uint64_t readOffset = 0;
    __block BOOL oversized = NO;
    NSMutableData *line = [NSMutableData data];
    dispatch_source_set_event_handler(_commandTimer, ^{
        @autoreleasepool {
            int fd = open(simCommandPath.fileSystemRepresentation, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
            if (fd < 0) return;
            uint8_t bytes[65536];
            ssize_t count = pread(fd, bytes, sizeof(bytes), (off_t)readOffset);
            close(fd);
            if (count <= 0) return;
            readOffset += count;
            for (ssize_t start = 0; start < count;) {
                const uint8_t *newline = memchr(bytes + start, '\n', count - start);
                ssize_t end = newline ? newline - bytes : count;
                if (line.length + (end - start) > 1024 * 1024) oversized = YES;
                if (!oversized) [line appendBytes:bytes + start length:end - start];
                if (!newline) break;
                if (!oversized && line.length) [self receiveCommand:line];
                line.length = 0;
                oversized = NO;
                start = end + 1;
            }
        }
    });
    dispatch_resume(_commandTimer);
}

- (void)setup {
    simEventPath = environment("BLOODFALL_SIM_EVENTS");
    simToken = environment("BLOODFALL_SIM_TOKEN");
    simCommandPath = environment("BLOODFALL_SIM_CMD");
    simMode = [environment("BLOODFALL_SIM") isEqualToString:@"1"] && simToken.length && simCommandPath.length;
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

    /* Compact transparent host (360 x 140) holding:
     * Top:  82 x 82 frameless pulsing Blood-Cloud Emblem with integrated crimson voice rings
     * Mid: 142 x 30 tight frosted capsule ("Listening (■)" / "Working (■)" / "Ready ⌨ ×")
     * Bot: auto-sized compact text / typing capsule (hidden when idle)
     */
    NSRect hostRect = NSMakeRect(0, 0, 360, 144);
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

    /* Tight Skydive-sized status capsule (142 x 30) */
    _statusPill = makeCapsule(NSMakeRect(109, 38, 142, 30));

    _pillStateLabel = [NSTextField labelWithString:@"Ready"];
    _pillStateLabel.frame = NSMakeRect(16, 6, 76, 17);
    _pillStateLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    _pillStateLabel.textColor = [NSColor colorWithSRGBRed:0.95 green:0.95 blue:0.95 alpha:1];

    _stopCircleBtn = [[BFStopCircleButton alloc] initWithFrame:NSMakeRect(110, 4, 22, 22)];
    _stopCircleBtn.bordered = NO;
    _stopCircleBtn.target = self;
    _stopCircleBtn.action = @selector(stop);
    _stopCircleBtn.toolTip = @"Stop (Esc twice)";
    _stopCircleBtn.hidden = YES;

    _kbBtn = iconBtn(NSMakeRect(92, 4, 22, 22), @"keyboard", @"Kb",
        [NSColor colorWithSRGBRed:0.74 green:0.73 blue:0.72 alpha:1], self, @selector(openTypingMode), @"Type a command");
    _hideBtn = iconBtn(NSMakeRect(116, 4, 18, 22), @"xmark", @"×",
        [NSColor colorWithSRGBRed:0.50 green:0.49 blue:0.48 alpha:1], self, @selector(hidePanel), @"Hide (Esc)");

    for (NSView *v in @[_pillStateLabel, _stopCircleBtn, _kbBtn, _hideBtn]) [_statusPill addSubview:v];
    [root addSubview:_statusPill];

    /* Top floating Blood-Cloud emblem with integrated pulse rings, tucked right over the capsule */
    NSString *emblemPath = [NSBundle.mainBundle pathForResource:@"Emblem" ofType:@"png"];
    NSImage *emblemImg = emblemPath ? [[NSImage alloc] initWithContentsOfFile:emblemPath] : NSApp.applicationIconImage;
    _emblemView = [[BFEmblemView alloc] initWithFrame:NSMakeRect(139, 60, 82, 82)];
    _emblemView.emblem = emblemImg;
    _emblemView.state = 0;
    _emblemView.onClick = ^{ [weakSelf onEmblemClick]; };
    [root addSubview:_emblemView];

    /* Compact auto-sized mission / on-screen reply / typing capsule */
    _missionPill = makeCapsule(NSMakeRect(100, 4, 160, 28));
    _missionPill.hidden = YES;

    _missionLabel = [NSTextField labelWithString:@""];
    _missionLabel.frame = NSMakeRect(12, 5, 136, 17);
    _missionLabel.alignment = NSTextAlignmentCenter;
    _missionLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    _missionLabel.textColor = [NSColor colorWithSRGBRed:0.93 green:0.92 blue:0.90 alpha:1];
    _missionLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    _field = [NSTextField textFieldWithString:@""];
    _field.placeholderString = @"Type a command...";
    _field.bordered = NO;
    _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.textColor = NSColor.whiteColor;
    _field.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    _field.frame = NSMakeRect(12, 4, 136, 19);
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
    _overlay.trail = [NSMutableArray array];
    _window.contentView = _overlay;
    [_window orderFrontRegardless];

    [NSTimer scheduledTimerWithTimeInterval:1.0/30 repeats:YES block:^(NSTimer *timer) {
        if (quitting) { [timer invalidate]; return; }
        uint64_t now = bf_now_ms();
        if (ui.panel.isVisible) {
            ui.emblemView.needsDisplay = YES;
        }
        /* Post-speech silence auto-submit (850ms pause after spoken words) */
        if (ui.listening && ui.pendingSpoken.length && ui.lastSpeechMs && (now - ui.lastSpeechMs >= 850)) {
            [ui submitText:ui.pendingSpoken];
        }
        if (ui.resumeAfterMs && now >= ui.resumeAfterMs) {
            ui.resumeAfterMs = 0;
            if (ui.voiceSessionWanted && !simMode && !ui.working && !ui.listening && ui.panel.isVisible) {
                [ui startRecognitionWithFile:nil];
            }
        }
        if (ui.missionHideAtMs && now >= ui.missionHideAtMs) {
            ui.missionHideAtMs = 0;
            if (!ui.typingMode) ui.missionPill.hidden = YES;
        }
        BFOverlay *view = ui.overlay;
        if (view.hasCursor || view.ripples.count || view.trail.count || view.confirmation) view.needsDisplay = YES;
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
    bf_perms p = {0};
    bf_get_permissions(&p);
    simEvent(@"preflight", @{@"ax": @((BOOL)(p.accessibility != 0)), @"screen": @((BOOL)(p.screen_recording != 0)),
        @"mic": @((BOOL)(p.microphone != 0)), @"speech": @((BOOL)(p.speech_recognition != 0)), @"sim": @(simMode)});
    if (!_listening) simEvent(@"state", @{@"state": _pillStateLabel.stringValue});
    if (simMode) [self watchCommands];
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
        if (ui.panel.isVisible) ui.emblemView.needsDisplay = YES;
        if (ui.overlay.hasCursor || ui.overlay.ripples.count || ui.overlay.trail.count || ui.overlay.confirmation) {
            ui.overlay.needsDisplay = YES;
        }
        [NSApp updateWindows];
    } @catch (NSException *ex) { return; } }
}

void bf_ui_task_begin(uint64_t task_id, const uint8_t *label, size_t label_len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(label, label_len) ?: @"Working";
        onMain(^{
            ui.activeTaskId = task_id;
            ui.working = YES;
            ui.typingMode = NO;
            ui.resumeAfterMs = 0;
            [ui endListening:@"stopped" detail:@""];
            simEvent(@"task_begin", @{@"task_id": @(task_id)});
            [ui updateRunningState:message active:YES];
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_task_end(uint64_t task_id, int32_t ok, const uint8_t *summary, size_t summary_len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(summary, summary_len);
        onMain(^{
            if (ui.activeTaskId != task_id) return;
            ui.activeTaskId = 0;
            ui.working = NO;
            simEvent(@"task_end", @{@"task_id": @(task_id), @"ok": @((BOOL)(ok != 0))});
            [ui updateRunningState:@"Ready" active:NO];
            [ui showMissionText:message error:!ok autoHideMs:4000];
            ui.resumeAfterMs = bf_now_ms() + 4000;
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_status(const uint8_t *text, size_t len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(text, len);
        if (message) onMain(^{
            if (ui.activeTaskId) {
                [ui showMissionText:message error:NO autoHideMs:0];
                bf_ui_pump();
                return;
            }
            BOOL finished = [message isEqualToString:@"Ready"] || [message isEqualToString:@"Stopped"] ||
                            [message containsString:@"ms)"] || [message hasPrefix:@"Done"] ||
                            [message containsString:@"failed"] || [message containsString:@"Failed"] ||
                            [message containsString:@"error"] || [message containsString:@"Error"] ||
                            [message containsString:@"Blocked"] || [message containsString:@"Stopped ("];
            [ui updateRunningState:message active:!finished];
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_say(const uint8_t *text, size_t len, int32_t speak) {
    /* On-screen text communication only (no TTS voice output). */
    (void)speak;
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(text, len);
        if (!message) return;
        onMain(^{
            [ui showMissionText:message error:NO autoHideMs:5500];
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_cursor(double x, double y) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{
            [ui.overlay moveBloodCursorTo:[ui.overlay pointX:x y:y]];
            ui.overlay.needsDisplay = YES;
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_ripple(double x, double y, int32_t secondary) {
    @autoreleasepool { @try {
        if (initialized) onMain(^{
            NSPoint pt = [ui.overlay pointX:x y:y];
            [ui.overlay moveBloodCursorTo:pt];
            [ui.overlay.ripples addObject:@{
                @"point": [NSValue valueWithPoint:pt],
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
