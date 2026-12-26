#import "bf.h"
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <os/lock.h>
#include <stdatomic.h>

#if !__has_feature(objc_arc)
#error "bf_input.m requires ARC"
#endif

static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static uint64_t g_epoch = 1;
static _Atomic uint64_t g_last_human_key_ms = 0;
static int32_t g_drive_active;
static BOOL held[256], buttons[2], swallow[256];
static CGPoint lastPoint;
static CFMachPortRef tap;
static CFRunLoopRef tapLoop;
static uint64_t lastEscape;
static dispatch_semaphore_t waiting;
static uint64_t armed, decided, duration, lastInjectedMs;
static BOOL approved;

static NSString *utf8(const uint8_t *bytes, size_t len) {
    if (!bytes && len) return nil;
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
}

uint64_t bf_input_last_human_key_ms(void) {
    return atomic_load(&g_last_human_key_ms);
}

uint64_t bf_input_epoch(void) {
    @autoreleasepool { @try {
        os_unfair_lock_lock(&lock);
        uint64_t result = g_epoch;
        os_unfair_lock_unlock(&lock);
        return result;
    } @catch (NSException *ex) { return 0; } }
}

void bf_input_set_drive_active(int32_t active) {
    @autoreleasepool { @try {
        os_unfair_lock_lock(&lock);
        g_drive_active = active;
        os_unfair_lock_unlock(&lock);
    } @catch (NSException *ex) { return; } }
}

// The epoch check, held state and post share one critical section with abort.
static int32_t postLocked(CGEventRef event, uint64_t epoch) {
    if (!event) return BF_ERR;
    int32_t result = BF_EPOCH_STALE;
    if (g_epoch == epoch) {
        CGEventType type = CGEventGetType(event);
        if (type == kCGEventKeyDown || type == kCGEventKeyUp || type == kCGEventFlagsChanged) {
            CGKeyCode key = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
            if (key < 256) held[key] = type == kCGEventKeyDown;
        } else if (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseUp || type == kCGEventLeftMouseDragged) {
            buttons[0] = type != kCGEventLeftMouseUp;
            lastPoint = CGEventGetLocation(event);
        } else if (type == kCGEventRightMouseDown || type == kCGEventRightMouseUp) {
            buttons[1] = type == kCGEventRightMouseDown;
            lastPoint = CGEventGetLocation(event);
        }
        CGEventSetIntegerValueField(event, kCGEventSourceUserData, BF_SYNTHETIC_TAG);
        CGEventPost(kCGHIDEventTap, event);
        lastInjectedMs = bf_now_ms();
        result = BF_OK;
    }
    CFRelease(event);
    return result;
}

static int32_t post(CGEventRef event, uint64_t epoch) {
    os_unfair_lock_lock(&lock);
    int32_t status = postLocked(event, epoch);
    os_unfair_lock_unlock(&lock);
    if (status == BF_OK) bf_ax_invalidate_cache();
    return status;
}

extern void bf_ui_note_input_abort(void);

void bf_input_abort_all(void) {
    @autoreleasepool { @try {
        bf_ui_note_input_abort();
        os_unfair_lock_lock(&lock);
        ++g_epoch;
        g_drive_active = 0;
        if (waiting) dispatch_semaphore_signal(waiting);
        for (unsigned key = 0; key < 256; key++) {
            if (held[key]) postLocked(CGEventCreateKeyboardEvent(NULL, key, false), g_epoch);
        }
        if (buttons[0]) postLocked(CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, lastPoint, kCGMouseButtonLeft), g_epoch);
        if (buttons[1]) postLocked(CGEventCreateMouseEvent(NULL, kCGEventRightMouseUp, lastPoint, kCGMouseButtonRight), g_epoch);
        os_unfair_lock_unlock(&lock);
    } @catch (NSException *ex) { return; } }
}

