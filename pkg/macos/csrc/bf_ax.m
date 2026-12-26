#import "bf.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <os/lock.h>
#include <stdatomic.h>

#if !__has_feature(objc_arc)
#error "bf_ax.m requires ARC"
#endif

static int64_t onAX(int64_t (^work)(void)) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.bloodfall.ax.serial",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    });
    __block int64_t result = BF_ERR;
    dispatch_sync(queue, ^{
        @autoreleasepool { @try { result = work(); } @catch (NSException *ex) { result = BF_ERR; } }
    });
    return result;
}

static _Atomic uint64_t g_ax_change_count, g_ax_last_change_ms;
static uint64_t cacheRevision;
static os_unfair_lock cacheLock = OS_UNFAIR_LOCK_INIT;
static NSData *cachedJson;
static uint64_t cachedMax, cachedRev, cachedMs;
static pid_t cachedPid, observedPid;
static BOOL observerActive;
static uint64_t observerRequest;

void bf_ax_invalidate_cache(void) {
    os_unfair_lock_lock(&cacheLock);
    cacheRevision++;
    cachedJson = nil;
    os_unfair_lock_unlock(&cacheLock);
}

static void axObserverCallback(AXObserverRef observer, AXUIElementRef el, CFStringRef notification, void *context) {
    os_unfair_lock_lock(&cacheLock);
    if (observerRequest == (uintptr_t)context) {
        atomic_store(&g_ax_last_change_ms, bf_now_ms());
        atomic_fetch_add(&g_ax_change_count, 1);
        cachedJson = nil;
    }
    os_unfair_lock_unlock(&cacheLock);
}

@interface BFAXObserver : NSObject
@end

@implementation BFAXObserver
+ (void)observe:(NSNumber *)request {
    @autoreleasepool {
        uint64_t ticket = request.unsignedLongLongValue;
        os_unfair_lock_lock(&cacheLock);
        BOOL current = observerRequest == ticket;
        pid_t pid = observedPid;
        os_unfair_lock_unlock(&cacheLock);
        if (!current) return;
        static AXObserverRef observer;
        CFRunLoopRef loop = CFRunLoopGetCurrent();
        if (observer) {
            CFRunLoopRemoveSource(loop, AXObserverGetRunLoopSource(observer), kCFRunLoopDefaultMode);
            CFRelease(observer);
            observer = NULL;
        }
        if (!pid) return;
        BOOL active = NO;
        AXUIElementRef app = AXIsProcessTrusted() ? AXUIElementCreateApplication(pid) : NULL;
        if (app && AXObserverCreate(pid, axObserverCallback, &observer) == kAXErrorSuccess) {
            AXUIElementSetMessagingTimeout(app, 0.25f);
            CFStringRef notifications[] = { kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification,
                kAXMainWindowChangedNotification, kAXWindowCreatedNotification, kAXWindowMovedNotification,
                kAXWindowResizedNotification, kAXSheetCreatedNotification, kAXMenuOpenedNotification,
                kAXMenuClosedNotification, kAXValueChangedNotification, kAXTitleChangedNotification,
                kAXLayoutChangedNotification, kAXRowCountChangedNotification, kAXSelectedRowsChangedNotification,
                kAXSelectedChildrenChangedNotification, CFSTR("AXLoadComplete"), kAXUIElementDestroyedNotification };
            for (size_t i = 0; i < sizeof(notifications) / sizeof(*notifications); ++i) {
                if (AXObserverAddNotification(observer, app, notifications[i], (void *)(uintptr_t)ticket) == kAXErrorSuccess) active = YES;
            }
            if (active) CFRunLoopAddSource(loop, AXObserverGetRunLoopSource(observer), kCFRunLoopDefaultMode);
            else { CFRelease(observer); observer = NULL; }
        }
        if (app) CFRelease(app);
        os_unfair_lock_lock(&cacheLock);
        if (observerRequest == ticket) {
            observerActive = active;
            if (!active) observedPid = 0;
        }
        os_unfair_lock_unlock(&cacheLock);
    }
}
@end

