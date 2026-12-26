#import "bf.h"
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Vision/Vision.h>
#import <os/lock.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <unistd.h>

#if !__has_feature(objc_arc)
#error "bf_capture.m requires ARC"
#endif

@interface BFFrame : NSObject
@property NSData *jpeg;
@property NSData *tiles;
@property bf_frame_meta meta;
@property uint64_t markerGeneration;
@end
@implementation BFFrame
@end

@interface BFCapture : NSObject <SCStreamOutput, SCStreamDelegate>
@property SCShareableContent *content;
@property uint64_t contentMs;
@property SCStream *stream;
@property SCContentFilter *filter;
@property SCStreamConfiguration *config;
@property CGDirectDisplayID display;
@property uint32_t maxWidth;
@property double quality;
@property NSSet<NSNumber *> *excluded;
@end

static BFCapture *active, *cached;
static BFFrame *latest;
static os_unfair_lock frameLock = OS_UNFAIR_LOCK_INIT;
static _Atomic uint64_t frameCounter;

typedef struct {
    double markerX, markerY;
    BOOL markerActive;
    CGDirectDisplayID markerDisplayId;
    uint64_t generation;
} BFMarker;

static BFMarker marker;

void bf_capture_set_marker(double x, double y, int32_t active) {
    CGDirectDisplayID display = 0;
    uint32_t count = 0;
    if (active && isfinite(x) && isfinite(y)) {
        CGGetDisplaysWithPoint(CGPointMake(x, y), 1, &display, &count);
    }
    os_unfair_lock_lock(&frameLock);
    marker.markerX = x;
    marker.markerY = y;
    marker.markerActive = active != 0;
    marker.markerDisplayId = count ? display : 0;
    marker.generation++;
    os_unfair_lock_unlock(&frameLock);
}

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

static SCShareableContent *fetchContent(dispatch_time_t deadline) {
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    __block SCShareableContent *content;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
        completionHandler:^(SCShareableContent *result, NSError *error) {
            content = result;
            dispatch_semaphore_signal(ready);
        }];
    if (dispatch_semaphore_wait(ready, deadline)) return nil;
    return content;
}

static BFCapture *prepare(SCShareableContent *content, CGDirectDisplayID displayID, uint32_t maxWidth, double quality) {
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
    capture.content = content;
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

static CGImageRef imageWithCrosshair(CGImageRef rawImage, double globalX, double globalY,
                                     double boundsX, double boundsY, double boundsW, double boundsH) CF_RETURNS_RETAINED {
    if (!rawImage || !(boundsW > 0 && boundsH > 0 && globalX >= boundsX && globalX <= boundsX + boundsW &&
                       globalY >= boundsY && globalY <= boundsY + boundsH)) return NULL;
    size_t width = CGImageGetWidth(rawImage), height = CGImageGetHeight(rawImage);
    double x = (globalX - boundsX) / boundsW * width;
    double y = height - (globalY - boundsY) / boundsH * height;
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, rgb,
        kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if (!context) return NULL;
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), rawImage);
    CGPoint ticks[] = {
        {x - 5, y}, {x - 13, y}, {x + 5, y}, {x + 13, y},
        {x, y - 5}, {x, y - 13}, {x, y + 5}, {x, y + 13}
    };
    CGContextSetRGBStrokeColor(context, 0.95, 0.14, 0.24, 0.92);
    CGContextSetLineWidth(context, 1.8);
    CGContextStrokeLineSegments(context, ticks, sizeof(ticks) / sizeof(ticks[0]));
    CGContextSetRGBStrokeColor(context, 0.95, 0.14, 0.24, 0.78);
    CGContextSetLineWidth(context, 1.2);
    CGContextStrokeEllipseInRect(context, CGRectMake(x - 7, y - 7, 14, 14));
    CGImageRef marked = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return marked;
}