static CGEventRef handleEvent(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    @autoreleasepool {
        if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
            os_unfair_lock_lock(&lock);
            if (tap) CGEventTapEnable(tap, true);
            os_unfair_lock_unlock(&lock);
            return event;
        }
        if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) == BF_SYNTHETIC_TAG ||
            CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID) != 0) return event;
        BOOL abort = NO, consume = NO;
        uint64_t now = bf_now_ms();
        if (type == kCGEventKeyDown) atomic_store(&g_last_human_key_ms, now);
        os_unfair_lock_lock(&lock);
        if (type == kCGEventMouseMoved || type == kCGEventLeftMouseDragged || type == kCGEventRightMouseDragged) {
            double dx = CGEventGetIntegerValueField(event, kCGMouseEventDeltaX);
            double dy = CGEventGetIntegerValueField(event, kCGMouseEventDeltaY);
            /* Only treat mouse movement as human takeover while BloodFall is actively driving the pointer. */
            abort = g_drive_active && lastInjectedMs && (now - lastInjectedMs < 1500) && hypot(dx, dy) > 85;
        } else {
            CGKeyCode key = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
            BOOL repeat = CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat);
            if (key < 256 && swallow[key]) {
                consume = YES;
                if (type == kCGEventKeyUp) swallow[key] = NO;
            } else if (type == kCGEventKeyDown && !repeat) {
                if (key == 53) {
                    abort = lastEscape && now - lastEscape <= 600;
                    lastEscape = abort ? 0 : now;
                }
                CGEventFlags disallowed = kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate;
                BOOL accept = (key == 48) && (CGEventGetFlags(event) & disallowed) == 0;
                if (waiting && !decided && (key == 53 || accept)) {
                    consume = swallow[key] = YES;
                    if ((key == 53 || now - armed >= 500) && now - armed < duration) {
                        approved = accept;
                        decided = now;
                        dispatch_semaphore_signal(waiting);
                    }
                }
            }
        }
        os_unfair_lock_unlock(&lock);
        if (abort) bf_input_abort_all();
        return consume ? NULL : event;
    }
}

@interface BFTap : NSObject
@end
@implementation BFTap
@end

int32_t bf_input_tap_operational(void) {
    @autoreleasepool { @try {
        os_unfair_lock_lock(&lock);
        BOOL enabled = tap && CGEventTapIsEnabled(tap);
        os_unfair_lock_unlock(&lock);
        return enabled;
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_input_start_tap(void) {
    @autoreleasepool { @try {
        @synchronized (BFTap.class) {
            if (bf_input_tap_operational() == 1) return BF_OK;
            dispatch_semaphore_t ready = dispatch_semaphore_create(0);
            NSThread *thread = [[NSThread alloc] initWithBlock:^{
                @autoreleasepool {
                    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) |
                        CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventLeftMouseDragged) |
                        CGEventMaskBit(kCGEventRightMouseDragged);
                    CFMachPortRef port = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap,
                        kCGEventTapOptionDefault, mask, handleEvent, NULL);
                    CFRunLoopSourceRef source = port ? CFMachPortCreateRunLoopSource(NULL, port, 0) : NULL;
                    if (!source) {
                        if (port) CFRelease(port);
                        dispatch_semaphore_signal(ready);
                        return;
                    }
                    CFRunLoopRef loop = CFRunLoopGetCurrent();
                    CFRunLoopAddSource(loop, source, kCFRunLoopCommonModes);
                    CGEventTapEnable(port, true);
                    os_unfair_lock_lock(&lock);
                    BOOL start = !NSThread.currentThread.cancelled && !tap;
                    if (start) { tap = port; tapLoop = loop; }
                    os_unfair_lock_unlock(&lock);
                    dispatch_semaphore_signal(ready);
                    if (start) CFRunLoopRun();
                    os_unfair_lock_lock(&lock);
                    if (tap == port) { tap = NULL; tapLoop = NULL; }
                    os_unfair_lock_unlock(&lock);
                    CFMachPortInvalidate(port);
                    CFRelease(source);
                    CFRelease(port);
                }
            }];
            thread.name = @"com.bloodfall.input.tap";
            thread.qualityOfService = NSQualityOfServiceUserInteractive;
            [thread start];
            if (dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC))) {
                [thread cancel];
                bf_input_stop_tap();
                return BF_TAP_UNAVAILABLE;
            }
            return bf_input_tap_operational() == 1 ? BF_OK : BF_TAP_UNAVAILABLE;
        }
    } @catch (NSException *ex) { return BF_ERR; } }
}

