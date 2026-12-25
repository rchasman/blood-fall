#import "bf.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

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

static BOOL protectedApp(NSRunningApplication *app) {
    return !app || bf_is_password_manager_bundle(app.bundleIdentifier.UTF8String);
}

static BOOL readable(AXUIElementRef el) {
    pid_t pid = 0;
    return el && AXUIElementGetPid(el, &pid) == kAXErrorSuccess &&
        !protectedApp([NSRunningApplication runningApplicationWithProcessIdentifier:pid]);
}

static int64_t json(NSDictionary *object, uint8_t *out, size_t cap) {
    if (!object) return BF_AX_UNAVAILABLE;
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    if (data.length > cap) return -(int64_t)data.length;
    if (!data || !out) return BF_ERR;
    memcpy(out, data.bytes, data.length);
    return data.length;
}

static void readGeometry(id value, AXValueType type, void *output) {
    if (CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID())
        AXValueGetValue((__bridge AXValueRef)value, type, output);
}

static NSDictionary *describe(AXUIElementRef el, uint64_t snapshot, uint64_t index, NSMutableArray *pending) {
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
    NSString *subrole = stringValue(values[1]);
    BOOL focused = [values[7] isEqual:@YES];
    CFArrayRef names = NULL;
    AXUIElementCopyActionNames(el, &names);
    NSArray *actions = CFBridgingRelease(names);
    BOOL press = [actions containsObject:(__bridge NSString *)kAXPressAction];
    if (pending && !focused && !press && [@[@"AXGroup", @"AXSplitGroup", @"AXScrollArea", @"AXLayoutArea",
        @"AXToolbar", @"AXSplitter", @"AXWebArea", @"AXList", @"AXOutline"] containsObject:role]) return nil;
    CGPoint position = CGPointZero;
    CGSize size = CGSizeZero;
    readGeometry(values[4], kAXValueCGPointType, &position);
    readGeometry(values[5], kAXValueCGSizeType, &size);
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
    for (NSString *part in @[@"chrome", @"chromium", @"brave", @"edgemac", @"electron", @"vivaldi"]) {
        if ([bundle containsString:part]) return YES;
    }
    NSURL *framework = [app.bundleURL URLByAppendingPathComponent:@"Contents/Frameworks/Electron Framework.framework"];
    return framework && [NSFileManager.defaultManager fileExistsAtPath:framework.path];
}

static NSDictionary *capture(BOOL context, uint64_t limit, uint64_t budget) {
    uint64_t start = bf_now_ms();
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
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
        AXUIElementSetMessagingTimeout(app, 0.08f);
        __attribute__((objc_precise_lifetime)) id window = attribute(app, kAXFocusedWindowAttribute) ?: attribute(app, kAXMainWindowAttribute);
        if (readable(element(window))) title = stringValue(attribute(element(window), kAXTitleAttribute));
        if (context) {
            __attribute__((objc_precise_lifetime)) id focused = attribute(app, kAXFocusedUIElementAttribute);
            NSDictionary *item = describe(element(focused), 0, 0, nil);
            if (item) [items addObject:item];
        } else {
            if (chromium(front) && (!window || (readable(element(window)) && !children(element(window)).count))) {
                AXUIElementSetAttributeValue(app, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
                window = attribute(app, kAXFocusedWindowAttribute) ?: window;
            }
            NSMutableArray *pending = [NSMutableArray arrayWithObject:window ?: owner];
            NSMutableSet *seen = [NSMutableSet set];
            for (NSUInteger i = 0; i < pending.count; i++) {
                if (items.count >= MIN(limit, elementMask) || bf_now_ms() - start >= budget) {
                    truncated = YES;
                    break;
                }
                id node = pending[i];
                if ([seen containsObject:node]) continue;
                [seen addObject:node];
                AXUIElementRef el = element(node);
                NSDictionary *item = describe(el, snapshot, items.count + 1, pending);
                if (item) {
                    CFArrayAppendValue(tables[snapshot % 4], el);
                    [items addObject:item];
                }
            }
        }
    }
    return @{@"id": @(snapshot), @"captured_ms": @(start), @"app_name": front.localizedName ?: @"",
        @"bundle_id": front.bundleIdentifier ?: @"", @"pid": @(front.processIdentifier), @"window_title": title,
        @"truncated": truncated ? @YES : @NO, @"redacted": redacted ? @YES : @NO, @"capture_ms": @(bf_now_ms() - start), @"elements": items};
}