static void observeFront(pid_t pid) {
    os_unfair_lock_lock(&cacheLock);
    if (observedPid == pid) {
        os_unfair_lock_unlock(&cacheLock);
        return;
    }
    uint64_t ticket = ++observerRequest;
    cacheRevision++;
    observedPid = pid;
    observerActive = NO;
    cachedJson = nil;
    os_unfair_lock_unlock(&cacheLock);
    static NSThread *thread;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        thread = [[NSThread alloc] initWithBlock:^{
            @autoreleasepool {
                [NSRunLoop.currentRunLoop addPort:[NSMachPort port] forMode:NSDefaultRunLoopMode];
                while (true) {
                    @autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1e9, true); }
                }
            }
        }];
        thread.name = @"com.bloodfall.ax.observer";
        thread.qualityOfService = NSQualityOfServiceUserInitiated;
        [thread start];
    });
    [BFAXObserver performSelector:@selector(observe:) onThread:thread withObject:@(ticket) waitUntilDone:NO];
}

static const uint64_t elementMask = (1ULL << 20) - 1;
static uint64_t generation;
static CFMutableArrayRef tables[4];

static uint64_t newSnapshot(void) {
    NSUInteger slot = ++generation % 4;
    if (tables[slot]) CFRelease(tables[slot]);
    tables[slot] = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    return generation;
}

static AXUIElementRef lookup(uint64_t snapshot, uint64_t index) {
    if (!snapshot || snapshot > generation || generation - snapshot >= 4 || !index || index > elementMask) return NULL;
    CFArrayRef table = tables[snapshot % 4];
    if (index > (uint64_t)CFArrayGetCount(table)) return NULL;
    return (AXUIElementRef)CFArrayGetValueAtIndex(table, index - 1);
}

static AXUIElementRef element(id object) {
    if (!object || CFGetTypeID((__bridge CFTypeRef)object) != AXUIElementGetTypeID()) return NULL;
    return (__bridge AXUIElementRef)object;
}

static id attribute(AXUIElementRef el, CFStringRef key) {
    CFTypeRef value = NULL;
    if (!el || AXUIElementCopyAttributeValue(el, key, &value) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(value);
}

static NSString *stringValue(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return @"";
}

static BOOL protectedBundle(NSString *bundle) {
    return [bundle.lowercaseString containsString:@"protonpass"] || bf_is_password_manager_bundle(bundle.UTF8String);
}

static BOOL protectedApp(NSRunningApplication *app) {
    return !app || protectedBundle(app.bundleIdentifier);
}

static void observeApplication(NSRunningApplication *app) {
    observeFront(!protectedApp(app) && AXIsProcessTrusted() ? app.processIdentifier : 0);
}

static void trackFront(NSRunningApplication *front) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification
            object:nil queue:nil usingBlock:^(NSNotification *note) {
                observeApplication(NSWorkspace.sharedWorkspace.frontmostApplication);
            }];
    });
    observeApplication(front);
}

uint64_t bf_ax_change_count(void) {
    @autoreleasepool {
        trackFront(NSWorkspace.sharedWorkspace.frontmostApplication);
        return atomic_load(&g_ax_change_count);
    }
}

int32_t bf_ax_wait_quiet(uint64_t after_count, uint64_t quiet_ms, uint64_t max_ms) {
    uint64_t start = bf_now_ms();
    while (bf_now_ms() - start < max_ms) {
        uint64_t count = bf_ax_change_count();
        uint64_t last = atomic_load(&g_ax_last_change_ms);
        uint64_t now = bf_now_ms();
        if (now - start >= max_ms) break;
        if (count > after_count && now - last >= quiet_ms && count == atomic_load(&g_ax_change_count)) return 1;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, MIN(0.01, (max_ms - (now - start)) / 1000.0), true);
    }
    return 0;
}