void bf_input_stop_tap(void) {
    @autoreleasepool { @try {
        @synchronized (BFTap.class) {
            bf_input_abort_all();
            os_unfair_lock_lock(&lock);
            if (tap) CGEventTapEnable(tap, false);
            if (tapLoop) CFRunLoopStop(tapLoop);
            tap = NULL;
            tapLoop = NULL;
            lastEscape = 0;
            memset(swallow, 0, sizeof(swallow));
            os_unfair_lock_unlock(&lock);
        }
    } @catch (NSException *ex) { return; } }
}

static BOOL getCursorPos(CGPoint *out) {
    CGEventRef probe = CGEventCreate(NULL);
    if (!probe) return NO;
    *out = CGEventGetLocation(probe);
    CFRelease(probe);
    return YES;
}

static void restoreCursorPos(CGPoint saved, BOOL hasSaved) {
    if (!hasSaved) return;
    CGWarpMouseCursorPosition(saved);
    CGAssociateMouseAndMouseCursorPosition(true);
}

int32_t bf_input_move(double x, double y, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
        bf_ui_cursor(x, y);
        return BF_OK;
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_input_click(double x, double y, int32_t button, int32_t count, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        if (button < 0 || button > 1 || count < 1 || count > 3) return BF_ERR;
        CGPoint saved = CGPointZero;
        BOOL hasSaved = getCursorPos(&saved);
        bf_ui_cursor(x, y);
        CGEventType types[] = {kCGEventLeftMouseDown, kCGEventLeftMouseUp, kCGEventRightMouseDown, kCGEventRightMouseUp};
        for (int i = 1; i <= count; i++) {
            for (int up = 0; up <= 1; up++) {
                CGEventRef ev = CGEventCreateMouseEvent(NULL, types[2 * button + up], CGPointMake(x, y), button);
                if (!ev) { restoreCursorPos(saved, hasSaved); bf_input_abort_all(); return BF_ERR; }
                CGEventSetIntegerValueField(ev, kCGMouseEventClickState, i);
                int32_t status = post(ev, expected_epoch);
                if (status != BF_OK) { restoreCursorPos(saved, hasSaved); return status; }
            }
        }
        restoreCursorPos(saved, hasSaved);
        bf_ui_ripple(x, y, button);
        return BF_OK;
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_input_drag(double x1, double y1, double x2, double y2, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        CGPoint saved = CGPointZero;
        BOOL hasSaved = getCursorPos(&saved);
        for (int i = 0; i <= 13; i++) {
            CGEventType type = kCGEventLeftMouseDragged;
            if (!i) type = kCGEventLeftMouseDown;
            if (i == 13) type = kCGEventLeftMouseUp;
            double t = MIN(i, 12) / 12.0;
            CGPoint point = CGPointMake(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t);
            bf_ui_cursor(point.x, point.y);
            int32_t status = post(CGEventCreateMouseEvent(NULL, type, point, kCGMouseButtonLeft), expected_epoch);
            if (status == BF_ERR) bf_input_abort_all();
            if (status != BF_OK) { restoreCursorPos(saved, hasSaved); return status; }
            if (i < 13) bf_sleep_ms(12);
        }
        restoreCursorPos(saved, hasSaved);
        bf_ui_ripple(x2, y2, 0);
        return BF_OK;
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_input_scroll(int32_t dx, int32_t dy, double x, double y, int32_t has_point, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        CGEventRef ev = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 2, dy, dx);
        if (!ev) return BF_ERR;
        if (has_point) CGEventSetLocation(ev, CGPointMake(x, y));
        return post(ev, expected_epoch);
    } @catch (NSException *ex) { return BF_ERR; } }
}

