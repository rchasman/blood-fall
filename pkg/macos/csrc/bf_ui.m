#import "bf.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#import <os/lock.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <math.h>
#include <fcntl.h>
#include <unistd.h>

#if !__has_feature(objc_arc)
#error "bf_ui.m requires ARC"
#endif

void bf_stt_warmup(void);
void bf_stt_after_warmup(dispatch_block_t completion);
int32_t bf_stt_available(void);
NSString *bf_stt_transcribe_16k(const float *samples, size_t count, NSString *biasPrompt);

NSString *gatewayKey(void);
int32_t bf_ws_stt_enabled(void);

@interface BFWsSttSession : NSObject
- (void)startWithApiKey:(NSString *)key onPartial:(void (^)(NSString *))partial;
- (void)sendFloat16k:(const float *)samples count:(size_t)count;
- (void)endUtterance:(void (^)(NSString *))final onError:(dispatch_block_t)error;
@end

static _Atomic uint64_t g_parakeet_handle;
static os_unfair_lock g_parakeet_lock = OS_UNFAIR_LOCK_INIT;
static BOOL usesVoiceCapture(void) { return atomic_load(&g_parakeet_handle) || bf_stt_available() || bf_ws_stt_enabled(); }

static _Atomic bool initialized, quitting;
static _Atomic int g_audio_level_milli;
enum { BFVoiceThresholdMilli = 95 };
static _Atomic uint64_t g_cancel_epoch = 1;
static _Atomic uint64_t g_active_task_id = 0;
static os_unfair_lock g_barge_lock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSDictionary *> *g_barge_queue;
static NSOperationQueue *g_speech_queue;
static NSString *const confirmationCaption = @"Tab to approve  /  Esc to cancel";

typedef NS_ENUM(NSInteger, BFTaskState) { BFTaskIdle = 0, BFTaskPending = 1, BFTaskRunning = 2 };
typedef NS_ENUM(NSInteger, BFMicState) { BFMicOff = 0, BFMicListening = 1, BFMicResuming = 2 };

uint64_t bf_ui_cancel_epoch(void) { return atomic_load(&g_cancel_epoch); }

void bf_ui_note_input_abort(void) {
    atomic_fetch_add(&g_cancel_epoch, 1);
    os_unfair_lock_lock(&g_barge_lock);
    g_barge_queue = nil;
    os_unfair_lock_unlock(&g_barge_lock);
}

static void setActiveTask(uint64_t taskId) {
    os_unfair_lock_lock(&g_barge_lock);
    atomic_store(&g_active_task_id, taskId);
    g_barge_queue = taskId ? [NSMutableArray array] : nil;
    os_unfair_lock_unlock(&g_barge_lock);
}

int64_t bf_ui_poll_barge_in(uint8_t *out, size_t cap) {
    @autoreleasepool {
        os_unfair_lock_lock(&g_barge_lock);
        @try {
            uint64_t taskId = atomic_load(&g_active_task_id);
            while (g_barge_queue.count) {
                NSDictionary *entry = g_barge_queue.firstObject;
                if (taskId && [entry[@"taskId"] unsignedLongLongValue] == taskId) {
                    NSData *data = [entry[@"text"] dataUsingEncoding:NSUTF8StringEncoding];
                    if (data.length > cap) return -(int64_t)data.length;
                    if (!out || !data) return BF_ERR;
                    memcpy(out, data.bytes, data.length);
                    [g_barge_queue removeObjectAtIndex:0];
                    return data.length;
                }
                [g_barge_queue removeObjectAtIndex:0];
            }
            return 0;
        } @finally { os_unfair_lock_unlock(&g_barge_lock); }
    }
}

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
@property BOOL allowsKey;
@property (nonatomic, copy) dispatch_block_t onEscape;
@end
@implementation BFPanel
- (BOOL)canBecomeKeyWindow { return _allowsKey; }
- (void)cancelOperation:(id)sender {
    if (_onEscape) _onEscape();
}
@end

/* Frameless floating crimson Blood-Cloud emblem with integrated voice-reactive waveform pulse */
@interface BFEmblemView : NSView {
    double _smoothLvl;
}
@property NSImage *emblem;
@property BFTaskState taskState;
@property BFMicState micState;
@property (nonatomic, copy) dispatch_block_t onClick;
- (BOOL)isAnimating;
@end

@implementation BFEmblemView
- (BOOL)isAnimating { return _smoothLvl > 0.015 || _taskState != BFTaskIdle; }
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

    int milli = atomic_load(&g_audio_level_milli);
    double targetLvl = (_taskState == BFTaskIdle && _micState == BFMicListening && milli >= BFVoiceThresholdMilli)
        ? fmin(1.0, (milli - BFVoiceThresholdMilli) / (1000.0 - BFVoiceThresholdMilli))
        : 0.0;
    _smoothLvl += (targetLvl - _smoothLvl) * (targetLvl > _smoothLvl ? 0.28 : 0.16);
    if (_smoothLvl < 0.015) _smoothLvl = 0.0;
    if (_smoothLvl > 0.015) {
        double lvl = _smoothLvl;
        for (int k = 0; k < 2; k++) {
            double phase = fmod(t * 1.2 + k * 0.5, 1.0);
            CGFloat rad = 25.0 + (11.0 + 9.0 * lvl) * phase;
            double alpha = (1.0 - phase) * (0.18 + 0.45 * lvl);
            [[NSColor colorWithSRGBRed:0.96 green:0.18 blue:0.30 alpha:alpha] setStroke];
            NSBezierPath *waveRing = [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(center.x - rad, center.y - rad, 2 * rad, 2 * rad)];
            waveRing.lineWidth = 1.4 + 1.2 * lvl * (1.0 - phase);
            [waveRing stroke];
        }
        scale = 1.0 + 0.09 * lvl;
        glowAlpha = 0.34 + 0.45 * lvl;
        glowBlur = 11.0 + 11.0 * lvl;
    } else if (_taskState != BFTaskIdle) {
        double breath = 0.5 + 0.5 * sin(t * 3.2);
        scale = 1.0 + 0.025 * breath;
        glowAlpha = 0.32 + 0.36 * breath;
        glowBlur = 11.0 + 9.0 * breath;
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
@property NSMutableArray<NSDictionary *> *keyBadges;
@property NSString *calloutText;
@property NSUInteger calloutRevealed;
@property uint64_t calloutLastStepMs;
@property uint64_t calloutStartMs;
@property uint64_t calloutTimeMs;
@property NSPoint calloutAnchor;
@property NSRect calloutScreen;
@property NSPoint swipeStart;
@property BOOL swiping;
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

static CGFloat unit(CGFloat value) { return fmin(1, fmax(0, value)); }

@interface BFWaveBarsView : NSView {
    CGFloat _smooth;
}
@property BOOL thinking;
- (BOOL)isAnimating;
@end

@implementation BFWaveBarsView
- (BOOL)isAnimating { return _smooth > 0.015 || _thinking; }
- (void)drawRect:(NSRect)dirtyRect {
    int milli = atomic_load(&g_audio_level_milli);
    CGFloat target = milli >= BFVoiceThresholdMilli
        ? pow(unit((milli - BFVoiceThresholdMilli) / (1000.0 - BFVoiceThresholdMilli)), 1.15)
        : 0;
    _smooth += (target - _smooth) * (target > _smooth ? 0.28 : 0.16);
    if (_smooth < 0.015) _smooth = 0;
    BOOL speaking = _smooth > 0.015;
    double now = bf_now_ms() / 1000.0;
    CGFloat phase = speaking ? now * 5.5 : 0;
    CGFloat sweep = (!speaking && _thinking) ? fmod(now * 3.4, 5.0) : -10.0;
    for (int i = 0; i < 5; i++) {
        CGFloat height = 3.0, light = 0.0, alpha = 0.42;
        if (speaking) {
            CGFloat wave = (0.5 + 0.5 * sin(phase - i * 1.15)) * _smooth;
            height = 3.0 + 3.5 * wave + _smooth * (9.5 - 1.5 * abs(i - 2));
            light = 0.20 * wave + 0.80 * _smooth;
            alpha = 0.45 + 0.55 * unit(_smooth * 2.5);
        } else if (_thinking) {
            CGFloat dist = fabs((CGFloat)i - sweep);
            CGFloat glow = fmax(0.0, 1.0 - dist / 1.45);
            height = 3.0 + 2.4 * glow;
            light = 0.85 * glow;
            alpha = 0.38 + 0.62 * glow;
        }
        [[NSColor colorWithSRGBRed:1 green:0.18 + 0.82 * light blue:0.32 + 0.68 * light alpha:alpha] setFill];
        NSRect bar = NSMakeRect(NSMidX(self.bounds) + (i - 2) * 5 - 1.5,
                                NSMidY(self.bounds) - height / 2, 3, height);
        [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:1.5 yRadius:1.5] fill];
    }
}
@end

static CGFloat easeOutCubic(CGFloat t) {
    CGFloat rest = 1 - unit(t);
    return 1 - rest * rest * rest;
}

static NSPoint interpolate(NSPoint p, NSPoint q, CGFloat t) {
    return NSMakePoint(p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t);
}

static NSPoint bowedPoint(NSPoint p, NSPoint q, CGFloat t, CGFloat bow) {
    NSPoint point = interpolate(p, q, t);
    CGFloat angle = atan2(q.y - p.y, q.x - p.x);
    CGFloat offset = 2 * t * (1 - t) * bow;
    return NSMakePoint(point.x - sin(angle) * offset, point.y + cos(angle) * offset);
}

static void inkGlow(NSColor *color) {
    NSShadow *glow = [NSShadow new];
    glow.shadowColor = color;
    glow.shadowBlurRadius = 10;
    glow.shadowOffset = NSZeroSize;
    [glow set];
}

static void strokeInk(NSBezierPath *path, CGFloat width) {
    path.lineWidth = width;
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    [path stroke];
}

static void inkArrow(NSPoint p, NSPoint q, CGFloat progress, CGFloat seed, CGFloat width) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:p];
    CGFloat bow = 8 * sin(seed);
    NSPoint tip = p;
    for (int i = 1; i <= 24; i++) {
        tip = bowedPoint(p, q, progress * i / 24, bow);
        [path lineToPoint:tip];
    }
    if (progress > 0.72) {
        NSPoint last = bowedPoint(p, q, progress - 0.04, bow);
        CGFloat angle = atan2(tip.y - last.y, tip.x - last.x);
        CGFloat length = 15 * (progress - 0.72) / 0.28;
        for (int side = -1; side <= 1; side += 2) {
            CGFloat a = angle + side * 0.52 + 0.06 * cos(seed);
            NSPoint end = NSMakePoint(tip.x - length * cos(a), tip.y - length * sin(a));
            [path moveToPoint:tip];
            [path lineToPoint:bowedPoint(tip, end, 0.5, side * 1.4)];
            [path lineToPoint:end];
        }
    }
    strokeInk(path, width);
}

static NSPoint boxSample(NSPoint p, NSPoint q, int i, CGFloat seed) {
    NSPoint corners[] = {p, NSMakePoint(q.x, p.y), q, NSMakePoint(p.x, q.y)};
    int edge = i / 12, step = i % 12;
    NSPoint a = corners[edge], b = corners[(edge + 1) % 4], c = corners[(edge + 2) % 4];
    CGFloat radius = MIN(6, MIN(fabs(q.x - p.x), fabs(q.y - p.y)) / 3);
    CGFloat inset = radius / MAX(1, hypot(b.x - a.x, b.y - a.y));
    NSPoint start = interpolate(a, b, inset), end = interpolate(b, a, inset);
    if (step <= 9) return bowedPoint(start, end, step / 9.0, 3.6 * sin(seed + edge * 2));
    NSPoint next = interpolate(b, c, radius / MAX(1, hypot(c.x - b.x, c.y - b.y)));
    CGFloat t = (step - 9) / 3.0;
    return interpolate(interpolate(end, b, t), interpolate(b, next, t), t);
}