static BFFrame *encode(BFCapture *capture, CGImageRef image, uint32_t dirty, uint64_t start, CGRect crop) {
    if (!image) return nil;
    BFFrame *frame = [BFFrame new];
    CGRect bounds = crop;
    BFMarker snapshot = {0};
    if (CGRectIsNull(crop)) {
        frame.tiles = tileMeans(image);
        if (!frame.tiles) return nil;
        bounds = CGDisplayBounds(capture.display);
        os_unfair_lock_lock(&frameLock);
        snapshot = marker;
        os_unfair_lock_unlock(&frameLock);
        frame.markerGeneration = snapshot.generation;
    }
    if (CGRectIsEmpty(bounds)) return nil;
    NSMutableData *jpeg = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpeg,
        (__bridge CFStringRef)UTTypeJPEG.identifier, 1, NULL);
    if (!destination) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @(capture.quality)};
    CGImageRef marked = NULL;
    if (snapshot.markerActive && (!snapshot.markerDisplayId || snapshot.markerDisplayId == capture.display)) {
        marked = imageWithCrosshair(image, snapshot.markerX, snapshot.markerY, bounds.origin.x, bounds.origin.y,
                                    bounds.size.width, bounds.size.height);
    }
    CGImageDestinationAddImage(destination, marked ?: image, (__bridge CFDictionaryRef)options);
    BOOL ok = CGImageDestinationFinalize(destination);
    if (marked) CGImageRelease(marked);
    CFRelease(destination);
    if (!ok) return nil;
    frame.jpeg = jpeg;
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
            @try { frame = encode(self, image, (uint32_t)[info[SCStreamFrameInfoDirtyRects] count], start, CGRectNull); }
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
            BFCapture *capture = prepare(fetchContent(deadline), targetDisplay(), max_width, jpeg_quality);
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

static CGImageRef createCrop(CGImageRef image, CGRect bounds, CGRect rect, uint32_t maxWidth) {
    if (CGRectIsEmpty(bounds)) return NULL;
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    double sx = width / bounds.size.width, sy = height / bounds.size.height;
    CGRect pixels = CGRectMake((rect.origin.x - bounds.origin.x) * sx, (rect.origin.y - bounds.origin.y) * sy,
                               rect.size.width * sx, rect.size.height * sy);
    pixels = CGRectIntersection(CGRectIntegral(pixels), CGRectMake(0, 0, width, height));
    if (CGRectIsEmpty(pixels)) return NULL;
    CGImageRef crop = CGImageCreateWithImageInRect(image, pixels);
    if (!crop || !maxWidth || CGImageGetWidth(crop) <= maxWidth) return crop;
    size_t scaledHeight = MAX(1L, lround((double)maxWidth * CGImageGetHeight(crop) / CGImageGetWidth(crop)));
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, maxWidth, scaledHeight, 8, 0, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(rgb);
    if (!context) { CGImageRelease(crop); return NULL; }
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextDrawImage(context, CGRectMake(0, 0, maxWidth, scaledHeight), crop);
    CGImageRelease(crop);
    CGImageRef scaled = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return scaled;
}

static BFCapture *prepareShot(CGDirectDisplayID display, uint32_t width, double quality,
                              dispatch_time_t deadline, BOOL forceFresh) {
    BFCapture *snapshot;
    @synchronized (BFCapture.class) { snapshot = cached; }
    if (!forceFresh && snapshot && bf_now_ms() - snapshot.contentMs < 2000 && exclusionsCurrent(snapshot)) {
        BFCapture *capture = prepare(snapshot.content, display, width, quality);
        if (capture) return capture;
    }
    SCShareableContent *content = fetchContent(deadline);
    BFCapture *capture = prepare(content, display, width, quality);
    if ([capture.excluded containsObject:@(getpid())]) {
        capture.contentMs = bf_now_ms();
        @synchronized (BFCapture.class) { cached = capture; }
    }
    return capture;
}

static BOOL staleContent(NSError *error) {
    if (![error.domain isEqualToString:SCStreamErrorDomain]) return NO;
    switch (error.code) {
        case SCStreamErrorFailedNoMatchingApplicationContext:
        case SCStreamErrorInvalidParameter:
        case SCStreamErrorNoWindowList:
        case SCStreamErrorNoDisplayList:
        case SCStreamErrorNoCaptureSource:
            return YES;
        default:
            return NO;
    }
}

