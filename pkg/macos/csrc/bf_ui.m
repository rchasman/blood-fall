#import "bf.h"
#import <AppKit/AppKit.h>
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
@end
@implementation BFPanel
- (BOOL)canBecomeKeyWindow { return YES; }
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
    NSColor *cyan = [NSColor colorWithSRGBRed:0.08 green:0.91 blue:1 alpha:1];
    NSShadow *glow = [NSShadow new];
    glow.shadowColor = cyan;
    glow.shadowBlurRadius = 8;
    glow.shadowOffset = NSZeroSize;
    [glow set];
    NSGraphicsContext.currentContext.shouldAntialias = YES;
    [cyan setStroke];
    if (_hasCursor) {
        [ring(_cursor, 10 + 2 * pulse) stroke];
        [cyan setFill];
        [ring(_cursor, 3) fill];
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
        double progress = (bf_now_ms() - [ripple[@"time"] unsignedLongLongValue]) / 500.0;
        if (progress >= 1) { [_ripples removeObjectIdenticalTo:ripple]; continue; }
        NSColor *color = [ripple[@"secondary"] boolValue] ? NSColor.systemOrangeColor : cyan;
        [[color colorWithAlphaComponent:1 - progress] setStroke];
        [ring([ripple[@"point"] pointValue], 6 + progress * 40) stroke];
    }
    if (_confirmation) {
        NSPoint p = NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
        if ([_confirmation[@"point"] boolValue]) p = [self pointX:[_confirmation[@"x"] doubleValue] y:[_confirmation[@"y"] doubleValue]];
        [NSColor.systemOrangeColor setStroke];
        [ring(p, 34 + pulse * 4) stroke];
        caption(@"Ctrl + Option + Return to approve  /  Esc to reject", NSMakePoint(p.x + 15, p.y + 42));
    }
}
@end

@interface BFUI : NSObject
@property NSStatusItem *item;
@property BFPanel *panel;
@property NSWindow *window;
@property BFOverlay *overlay;
@property NSTextField *field, *status, *telemetry;
@property NSSegmentedControl *mode;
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
@end
static BFUI *ui;

static OSStatus hotKey(EventHandlerCallRef handler, EventRef event, void *context) {
    EventHotKeyID key = {0};
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key) != noErr ||
        key.signature != 'BFal' || key.id != 1) return eventNotHandledErr;
    bf_ui_show_hud();
    return noErr;
}

@implementation BFUI
- (void)show {
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_field];
}
- (void)stopAudio {
    if (_engine) {
        [_engine stop];
        [_engine.inputNode removeTapOnBus:0];
        _engine = nil;
    }
    [_request endAudio];
    _mic.title = @"Mic";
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
}
- (void)quit {
    [self stop];
    quitting = true;
    [_panel orderOut:nil];
    [_window orderOut:nil];
}
- (void)submit {
    NSString *text = [_field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) return;
    [_prompts addObject:@{@"data":[text dataUsingEncoding:NSUTF8StringEncoding], @"mode":@(_mode.selectedSegment)}];
    _field.stringValue = @"";
    _status.stringValue = @"Submitted";
    [_panel resignKeyWindow];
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
    _status.stringValue = @"Listening";
    _mic.title = @"Done";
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
    _item.button.title = @"⚡";
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"Show BloodFall" action:@selector(show) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Stop" action:@selector(stop) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Quit BloodFall" action:@selector(quit) keyEquivalent:@"q"].target = self;
    _item.menu = menu;
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    NSRect frame = NSMakeRect(NSMidX(screen) - 350, NSMaxY(screen) - 112, 700, 96);
    _panel = [[BFPanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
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
    glass.layer.cornerRadius = 16;
    glass.layer.masksToBounds = YES;
    _panel.contentView = glass;
    _field = [NSTextField textFieldWithString:@""];
    _field.placeholderString = @"Enter a command";
    _field.frame = NSMakeRect(16, 52, 318, 28);
    _field.font = [NSFont systemFontOfSize:16];
    _field.target = self;
    _field.action = @selector(submit);
    _mode = [NSSegmentedControl segmentedControlWithLabels:@[@"Drive", @"BG", @"Guide", @"Dry"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:NULL];
    _mode.selectedSegment = 0;
    _mode.frame = NSMakeRect(340, 49, 204, 32);
    _mic = [NSButton buttonWithTitle:@"Mic" target:self action:@selector(listen)];
    _mic.frame = NSMakeRect(548, 48, 66, 34);
    NSButton *stop = [NSButton buttonWithTitle:@"Stop" target:self action:@selector(stop)];
    stop.contentTintColor = NSColor.systemRedColor;
    stop.frame = NSMakeRect(616, 48, 68, 34);
    _status = [NSTextField labelWithString:@"Ready"];
    _status.frame = NSMakeRect(16, 14, 454, 22);
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    _telemetry = [NSTextField labelWithString:@""];
    _telemetry.frame = NSMakeRect(474, 14, 208, 22);
    _telemetry.alignment = NSTextAlignmentRight;
    _telemetry.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    _telemetry.textColor = NSColor.systemTealColor;
    for (NSView *view in @[_field, _mode, _mic, stop, _status, _telemetry]) [glass addSubview:view];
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
    EventHotKeyRef reference;
    EventHotKeyID key = {'BFal', 1};
    if (InstallApplicationEventHandler(hotKey, 1, &type, NULL, NULL) != noErr ||
        RegisterEventHotKey(kVK_Space, optionKey, key, GetApplicationEventTarget(), 0, &reference) != noErr)
        _status.stringValue = @"Option + Space unavailable. Open the HUD from the menu bar.";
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
        if (message) onMain(^{ ui.status.stringValue = message; });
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