static void drawMark(NSDictionary *mark, CGFloat age) {
    NSPoint p = [mark[@"from"] pointValue], q = [mark[@"to"] pointValue];
    NSInteger kind = [mark[@"kind"] integerValue];
    CGFloat seed = [mark[@"seed"] doubleValue];
    CGFloat progress = easeOutCubic(age / 180);
    CGFloat alpha = unit((9000 - age) / 600);
    [NSGraphicsContext saveGraphicsState];
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    CGContextSetAlpha(context, alpha);
    if (kind == 3) {
        inkArrow(p, q, progress, seed, 1.9);
    } else {
        NSBezierPath *path = [NSBezierPath bezierPath];
        for (int i = 0; i <= floor(progress * 47); i++) {
            NSPoint point;
            if (kind == 2) {
                point = boxSample(p, q, i, seed);
            } else {
                CGFloat angle = 2.12 * M_PI * i / 47;
                CGFloat wobble = 1.5 * sin(angle * 3 + seed) + 0.7 * cos(angle * 5 - seed);
                CGFloat r = MAX(1, [mark[@"radius"] doubleValue] + wobble);
                point = NSMakePoint(p.x + r * cos(angle), p.y + r * sin(angle));
            }
            if (i == 0) [path moveToPoint:point];
            else [path lineToPoint:point];
        }
        strokeInk(path, 1.9);
    }
    if (progress > 0.35) {
        CGContextSetAlpha(context, alpha * unit((progress - 0.35) / 0.65));
        caption(mark[@"label"], NSMakePoint(p.x + 12, p.y + 14));
    }
    [NSGraphicsContext restoreGraphicsState];
}

static NSColor *obsidian(void) {
    return [NSColor colorWithSRGBRed:14 / 255.0 green:12 / 255.0 blue:13 / 255.0 alpha:0.92];
}

static void drawCallout(NSString *text, BOOL writing, CGFloat revealAge, CGFloat idleAge, NSRect screen, NSPoint anchor, NSColor *crimson) {
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.lineHeightMultiple = 1.24;
    NSFont *font = [NSFont systemFontOfSize:18 weight:NSFontWeightMedium];
    NSDictionary *style = @{NSFontAttributeName: font,
                            NSForegroundColorAttributeName: NSColor.whiteColor,
                            NSParagraphStyleAttributeName: para};
    NSMutableAttributedString *rendered = [[NSMutableAttributedString alloc] initWithString:text attributes:style];
    if (writing) {
        NSDictionary *caretStyle = @{NSFontAttributeName: font,
                                     NSForegroundColorAttributeName: crimson,
                                     NSParagraphStyleAttributeName: para};
        [rendered appendAttributedString:[[NSAttributedString alloc] initWithString:@"▎" attributes:caretStyle]];
    }
    NSSize limit = NSMakeSize(MIN(480, NSWidth(screen) - 82), NSHeight(screen) - 198);
    if (limit.width <= 0 || limit.height <= 0 || !rendered.length) return;
    NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:rendered];
    NSLayoutManager *layout = [NSLayoutManager new];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:limit];
    container.lineFragmentPadding = 0;
    [layout addTextContainer:container];
    [storage addLayoutManager:layout];
    [layout ensureLayoutForTextContainer:container];
    NSRect used = [layout usedRectForTextContainer:container];
    CGFloat width = MIN(limit.width, ceil(NSWidth(used))), height = MIN(limit.height, ceil(NSHeight(used)));
    CGFloat padX = 12, padY = 5;
    NSRect box = NSMakeRect(anchor.x, anchor.y - height - padY * 2, width + padX * 2, height + padY * 2);
    box.origin.x = MAX(NSMinX(screen) + 24, MIN(box.origin.x, NSMaxX(screen) - 24 - NSWidth(box)));
    box.origin.y = MAX(NSMinY(screen) + 24, MIN(box.origin.y, NSMaxY(screen) - 150 - NSHeight(box)));
    CGFloat reveal = unit(revealAge / 140);
    CGFloat alpha = easeOutCubic(reveal) * unit((8600 - idleAge) / 600);
    NSPoint origin = NSMakePoint(box.origin.x + padX, NSMaxY(box) - padY);
    NSRange allGlyphs = [layout glyphRangeForTextContainer:container];
    [NSGraphicsContext saveGraphicsState];
    CGContextSetAlpha(NSGraphicsContext.currentContext.CGContext, alpha);
    NSColor *lineBg = [NSColor colorWithSRGBRed:12 / 255.0 green:10 / 255.0 blue:12 / 255.0 alpha:0.56];
    [layout enumerateLineFragmentsForGlyphRange:allGlyphs usingBlock:^(NSRect rect, NSRect usedRect, NSTextContainer *tc, NSRange glyphRange, BOOL *stop) {
        (void)rect; (void)tc; (void)glyphRange; (void)stop;
        if (NSWidth(usedRect) <= 0 || NSHeight(usedRect) <= 0) return;
        NSRect pill = NSMakeRect(origin.x + usedRect.origin.x - padX,
                                 origin.y - NSMaxY(usedRect) - 2,
                                 ceil(NSWidth(usedRect)) + padX * 2,
                                 ceil(NSHeight(usedRect)) + 4);
        NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:pill xRadius:7 yRadius:7];
        [lineBg setFill];
        [bg fill];
    }];
    NSShadow *textShadow = [NSShadow new];
    textShadow.shadowColor = [NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:0.65];
    textShadow.shadowBlurRadius = 4;
    textShadow.shadowOffset = NSMakeSize(0, -1);
    [textShadow set];
    [layout enumerateLineFragmentsForGlyphRange:allGlyphs usingBlock:^(NSRect rect, NSRect usedRect, NSTextContainer *tc, NSRange glyphRange, BOOL *stop) {
        (void)rect; (void)tc; (void)stop;
        NSRange charRange = [layout characterRangeForGlyphRange:glyphRange actualGlyphRange:NULL];
        if (!charRange.length) return;
        NSAttributedString *lineStr = [rendered attributedSubstringFromRange:charRange];
        NSRect lineRect = NSMakeRect(origin.x + usedRect.origin.x,
                                     origin.y - NSMaxY(usedRect),
                                     ceil(NSWidth(usedRect)) + 4,
                                     ceil(NSHeight(usedRect)) + 2);
        [lineStr drawWithRect:lineRect options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading];
    }];
    [NSGraphicsContext restoreGraphicsState];
}