static BFFrame *captureShot(BFCapture *capture, CGRect crop, uint32_t maxWidth, uint64_t start,
                            dispatch_time_t deadline, BOOL *stale) {
    __block BOOL invalid = NO;
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    __block BFFrame *shot;
    [SCScreenshotManager captureImageWithFilter:capture.filter configuration:capture.config
        completionHandler:^(CGImageRef image, NSError *error) {
            @autoreleasepool {
                CGImageRef region = NULL;
                @try {
                    if (error) { invalid = staleContent(error); return; }
                    if (!image) return;
                    if (!CGRectIsNull(crop)) {
                        region = createCrop(image, CGDisplayBounds(capture.display), crop, maxWidth);
                        if (!region) return;
                    }
                    shot = encode(capture, region ? region : image, 0, start, crop);
                } @catch (NSException *ex) { shot = nil; }
                @finally {
                    if (region) CGImageRelease(region);
                    dispatch_semaphore_signal(ready);
                }
            }
        }];
    if (dispatch_semaphore_wait(ready, deadline)) return nil;
    *stale = invalid;
    return shot;
}

static BFFrame *screenshot(CGDirectDisplayID display, CGRect crop, uint32_t maxWidth, double quality, uint64_t start) {
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC);
    for (int attempt = 0; attempt < 2; attempt++) {
        BFCapture *capture = prepareShot(display, CGRectIsNull(crop) ? maxWidth : 0, quality, deadline, attempt > 0);
        if (!capture) return nil;
        BOOL stale = NO;
        BFFrame *shot = captureShot(capture, crop, maxWidth, start, deadline, &stale);
        if (!stale) return shot;
        @synchronized (BFCapture.class) {
            if (cached.content == capture.content) cached = nil;
        }
    }
    return nil;
}

static SCWindow *frontWindow(SCShareableContent *content, pid_t pid) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *info in windows) {
        if ([info[(id)kCGWindowOwnerPID] intValue] != pid || [info[(id)kCGWindowLayer] intValue] != 0) continue;
        CGWindowID windowID = [info[(id)kCGWindowNumber] unsignedIntValue];
        for (SCWindow *window in content.windows) {
            if (window.windowID == windowID && window.owningApplication.processID == pid &&
                window.onScreen && !CGRectIsEmpty(window.frame)) return window;
        }
    }
    return nil;
}

static NSData *recognizeText(CGImageRef image, CGRect bounds) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dlopen("/System/Library/Frameworks/Vision.framework/Vision", RTLD_LAZY | RTLD_LOCAL); });
    VNRecognizeTextRequest *request = [NSClassFromString(@"VNRecognizeTextRequest") new];
    if (!request) return nil;
    request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    request.usesLanguageCorrection = NO;
    VNImageRequestHandler *handler = [[NSClassFromString(@"VNImageRequestHandler") alloc] initWithCGImage:image options:@{}];
    if (![handler performRequests:@[request] error:nil]) return nil;
    NSMutableArray *lines = [NSMutableArray array];
    for (VNRecognizedTextObservation *observation in request.results) {
        NSString *text = [[observation topCandidates:1].firstObject.string
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.length <= 1 || text.length > 60) continue;
        CGRect box = observation.boundingBox;
        [lines addObject:@{@"text": text,
            @"x": @(bounds.origin.x + CGRectGetMinX(box) * bounds.size.width),
            @"y": @(bounds.origin.y + (1 - CGRectGetMaxY(box)) * bounds.size.height),
            @"w": @(box.size.width * bounds.size.width), @"h": @(box.size.height * bounds.size.height)}];
        if (lines.count == 64) break;
    }
    return [NSJSONSerialization dataWithJSONObject:lines options:0 error:nil];
}