static int32_t keystroke(CGKeyCode key, CGEventFlags flags, const UniChar *chars, size_t count, uint64_t holdMs, uint64_t epoch) {
    if (bf_input_epoch() != epoch) return BF_EPOCH_STALE;
    if (IsSecureEventInputEnabled()) return BF_SECURE_INPUT;
    CGEventRef downEv = CGEventCreateKeyboardEvent(NULL, key, true);
    if (!downEv) { bf_input_abort_all(); return BF_ERR; }
    CGEventSetFlags(downEv, flags);
    if (count) CGEventKeyboardSetUnicodeString(downEv, count, chars);
    int32_t status = post(downEv, epoch);
    if (status != BF_OK) return status;
    if (holdMs > 0) {
        uint64_t capped = holdMs > 5000 ? 5000 : holdMs;
        uint64_t deadline = bf_now_ms() + capped;
        while (bf_now_ms() < deadline) {
            if (bf_input_epoch() != epoch) {
                bf_input_abort_all();
                return BF_EPOCH_STALE;
            }
            uint64_t rem = deadline - bf_now_ms();
            bf_sleep_ms(rem > 20 ? 20 : rem);
        }
    }
    CGEventRef upEv = CGEventCreateKeyboardEvent(NULL, key, false);
    if (!upEv) { bf_input_abort_all(); return BF_ERR; }
    CGEventSetFlags(upEv, flags);
    if (count) CGEventKeyboardSetUnicodeString(upEv, count, chars);
    return post(upEv, epoch);
}

int32_t bf_input_type(const uint8_t *text, size_t len, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        NSString *string = utf8(text, len);
        if (!string) return BF_ERR;
        if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
        for (NSUInteger i = 0; i < string.length;) {
            if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
            UniChar chars[16];
            NSUInteger count = MIN(16, string.length - i);
            [string getCharacters:chars range:NSMakeRange(i, count)];
            if (CFStringIsSurrogateHighCharacter(chars[count - 1])) count--;
            if (!count) return BF_ERR;
            int32_t status = keystroke(0, 0, chars, count, 0, expected_epoch);
            if (status != BF_OK) return status;
            i += count;
        }
        bf_ui_key_badge((const uint8_t *)"typing", sizeof("typing") - 1, 0, 0);
        return BF_OK;
    } @catch (NSException *ex) { return BF_ERR; } }
}