@implementation BFOverlay
- (void)refreshAnimations {
    if (_hasCursor || _ripples.count || _trail.count || _confirmation || _marks.count || _calloutText.length ||
        _keyBadges.count) self.needsDisplay = YES;
}
- (NSRect)mainScreenRect {
    return [self.window convertRectFromScreen:NSScreen.mainScreen.visibleFrame];
}
- (NSRect)focusedContentRect {
    pid_t selfPid = NSProcessInfo.processInfo.processIdentifier;
    pid_t frontPid = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    if (frontPid <= 0 || frontPid == selfPid) return self.mainScreenRect;
    CFArrayRef list = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    if (!list) return self.mainScreenRect;
    NSRect found = NSZeroRect;
    CGFloat primaryHeight = CGDisplayBounds(CGMainDisplayID()).size.height;
    for (NSDictionary *info in (__bridge NSArray *)list) {
        if ([info[(id)kCGWindowOwnerPID] intValue] != frontPid) continue;
        if ([info[(id)kCGWindowLayer] intValue] != 0) continue;
        CGRect cgRect = CGRectZero;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds], &cgRect)) continue;
        if (cgRect.size.width < 160 || cgRect.size.height < 100) continue;
        NSRect appKit = NSMakeRect(cgRect.origin.x, primaryHeight - cgRect.origin.y - cgRect.size.height,
                                   cgRect.size.width, cgRect.size.height);
        found = [self.window convertRectFromScreen:appKit];
        break;
    }
    CFRelease(list);
    return NSIsEmptyRect(found) ? self.mainScreenRect : NSIntersectionRect(self.bounds, found);
}
- (NSRect)screenForPoint:(NSPoint)point {
    for (NSScreen *display in NSScreen.screens) {
        if (NSPointInRect(point, [self.window convertRectFromScreen:display.frame])) {
            return NSIntersectionRect(self.bounds, [self.window convertRectFromScreen:display.visibleFrame]);
        }
    }
    return NSIntersectionRect(self.bounds, self.mainScreenRect);
}
- (void)pinCallout:(NSString *)message {
    if (!message.length) {
        _calloutText = nil;
        _calloutRevealed = 0;
        return;
    }
    uint64_t now = bf_now_ms();
    BOOL extends = _calloutText.length > 0 && [message hasPrefix:_calloutText];
    BOOL streaming = _calloutText.length > 0 && (now - _calloutTimeMs) < 8600
        && (extends || atomic_load(&g_active_task_id) != 0);
    if (streaming) {
        if (!extends) {
            _calloutRevealed = 0;
            _calloutLastStepMs = now;
        }
        _calloutText = message;
        _calloutTimeMs = now;
        return;
    }
    NSRect focus = self.focusedContentRect;
    NSPoint subject;
    if (_marks.count) {
        subject = [_marks.lastObject[@"from"] pointValue];
    } else if (_hasCursor) {
        subject = _cursor;
    } else {
        /* Place cleanly in a clear upper-right margin of the focused window. */
        subject = NSMakePoint(NSMaxX(focus) - 420, NSMaxY(focus) - 64);
    }
    NSRect screen = [self screenForPoint:subject];
    BOOL roomRight = (NSMaxX(screen) - subject.x) >= 480;
    CGFloat ax = roomRight ? (subject.x + 36) : MAX(NSMinX(screen) + 24, subject.x - 460);
    CGFloat ay = (_marks.count || _hasCursor) ? (subject.y - 16) : subject.y;
    _calloutAnchor = NSMakePoint(ax, ay);
    _calloutScreen = screen;
    _calloutText = message;
    _calloutRevealed = 0;
    _calloutLastStepMs = now;
    _calloutStartMs = now;
    _calloutTimeMs = now;
}
- (void)drawBadgesAt:(uint64_t)now color:(NSColor *)ink {
    for (NSDictionary *badge in _keyBadges.copy) {
        if (now - [badge[@"time"] unsignedLongLongValue] >= 650) [_keyBadges removeObjectIdenticalTo:badge];
    }
    if (!_keyBadges.count) return;
    NSRect focus = self.focusedContentRect;
    NSRect screen = [self screenForPoint:NSMakePoint(NSMidX(focus), NSMidY(focus))];
    NSDictionary *style = @{NSFontAttributeName: [NSFont systemFontOfSize:21 weight:NSFontWeightSemibold],
                            NSForegroundColorAttributeName: NSColor.whiteColor};
    CGFloat total = -12;
    for (NSDictionary *badge in _keyBadges) total += MAX(50, ceil([badge[@"label"] sizeWithAttributes:style].width) + 26) + 12;
    CGFloat baseX = MAX(NSMinX(screen) + 24, MIN(NSMidX(focus) - total / 2, NSMaxX(screen) - total - 24));
    CGFloat baseY = MAX(NSMinY(screen) + 32, MIN(NSMinY(focus) + MIN(72, NSHeight(focus) * 0.16), NSMaxY(screen) - 180));
    CGFloat x = baseX;
    for (NSDictionary *badge in _keyBadges) {
        NSString *label = badge[@"label"];
        NSSize size = [label sizeWithAttributes:style];
        CGFloat age = now - [badge[@"time"] unsignedLongLongValue];
        CGFloat progress = easeOutCubic(age / 160);
        NSRect key = NSMakeRect(x, baseY + 10 * progress, MAX(50, ceil(size.width) + 26), 42);
        x = NSMaxX(key) + 12;
        [NSGraphicsContext saveGraphicsState];
        CGContextSetAlpha(NSGraphicsContext.currentContext.CGContext, unit((650 - age) / 240));
        NSBezierPath *rim = [NSBezierPath bezierPathWithRoundedRect:key xRadius:11 yRadius:11];
        [obsidian() setFill];
        [rim fill];
        [label drawAtPoint:NSMakePoint(round(NSMidX(key) - size.width / 2), round(NSMidY(key) - size.height / 2)) withAttributes:style];
        inkGlow(ink);
        [ink setStroke];
        rim.lineWidth = 1.8;
        [rim stroke];
        CGFloat dx = [badge[@"dx"] doubleValue], dy = -[badge[@"dy"] doubleValue];
        if (dx || dy) {
            NSPoint center = NSMakePoint(NSMidX(key), NSMaxY(key) + 42);
            NSPoint p = NSMakePoint(center.x - 22 * dx, center.y - 22 * dy);
            NSPoint q = NSMakePoint(center.x + 22 * dx, center.y + 22 * dy);
            inkArrow(p, q, progress, [badge[@"seed"] doubleValue], 2.4);
        }
        [NSGraphicsContext restoreGraphicsState];
    }
}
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
    _swiping = NO;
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
    inkGlow(crimson);
    [brightRed setStroke];
    for (NSDictionary *mark in _marks.copy) {
        CGFloat age = now - [mark[@"created"] unsignedLongLongValue];
        if (age >= 9000) [_marks removeObjectIdenticalTo:mark];
        else drawMark(mark, age);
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
        caption(confirmationCaption, NSMakePoint(p.x + 15, p.y + 42));
    }
    [NSGraphicsContext restoreGraphicsState];

    if (_calloutText.length) {
        if (_calloutRevealed < _calloutText.length) {
            uint64_t dt = now > _calloutLastStepMs ? (now - _calloutLastStepMs) : 0;
            NSUInteger step = MAX((NSUInteger)1, (NSUInteger)(dt / 8));
            NSUInteger next = MIN(_calloutText.length, _calloutRevealed + step);
            if (next < _calloutText.length) {
                NSRange seq = [_calloutText rangeOfComposedCharacterSequenceAtIndex:next - 1];
                next = NSMaxRange(seq);
            }
            _calloutRevealed = MIN(_calloutText.length, next);
            _calloutLastStepMs = now;
            _calloutTimeMs = now;
        }
        BOOL writing = _calloutRevealed < _calloutText.length || atomic_load(&g_active_task_id) != 0;
        CGFloat idleAge = now - _calloutTimeMs;
        if (idleAge >= 8600) {
            _calloutText = nil;
            _calloutRevealed = 0;
        } else {
            NSString *visible = [_calloutText substringToIndex:MIN(_calloutRevealed, _calloutText.length)];
            CGFloat revealAge = now - _calloutStartMs;
            NSRect screen = NSIsEmptyRect(_calloutScreen) ? NSIntersectionRect(self.bounds, self.mainScreenRect) : _calloutScreen;
            drawCallout(visible, writing, revealAge, idleAge, screen, _calloutAnchor, brightRed);
        }
    }
    [self drawBadgesAt:now color:brightRed];

    /* Smoothly interpolated Blood Mouse Pointer */
    if (_hasCursor) {
        uint64_t idleMs = now > _lastCursorMs ? (now - _lastCursorMs) : 0;
        if (_swiping) {
            _cursor = bowedPoint(_swipeStart, _targetCursor, easeOutCubic(idleMs / 180.0), 12);
            if (idleMs >= 180) _swiping = NO;
        } else {
            _cursor = interpolate(_cursor, _targetCursor, 0.42);
        }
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

static double audioRMS(const float *samples, size_t count, size_t stride) {
    double sum = 0;
    for (size_t i = 0; i < count; ++i) {
        double sample = samples[i * stride];
        sum += sample * sample;
    }
    double rms = sqrt(sum / count);
    atomic_store(&g_audio_level_milli, (int)fmin(1000, rms * 8500));
    return rms;
}

// Retain Mach-O relocations to the strong Blood exports in thin-LTO builds.
#define BF_KEEP(name) __attribute__((used)) static __typeof__(&name) keep_##name = name
__attribute__((weak)) uint64_t bf_voice_open(float threshold) { return 0; }
__attribute__((weak)) int32_t bf_voice_feed(uint64_t id, const float *pcm, size_t n) { return -1; }
__attribute__((weak)) int32_t bf_voice_level(uint64_t id) { return -1; }
__attribute__((weak)) int64_t bf_voice_commit_len(uint64_t id) { return -1; }
__attribute__((weak)) int64_t bf_voice_take_commit(uint64_t id, uint64_t dst, uint64_t cap, uint64_t meta) { return -1; }
__attribute__((weak)) int64_t bf_voice_spec_len(uint64_t id) { return -1; }
__attribute__((weak)) int64_t bf_voice_take_spec(uint64_t id, uint64_t dst, uint64_t cap, uint64_t meta) { return -1; }
__attribute__((weak)) int32_t bf_voice_enable_hold(uint64_t id, uint64_t gen, uint64_t seq) { return -1; }
__attribute__((weak)) void bf_voice_clear_hold(uint64_t id) {}
__attribute__((weak)) int64_t bf_voice_rewrite(const uint8_t *text, size_t n, uint64_t dst, uint64_t cap) { return -1; }
__attribute__((weak)) int64_t bf_voice_split_stop(const uint8_t *text, size_t n, uint64_t dst, uint64_t cap) { return -1; }
__attribute__((weak)) int32_t bf_voice_is_incomplete(const uint8_t *text, size_t n) { return 0; }
__attribute__((weak)) int64_t bf_voice_carry_verb(const uint8_t *prev, size_t m, const uint8_t *cur, size_t n, uint64_t dst, uint64_t cap) { return -1; }
__attribute__((weak)) void bf_voice_close(uint64_t id) {}
__attribute__((weak)) int32_t bf_voice_classify(const uint8_t *text, size_t n, int32_t peak, uint32_t flags) { return 0; }
__attribute__((weak)) int32_t bf_voice_has_explicit_action(const uint8_t *text, size_t n) { return 0; }
__attribute__((weak)) int32_t bf_voice_is_closed_reflex(const uint8_t *text, size_t n) { return 0; }
__attribute__((weak)) uint64_t bf_hud_open(int32_t sim) { return 0; }
__attribute__((weak)) uint32_t bf_hud_event(uint64_t id, int32_t code, uint64_t arg) { return 0; }
__attribute__((weak)) uint64_t bf_hud_view(uint64_t id) { return 0; }
__attribute__((weak)) void bf_hud_close(uint64_t id) {}
__attribute__((weak)) uint64_t bf_parakeet_open(void) { return 0; }
__attribute__((weak)) int64_t bf_parakeet_transcribe(uint64_t id, const float *pcm, size_t n, uint64_t dst, uint64_t cap) { return -1; }
__attribute__((weak)) void bf_parakeet_close(uint64_t id) {}
__attribute__((used)) static __typeof__(&bf_parakeet_open) parakeetOpen = bf_parakeet_open;
__attribute__((used)) static __typeof__(&bf_parakeet_transcribe) parakeetTranscribe = bf_parakeet_transcribe;
__attribute__((used)) static __typeof__(&bf_parakeet_close) parakeetClose = bf_parakeet_close;
BF_KEEP(bf_voice_open);
BF_KEEP(bf_voice_feed);
BF_KEEP(bf_voice_level);
BF_KEEP(bf_voice_commit_len);
BF_KEEP(bf_voice_take_commit);
BF_KEEP(bf_voice_spec_len);
BF_KEEP(bf_voice_take_spec);
BF_KEEP(bf_voice_enable_hold);
BF_KEEP(bf_voice_clear_hold);
BF_KEEP(bf_voice_rewrite);
BF_KEEP(bf_voice_split_stop);
BF_KEEP(bf_voice_is_incomplete);
BF_KEEP(bf_voice_carry_verb);
BF_KEEP(bf_voice_close);
BF_KEEP(bf_voice_classify);
BF_KEEP(bf_voice_has_explicit_action);
BF_KEEP(bf_voice_is_closed_reflex);
BF_KEEP(bf_hud_open);
BF_KEEP(bf_hud_event);
BF_KEEP(bf_hud_view);
BF_KEEP(bf_hud_close);
#undef BF_KEEP

static NSString *transcribeLocal16k(const float *samples, size_t count) {
    os_unfair_lock_lock(&g_parakeet_lock);
    uint64_t handle = atomic_load(&g_parakeet_handle);
    if (!handle) {
        os_unfair_lock_unlock(&g_parakeet_lock);
        return bf_stt_transcribe_16k(samples, count, nil);
    }
    uint8_t buf[65536];
    int64_t n = parakeetTranscribe(handle, samples, count, (uint64_t)buf, sizeof(buf));
    os_unfair_lock_unlock(&g_parakeet_lock);
    if (n < 0 || (uint64_t)n > sizeof(buf)) return nil;
    return [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
}

enum {
    HUD_EV_SHOW = 1, HUD_EV_HIDE, HUD_EV_SCREEN_LOCK, HUD_EV_SCREEN_UNLOCK, HUD_EV_IDLE_TIMEOUT,
    HUD_EV_MANUAL_STOP, HUD_EV_MANUAL_MIC_ON, HUD_EV_TYPING_OPEN, HUD_EV_TYPING_CLOSE,
    HUD_EV_SUBMIT_PROMPT, HUD_EV_TASK_BEGIN, HUD_EV_TASK_END, HUD_EV_CAPTURE_STARTED,
    HUD_EV_CAPTURE_FAILED, HUD_EV_PERMISSION_DENIED, HUD_EV_DEVICE_CHANGED
};
enum {
    HUD_FX_START_CAPTURE = 1, HUD_FX_STOP_CAPTURE = 2, HUD_FX_ABORT_INPUT = 4, HUD_FX_CLEAR_PROMPTS = 8,
    HUD_FX_SHOW_LISTENING = 16, HUD_FX_SHOW_READY = 32, HUD_FX_RESTART_CAPTURE = 64
};
enum { HUD_TYPING = 4, HUD_CAPTURE_MASK = 768, HUD_STARTING = 256, HUD_ON = 512 };
enum { BFIgnore, BFStop, BFInstant, BFSubmit, BFNeedsGate, BFStopAndRun };

typedef void (*BFAneWarmupFn)(void);
typedef int32_t (*BFAneIsCommandFn)(const uint8_t *, size_t);
typedef void (*BFAneStreamCbFn)(uint64_t, uint64_t);

extern void bf_ane_warmup(void) __attribute__((weak_import));
extern int32_t bf_ane_is_command(const uint8_t *, size_t) __attribute__((weak_import));
__attribute__((weak)) void bf_ane_stream_cb(uint64_t user_data, uint64_t chunk) {}
__attribute__((used)) static BFAneWarmupFn g_ane_warmup = bf_ane_warmup;
__attribute__((used)) static BFAneIsCommandFn g_ane_is_command = bf_ane_is_command;
__attribute__((used)) static BFAneStreamCbFn g_ane_stream_cb = bf_ane_stream_cb;
static dispatch_queue_t g_ane_queue;
static _Atomic bool g_ane_warming;

static void startAne(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if ([environment("BLOODFALL_ANE") isEqualToString:@"0"]) {
            g_ane_warmup = NULL;
            g_ane_is_command = NULL;
            return;
        }
        g_ane_warmup = dlsym(RTLD_DEFAULT, "bf_ane_warmup");
        g_ane_is_command = dlsym(RTLD_DEFAULT, "bf_ane_is_command");
        g_ane_queue = dispatch_queue_create("bloodfall.ane", DISPATCH_QUEUE_SERIAL);
        if (g_ane_warmup) {
            atomic_store(&g_ane_warming, true);
            dispatch_async(g_ane_queue, ^{
                g_ane_warmup();
                atomic_store(&g_ane_warming, false);
            });
        }
    });
}

