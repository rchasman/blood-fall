#import "bf.h"
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <os/lock.h>
#include <stdatomic.h>
#include <unistd.h>

#if !__has_feature(objc_arc)
#error "bf_capture.m requires ARC"
#endif

@interface BFFrame : NSObject
@property NSData *jpeg;
@property NSData *tiles;
@property bf_frame_meta meta;
@end
@implementation BFFrame
@end

@interface BFCapture : NSObject <SCStreamOutput, SCStreamDelegate>
@property SCStream *stream;
@property SCContentFilter *filter;
@property SCStreamConfiguration *config;
@property CGDirectDisplayID display;
@property uint32_t maxWidth;
@property double quality;
@property NSSet<NSNumber *> *excluded;
@end

static BFCapture *active;
static BFFrame *latest;
static os_unfair_lock frameLock = OS_UNFAIR_LOCK_INIT;
static _Atomic uint64_t frameCounter;

static CGDirectDisplayID targetDisplay(void) {
    CGEventRef event = CGEventCreate(NULL);
    if (!event) return CGMainDisplayID();
    CGPoint point = CGEventGetLocation(event);
    CFRelease(event);
    CGDirectDisplayID display = 0;
    uint32_t count = 0;
    CGGetDisplaysWithPoint(point, 1, &display, &count);
    return count ? display : CGMainDisplayID();
}

static BOOL exclusionsCurrent(BFCapture *capture) {
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyRegular &&
            bf_is_password_manager_bundle(app.bundleIdentifier.UTF8String) &&
            ![capture.excluded containsObject:@(app.processIdentifier)]) return NO;
    }
    return YES;
}

static BFCapture *prepare(CGDirectDisplayID displayID, uint32_t maxWidth, double quality, dispatch_time_t deadline) {
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    __block SCShareableContent *content;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
        completionHandler:^(SCShareableContent *result, NSError *error) {
            content = result;
            dispatch_semaphore_signal(ready);
        }];
    if (dispatch_semaphore_wait(ready, deadline)) return nil;
    SCDisplay *target = nil;
    for (SCDisplay *display in content.displays) {
        if (display.displayID == displayID) target = display;
    }
    if (!target || !target.width || !target.height) return nil;
    NSMutableArray *excluded = [NSMutableArray array];
    NSMutableSet *pids = [NSMutableSet set];
    for (SCRunningApplication *app in content.applications) {
        if (app.processID == getpid() || bf_is_password_manager_bundle(app.bundleIdentifier.UTF8String)) {
            [excluded addObject:app];
            [pids addObject:@(app.processID)];
        }
    }
    BFCapture *capture = [BFCapture new];
    capture.display = displayID;
    capture.excluded = pids;
    capture.filter = [[SCContentFilter alloc] initWithDisplay:target excludingApplications:excluded exceptingWindows:@[]];
    capture.quality = quality;
    capture.maxWidth = maxWidth;
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    size_t nativeWidth = lround(target.width * capture.filter.pointPixelScale);
    config.width = maxWidth ? MIN(nativeWidth, maxWidth) : nativeWidth;
    config.height = MAX(1L, lround((double)config.width * target.height / target.width));
    config.pixelFormat = kCVPixelFormatType_32BGRA;
    config.showsCursor = NO;
    config.queueDepth = 3;
    config.minimumFrameInterval = CMTimeMake(1, 12);
    capture.config = config;
    return capture;
}

static NSData *tileMeans(CGImageRef image) {
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, gray, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!context) return nil;
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
    const uint8_t *data = CGBitmapContextGetData(context);
    size_t stride = CGBitmapContextGetBytesPerRow(context);
    uint8_t tiles[144];
    for (size_t row = 0; row < 9; row++) {
        size_t top = row * height / 9, bottom = MAX(top + 1, (row + 1) * height / 9);
        for (size_t col = 0; col < 16; col++) {
            size_t left = col * width / 16, right = MAX(left + 1, (col + 1) * width / 16);
            uint64_t sum = 0;
            for (size_t y = top; y < bottom; y++) {
                const uint8_t *line = data + y * stride;
                for (size_t x = left; x < right; x++) sum += line[x];
            }
            tiles[row * 16 + col] = sum / ((right - left) * (bottom - top));
        }
    }
    CGContextRelease(context);
    return [NSData dataWithBytes:tiles length:sizeof(tiles)];
}

static BFFrame *encode(BFCapture *capture, CGImageRef image, uint32_t dirty, uint64_t start) {
    if (!image) return nil;
    NSMutableData *jpeg = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpeg,
        (__bridge CFStringRef)UTTypeJPEG.identifier, 1, NULL);
    if (!destination) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @(capture.quality)};
    CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)options);
    BOOL ok = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    if (!ok) return nil;
    BFFrame *frame = [BFFrame new];
    frame.jpeg = jpeg;
    frame.tiles = tileMeans(image);
    if (!frame.tiles) return nil;
    CGRect bounds = CGDisplayBounds(capture.display);
    if (!bounds.size.width) return nil;
    frame.meta = (bf_frame_meta){
        .display_id = capture.display, .image_width = (uint32_t)CGImageGetWidth(image),
        .image_height = (uint32_t)CGImageGetHeight(image), .dirty_count = dirty,
        .bounds_x = bounds.origin.x, .bounds_y = bounds.origin.y,
        .bounds_w = bounds.size.width, .bounds_h = bounds.size.height,
        .scale = CGImageGetWidth(image) / bounds.size.width,
        .primary_height = CGDisplayBounds(CGMainDisplayID()).size.height,
        .capture_ms = bf_now_ms() - start, .frame_id = atomic_fetch_add(&frameCounter, 1) + 1, .captured_ms = start
    };
    return frame;
}