int64_t bf_ax_capture_snapshot(uint64_t max_elements, uint64_t time_budget_ms, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        return onAX(^{ return json(capture(NO, max_elements, time_budget_ms), out, cap); });
    } @catch (NSException *ex) { return BF_ERR; } }
}

int64_t bf_ax_focused_context(uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        return onAX(^{ return json(capture(YES, 0, 0), out, cap); });
    } @catch (NSException *ex) { return BF_ERR; } }
}

int64_t bf_ax_revalidate(uint64_t snapshot_id, uint64_t element_id, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        return onAX(^{
            AXUIElementRef el = lookup(snapshot_id, element_id);
            return json(describe(el, snapshot_id, element_id, nil), out, cap);
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}

int64_t bf_ax_hit_test(double x, double y, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        return onAX(^int64_t{
            if (protectedApp(NSWorkspace.sharedWorkspace.frontmostApplication)) return BF_AX_UNAVAILABLE;
            __attribute__((objc_precise_lifetime)) id system = CFBridgingRelease(AXUIElementCreateSystemWide());
            AXUIElementRef raw = NULL;
            if (AXUIElementCopyElementAtPosition(element(system), x, y, &raw) != kAXErrorSuccess) return BF_AX_UNAVAILABLE;
            __attribute__((objc_precise_lifetime)) id hit = CFBridgingRelease(raw);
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
            return json(describe(element(hit), snapshot, index + 1, nil), out, cap);
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}

int64_t bf_ax_cursor_element(uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        CGEventRef event = CGEventCreate(NULL);
        if (!event) return BF_ERR;
        CGPoint cursor = CGEventGetLocation(event);
        CFRelease(event);
        return bf_ax_hit_test(cursor.x, cursor.y, out, cap);
    } @catch (NSException *ex) { return BF_ERR; } }
}

static int32_t pressElement(AXUIElementRef el, uint64_t epoch) {
    if (bf_input_epoch() != epoch) return BF_EPOCH_STALE;
    if (!readable(el)) return BF_AX_UNAVAILABLE;
    if (bf_input_epoch() != epoch) return BF_EPOCH_STALE;
    AXError status = AXUIElementPerformAction(el, kAXPressAction);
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
            if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
            AXError status = AXUIElementSetAttributeValue(el, kAXValueAttribute, (__bridge CFStringRef)value);
            return status == kAXErrorSuccess ? BF_OK : BF_AX_UNAVAILABLE;
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}

static id menuItem(AXUIElementRef root, NSString *title, int depth, uint64_t epoch) {
    if (depth < 0 || !readable(root)) return nil;
    for (id child in children(root)) {
        if (bf_input_epoch() != epoch) break;
        AXUIElementRef el = element(child);
        if (!readable(el)) continue;
        BOOL menu = [stringValue(attribute(el, kAXRoleAttribute)) isEqualToString:@"AXMenu"];
        if (!menu && [stringValue(attribute(el, kAXTitleAttribute)) caseInsensitiveCompare:title] == NSOrderedSame) return child;
        id found = menuItem(el, title, depth - 1, epoch);
        if (found) return found;
    }
    return nil;
}

int32_t bf_ax_invoke_menu(const uint8_t *name, size_t name_len, uint64_t expected_epoch) {
    @autoreleasepool { @try {
        if (!name || !name_len) return BF_ERR;
        NSString *title = [[NSString alloc] initWithBytes:name length:name_len encoding:NSUTF8StringEncoding];
        if (!title) return BF_ERR;
        return (int32_t)onAX(^int64_t{
            if (bf_input_epoch() != expected_epoch) return BF_EPOCH_STALE;
            NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
            if (protectedApp(front)) return BF_AX_UNAVAILABLE;
            __attribute__((objc_precise_lifetime)) id app = CFBridgingRelease(AXUIElementCreateApplication(front.processIdentifier));
            __attribute__((objc_precise_lifetime)) id bar = attribute(element(app), kAXMenuBarAttribute);
            // Each of the two menu levels has an AXMenuItem and an AXMenu container.
            __attribute__((objc_precise_lifetime)) id item = menuItem(element(bar), title, 4, expected_epoch);
            return pressElement(element(item), expected_epoch);
        });
    } @catch (NSException *ex) { return BF_ERR; } }
}