typedef struct {
    uint64_t utteranceEpoch, speechStartMs, speechEndMs, specSeq;
    int peak;
} BFVoiceSlice;

static void traceDecode(BFVoiceSlice slice, uint64_t elapsed) {
    if (simEventPath.length) simEvent(@"latency_trace", @{
        @"stage": @"final_decode", @"generation": @(slice.utteranceEpoch), @"speech_start_ms": @(slice.speechStartMs),
        @"speech_end_ms": @(slice.speechEndMs), @"stt_ms": @(elapsed)});
}

@interface BFVoiceCapture : NSObject {
@public
    AVAudioFormat *_monoSource;
    AVAudioConverter *_converter;
    uint64_t _voiceHandle;
    dispatch_queue_t _voiceQueue;
    uint64_t _specSeq;
    _Atomic uint64_t _committedGeneration;
    uint64_t _stoppedGeneration, _stoppedEpoch;
    // Access the verdict only on g_ane_queue, including a final lookup behind an in-flight check.
    uint64_t _gateGeneration, _gateSeq, _gateEpoch;
    NSString *_gateText, *_gatePrompt;
    int32_t _gateVerdict;
}
@property (nonatomic, copy) void (^speculate)(NSData *, BFVoiceSlice);
@property (nonatomic, copy) void (^utterance)(NSData *, BFVoiceSlice);
@end

@implementation BFVoiceCapture
- (instancetype)initWithFormat:(AVAudioFormat *)format {
    if (!(self = [super init])) return nil;
    _monoSource = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:format.sampleRate channels:1];
    AVAudioFormat *mono = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000 channels:1];
    _converter = [[AVAudioConverter alloc] initFromFormat:_monoSource toFormat:mono];
    if (!_converter) return nil;
    _voiceQueue = dispatch_queue_create("bloodfall.voice.pcm", DISPATCH_QUEUE_SERIAL);
    _voiceHandle = bf_voice_open(0.5f);
    return _voiceHandle ? self : nil;
}
- (void)dealloc { if (_voiceHandle) bf_voice_close(_voiceHandle); }
- (void)close {
    dispatch_sync(_voiceQueue, ^{
        if (self->_voiceHandle) bf_voice_close(self->_voiceHandle);
        self->_voiceHandle = 0;
    });
}
@end

static AVAudioPCMBuffer *convertMono16k(AVAudioPCMBuffer *buffer, AVAudioFormat *mono, AVAudioConverter *converter, BOOL final) {
    if (!buffer.floatChannelData || !converter) return nil;
    AVAudioPCMBuffer *input = buffer;
    if (buffer.format.channelCount != 1 || buffer.format.interleaved) {
        input = [[AVAudioPCMBuffer alloc] initWithPCMFormat:mono frameCapacity:buffer.frameLength];
        if (!input) return nil;
        input.frameLength = buffer.frameLength;
        for (size_t i = 0; i < input.frameLength; ++i) input.floatChannelData[0][i] = buffer.floatChannelData[0][i * buffer.stride];
    }
    if (input.format.sampleRate == 16000) return input;
    AVAudioFrameCount capacity = ceil(input.frameLength * 16000.0 / input.format.sampleRate) + 16;
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:converter.outputFormat frameCapacity:capacity];
    if (!pcm) return nil;
    __block BOOL supplied = NO;
    AVAudioConverterOutputStatus status = [converter convertToBuffer:pcm error:nil withInputFromBlock:
        ^AVAudioBuffer *(AVAudioPacketCount count, AVAudioConverterInputStatus *outStatus) {
            if (supplied) { *outStatus = final ? AVAudioConverterInputStatus_EndOfStream : AVAudioConverterInputStatus_NoDataNow; return nil; }
            supplied = YES;
            *outStatus = AVAudioConverterInputStatus_HaveData;
            return input;
        }];
    return status == AVAudioConverterOutputStatus_Error ? nil : pcm;
}

static dispatch_queue_t g_ax_prefetch_queue;
static _Atomic bool g_ax_prefetch_busy;

static void prefetchVoiceSnapshot(void) {
    if (atomic_exchange(&g_ax_prefetch_busy, true)) return;
    dispatch_async(g_ax_prefetch_queue, ^{
        @try {
            NSString *bundle = NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier.lowercaseString;
            if (!bundle.length || [bundle isEqualToString:@"com.blizzard.worldofwarcraft"] ||
                bf_is_password_manager_bundle(bundle.UTF8String) || [bundle containsString:@"protonpass"]) return;
            // The observer cache is populated before the size-only copy.
            bf_ax_capture_snapshot(120, 60, NULL, 0);
        } @finally { atomic_store(&g_ax_prefetch_busy, false); }
    });
}

static BOOL BFAudioReceive(BFVoiceCapture *capture, AVAudioPCMBuffer *buffer) {
    uint64_t handle = capture->_voiceHandle;
    if (!handle || !buffer.frameLength) return YES;
    AVAudioPCMBuffer *pcm = convertMono16k(buffer, capture->_monoSource, capture->_converter, NO);
    if (!pcm) return NO;
    int32_t feedBits = bf_voice_feed(handle, pcm.floatChannelData[0], pcm.frameLength);
    if (feedBits < 0) return NO;
    atomic_store(&g_audio_level_milli, bf_voice_level(handle));
    if ((feedBits & 4) && !simMode) prefetchVoiceSnapshot();
    if ((feedBits & 2) && !simMode) {
        int64_t n = bf_voice_spec_len(handle);
        if (n <= 0) return NO;
        NSMutableData *data = [NSMutableData dataWithLength:n * sizeof(float)];
        uint64_t meta[4], now = bf_now_ms();
        if (bf_voice_take_spec(handle, (uintptr_t)data.mutableBytes, n, (uintptr_t)meta) != n) return NO;
        capture->_specSeq = meta[3];
        capture.speculate(data, (BFVoiceSlice){meta[2], now - MIN(now, meta[1]), now, meta[3], (int)meta[0]});
    }
    if (!(feedBits & 1)) return YES;
    int64_t n;
    while ((n = bf_voice_commit_len(handle)) > 0) {
        NSMutableData *data = [NSMutableData dataWithLength:n * sizeof(float)];
        uint64_t meta[3], now = bf_now_ms();
        if (bf_voice_take_commit(handle, (uintptr_t)data.mutableBytes, n, (uintptr_t)meta) != n) return NO;
        atomic_store(&capture->_committedGeneration, meta[2]);
        capture.utterance(data, (BFVoiceSlice){meta[2], now - MIN(now, meta[1]), now, capture->_specSeq, (int)meta[0]});
    }
    return n == 0;
}

typedef struct { uint64_t ms; NSPoint point; } BFCursorSample;

@interface BFUI : NSObject <NSMenuDelegate> {
    BFCursorSample _cursorHistory[60];
    NSUInteger _cursorHead;
    uint64_t _hudHandle, _captureEpoch, _lastSubmittedMs;
    NSString *_lastSubmittedPrompt;
}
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
@property BFWaveBarsView *waveView;
@property NSTextField *pillStateLabel;
@property BFStopCircleButton *stopCircleBtn;
@property NSButton *micBtn, *kbBtn, *hideBtn;

@property NSVisualEffectView *missionPill;
@property NSTextField *missionLabel;
@property NSTextField *field;
@property BOOL typingMode;
@property BFTaskState taskState;
@property BFMicState micState;
@property BOOL audioEnded;
@property uint64_t listenSession;
@property int utterancePeakMilli;
@property uint64_t resumeAfterMs;
@property dispatch_source_t commandTimer;
@property BOOL triedNonOnDeviceSpeech;
@property uint64_t missionHideAtMs;
@property uint64_t lastSpeechMs;
@property uint64_t listenStartedMs;
@property NSString *pendingSpoken;
@property BOOL checkingSpeech;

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
@property BFVoiceCapture *capture;
@property BOOL warming;
@property NSString *currentMission;
@property NSString *simState;
@property SFSpeechRecognizer *recognizer;
@property SFSpeechAudioBufferRecognitionRequest *request;
@property SFSpeechRecognitionTask *task;
- (void)setup;
- (void)show;
- (void)toggle;
- (void)showPermissionsCard;
- (void)updateRunningState:(NSString *)state;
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

static NSString *formatMissionPillLabel(NSString *raw) {
    NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    text = [text stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
    NSUInteger end = text.length;
    while (end && ([NSCharacterSet.punctuationCharacterSet characterIsMember:[text characterAtIndex:end - 1]] ||
                   [text characterAtIndex:end - 1] == ' ')) end--;
    if (!end) return @"On it...";
    text = [text substringToIndex:end];
    if ([text caseInsensitiveCompare:@"Working"] == NSOrderedSame) return @"On it...";
    NSRange first = [text rangeOfComposedCharacterSequenceAtIndex:0];
    return [text stringByReplacingCharactersInRange:first withString:[text substringWithRange:first].uppercaseString];
}

static BOOL humanTyping(void) {
    uint64_t key = bf_input_last_human_key_ms();
    return key && bf_now_ms() < key + 450;
}

static BOOL acceptsIntent(NSData *data) {
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id answers = [json isKindOfClass:NSDictionary.class] ? json[@"answers"] : nil;
    id addressed = [answers isKindOfClass:NSDictionary.class] ? answers[@"addressed"] : nil;
    if (![addressed isKindOfClass:NSDictionary.class] || ![addressed[@"choice"] isEqual:@"yes_command"]) return NO;
    id probabilities = addressed[@"probabilities"];
    NSNumber *probability = [probabilities isKindOfClass:NSDictionary.class] ? probabilities[@"yes_command"] : nil;
    return [probability isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)probability) != CFBooleanGetTypeID()
        && probability.doubleValue >= 0.55 && probability.doubleValue <= 1;
}

static int32_t classifySpeech(NSString *spoken, int peak, BOOL live) {
    uint32_t flags = (atomic_load(&g_active_task_id) ? 1 : 0) | (live ? 2 : 0) | (simMode ? 4 : 0) | (humanTyping() ? 8 : 0);
    return bf_voice_classify((const uint8_t *)spoken.UTF8String, [spoken lengthOfBytesUsingEncoding:NSUTF8StringEncoding], peak, flags);
}