static NSString *normalizeKeyToken(NSString *raw) {
    NSString *s = [raw.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    s = [s stringByReplacingOccurrencesOfString:@"_" withString:@""];
    s = [s stringByReplacingOccurrencesOfString:@"-" withString:@""];
    s = [s stringByReplacingOccurrencesOfString:@" " withString:@""];
    return s;
}

static int32_t combo(NSString *spec, uint64_t holdMs, uint64_t epoch) {
    if (!spec.length) return BF_ERR;
    NSString *trimmed = [spec stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return BF_ERR;
    NSArray<NSString *> *parts = [trimmed componentsSeparatedByString:@"+"];
    if (!parts.count) return BF_ERR;
    NSDictionary *modifiers = @{
        @"cmd": @(kCGEventFlagMaskCommand), @"command": @(kCGEventFlagMaskCommand),
        @"meta": @(kCGEventFlagMaskCommand), @"super": @(kCGEventFlagMaskCommand),
        @"ctrl": @(kCGEventFlagMaskControl), @"control": @(kCGEventFlagMaskControl),
        @"alt": @(kCGEventFlagMaskAlternate), @"opt": @(kCGEventFlagMaskAlternate),
        @"option": @(kCGEventFlagMaskAlternate),
        @"shift": @(kCGEventFlagMaskShift), @"fn": @(kCGEventFlagMaskSecondaryFn)
    };
    CGEventFlags flags = 0;
    for (NSUInteger i = 0; i + 1 < parts.count; i++) {
        NSNumber *modifier = modifiers[normalizeKeyToken(parts[i])];
        if (!modifier) return BF_ERR;
        flags |= modifier.unsignedLongLongValue;
    }
    NSDictionary *codes = @{
        @"a":@0,@"s":@1,@"d":@2,@"f":@3,@"h":@4,@"g":@5,@"z":@6,@"x":@7,@"c":@8,@"v":@9,
        @"b":@11,@"q":@12,@"w":@13,@"e":@14,@"r":@15,@"y":@16,@"t":@17,@"1":@18,@"2":@19,@"3":@20,@"4":@21,
        @"6":@22,@"5":@23,@"=":@24,@"equal":@24,@"equals":@24,@"plus":@24,
        @"9":@25,@"7":@26,@"-":@27,@"minus":@27,@"8":@28,@"0":@29,@"]":@30,@"o":@31,@"u":@32,
        @"[":@33,@"i":@34,@"p":@35,@"return":@36,@"enter":@36,@"ret":@36,@"cr":@36,
        @"l":@37,@"j":@38,@"'":@39,@"k":@40,@";":@41,@"\\":@42,@",":@43,@"comma":@43,
        @"/":@44,@"slash":@44,@"n":@45,@"m":@46,@".":@47,@"period":@47,@"dot":@47,
        @"tab":@48,@"space":@49,@"spacebar":@49,@"`":@50,@"grave":@50,
        @"delete":@51,@"backspace":@51,@"bksp":@51,@"bs":@51,
        @"esc":@53,@"escape":@53,@"capslock":@57,
        @"home":@115,@"pageup":@116,@"pgup":@116,@"forwarddelete":@117,@"del":@117,@"end":@119,
        @"pagedown":@121,@"pgdn":@121,@"pgdown":@121,
        @"left":@123,@"arrowleft":@123,@"leftarrow":@123,@"kp4":@123,
        @"right":@124,@"arrowright":@124,@"rightarrow":@124,@"kp6":@124,
        @"down":@125,@"arrowdown":@125,@"downarrow":@125,@"kp2":@125,
        @"up":@126,@"arrowup":@126,@"uparrow":@126,@"kp8":@126,
        @"f1":@122,@"f2":@120,@"f3":@99,@"f4":@118,@"f5":@96,@"f6":@97,
        @"f7":@98,@"f8":@100,@"f9":@101,@"f10":@109,@"f11":@103,@"f12":@111
    };
    NSString *keyToken = normalizeKeyToken(parts.lastObject);
    NSNumber *key = codes[keyToken];
    if (!key) return BF_ERR;
    CGKeyCode code = key.unsignedShortValue;
    int32_t status = keystroke(code, flags, NULL, 0, holdMs, epoch);
    if (status != BF_OK) return status;

    NSDictionary *symbols = @{
        @123:@"←", @124:@"→", @125:@"↓", @126:@"↑", @36:@"⏎", @48:@"⇥", @49:@"␣", @51:@"⌫",
        @53:@"⎋", @57:@"⇪", @115:@"↖", @116:@"⇞", @117:@"⌦", @119:@"↘", @121:@"⇟",
        @24:@"=", @27:@"-", @43:@",", @44:@"/", @47:@".", @50:@"`"
    };
    NSMutableString *label = [NSMutableString string];
    if (flags & kCGEventFlagMaskSecondaryFn) [label appendString:@"fn "];
    if (flags & kCGEventFlagMaskControl) [label appendString:@"⌃"];
    if (flags & kCGEventFlagMaskAlternate) [label appendString:@"⌥"];
    if (flags & kCGEventFlagMaskShift) [label appendString:@"⇧"];
    if (flags & kCGEventFlagMaskCommand) [label appendString:@"⌘"];
    [label appendString:symbols[key] ?: keyToken.uppercaseString];
    double dx = (code == kVK_RightArrow) - (code == kVK_LeftArrow);
    double dy = (code == kVK_DownArrow) - (code == kVK_UpArrow);
    bf_ui_key_badge((const uint8_t *)label.UTF8String, [label lengthOfBytesUsingEncoding:NSUTF8StringEncoding], dx, dy);
    return BF_OK;
}

int32_t bf_input_key(const uint8_t *spec, size_t len, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        return combo(utf8(spec, len), 0, expected_epoch);
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_input_hold_key(const uint8_t *spec, size_t len, uint64_t duration_ms, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        uint64_t clamped = duration_ms < 50 ? 50 : (duration_ms > 5000 ? 5000 : duration_ms);
        return combo(utf8(spec, len), clamped, expected_epoch);
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_input_hotkey(const uint8_t *name, size_t len, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        NSString *key = utf8(name, len).lowercaseString;
        if (!key) return BF_ERR;
        NSDictionary *shortcuts = @{@"copy":@"cmd+c", @"cut":@"cmd+x", @"paste":@"cmd+v", @"save":@"cmd+s",
            @"undo":@"cmd+z", @"redo":@"cmd+shift+z", @"select all":@"cmd+a", @"find":@"cmd+f", @"new tab":@"cmd+t",
            @"close tab":@"cmd+w", @"refresh":@"cmd+r", @"reload":@"cmd+r", @"zoom in":@"cmd+=", @"zoom out":@"cmd+-",
            @"spotlight":@"cmd+space", @"screenshot":@"cmd+shift+3", @"app switcher":@"cmd+tab"};
        return combo(shortcuts[key] ?: key, 0, expected_epoch);
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_input_open_app(const uint8_t *name, size_t len, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
        NSString *app = [utf8(name, len) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!app.length) return BF_ERR;
        NSString *lower = app.lowercaseString;
        if ([lower hasPrefix:@"https://"] || [lower hasPrefix:@"http://"]) {
            return bf_input_open_url(name, len, expected_epoch);
        }
        NSDictionary *aliases = @{
            @"chrome": @"Google Chrome",
            @"google chrome": @"Google Chrome",
            @"vscode": @"Visual Studio Code",
            @"code": @"Visual Studio Code",
            @"iterm": @"iTerm",
            @"iterm2": @"iTerm",
            @"finder": @"Finder",
            @"safari": @"Safari",
            @"firefox": @"Firefox",
            @"arc": @"Arc",
            @"brave": @"Brave Browser",
            @"slack": @"Slack",
            @"terminal": @"Terminal",
            @"ghostty": @"Ghostty",
            @"notes": @"Notes",
            @"messages": @"Messages",
            @"music": @"Music",
            @"spotify": @"Spotify"
        };
        NSString *resolved = aliases[lower] ?: app;
        NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
        NSString *resolvedLower = resolved.lowercaseString;
        for (NSRunningApplication *running in workspace.runningApplications) {
            if (running.activationPolicy != NSApplicationActivationPolicyRegular) continue;
            NSString *loc = running.localizedName.lowercaseString ?: @"";
            NSString *bid = running.bundleIdentifier.lowercaseString ?: @"";
            if ([loc isEqualToString:resolvedLower] || [loc isEqualToString:lower] || [bid isEqualToString:resolvedLower]) {
                if ([running activateWithOptions:0]) return BF_OK;
            }
        }
        NSURL *url = [workspace URLForApplicationWithBundleIdentifier:resolved];
        if (!url) {
            NSString *file = [resolved.pathExtension.lowercaseString isEqual:@"app"] ? resolved : [resolved stringByAppendingPathExtension:@"app"];
            NSArray<NSString *> *bases = @[@"/Applications", @"/System/Applications", @"/System/Applications/Utilities",
                                           @"/System/Library/CoreServices", [@"~/Applications" stringByExpandingTildeInPath]];
            for (NSString *base in bases) {
                NSString *path = file.isAbsolutePath ? file : [base stringByAppendingPathComponent:file];
                if ([NSFileManager.defaultManager fileExistsAtPath:path]) { url = [NSURL fileURLWithPath:path]; break; }
            }
            if (!url && !file.isAbsolutePath) {
                NSString *targetLower = file.lowercaseString;
                for (NSString *base in bases) {
                    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:base error:nil];
                    for (NSString *entry in entries) {
                        if ([entry.lowercaseString isEqualToString:targetLower]) {
                            url = [NSURL fileURLWithPath:[base stringByAppendingPathComponent:entry]];
                            break;
                        }
                    }
                    if (url) break;
                }
            }
        }
        if (!url) return BF_ERR;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block BOOL opened = NO;
        if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
        [workspace openApplicationAtURL:url configuration:NSWorkspaceOpenConfiguration.configuration
            completionHandler:^(NSRunningApplication *application, NSError *error) {
                opened = application && !error;
                if (opened) bf_ax_invalidate_cache();
                dispatch_semaphore_signal(done);
            }];
        uint64_t start = bf_now_ms();
        while (bf_now_ms() - start < 3000) {
            if (!dispatch_semaphore_wait(done, DISPATCH_TIME_NOW)) return opened ? BF_OK : BF_ERR;
            if (NSThread.isMainThread && NSApp) bf_ui_pump();
            usleep(12000);
        }
        return BF_ERR;
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_input_open_url(const uint8_t *url, size_t len, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        NSString *raw = [utf8(url, len) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!raw.length) return BF_ERR;
        if (![raw containsString:@"://"]) raw = [@"https://" stringByAppendingString:raw];
        NSURL *target = [NSURL URLWithString:raw];
        if (!target.scheme.length) return BF_ERR;
        NSString *scheme = target.scheme.lowercaseString;
        if (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"]) return BF_ERR;
        if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
        if (![NSWorkspace.sharedWorkspace openURL:target]) return BF_ERR;
        bf_ax_invalidate_cache();
        return BF_OK;
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_confirm_wait(uint64_t nonce, uint64_t expected_epoch, uint64_t timeout_ms,
                        const uint8_t *title, size_t title_len, const uint8_t *reason, size_t reason_len,
                        double x, double y, int32_t has_point, uint64_t *decided_ms_out) {
    @autoreleasepool { @try {
        if (!decided_ms_out) return BF_ERR;
        *decided_ms_out = 0;
        if (bf_input_epoch() != expected_epoch || !timeout_ms) return 0;
        if (bf_input_tap_operational() != 1) return BF_TAP_UNAVAILABLE;
        NSString *action = utf8(title, title_len), *detail = utf8(reason, reason_len);
        if (!action || !detail) return BF_ERR;
        NSDictionary *prompt = @{@"nonce":@(nonce), @"title":action, @"reason":detail,
                                 @"x":@(x), @"y":@(y), @"point":@(has_point)};
        dispatch_semaphore_t signal = dispatch_semaphore_create(0);
        os_unfair_lock_lock(&lock);
        if (waiting || g_epoch != expected_epoch) { os_unfair_lock_unlock(&lock); return 0; }
        waiting = signal;
        approved = NO;
        decided = 0;
        armed = bf_now_ms();
        duration = timeout_ms;
        os_unfair_lock_unlock(&lock);
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        @try {
            [center postNotificationName:@"BFConfirmation" object:prompt];
            dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, MIN(timeout_ms, INT64_MAX / NSEC_PER_MSEC) * NSEC_PER_MSEC);
            if (NSThread.isMainThread && NSApp) {
                while (bf_now_ms() - armed < timeout_ms && dispatch_semaphore_wait(signal, DISPATCH_TIME_NOW)) {
                    bf_ui_pump();
                    usleep(12000);
                }
            } else dispatch_semaphore_wait(signal, deadline);
            os_unfair_lock_lock(&lock);
            BOOL result = approved && g_epoch == expected_epoch;
            *decided_ms_out = decided;
            os_unfair_lock_unlock(&lock);
            return result;
        } @finally {
            os_unfair_lock_lock(&lock);
            waiting = nil;
            os_unfair_lock_unlock(&lock);
            [center postNotificationName:@"BFConfirmation" object:nil];
        }
    } @catch (NSException *ex) { return BF_ERR; } }
}