@implementation BFCapture
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    os_unfair_lock_lock(&frameLock);
    if (active == self) { latest = nil; active = nil; }
    os_unfair_lock_unlock(&frameLock);
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    @autoreleasepool {
        if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sample)) return;
        NSArray *attachments = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, false);
        NSDictionary *info = attachments.firstObject;
        NSNumber *status = info[SCStreamFrameInfoStatus];
        if (!status || status.integerValue != SCFrameStatusComplete) return;
        uint64_t start = bf_now_ms();
        CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sample);
        if (!buffer || CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly)) return;
        BFFrame *frame;
        @try {
            CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
            CGContextRef context = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetWidth(buffer),
                CVPixelBufferGetHeight(buffer), 8, CVPixelBufferGetBytesPerRow(buffer), rgb,
                kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
            CGColorSpaceRelease(rgb);
            if (!context) return;
            CGImageRef image = CGBitmapContextCreateImage(context);
            CGContextRelease(context);
            if (!image) return;
            @try { frame = encode(self, image, (uint32_t)[info[SCStreamFrameInfoDirtyRects] count], start); }
            @finally { CGImageRelease(image); }
        } @finally { CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly); }
        if (!frame) return;
        os_unfair_lock_lock(&frameLock);
        if (active == self) latest = frame;
        os_unfair_lock_unlock(&frameLock);
    }
}
@end

static void stopStream(void) {
    os_unfair_lock_lock(&frameLock);
    BFCapture *previous = active;
    active = nil;
    latest = nil;
    os_unfair_lock_unlock(&frameLock);
    [previous.stream stopCaptureWithCompletionHandler:nil];
}

int32_t bf_capture_start_stream(uint32_t max_width, double jpeg_quality) {
    @autoreleasepool { @try {
        @synchronized (BFCapture.class) {
            stopStream();
            dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC);
            BFCapture *capture = prepare(targetDisplay(), max_width, jpeg_quality, deadline);
            if (!capture) return BF_ERR;
            dispatch_queue_t queue = dispatch_queue_create("com.bloodfall.capture.serial", DISPATCH_QUEUE_SERIAL);
            capture.stream = [[SCStream alloc] initWithFilter:capture.filter configuration:capture.config delegate:capture];
            if (![capture.stream addStreamOutput:capture type:SCStreamOutputTypeScreen sampleHandlerQueue:queue error:nil]) return BF_ERR;
            dispatch_semaphore_t ready = dispatch_semaphore_create(0);
            __block BOOL success = NO;
            os_unfair_lock_lock(&frameLock);
            active = capture;
            os_unfair_lock_unlock(&frameLock);
            [capture.stream startCaptureWithCompletionHandler:^(NSError *error) {
                success = !error;
                dispatch_semaphore_signal(ready);
            }];
            if (dispatch_semaphore_wait(ready, deadline) || !success) { stopStream(); return BF_ERR; }
            return BF_OK;
        }
    } @catch (NSException *ex) { return BF_ERR; } }
}

void bf_capture_stop_stream(void) {
    @autoreleasepool { @try {
        @synchronized (BFCapture.class) { stopStream(); }
    } @catch (NSException *ex) { return; } }
}

int64_t bf_capture_frame(uint32_t max_width, double jpeg_quality, bf_frame_meta *meta,
                         uint8_t *jpeg_out, size_t jpeg_cap, uint8_t *tiles_out, size_t tiles_cap) {
    @autoreleasepool { @try {
        if (!meta) return BF_ERR;
        if (tiles_cap < 144) return BF_TOO_SMALL;
        if (!tiles_out) return BF_ERR;
        uint64_t start = bf_now_ms();
        CGDirectDisplayID display = targetDisplay();
        os_unfair_lock_lock(&frameLock);
        BFCapture *capture = active;
        BFFrame *frame = latest;
        os_unfair_lock_unlock(&frameLock);
        if (!frame || frame.meta.display_id != display || bf_now_ms() - frame.meta.captured_ms >= 250 ||
            capture.maxWidth != max_width || capture.quality != jpeg_quality || !exclusionsCurrent(capture)) {
            dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC);
            capture = prepare(display, max_width, jpeg_quality, deadline);
            if (!capture) return BF_ERR;
            dispatch_semaphore_t ready = dispatch_semaphore_create(0);
            __block BFFrame *shot;
            [SCScreenshotManager captureImageWithFilter:capture.filter configuration:capture.config
                completionHandler:^(CGImageRef image, NSError *error) {
                    @autoreleasepool { @try { if (!error) shot = encode(capture, image, 0, start); }
                        @finally { dispatch_semaphore_signal(ready); } }
                }];
            if (dispatch_semaphore_wait(ready, deadline) || !shot) return BF_ERR;
            frame = shot;
        }
        if (frame.jpeg.length > jpeg_cap) return -(int64_t)frame.jpeg.length;
        if (!jpeg_out) return BF_ERR;
        *meta = frame.meta;
        memcpy(jpeg_out, frame.jpeg.bytes, frame.jpeg.length);
        memcpy(tiles_out, frame.tiles.bytes, frame.tiles.length);
        return frame.jpeg.length;
    } @catch (NSException *ex) { return BF_ERR; } }
}