static BOOL localOmlxEnabled(void) {
    if ([environment("BLOODFALL_LOCAL_OFF") isEqualToString:@"1"] ||
        [environment("BLOODFALL_FORCE_JEV") isEqualToString:@"1"]) return NO;
    return [NSFileManager.defaultManager fileExistsAtPath:[@"~/.omlx/settings.json" stringByExpandingTildeInPath]];
}

static void checkIntentFallback(NSString *spoken, void (^complete)(BOOL)) {
    if (localOmlxEnabled() || [environment("BLOODFALL_DISABLE_JEV") isEqualToString:@"1"] || !gatewayKey().length) {
        complete(YES);
        return;
    }
    NSString *app = NSWorkspace.sharedWorkspace.frontmostApplication.localizedName ?: @"Unknown";
    NSDictionary *payload = @{
        @"model": @"typesafe-ai/jev",
        @"state": [NSString stringWithFormat:@"Frontmost macOS app: %@\nSpoken utterance: \"%@\"", app, spoken],
        @"questions": @{@"addressed": @{@"type": @"choice", @"criteria": @{
            @"yes_command": @"An imperative command, navigation instruction, UI request, or question about the computer/screen intended for a desktop AI assistant.",
            @"no_chatter": @"Casual conversation with another person, personal remark, off-topic comment, or meaningless background noise not about operating the computer."
        }}}
    };
    NSURL *url = [NSURL URLWithString:@"https://ai-gateway.vercel.sh/typesafe/v1/systemone"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:2.5];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:[@"Bearer " stringByAppendingString:gatewayKey()] forHTTPHeaderField:@"Authorization"];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        BOOL allowed = error || http.statusCode != 200 ? bf_voice_has_explicit_action((const uint8_t *)spoken.UTF8String, [spoken lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) : acceptsIntent(data);
        [g_speech_queue addOperationWithBlock:^{ complete(allowed); }];
    }] resume];
}