static void addName(NSMutableSet<NSString *> *names, NSString *identifier, NSString *rawName) {
    NSString *bundle = identifier.lowercaseString;
    if (!bundle.length || [bundle isEqualToString:@"com.bloodfall.agent"] || protectedBundle(bundle)) return;
    NSString *name = [rawName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!name.length || [name caseInsensitiveCompare:@"BloodFall"] == NSOrderedSame ||
        [name rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return;
    [names addObject:name];
}

static NSData *appNames(BOOL installed) {
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyRegular && !app.terminated)
            addName(names, app.bundleIdentifier, app.localizedName);
    }
    if (installed) {
        for (NSString *path in @[@"/Applications", @"/System/Applications", @"/System/Applications/Utilities", @"~/Applications"]) {
            NSURL *root = [NSURL fileURLWithPath:path.stringByExpandingTildeInPath];
            NSDirectoryEnumerator<NSURL *> *entries = [NSFileManager.defaultManager enumeratorAtURL:root
                includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsPackageDescendants
                errorHandler:nil];
            for (NSURL *url in entries) {
                if (entries.level >= 3) [entries skipDescendants];
                if (![url.pathExtension.lowercaseString isEqualToString:@"app"]) continue;
                NSBundle *app = [NSBundle bundleWithURL:url];
                NSString *name = [app objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: url.URLByDeletingPathExtension.lastPathComponent;
                addName(names, app.bundleIdentifier, name);
            }
        }
    }
    NSArray<NSString *> *sorted = [names.allObjects sortedArrayUsingSelector:@selector(compare:)];
    if (!installed && sorted.count > 24) sorted = [sorted subarrayWithRange:NSMakeRange(0, 24)];
    return [[sorted componentsJoinedByString:@", "] dataUsingEncoding:NSUTF8StringEncoding];
}

static int32_t copyBytes(NSData *data, uint8_t *out, size_t cap, size_t *out_len) {
    if (!out_len) return BF_ERR;
    *out_len = data.length;
    if (!data || !out) return BF_ERR;
    if (data.length > cap) return BF_TOO_SMALL;
    if (data.length) memcpy(out, data.bytes, data.length);
    return BF_OK;
}

int32_t bf_ax_running_apps(uint8_t *out, size_t cap, size_t *out_len) {
    @autoreleasepool { @try { return copyBytes(appNames(NO), out, cap, out_len); }
        @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_ax_installed_apps(uint8_t *out, size_t cap, size_t *out_len) {
    @autoreleasepool { @try {
        static NSData *index;
        static uint64_t refreshed;
        @synchronized (NSWorkspace.sharedWorkspace) {
            if (!index || bf_now_ms() - refreshed >= 60000) {
                index = appNames(YES);
                refreshed = bf_now_ms();
            }
            return copyBytes(index, out, cap, out_len);
        }
    } @catch (NSException *ex) { return BF_ERR; } }
}

static BOOL readable(AXUIElementRef el) {
    pid_t pid = 0;
    return el && AXUIElementGetPid(el, &pid) == kAXErrorSuccess &&
        !protectedApp([NSRunningApplication runningApplicationWithProcessIdentifier:pid]);
}

static int64_t copyJson(NSData *data, uint8_t *out, size_t cap) {
    if (data.length > cap) return -(int64_t)data.length;
    if (!data || !out) return BF_ERR;
    memcpy(out, data.bytes, data.length);
    return data.length;
}

static int64_t json(NSDictionary *object, uint8_t *out, size_t cap) {
    if (!object) return BF_AX_UNAVAILABLE;
    return copyJson([NSJSONSerialization dataWithJSONObject:object options:0 error:nil], out, cap);
}

static void readGeometry(id value, AXValueType type, void *output) {
    if (value && CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID())
        AXValueGetValue((__bridge AXValueRef)value, type, output);
}

static CGRect frameOf(id position, id size) {
    CGRect frame = CGRectZero;
    readGeometry(position, kAXValueCGPointType, &frame.origin);
    readGeometry(size, kAXValueCGSizeType, &frame.size);
    return frame;
}

static NSDictionary *describe(AXUIElementRef el, uint64_t snapshot, uint64_t index, NSMutableArray *pending, CGRect viewport) {
    if (!readable(el)) return nil;
    // Determine the subrole before requesting any value. AX error placeholders are not strings.
    NSArray *keys = @[@"AXRole", @"AXSubrole", @"AXTitle", @"AXPlaceholderValue", @"AXPosition",
                      @"AXSize", @"AXEnabled", @"AXFocused", @"AXChildren"];
    if (!pending) keys = [keys subarrayWithRange:NSMakeRange(0, 8)];
    CFArrayRef raw = NULL;
    if (AXUIElementCopyMultipleAttributeValues(el, (__bridge CFArrayRef)keys, 0, &raw) != kAXErrorSuccess) return nil;
    NSArray *values = CFBridgingRelease(raw);
    if (values.count != keys.count) return nil;
    if (pending && [values[8] isKindOfClass:NSArray.class]) [pending addObjectsFromArray:values[8]];
    NSString *role = stringValue(values[0]);
    if (!role.length) return nil;
    CGRect frame = frameOf(values[4], values[5]);
    if (pending && (!(frame.size.width > 0 && frame.size.height > 0) || !CGRectIntersectsRect(viewport, frame))) return nil;
    NSString *subrole = stringValue(values[1]);
    BOOL focused = [values[7] isEqual:@YES];
    CFArrayRef names = NULL;
    AXUIElementCopyActionNames(el, &names);
    NSArray *actions = CFBridgingRelease(names);
    BOOL press = [actions containsObject:(__bridge NSString *)kAXPressAction];
    if (pending && !focused && !press && [@[@"AXGroup", @"AXSplitGroup", @"AXScrollArea", @"AXLayoutArea",
        @"AXToolbar", @"AXSplitter", @"AXWebArea", @"AXList", @"AXOutline"] containsObject:role]) return nil;
    CGPoint position = frame.origin;
    CGSize size = frame.size;
    NSString *value = @"";
    BOOL wantsValue = ([role isEqualToString:@"AXTextField"] || [role isEqualToString:@"AXTextArea"] ||
                       [role isEqualToString:@"AXSearchField"] || [role isEqualToString:@"AXComboBox"] ||
                       [role isEqualToString:@"AXCheckBox"] || [role isEqualToString:@"AXSlider"]);
    if (wantsValue && ![subrole isEqualToString:(__bridge NSString *)kAXSecureTextFieldSubrole] &&
        (![role isEqualToString:@"AXTextField"] || [values[1] isKindOfClass:NSString.class])) {
        NSString *rawVal = stringValue(attribute(el, kAXValueAttribute));
        value = rawVal.length > 96 ? [rawVal substringToIndex:96] : rawVal;
    }
    NSString *title = stringValue(values[2]);
    if (!title.length) title = stringValue(attribute(el, kAXDescriptionAttribute));
    if (title.length > 96) title = [title substringToIndex:96];
    NSString *placeholder = stringValue(values[3]);
    if (placeholder.length > 96) placeholder = [placeholder substringToIndex:96];
    return @{@"id": @(index), @"handle": @((snapshot << 20) | index), @"role": role, @"subrole": subrole,
        @"title": title, @"value": value, @"placeholder": placeholder,
        @"x": @(position.x), @"y": @(position.y), @"w": @(size.width), @"h": @(size.height),
        @"enabled": (![values[6] isEqual:@NO]) ? @YES : @NO, @"focused": focused ? @YES : @NO, @"has_press": press ? @YES : @NO};
}

static NSArray *children(AXUIElementRef el) {
    id items = attribute(el, kAXChildrenAttribute);
    return [items isKindOfClass:NSArray.class] ? items : @[];
}

static BOOL chromium(NSRunningApplication *app) {
    NSString *bundle = app.bundleIdentifier.lowercaseString;
    for (NSString *part in @[@"chrome", @"chromium", @"brave", @"edgemac", @"electron", @"vivaldi",
                             @"company.thebrowser.browser", @"cursor", @"todesktop.", @"vscode",
                             @"slack", @"linear", @"notion", @"discord", @"figma", @"obsidian", @"spotify"]) {
        if ([bundle containsString:part]) return YES;
    }
    NSURL *framework = [app.bundleURL URLByAppendingPathComponent:@"Contents/Frameworks/Electron Framework.framework"];
    return framework && [NSFileManager.defaultManager fileExistsAtPath:framework.path];
}

static void configureApplication(AXUIElementRef app, NSRunningApplication *front) {
    static NSMutableSet<NSNumber *> *enabledManualPids;
    NSNumber *pid = @(front.processIdentifier);
    BOOL enabled = [enabledManualPids containsObject:pid];
    if (!enabled && !chromium(front)) {
        AXUIElementSetMessagingTimeout(app, 0.08f);
        return;
    }
    AXUIElementSetMessagingTimeout(app, 0.25f);
    if (enabled) return;
    AXUIElementSetAttributeValue(app, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
    if (!enabledManualPids) enabledManualPids = [NSMutableSet set];
    [enabledManualPids addObject:pid];
}

static NSDictionary *capture(NSRunningApplication *front, BOOL context, uint64_t limit, uint64_t budget) {
    uint64_t start = bf_now_ms();
    if (!front) return nil;
    BOOL redacted = protectedApp(front);
    uint64_t snapshot = context ? 0 : newSnapshot();
    NSMutableArray *items = [NSMutableArray array];
    NSString *title = @"";
    BOOL truncated = NO;
    if (!redacted) {
        __attribute__((objc_precise_lifetime)) id owner = CFBridgingRelease(AXUIElementCreateApplication(front.processIdentifier));
        AXUIElementRef app = element(owner);
        if (!app) return nil;
        configureApplication(app, front);
        __attribute__((objc_precise_lifetime)) id window = attribute(app, kAXFocusedWindowAttribute) ?: attribute(app, kAXMainWindowAttribute);
        if (readable(element(window))) title = stringValue(attribute(element(window), kAXTitleAttribute));
        if (context) {
            __attribute__((objc_precise_lifetime)) id focused = attribute(app, kAXFocusedUIElementAttribute);
            NSDictionary *item = describe(element(focused), 0, 0, nil, CGRectInfinite);
            if (item) [items addObject:item];
        } else {
            CGRect bounds = frameOf(attribute(element(window), kAXPositionAttribute), attribute(element(window), kAXSizeAttribute));
            CGRect viewport = CGRectIsEmpty(bounds) ? CGRectInfinite : CGRectInset(bounds, -4, -4);
            NSMutableArray *pending = [NSMutableArray arrayWithObject:window ?: owner];
            NSMutableSet *seen = [NSMutableSet set];
            for (NSUInteger i = 0; i < pending.count; i++) {
                if (bf_now_ms() - start >= budget) {
                    truncated = YES;
                    break;
                }
                id node = pending[i];
                if ([seen containsObject:node]) continue;
                [seen addObject:node];
                AXUIElementRef el = element(node);
                NSDictionary *item = describe(el, snapshot, items.count + 1, pending, viewport);
                if (!item) continue;
                if (items.count >= MIN(limit, elementMask)) {
                    truncated = YES;
                    break;
                }
                CFArrayAppendValue(tables[snapshot % 4], el);
                [items addObject:item];
            }
            static NSMutableSet<NSNumber *> *enhancedPids;
            NSNumber *pid = @(front.processIdentifier);
            if (items.count < 5 && ![enhancedPids containsObject:pid] && chromium(front)) {
                if (!enhancedPids) enhancedPids = [NSMutableSet set];
                [enhancedPids addObject:pid];
                AXUIElementSetAttributeValue(app, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue);
                bf_ax_invalidate_cache();
            }
        }
    }
    return @{@"id": @(snapshot), @"captured_ms": @(start), @"app_name": front.localizedName ?: @"",
        @"bundle_id": front.bundleIdentifier ?: @"", @"pid": @(front.processIdentifier), @"window_title": title,
        @"truncated": truncated ? @YES : @NO, @"redacted": redacted ? @YES : @NO, @"capture_ms": @(bf_now_ms() - start), @"elements": items};
}

int64_t bf_ax_capture_snapshot(uint64_t max_elements, uint64_t time_budget_ms, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        return onAX(^int64_t{
            NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
            pid_t pid = front.processIdentifier;
            trackFront(front);
            uint64_t start = bf_now_ms();
            os_unfair_lock_lock(&cacheLock);
            uint64_t revision = cacheRevision, changes = atomic_load(&g_ax_change_count);
            uint64_t last = atomic_load(&g_ax_last_change_ms);
            uint64_t ttl = last && start - last < 1000 ? 10000 : 2000;
            BOOL watching = observerActive && observedPid == pid;
            NSData *data = nil;
            if (watching && cachedPid == pid && max_elements <= cachedMax && cachedRev == changes &&
                start - cachedMs < ttl) data = cachedJson;
            else cachedJson = nil;
            BOOL smaller = max_elements < cachedMax;
            os_unfair_lock_unlock(&cacheLock);
            if (data && smaller) {
                NSMutableDictionary *snapshot = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
                NSArray *items = snapshot[@"elements"];
                if (items.count > max_elements) {
                    snapshot[@"elements"] = [items subarrayWithRange:NSMakeRange(0, max_elements)];
                    snapshot[@"truncated"] = @YES;
                    return json(snapshot, out, cap);
                }
            }
            if (data) return copyJson(data, out, cap);

            NSDictionary *snapshot = capture(front, NO, max_elements, time_budget_ms);
            if (!snapshot) return BF_AX_UNAVAILABLE;
            data = [NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil];
            os_unfair_lock_lock(&cacheLock);
            // Never publish a walk that overlapped a mutation or started before registration.
            if (watching && revision == cacheRevision && observedPid == pid && observerActive &&
                changes == atomic_load(&g_ax_change_count)) {
                cachedPid = pid;
                cachedMax = max_elements;
                cachedRev = changes;
                cachedMs = start;
                cachedJson = data;
            }
            os_unfair_lock_unlock(&cacheLock);
            return copyJson(data, out, cap);
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}

int64_t bf_ax_focused_context(uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        return onAX(^{ return json(capture(NSWorkspace.sharedWorkspace.frontmostApplication, YES, 0, 0), out, cap); });
    } @catch (NSException *ex) { return BF_ERR; } }
}

int64_t bf_ax_revalidate(uint64_t snapshot_id, uint64_t element_id, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        return onAX(^{
            AXUIElementRef el = lookup(snapshot_id, element_id);
            return json(describe(el, snapshot_id, element_id, nil, CGRectInfinite), out, cap);
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}

static id hitAt(double x, double y) {
    if (!AXIsProcessTrusted() || protectedApp(NSWorkspace.sharedWorkspace.frontmostApplication)) return nil;
    AXUIElementRef system = AXUIElementCreateSystemWide();
    if (!system) return nil;
    AXUIElementRef raw = NULL;
    AXError status = AXUIElementCopyElementAtPosition(system, x, y, &raw);
    CFRelease(system);
    return status == kAXErrorSuccess ? CFBridgingRelease(raw) : nil;
}

int64_t bf_ax_hit_test(double x, double y, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        return onAX(^int64_t{
            __attribute__((objc_precise_lifetime)) id hit = hitAt(x, y);
            if (!readable(element(hit))) return BF_AX_UNAVAILABLE;
            // Approval compares the handle before and after the prompt. Reuse the same
            // generation and index for repeated hits without evicting the indexed tree.
            uint64_t snapshot = generation ?: newSnapshot();
            CFMutableArrayRef table = tables[snapshot % 4];
            CFIndex count = CFArrayGetCount(table);
            CFIndex index = CFArrayGetFirstIndexOfValue(table, CFRangeMake(0, count), element(hit));
            if (index == kCFNotFound) {
                if ((uint64_t)count >= elementMask) return BF_AX_UNAVAILABLE;
                CFArrayAppendValue(table, element(hit));
                index = count;
            }
            return json(describe(element(hit), snapshot, index + 1, nil, CGRectInfinite), out, cap);
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}

static BOOL cursorPosition(CGPoint *cursor) {
    CGEventRef event = CGEventCreate(NULL);
    if (!event) return NO;
    *cursor = CGEventGetLocation(event);
    CFRelease(event);
    return YES;
}

int64_t bf_ax_cursor_element(uint8_t *out, size_t cap) {
    CGPoint cursor;
    if (!cursorPosition(&cursor)) return BF_ERR;
    return bf_ax_hit_test(cursor.x, cursor.y, out, cap);
}

static BOOL cursorWindowReadable(CGPoint cursor) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *info in windows) {
        CGRect frame;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds], &frame) ||
            !CGRectContainsPoint(frame, cursor)) continue;
        pid_t pid = [info[(id)kCGWindowOwnerPID] intValue];
        return pid != getpid() && !protectedApp([NSRunningApplication runningApplicationWithProcessIdentifier:pid]);
    }
    return NO;
}

int32_t bf_ax_pointed_control(uint8_t *out, size_t cap, size_t *out_len) {
    if (!out_len) return BF_ERR;
    *out_len = 0;
    return (int32_t)onAX(^int64_t{
        CGPoint cursor;
        if (!cursorPosition(&cursor)) return BF_ERR;
        NSArray *roles = @[@"AXButton", @"AXLink", @"AXMenuItem", @"AXCheckBox", @"AXSwitch", @"AXRadioButton",
            @"AXPopUpButton", @"AXTab", @"AXTextField", @"AXTextArea", @"AXSlider", @"AXRow", @"AXDockItem"];
        __attribute__((objc_precise_lifetime)) id node = hitAt(cursor.x, cursor.y);
        if (!node && !cursorWindowReadable(cursor)) return BF_AX_UNAVAILABLE;
        for (int depth = 0; node && depth <= 5; depth++) {
            AXUIElementRef el = element(node);
            pid_t pid = 0;
            if (!el || AXUIElementGetPid(el, &pid) != kAXErrorSuccess || pid == getpid()) return BF_AX_UNAVAILABLE;
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            if (protectedApp(app)) return BF_AX_UNAVAILABLE;
            NSDictionary *item = describe(el, 0, 0, nil, CGRectInfinite);
            double w = [item[@"w"] doubleValue], h = [item[@"h"] doubleValue];
            if (w > 0 && h > 0 && ([roles containsObject:item[@"role"]] ||
                ([item[@"has_press"] boolValue] && w < 640 && h < 240))) {
                NSString *label = item[@"title"];
                if (!label.length) label = item[@"placeholder"];
                NSString *help = stringValue(attribute(el, kAXHelpAttribute));
                NSDictionary *result = @{@"app_name": app.localizedName ?: @"", @"role": item[@"role"], @"label": label,
                    @"help": help.length > 256 ? [help substringToIndex:256] : help, @"enabled": item[@"enabled"],
                    @"x": item[@"x"], @"y": item[@"y"], @"w": item[@"w"], @"h": item[@"h"]};
                return copyBytes([NSJSONSerialization dataWithJSONObject:result options:0 error:nil], out, cap, out_len);
            }
            if (depth < 5) node = attribute(el, kAXParentAttribute);
        }
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (protectedApp(front) || front.processIdentifier == getpid()) return BF_AX_UNAVAILABLE;
        NSDictionary *result = @{@"app_name": front.localizedName ?: @"", @"role": @"", @"label": @"", @"help": @"",
            @"enabled": @YES, @"x": @(cursor.x), @"y": @(cursor.y), @"w": @0, @"h": @0};
        return copyBytes([NSJSONSerialization dataWithJSONObject:result options:0 error:nil], out, cap, out_len);
    });
}

static int32_t pressElement(AXUIElementRef el, uint64_t epoch) {
    if (bf_input_epoch() != epoch) return BF_EPOCH_STALE;
    if (!readable(el)) return BF_AX_UNAVAILABLE;
    if (bf_input_epoch() != epoch) return BF_EPOCH_STALE;
    AXError status = AXUIElementPerformAction(el, kAXPressAction);
    bf_ax_invalidate_cache();
    return status == kAXErrorSuccess || status == kAXErrorCannotComplete ? BF_OK : BF_AX_UNAVAILABLE;
}

int32_t bf_ax_press(uint64_t handle, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        return (int32_t)onAX(^int64_t{ return pressElement(lookup(handle >> 20, handle & elementMask), expected_epoch); });
    } @catch (NSException *ex) { return BF_ERR; } }
}

int32_t bf_ax_set_value(uint64_t handle, const uint8_t *text, size_t text_len, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        if (!text && text_len) return BF_ERR;
        NSString *value = [[NSString alloc] initWithBytes:text length:text_len encoding:NSUTF8StringEncoding];
        if (!value) return BF_ERR;
        return (int32_t)onAX(^int64_t{
            if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
            AXUIElementRef el = lookup(handle >> 20, handle & elementMask);
            if (!readable(el)) return BF_AX_UNAVAILABLE;
            if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
            AXUIElementSetAttributeValue(el, kAXFocusedAttribute, kCFBooleanTrue);
            if (bf_input_epoch() != expected_epoch) {
                bf_ax_invalidate_cache();
                return BF_EPOCH_STALE;
            }
            AXError status = AXUIElementSetAttributeValue(el, kAXValueAttribute, (__bridge CFStringRef)value);
            bf_ax_invalidate_cache();
            return status == kAXErrorSuccess ? BF_OK : BF_AX_UNAVAILABLE;
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}

static NSString *menuTitle(NSString *title) {
    if ([title hasSuffix:@"…"]) return [title substringToIndex:title.length - 1];
    if ([title hasSuffix:@"..."]) return [title substringToIndex:title.length - 3];
    return title;
}

static id menuItem(AXUIElementRef root, NSString *title, int depth, uint64_t epoch) {
    if (depth < 0 || !readable(root)) return nil;
    for (id child in children(root)) {
        if (bf_input_epoch() != epoch) break;
        AXUIElementRef el = element(child);
        if (!readable(el)) continue;
        BOOL menu = [stringValue(attribute(el, kAXRoleAttribute)) isEqualToString:@"AXMenu"];
        if (!menu && [menuTitle(stringValue(attribute(el, kAXTitleAttribute))) caseInsensitiveCompare:title] == NSOrderedSame) return child;
        id found = menuItem(el, title, depth - 1, epoch);
        if (found) return found;
    }
    return nil;
}

int32_t bf_ax_invoke_menu(const uint8_t *name, size_t name_len, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        if (!name || !name_len) return BF_ERR;
        NSString *title = menuTitle([[NSString alloc] initWithBytes:name length:name_len encoding:NSUTF8StringEncoding]);
        if (!title.length) return BF_ERR;
        return (int32_t)onAX(^int64_t{
            if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
            NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
            if (protectedApp(front)) return BF_AX_UNAVAILABLE;
            __attribute__((objc_precise_lifetime)) id app = CFBridgingRelease(AXUIElementCreateApplication(front.processIdentifier));
            if (!app) return BF_AX_UNAVAILABLE;
            configureApplication(element(app), front);
            __attribute__((objc_precise_lifetime)) id bar = attribute(element(app), kAXMenuBarAttribute);
            // Each of the two menu levels has an AXMenuItem and an AXMenu container.
            __attribute__((objc_precise_lifetime)) id item = menuItem(element(bar), title, 4, expected_epoch);
            return pressElement(element(item), expected_epoch);
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}