static NSData *ocrWindow(dispatch_time_t deadline) {
    if (!CGPreflightScreenCaptureAccess()) return nil;
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (front.processIdentifier == getpid() || [front.bundleIdentifier.lowercaseString containsString:@"protonpass"] ||
        bf_is_password_manager_bundle(front.bundleIdentifier.UTF8String)) return nil;
    SCShareableContent *content = fetchContent(deadline);
    if (!content) return nil;
    SCWindow *window = frontWindow(content, front.processIdentifier);
    SCContentFilter *filter;
    CGRect bounds;
    if (window) {
        filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:window];
        bounds = window.frame;
    } else {
        CGDirectDisplayID main = CGMainDisplayID();
        filter = prepare(content, main, 2400, 1).filter;
        bounds = CGDisplayBounds(main);
    }
    if (!filter || CGRectIsEmpty(bounds)) return nil;
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    double scale = MIN(filter.pointPixelScale, 2400.0 / MAX(bounds.size.width, bounds.size.height));
    config.width = MAX(1L, lround(bounds.size.width * scale));
    config.height = MAX(1L, lround(bounds.size.height * scale));
    config.showsCursor = NO;
    config.ignoreShadowsSingleWindow = YES;
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    __block id retainedImage;
    [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef image, NSError *error) {
        if (image && !error) retainedImage = (__bridge id)image;
        dispatch_semaphore_signal(ready);
    }];
    if (dispatch_semaphore_wait(ready, deadline) || !retainedImage) return nil;
    return recognizeText((__bridge CGImageRef)retainedImage, bounds);
}

int32_t bf_capture_ocr_text(uint64_t limit_ms, uint8_t *out, size_t cap, size_t *out_len) {
    if (!out_len || !out) return BF_ERR;
    *out_len = 2;
    if (cap < 2) return BF_TOO_SMALL;
    memcpy(out, "[]", 2);
    static _Atomic bool busy;
    if (atomic_exchange(&busy, true)) return BF_OK;
    @autoreleasepool {
        uint64_t ms = MIN(limit_ms ?: 350, INT64_MAX / NSEC_PER_MSEC);
        dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC);
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSData *data;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                @try { data = ocrWindow(deadline); }
                @catch (NSException *ex) { data = nil; }
                @finally {
                    atomic_store(&busy, false);
                    dispatch_semaphore_signal(done);
                }
            }
        });
        if (dispatch_semaphore_wait(done, deadline) || !data) return BF_OK;
        *out_len = data.length;
        if (data.length > cap) return BF_TOO_SMALL;
        memcpy(out, data.bytes, data.length);
        return BF_OK;
    }
}

static int64_t copyFrame(BFFrame *frame, bf_frame_meta *meta, uint8_t *out, size_t cap) {
    if (!frame) return BF_ERR;
    *meta = frame.meta;
    if (!out || frame.jpeg.length > cap) return -(int64_t)frame.jpeg.length;
    memcpy(out, frame.jpeg.bytes, frame.jpeg.length);
    return (int64_t)frame.jpeg.length;
}

int64_t bf_capture_crop(double x, double y, double w, double h, uint32_t max_width, double jpeg_quality,
                        bf_frame_meta *meta, uint8_t *jpeg_out, size_t jpeg_cap) {
    @autoreleasepool { @try {
        if (!meta || !(w > 4 && h > 4) || !isfinite(x + w) || !isfinite(y + h)) return BF_ERR;
        uint64_t start = bf_now_ms();
        CGDirectDisplayID display = 0;
        uint32_t count = 0;
        CGPoint center = CGPointMake(x + w * 0.5, y + h * 0.5);
        if (CGGetDisplaysWithPoint(center, 1, &display, &count) != kCGErrorSuccess || !count) return BF_ERR;
        BFFrame *frame = screenshot(display, CGRectMake(x, y, w, h), max_width, jpeg_quality, start);
        return copyFrame(frame, meta, jpeg_out, jpeg_cap);
    } @catch (NSException *ex) { return BF_ERR; } }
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
        // A stream callback can finish encoding a previous marker after the setter returns.
        BFFrame *frame = latest.markerGeneration == marker.generation ? latest : nil;
        os_unfair_lock_unlock(&frameLock);
        if (!frame || frame.meta.display_id != display || bf_now_ms() - frame.meta.captured_ms >= 250 ||
            capture.maxWidth != max_width || capture.quality != jpeg_quality || !exclusionsCurrent(capture)) {
            frame = screenshot(display, CGRectNull, max_width, jpeg_quality, start);
        }
        int64_t length = copyFrame(frame, meta, jpeg_out, jpeg_cap);
        if (length > 0) memcpy(tiles_out, frame.tiles.bytes, frame.tiles.length);
        return length;
    } @catch (NSException *ex) { return BF_ERR; } }
}