static NSString *voiceText(NSString *text, NSString *previous, BOOL splitStop) {
    NSData *input = [text dataUsingEncoding:NSUTF8StringEncoding];
    NSData *prior = [previous dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *output = [NSMutableData dataWithLength:input.length + prior.length + 1];
    uintptr_t dst = (uintptr_t)output.mutableBytes;
    int64_t n;
    if (splitStop) n = bf_voice_split_stop(input.bytes, input.length, dst, output.length);
    else if (prior.length) n = bf_voice_carry_verb(prior.bytes, prior.length, input.bytes, input.length, dst, output.length);
    else n = bf_voice_rewrite(input.bytes, input.length, dst, output.length);
    if (n <= 0 || (uint64_t)n > output.length) return nil;
    return decode(output.bytes, n);
}

static void gateSpeech(NSString *spoken, NSString *prompt, BFVoiceCapture *source, BFVoiceSlice slice, uint64_t epoch, void (^complete)(BOOL)) {
    if (!g_ane_is_command || atomic_load(&g_ane_warming)) {
        if (complete) checkIntentFallback(prompt, complete);
        return;
    }
    dispatch_async(g_ane_queue, ^{
        if (epoch != bf_ui_cancel_epoch()) { if (complete) complete(NO); return; }
        BOOL cached = source && source->_gateGeneration == slice.utteranceEpoch && source->_gateSeq == slice.specSeq &&
            source->_gateEpoch == epoch && [source->_gateText isEqualToString:spoken] && [source->_gatePrompt isEqualToString:prompt];
        int32_t verdict = cached ? source->_gateVerdict : g_ane_is_command((const uint8_t *)prompt.UTF8String,
            [prompt lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
        if (!complete) {
            if (verdict == 0 || verdict == 1) {
                source->_gateGeneration = slice.utteranceEpoch;
                source->_gateSeq = slice.specSeq;
                source->_gateEpoch = epoch;
                source->_gateText = spoken;
                source->_gatePrompt = prompt;
                source->_gateVerdict = verdict;
            }
            return;
        }
        if (verdict == 0 || verdict == 1) complete(verdict == 1);
        else checkIntentFallback(prompt, complete);
    });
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

- (void)refreshCapsule {
    if (!_panel.isVisible) return;
    int milli = atomic_load(&g_audio_level_milli);
    BOOL voice = milli >= BFVoiceThresholdMilli;
    if (voice || _emblemView.isAnimating) _emblemView.needsDisplay = YES;
    if (!_waveView.hidden && (voice || _waveView.isAnimating)) _waveView.needsDisplay = YES;
}

- (void)applyHudEvent:(int32_t)code arg:(uint64_t)arg {
    uint32_t fx = bf_hud_event(_hudHandle, code, arg);
    uint64_t view = bf_hud_view(_hudHandle);
    _taskState = (BFTaskState)((view >> 10) & 3);
    _typingMode = (view & HUD_TYPING) != 0;
    _panel.allowsKey = _typingMode;
    if (fx & HUD_FX_ABORT_INPUT) {
        _resumeAfterMs = 0;
        bf_input_abort_all();
    }
    if (fx & HUD_FX_CLEAR_PROMPTS) {
        [_prompts removeAllObjects];
        _lastSubmittedPrompt = nil;
        if (_taskState == BFTaskIdle) _currentMission = nil;
        if (simMode) [self endListening:@"stopped" detail:@""];
    }
    if (fx & (HUD_FX_STOP_CAPTURE | HUD_FX_RESTART_CAPTURE)) [self endListening:@"stopped" detail:@""];
    if (!simMode || !_listenStartedMs) {
        _micState = BFMicOff;
        if ((view & HUD_CAPTURE_MASK) == HUD_STARTING) _micState = BFMicResuming;
        if ((view & HUD_CAPTURE_MASK) == HUD_ON) _micState = BFMicListening;
    }
    _emblemView.micState = _micState;
    _emblemView.taskState = _taskState;
    [self syncCapsuleControls];
    if (fx & HUD_FX_SHOW_LISTENING) [self updateRunningState:@"Listening"];
    if (fx & HUD_FX_SHOW_READY) [self updateRunningState:@"Ready"];
    if (fx & (HUD_FX_START_CAPTURE | HUD_FX_RESTART_CAPTURE)) {
        ++_captureEpoch;
        [self startRecognitionWithFile:nil];
    }
}

- (void)pauseForSleep { onMain(^{ [self applyHudEvent:HUD_EV_SCREEN_LOCK arg:0]; }); }
- (void)resumeFromUnlock { onMain(^{ if (!quitting) [self applyHudEvent:HUD_EV_SCREEN_UNLOCK arg:0]; }); }

- (void)syncCapsuleControls {
    BOOL live = _micState != BFMicOff || _taskState != BFTaskIdle;
    _micBtn.hidden = live;
    _waveView.hidden = !live;
    _stopCircleBtn.hidden = !live;
    _kbBtn.hidden = live;
    _hideBtn.hidden = live;

    _field.hidden = !_typingMode;
    _missionLabel.hidden = _typingMode;
    if (_typingMode) {
        [self resizeMissionPillForWidth:240.0];
        _missionPill.layer.borderColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:0.14].CGColor;
        _missionPill.hidden = NO;
        _missionHideAtMs = 0;
    } else if (!_missionHideAtMs) {
        _missionPill.hidden = YES;
    }
}

- (void)showMissionError:(NSString *)text {
    if (_typingMode || !text.length || (_missionHideAtMs && [_missionLabel.stringValue isEqualToString:text])) return;
    _missionLabel.stringValue = text;
    _missionLabel.textColor = [NSColor colorWithSRGBRed:1.0 green:0.42 blue:0.50 alpha:1];
    _missionPill.layer.borderColor = [NSColor colorWithSRGBRed:0.95 green:0.25 blue:0.35 alpha:0.55].CGColor;
    NSSize sz = [text sizeWithAttributes:@{NSFontAttributeName: _missionLabel.font}];
    [self resizeMissionPillForWidth:sz.width + 28.0];
    _missionPill.hidden = NO;
    _missionHideAtMs = bf_now_ms() + 3500;
}

- (void)openTypingMode {
    if (_taskState != BFTaskIdle) return;
    [self applyHudEvent:HUD_EV_TYPING_OPEN arg:0];
    [_panel orderFrontRegardless];
    [NSApp activateIgnoringOtherApps:YES];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_field];
}

- (void)onEmblemClick {
    if (_taskState != BFTaskIdle || _micState != BFMicOff) [self stop];
    else [self applyHudEvent:HUD_EV_MANUAL_MIC_ON arg:0];
}

- (void)updateRunningState:(NSString *)state {
    BOOL active = _taskState != BFTaskIdle || _micState != BFMicOff;
    NSString *label = state.length ? state : @"Ready";
    if (_taskState != BFTaskIdle) label = _currentMission ?: @"On it...";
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

    _emblemView.taskState = _taskState;
    _emblemView.micState = _micState;
    _emblemView.needsDisplay = YES;
    _waveView.thinking = _taskState != BFTaskIdle;
    _waveView.needsDisplay = YES;

    _statusPill.layer.borderColor = (active
        ? [NSColor colorWithSRGBRed:0.863 green:0.122 blue:0.227 alpha:0.58]
        : [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:0.14]).CGColor;

    if (_taskState == BFTaskIdle && _micState != BFMicOff) {
        _pillStateLabel.stringValue = @"Listening";
    } else if (_taskState != BFTaskIdle) {
        _pillStateLabel.stringValue = label;
    } else {
        _pillStateLabel.stringValue = @"Ready";
    }
    CGFloat width = 184;
    if (_taskState != BFTaskIdle) width = MIN(292, MAX(184, ceil(_pillStateLabel.intrinsicContentSize.width) + 94));
    _statusPill.frame = NSMakeRect(NSMidX(_panel.contentView.bounds) - width / 2, 38, width, 30);
    _pillStateLabel.frame = NSMakeRect(16, 6, width - 94, 17);
    _waveView.frame = NSMakeRect(width - 70, 7, 28, 16);
    _stopCircleBtn.frame = NSMakeRect(width - 32, 4, 22, 22);
    NSString *simState = _taskState == BFTaskIdle ? _pillStateLabel.stringValue : @"Working";
    if (![_simState isEqualToString:simState]) {
        _simState = simState;
        simEvent(@"state", @{@"state": simState});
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

    BOOL voiceOk = p.microphone && (usesVoiceCapture() || p.speech_recognition);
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
        if (usesVoiceCapture()) {
            onMain(^{ [self refreshPermissions]; });
            return;
        }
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
    if (_taskState == BFTaskIdle && _micState == BFMicOff) [self updateRunningState:@"Ready"];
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
    [self applyHudEvent:HUD_EV_SHOW arg:0];
}

- (void)hidePanel {
    [self applyHudEvent:HUD_EV_HIDE arg:0];
    [_panel orderOut:nil];
}

- (void)endListening:(NSString *)reason detail:(NSString *)detail {
    _resumeAfterMs = 0;
    if (!_listenStartedMs) return;
    _listenStartedMs = 0;
    simEvent(@"listen_end", @{@"session": @(_listenSession), @"reason": reason, @"detail": detail});
    [self.capture close];
    self.capture = nil;
    atomic_store(&g_audio_level_milli, 0);
    _pendingSpoken = nil;
    _checkingSpeech = NO;
    _lastSpeechMs = 0;
    if (_engine) {
        [_engine stop];
        [_engine.inputNode removeTapOnBus:0];
        _engine = nil;
    }
    SFSpeechAudioBufferRecognitionRequest *request = self.request;
    @synchronized (request) {
        self.request = nil;
        if (!_audioEnded) [request endAudio];
    }
    self.utterancePeakMilli = 0;
    _audioEnded = NO;
    [_task cancel];
    _task = nil;
    if (simMode) {
        _micState = BFMicOff;
        if (_taskState == BFTaskIdle && ![reason isEqualToString:@"submitted"]) [self updateRunningState:@"Ready"];
    }
}

- (void)stop { [self applyHudEvent:HUD_EV_MANUAL_STOP arg:0]; }

- (void)quit {
    [self stop];
    [self finishQuit];
}

- (void)finishQuit {
    if (_hotKeyRef) { UnregisterEventHotKey(_hotKeyRef); _hotKeyRef = NULL; }
    quitting = true;
    os_unfair_lock_lock(&g_parakeet_lock);
    uint64_t handle = atomic_exchange(&g_parakeet_handle, 0);
    os_unfair_lock_unlock(&g_parakeet_lock);
    if (handle) parakeetClose(handle);
    bf_hud_close(_hudHandle);
    _hudHandle = 0;
    if (_commandTimer) dispatch_source_cancel(_commandTimer);
    [_permPanel orderOut:nil];
    [_panel orderOut:nil];
    [_window orderOut:nil];
}

- (BOOL)submitText:(NSString *)raw mode:(int32_t)mode {
    NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length || _taskState != BFTaskIdle) return NO;
    bf_perms p = {0};
    bf_get_permissions(&p);
    if (!p.accessibility) {
        if (simMode) [self endListening:@"error" detail:@"accessibility_denied"];
        [self applyHudEvent:HUD_EV_PERMISSION_DENIED arg:0];
        [self showPermissionsCard];
        return NO;
    }
    _currentMission = formatMissionPillLabel(text);
    if (simMode) [self endListening:@"submitted" detail:@""];
    [self applyHudEvent:HUD_EV_SUBMIT_PROMPT arg:0];
    [_prompts addObject:@{@"data": [text dataUsingEncoding:NSUTF8StringEncoding], @"mode": @(mode)}];
    _field.stringValue = @"";
    [_panel makeFirstResponder:nil];
    [_panel resignKeyWindow];
    [self updateRunningState:text];
    bf_ui_pump();
    return YES;
}

- (BOOL)submitText:(NSString *)raw {
    return [self submitText:raw mode:0];
}

- (BOOL)submit {
    return [self submitText:_field.stringValue];
}

- (void)finishAppleRequest:(NSString *)reason detail:(NSString *)detail delay:(uint64_t)delay {
    [self endListening:reason detail:detail];
    if (simMode) return;
    [self applyHudEvent:HUD_EV_CAPTURE_FAILED arg:_captureEpoch];
    _resumeAfterMs = bf_now_ms() + delay;
}

- (void)finishTask:(uint64_t)taskId ok:(BOOL)ok {
    setActiveTask(0);
    _currentMission = nil;
    simEvent(@"task_end", @{@"task_id": @(taskId), @"ok": @(ok)});
    [self applyHudEvent:HUD_EV_TASK_END arg:taskId];
}

- (void)stopTask {
    if (_taskState == BFTaskPending) {
        [self stop];
        if (!simMode) [self applyHudEvent:HUD_EV_MANUAL_MIC_ON arg:0];
        return;
    }
    // The input abort increments the cancellation epoch and clears the old barge-in queue.
    bf_input_abort_all();
    uint64_t taskId = atomic_load(&g_active_task_id);
    if (taskId) [self finishTask:taskId ok:NO];
}

- (void)stopEarly:(BFVoiceCapture *)source generation:(uint64_t)generation {
    [self stopTask];
    source->_stoppedGeneration = generation;
    source->_stoppedEpoch = bf_ui_cancel_epoch();
}

- (NSString *)voicePrompt:(NSString *)spoken {
    NSString *previous = bf_now_ms() - _lastSubmittedMs <= 6000 ? _lastSubmittedPrompt : nil;
    // Carry before rewriting as well: a leading correction marker disappears during rewrite.
    NSString *input = previous ? voiceText(spoken, previous, NO) : spoken;
    NSString *rewritten = voiceText(input, nil, NO);
    return previous ? voiceText(rewritten, previous, NO) : rewritten;
}

- (void)submitSpoken:(NSString *)spoken {
    BOOL submitted = NO;
    if (_taskState == BFTaskIdle) submitted = [self submitText:spoken];
    else if (_taskState == BFTaskRunning) {
        os_unfair_lock_lock(&g_barge_lock);
        uint64_t taskId = atomic_load(&g_active_task_id);
        if (taskId && g_barge_queue) {
            [g_barge_queue addObject:@{@"taskId": @(taskId), @"text": spoken}];
            submitted = YES;
        }
        os_unfair_lock_unlock(&g_barge_lock);
    }
    if (submitted) {
        _lastSubmittedPrompt = spoken;
        _lastSubmittedMs = bf_now_ms();
    }
    if (self.request) [self finishAppleRequest:@"submitted" detail:@"" delay:100];
    else if (simMode) [self endListening:@"submitted" detail:@""];
}

- (void)routeSpeech:(NSString *)spoken action:(int32_t)action source:(BFVoiceCapture *)source slice:(BFVoiceSlice)slice {
    if (action == BFStopAndRun) {
        NSString *remainder = voiceText(spoken, nil, YES);
        if (!source || source->_stoppedGeneration != slice.utteranceEpoch) [self stopTask];
        if (remainder.length) [self submitSpoken:remainder];
        return;
    }
    if (action == BFStop) [self stopTask];
    if (action == BFStop || action == BFIgnore) {
        if (self.request) [self finishAppleRequest:@"silence_timeout" detail:@"" delay:100];
        else if (simMode) [self endListening:action == BFStop ? @"stopped" : @"ignored" detail:@""];
        return;
    }
    NSString *prompt = [self voicePrompt:spoken];
    if (!prompt.length) { [self showMissionError:@"Please repeat the command."]; return; }
    if (action == BFInstant || action == BFSubmit) { [self submitSpoken:prompt]; return; }
    if (action != BFNeedsGate) return;
    SFSpeechAudioBufferRecognitionRequest *request = self.request;
    if (request) _checkingSpeech = YES;
    uint64_t epoch = bf_ui_cancel_epoch(), session = _listenSession;
    gateSpeech(spoken, prompt, source, slice, epoch, ^(BOOL allowed) {
        onMain(^{
            if (self.listenSession != session || self.capture != source || self.request != request) return;
            if (request) {
                self.checkingSpeech = NO;
                if (![self.pendingSpoken isEqualToString:spoken]) return;
            }
            if (allowed && epoch == bf_ui_cancel_epoch() && !humanTyping()) [self submitSpoken:prompt];
            else if (request) [self finishAppleRequest:@"silence_timeout" detail:@"" delay:100];
            else if (simMode) [self endListening:@"ignored" detail:@""];
        });
    });
}

- (void)checkAppleTranscript:(NSString *)spoken {
    if (_checkingSpeech || !self.request) return;
    int32_t action = classifySpeech(spoken, self.utterancePeakMilli, _engine != nil);
    [self routeSpeech:spoken action:action source:nil slice:(BFVoiceSlice){0}];
}

static int appendPCM(SFSpeechAudioBufferRecognitionRequest *request, AVAudioPCMBuffer *buffer) {
    int level = 0;
    if (buffer.floatChannelData && buffer.frameLength) {
        audioRMS(buffer.floatChannelData[0], buffer.frameLength, buffer.stride);
        level = atomic_load(&g_audio_level_milli);
    }
    [request appendAudioPCMBuffer:buffer];
    return level;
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

- (void)startMicrophone:(SFSpeechAudioBufferRecognitionRequest *)request {
    uint64_t epoch = _captureEpoch;
    const char *aec = getenv("BLOODFALL_AEC");
    if (!aec || strcmp(aec, "0") != 0) {
        AVAudioEngine *engine = [AVAudioEngine new];
        AVAudioInputNode *input = engine.inputNode;
        BOOL enabled = NO;
        @try {
            NSError *vpErr = nil;
            enabled = [input setVoiceProcessingEnabled:YES error:&vpErr];
            if (enabled) {
                if (@available(macOS 14.0, *)) {
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration duck = {
                        .enableAdvancedDucking = NO,
                        .duckingLevel = AVAudioVoiceProcessingOtherAudioDuckingLevelMin
                    };
                    input.voiceProcessingOtherAudioDuckingConfiguration = duck;
                }
            }
        } @catch (NSException *exception) {
            enabled = NO;
        }
        if (enabled) {
            if ([self installMicrophoneTap:request engine:engine]) {
                [self applyHudEvent:HUD_EV_CAPTURE_STARTED arg:epoch];
                return;
            }
            if (_engine == engine) {
                [engine stop];
                [input removeTapOnBus:0];
                _engine = nil;
            }
            [self.capture close];
            self.capture = nil;
        }
    }
    if ([self installMicrophoneTap:request engine:[AVAudioEngine new]]) {
        [self applyHudEvent:HUD_EV_CAPTURE_STARTED arg:epoch];
    } else {
        [self endListening:@"error" detail:@"mic_start_failed"];
        [self applyHudEvent:HUD_EV_CAPTURE_FAILED arg:epoch];
        [self showMissionError:@"Microphone unavailable"];
    }
}

- (BOOL)installMicrophoneTap:(SFSpeechAudioBufferRecognitionRequest *)request engine:(AVAudioEngine *)engine {
    AVAudioInputNode *input = engine.inputNode;
    AVAudioFormat *format = [input outputFormatForBus:0];
    if (!format.channelCount || !format.sampleRate) return NO;
    BFVoiceCapture *capture = nil;
    if (!request) {
        capture = [[BFVoiceCapture alloc] initWithFormat:format];
        if (!capture) return NO;
        self.capture = capture;
        __weak BFVoiceCapture *weakCapture = capture;
        capture.speculate = ^(NSData *pcm, BFVoiceSlice slice) {
            uint64_t epoch = bf_ui_cancel_epoch(), taskId = atomic_load(&g_active_task_id);
            [g_speech_queue addOperationWithBlock:^{
                BFVoiceCapture *source = weakCapture;
                if (!source || epoch != bf_ui_cancel_epoch() || atomic_load(&source->_committedGeneration) >= slice.utteranceEpoch) return;
                NSString *spoken = transcribeLocal16k(pcm.bytes, pcm.length / sizeof(float));
                if (!spoken.length || epoch != bf_ui_cancel_epoch()) return;
                if (bf_voice_is_incomplete((const uint8_t *)spoken.UTF8String, [spoken lengthOfBytesUsingEncoding:NSUTF8StringEncoding])) {
                    dispatch_async(source->_voiceQueue, ^{
                        if (source->_voiceHandle && epoch == bf_ui_cancel_epoch())
                            bf_voice_enable_hold(source->_voiceHandle, slice.utteranceEpoch, slice.specSeq);
                    });
                    return;
                }
                int32_t action = classifySpeech(spoken, slice.peak, YES);
                onMain(^{
                    if (self.capture != source || epoch != bf_ui_cancel_epoch() ||
                        atomic_load(&source->_committedGeneration) >= slice.utteranceEpoch) return;
                    if (action == BFStop && taskId && taskId == atomic_load(&g_active_task_id))
                        [self stopEarly:source generation:slice.utteranceEpoch];
                    if (action == BFNeedsGate) {
                        NSString *prompt = [self voicePrompt:spoken];
                        if (prompt.length) gateSpeech(spoken, prompt, source, slice, epoch, nil);
                    }
                });
            }];
        };
        capture.utterance = ^(NSData *pcm, BFVoiceSlice slice) {
            uint64_t epoch = bf_ui_cancel_epoch();
            void (^decodeSpeech)(NSString *) = ^(NSString *streamed) {
                [g_speech_queue addOperationWithBlock:^{
                    BFVoiceCapture *source = weakCapture;
                    if (!source || self.capture != source) return;
                    NSString *spoken = streamed ?: transcribeLocal16k(pcm.bytes, pcm.length / sizeof(float));
                    onMain(^{
                        if (self.capture != source) return;
                        BOOL stopped = source->_stoppedGeneration == slice.utteranceEpoch;
                        if ((stopped ? source->_stoppedEpoch : epoch) != bf_ui_cancel_epoch()) return;
                        if (!spoken.length) {
                            if (bf_ws_stt_enabled()) [self showMissionError:@"Transcription unavailable. Please repeat."];
                            return;
                        }
                        int32_t action = classifySpeech(spoken, slice.peak, YES);
                        if (action == BFIgnore || (stopped && action == BFStop)) return;
                        traceDecode(slice, bf_now_ms() - slice.speechEndMs);
                        [self routeSpeech:spoken action:action source:source slice:slice];
                    });
                }];
            };
            if (!bf_ws_stt_enabled()) { decodeSpeech(nil); return; }
            BFWsSttSession *stream = [BFWsSttSession new];
            [stream startWithApiKey:gatewayKey() onPartial:^(NSString *text) {
                if (classifySpeech(text, slice.peak, YES) != BFStop) return;
                onMain(^{
                    BFVoiceCapture *source = weakCapture;
                    if (!source || self.capture != source || epoch != bf_ui_cancel_epoch() || !atomic_load(&g_active_task_id)) return;
                    [self stopEarly:source generation:slice.utteranceEpoch];
                });
            }];
            [stream sendFloat16k:pcm.bytes count:pcm.length / sizeof(float)];
            [stream endUtterance:decodeSpeech onError:^{ decodeSpeech(nil); }];
        };
    }
    AVAudioNodeTapBlock receive = ^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
        if (capture) {
            dispatch_async(capture->_voiceQueue, ^{
                if (!BFAudioReceive(capture, buffer)) onMain(^{
                    if (self.capture != capture) return;
                    [self endListening:@"error" detail:@"audio_conversion_failed"];
                    [self applyHudEvent:HUD_EV_CAPTURE_FAILED arg:self->_captureEpoch];
                    [self showMissionError:@"Microphone conversion failed"];
                });
            });
            return;
        }
        int level = appendPCM(request, buffer);
        if (level > self.utterancePeakMilli && self.request == request) self.utterancePeakMilli = level;
    };
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
    if (@available(macOS 27.0, *)) {
        if (![input installTapOnBus:0 bufferSize:request ? 4096 : 1024 format:format error:nil block:receive]) return NO;
    }
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 270000
    else
#endif
#endif
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 270000
    {
        [input installTapOnBus:0 bufferSize:request ? 4096 : 1024 format:format block:receive];
    }
#endif
    _engine = engine;
    return [engine startAndReturnError:nil];
}

- (void)replayFileWithWhisper:(NSURL *)wavURL session:(uint64_t)session {
    [g_speech_queue addOperationWithBlock:^{
        @autoreleasepool {
            NSError *err = nil;
            AVAudioFile *file = [[AVAudioFile alloc] initForReading:wavURL error:&err];
            if (!file || err) {
                onMain(^{ if (session == self.listenSession) [self endListening:@"error" detail:@"audio_read_failed"]; });
                return;
            }
            AVAudioFormat *srcFmt = file.processingFormat;
            AVAudioPCMBuffer *inBuf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:srcFmt frameCapacity:(AVAudioFrameCount)file.length];
            if (!inBuf || ![file readIntoBuffer:inBuf error:&err] || err || !inBuf.frameLength) {
                onMain(^{ if (session == self.listenSession) [self endListening:@"error" detail:@"audio_read_failed"]; });
                return;
            }
            AVAudioFormat *mono = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:srcFmt.sampleRate channels:1];
            AVAudioFormat *target = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000 channels:1];
            AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:mono toFormat:target];
            AVAudioPCMBuffer *outBuf = convertMono16k(inBuf, mono, converter, YES);
            if (!outBuf.frameLength) {
                onMain(^{ if (session == self.listenSession) [self endListening:@"error" detail:@"audio_convert_failed"]; });
                return;
            }
            const float *samples = outBuf.floatChannelData[0];
            size_t count = outBuf.frameLength;
            float maxAbs = 0;
            for (size_t i = 0; i < count; ++i) maxAbs = fmaxf(maxAbs, fabsf(samples[i]));
            int peakMilli = (int)fmin(1000.0, (double)maxAbs * 1000.0);
            NSString *spoken = transcribeLocal16k(samples, count);
            int32_t action = classifySpeech(spoken, peakMilli, NO);
            if (!spoken.length || action == BFIgnore) {
                onMain(^{ if (session == self.listenSession) [self endListening:@"silence" detail:@""]; });
                return;
            }
            onMain(^{
                if (session != self.listenSession || !self.listenStartedMs) return;
                [self routeSpeech:spoken action:action source:nil slice:(BFVoiceSlice){0}];
            });
        }
    }];
}

- (void)startRecognitionWithFile:(NSURL *)wavURL {
    if (quitting || _listenStartedMs || (!wavURL && (_warming || _micState != BFMicResuming))) return;
    _resumeAfterMs = 0;
    uint64_t session = ++_listenSession;
    NSBundle *bundle = NSBundle.mainBundle;
    BOOL useVoiceCapture = usesVoiceCapture();
    BOOL captureMic = !wavURL && useVoiceCapture;
    SFSpeechRecognizerAuthorizationStatus speech = useVoiceCapture ? SFSpeechRecognizerAuthorizationStatusAuthorized : SFSpeechRecognizer.authorizationStatus;
    if (!wavURL && speech == SFSpeechRecognizerAuthorizationStatusNotDetermined &&
        [bundle objectForInfoDictionaryKey:@"NSSpeechRecognitionUsageDescription"]) {
        [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
            onMain(^{ if (session == self.listenSession && self.micState == BFMicResuming) [self startRecognitionWithFile:nil]; });
        }];
        return;
    }
    if (speech != SFSpeechRecognizerAuthorizationStatusAuthorized) {
        if (!wavURL) [self applyHudEvent:HUD_EV_PERMISSION_DENIED arg:0];
        simEvent(@"listen_end", @{@"session": @(session), @"reason": @"speech_denied", @"detail": @""});
        if (wavURL) [self updateRunningState:@"Ready"];
        else [self showPermissionsCard];
        return;
    }
    if (!wavURL) {
        AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
        if (mic == AVAuthorizationStatusNotDetermined && [bundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"]) {
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
                onMain(^{ if (session == self.listenSession && self.micState == BFMicResuming) [self startRecognitionWithFile:nil]; });
            }];
            return;
        }
        if (mic != AVAuthorizationStatusAuthorized) {
            [self applyHudEvent:HUD_EV_PERMISSION_DENIED arg:0];
            simEvent(@"listen_end", @{@"session": @(session), @"reason": @"error", @"detail": @"mic_denied"});
            [self showPermissionsCard];
            return;
        }
    }
    if (wavURL) _micState = BFMicListening;
    self.utterancePeakMilli = 0;
    _listenStartedMs = bf_now_ms();
    simEvent(@"listen_start", @{@"session": @(session), @"source": wavURL ? @"file" : @"mic"});
    if (wavURL && _taskState == BFTaskIdle) [self updateRunningState:@"Listening"];
    bf_ui_pump();
    if (!_listenStartedMs || session != _listenSession) return;
    [_panel displayIfNeeded];
    if (captureMic) {
        [self startMicrophone:nil];
        return;
    }
    if (useVoiceCapture && wavURL) {
        [self replayFileWithWhisper:wavURL session:session];
        return;
    }
    _recognizer = [SFSpeechRecognizer new];
    _recognizer.queue = g_speech_queue;
    if (!_recognizer.available) {
        [self endListening:@"error" detail:@"recognizer_unavailable"];
        if (!wavURL) [self applyHudEvent:HUD_EV_CAPTURE_FAILED arg:_captureEpoch];
        return;
    }
    SFSpeechAudioBufferRecognitionRequest *request = [SFSpeechAudioBufferRecognitionRequest new];
    request.requiresOnDeviceRecognition = _recognizer.supportsOnDeviceRecognition && !_triedNonOnDeviceSpeech;
    request.shouldReportPartialResults = YES;
    request.contextualStrings = @[
        @"2048", @"DevTools", @"Inspect Element", @"BloodFall", @"GitHub", @"Chrome", @"Safari",
        @"Ghostty", @"Linear", @"Slack", @"Cursor", @"Figma", @"left", @"right", @"up", @"down",
        @"scroll up", @"scroll down", @"click this", @"new tab", @"close tab", @"stop"
    ];
    self.request = request;
    _task = [_recognizer recognitionTaskWithRequest:request resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
        NSString *spoken = [result.bestTranscription.formattedString
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        onMain(^{
            if (self.request != request) return;
            if (!result.isFinal && atomic_load(&g_active_task_id) && spoken.length &&
                classifySpeech(spoken, self.utterancePeakMilli, !wavURL) == BFStop) [self stopTask];
            if (spoken.length && ![spoken isEqualToString:self.pendingSpoken]) {
                self.pendingSpoken = spoken;
                self.lastSpeechMs = bf_now_ms();
            }
            if (!result.isFinal && !error) return;
            if (self.pendingSpoken.length) {
                [self checkAppleTranscript:self.pendingSpoken];
                return;
            }
            BOOL timeout = result.isFinal || bf_now_ms() - self.listenStartedMs >= 2500;
            if (!wavURL && !timeout && request.requiresOnDeviceRecognition) self.triedNonOnDeviceSpeech = YES;
            [self finishAppleRequest:timeout ? @"silence_timeout" : @"error" detail:error ? @(error.code).stringValue : @"" delay:timeout ? 100 : 1000];
            if (!wavURL && !timeout) [self showMissionError:error.localizedDescription ?: @"Retrying speech recognition"];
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
    } else {
        [self startMicrophone:request];
    }
}

- (void)confirmation:(NSNotification *)note {
    NSDictionary *prompt = note.object;
    onMain(^{
        self.overlay.confirmation = prompt;
        self.overlay.needsDisplay = YES;
        if (prompt) {
            simEvent(@"confirm_shown", @{@"title": safeEventText(prompt[@"title"]), @"reason": safeEventText(prompt[@"reason"])});
            [self updateRunningState:confirmationCaption];
            [self.panel orderFrontRegardless];
        } else {
            simEvent(@"confirm_cleared", @{});
            [self updateRunningState:@"Ready"];
        }
    });
}

- (void)buildPermissionsPanel {
    NSRect frame = NSMakeRect(0, 0, 360, 232);
    _permPanel = [[BFPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _permPanel.allowsKey = YES;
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
    NSString *eventID = safeEventText(identifier), *eventCmd = safeEventText(cmd);
    simEvent(@"cmd_received", @{@"id": eventID, @"cmd": eventCmd});
    onMain(^{
        BOOL ok = NO;
        @try {
            if (quitting) return;
            if (stop || quit) {
                [self stop];
                if (quit) [self finishQuit];
                ok = YES;
            } else if ([cmd isEqualToString:@"submit"]) {
                ok = [self submitText:arg mode:0];
            } else if ([cmd isEqualToString:@"guide"]) {
                ok = [self submitText:arg mode:2];
            } else if ([cmd isEqualToString:@"type"] && self.taskState == BFTaskIdle) {
                [self openTypingMode];
                self.field.stringValue = arg;
                ok = [self submit];
            } else if ([cmd isEqualToString:@"audio"] && arg.length && self.micState == BFMicOff && self.taskState != BFTaskPending) {
                [self startRecognitionWithFile:[NSURL fileURLWithPath:arg]];
                ok = self.micState == BFMicListening;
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
    _hudHandle = bf_hud_open(simMode);
    dispatch_group_t warmup = dispatch_group_create();
    dispatch_group_async(warmup, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if ([environment("BLOODFALL_STT") isEqualToString:@"apple"]) return;
        uint64_t handle = parakeetOpen();
        os_unfair_lock_lock(&g_parakeet_lock);
        BOOL discard = quitting;
        if (!discard) atomic_store(&g_parakeet_handle, handle);
        os_unfair_lock_unlock(&g_parakeet_lock);
        if (discard && handle) parakeetClose(handle);
    });
    bf_stt_warmup();
    dispatch_group_enter(warmup);
    bf_stt_after_warmup(^{ dispatch_group_leave(warmup); });
    if (!simMode) {
        startAne();
        _warming = YES;
        dispatch_group_notify(warmup, dispatch_get_main_queue(), ^{
            self.warming = NO;
            if (self.micState == BFMicResuming) [self startRecognitionWithFile:nil];
        });
    }
    g_ax_prefetch_queue = dispatch_queue_create("bloodfall.ax.prefetch", DISPATCH_QUEUE_SERIAL);
    g_speech_queue = [NSOperationQueue new];
    g_speech_queue.name = @"com.bloodfall.speech";
    g_speech_queue.maxConcurrentOperationCount = 1;
    g_speech_queue.qualityOfService = NSQualityOfServiceUserInitiated;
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

    NSRect hostRect = NSMakeRect(0, 0, 360, 144);
    _panel = [[BFPanel alloc] initWithContentRect:hostRect
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    __weak BFUI *weakSelf = self;
    _panel.onEscape = ^{
        if (weakSelf.typingMode) {
            [weakSelf.panel resignKeyWindow];
            [weakSelf applyHudEvent:HUD_EV_TYPING_CLOSE arg:0];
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

    _statusPill = makeCapsule(NSMakeRect(NSMidX(hostRect) - 92, 38, 184, 30));
    _pillStateLabel = [NSTextField labelWithString:@"Ready"];
    _pillStateLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _pillStateLabel.maximumNumberOfLines = 1;
    _pillStateLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    _pillStateLabel.textColor = [NSColor colorWithSRGBRed:0.95 green:0.95 blue:0.95 alpha:1];

    _waveView = [[BFWaveBarsView alloc] initWithFrame:NSMakeRect(104, 7, 28, 16)];
    _waveView.hidden = YES;
    _stopCircleBtn = [[BFStopCircleButton alloc] initWithFrame:NSMakeRect(152, 4, 22, 22)];
    _stopCircleBtn.bordered = NO;
    _stopCircleBtn.target = self;
    _stopCircleBtn.action = @selector(stop);
    _stopCircleBtn.toolTip = @"Stop (Esc twice)";
    _stopCircleBtn.hidden = YES;

    _micBtn = iconBtn(NSMakeRect(98, 4, 24, 22), @"mic.fill", @"Mic", NSColor.whiteColor,
        self, @selector(onEmblemClick), @"Start listening");
    _micBtn.accessibilityLabel = _micBtn.toolTip;
    _kbBtn = iconBtn(NSMakeRect(126, 4, 24, 22), @"keyboard", @"Kb",
        [NSColor colorWithSRGBRed:0.74 green:0.73 blue:0.72 alpha:1], self, @selector(openTypingMode), @"Type a command");
    _hideBtn = iconBtn(NSMakeRect(154, 4, 20, 22), @"xmark", @"×",
        [NSColor colorWithSRGBRed:0.50 green:0.49 blue:0.48 alpha:1], self, @selector(hidePanel), @"Hide (Esc)");

    for (NSView *v in @[_pillStateLabel, _waveView, _stopCircleBtn, _micBtn, _kbBtn, _hideBtn]) [_statusPill addSubview:v];
    [root addSubview:_statusPill];

    /* Top floating Blood-Cloud emblem with integrated pulse rings, tucked right over the capsule */
    NSString *emblemPath = [NSBundle.mainBundle pathForResource:@"Emblem" ofType:@"png"];
    NSImage *emblemImg = emblemPath ? [[NSImage alloc] initWithContentsOfFile:emblemPath] : NSApp.applicationIconImage;
    _emblemView = [[BFEmblemView alloc] initWithFrame:NSMakeRect(139, 60, 82, 82)];
    _emblemView.emblem = emblemImg;
    _emblemView.onClick = ^{ [weakSelf onEmblemClick]; };
    [root addSubview:_emblemView];

    /* Compact auto-sized mission / typing capsule */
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
    _overlay.keyBadges = [NSMutableArray array];
    _overlay.ripples = [NSMutableArray array];
    _overlay.trail = [NSMutableArray array];
    _window.contentView = _overlay;
    [_window orderFrontRegardless];

    [NSTimer scheduledTimerWithTimeInterval:1.0/30 repeats:YES block:^(NSTimer *timer) {
        if (quitting) { [timer invalidate]; return; }
        uint64_t now = bf_now_ms();
        self->_cursorHistory[self->_cursorHead] = (BFCursorSample){now, NSEvent.mouseLocation};
        self->_cursorHead = (self->_cursorHead + 1) % 60;
        [ui refreshCapsule];
        NSString *spoken = ui.pendingSpoken;
        if (ui.micState == BFMicListening && spoken.length && ui.lastSpeechMs) {
            uint64_t silenceMs = bf_voice_is_closed_reflex((const uint8_t *)spoken.UTF8String, [spoken lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) ? 160 : 420;
            if (now - ui.lastSpeechMs >= silenceMs) [ui checkAppleTranscript:spoken];
        }
        if (ui.resumeAfterMs && now >= ui.resumeAfterMs) {
            ui.resumeAfterMs = 0;
            [ui applyHudEvent:HUD_EV_DEVICE_CHANGED arg:0];
        }
        if (ui.missionHideAtMs && now >= ui.missionHideAtMs) {
            ui.missionHideAtMs = 0;
            if (!ui.typingMode) ui.missionPill.hidden = YES;
        }
        [ui.overlay refreshAnimations];
    }];
    [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        if (quitting) { [timer invalidate]; return; }
        if (ui.permPanel.isVisible) [ui refreshPermissions];
        if (!simMode && ui.micState == BFMicListening && ui.taskState == BFTaskIdle) {
            CFTimeInterval idle = CGEventSourceSecondsSinceLastEventType(
                kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType);
            if (idle >= 600.0) [ui applyHudEvent:HUD_EV_IDLE_TIMEOUT arg:0];
        }
    }];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(confirmation:) name:@"BFConfirmation" object:nil];
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(pauseForSleep)
        name:@"com.apple.screenIsLocked" object:nil];
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(resumeFromUnlock)
        name:@"com.apple.screenIsUnlocked" object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(pauseForSleep)
        name:NSWorkspaceScreensDidSleepNotification object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(resumeFromUnlock)
        name:NSWorkspaceScreensDidWakeNotification object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(pauseForSleep)
        name:NSWorkspaceWillSleepNotification object:nil];
    EventTypeSpec type = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallApplicationEventHandler(hotKey, 1, &type, NULL, NULL);
    NSInteger saved = [NSUserDefaults.standardUserDefaults integerForKey:@"BFHotkeyPresetIndex"];
    initialized = true;
    [self applyHotkeyIndex:saved];
    [self refreshPermissions];
    [self show];
    bf_perms p = {0};
    bf_get_permissions(&p);
    simEvent(@"preflight", @{@"ax": @((BOOL)(p.accessibility != 0)), @"screen": @((BOOL)(p.screen_recording != 0)),
        @"mic": @((BOOL)(p.microphone != 0)), @"speech": @((BOOL)(p.speech_recognition != 0)), @"sim": @(simMode)});
    if (_micState != BFMicListening) simEvent(@"state", @{@"state": _simState ?: @"Ready"});
    if (simMode) dispatch_group_notify(warmup, dispatch_get_main_queue(), ^{
        if (!quitting) [self watchCommands];
    });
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
        [ui refreshCapsule];
        [ui.overlay refreshAnimations];
        [NSApp updateWindows];
    } @catch (NSException *ex) { return; } }
}

void bf_ui_task_begin(uint64_t task_id, const uint8_t *label, size_t label_len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(label, label_len);
        onMain(^{
            setActiveTask(task_id);
            if (message.length || ui.taskState != BFTaskPending) ui.currentMission = formatMissionPillLabel(message);
            [ui applyHudEvent:HUD_EV_TASK_BEGIN arg:task_id];
            simEvent(@"task_begin", @{@"task_id": @(task_id)});
            [ui updateRunningState:message];
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_task_end(uint64_t task_id, int32_t ok, const uint8_t *summary, size_t summary_len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(summary, summary_len);
        onMain(^{
            if (atomic_load(&g_active_task_id) != task_id) return;
            [ui finishTask:task_id ok:ok != 0];
            if (!ok) [ui showMissionError:message];
            bf_ui_pump();
        });
    } @catch (NSException *ex) { return; } }
}

void bf_ui_status(const uint8_t *text, size_t len) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *message = decode(text, len);
        if (message) onMain(^{
            if ([message rangeOfString:@"(?i)\\b(blocked|failed|error|grant)\\b|stopped \\("
                               options:NSRegularExpressionSearch].location != NSNotFound) [ui showMissionError:message];
            if (ui.taskState == BFTaskIdle && !atomic_load(&g_active_task_id)) [ui updateRunningState:message];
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
            [ui.overlay pinCallout:message];
            if (message.length) simEvent(@"callout_shown", @{@"text": safeEventText(message)});
            ui.overlay.needsDisplay = YES;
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

void bf_ui_key_badge(const uint8_t *label, size_t len, double dx, double dy) {
    @autoreleasepool { @try {
        if (!initialized) return;
        NSString *text = decode(label, len);
        if (!text.length) return;
        onMain(^{
            BFOverlay *view = ui.overlay;
            [view.keyBadges addObject:@{@"label": text, @"dx": @(dx), @"dy": @(dy),
                                        @"time": @(bf_now_ms()), @"seed": @(arc4random())}];
            simEvent(@"key_badge", @{@"label": safeEventText(text), @"dx": @(dx), @"dy": @(dy)});
            if (view.keyBadges.count > 4) [view.keyBadges removeObjectAtIndex:0];
            view.needsDisplay = YES;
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
                @"created": @(bf_now_ms()), @"seed": @(arc4random()),
                @"from": [NSValue valueWithPoint:[ui.overlay pointX:x1 y:y1]],
                @"to": [NSValue valueWithPoint:[ui.overlay pointX:x2 y:y2]],
            }];
            simEvent(@"annot_drawn", @{@"kind": @(kind), @"label": safeEventText(text)});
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
            NSDate *until = [NSDate dateWithTimeIntervalSinceNow:MIN(remaining, 4) / 1000.0];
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
