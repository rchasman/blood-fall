#import "bf.h"
#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <time.h>

#if !__has_feature(objc_arc)
#error "bf_core.m requires ARC"
#endif

uint64_t bf_now_ms(void) {
    @autoreleasepool { @try {
        return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000ULL;
    } @catch (NSException *ex) { return 0; } }
}

void bf_sleep_ms(uint64_t ms) {
    @autoreleasepool { @try {
        uint64_t end = bf_now_ms() + ms;
        while (bf_now_ms() < end) {
            bf_ui_pump();
            uint64_t rem = end - bf_now_ms();
            uint64_t slice = rem > 16 ? 16 : rem;
            if (slice > 0) usleep((useconds_t)(slice * 1000));
        }
    } @catch (NSException *ex) { return; } }
}

int32_t bf_is_password_manager_bundle(const char *bundle_id) {
    @autoreleasepool { @try {
        if (!bundle_id) return 0;
        NSString *bundle = [NSString stringWithUTF8String:bundle_id].lowercaseString;
        for (NSString *part in @[@"1password", @"bitwarden", @"keepassxc", @"dashlane", @"lastpass",
                                 @"proton.pass", @"keychainaccess", @"com.apple.passwords"]) {
            if ([bundle containsString:part]) return 1;
        }
        return 0;
    } @catch (NSException *ex) { return BF_ERR; } }
}

int64_t bf_read_app_notes(const uint8_t *bundle_id, size_t len, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        if (!bundle_id || !len || len > 128 || bundle_id[0] == '.') return 0;
        for (size_t i = 0; i < len; ++i) {
            uint8_t c = bundle_id[i];
            if (c == '.' && i && bundle_id[i - 1] == '.') return 0;
            if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
                  c == '.' || c == '_' || c == '-')) return 0;
        }
        NSString *bundle = [[NSString alloc] initWithBytes:bundle_id length:len encoding:NSASCIIStringEncoding];
        NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@".config/blood-fall/notes/%@.md", bundle]];
        int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
        if (fd < 0) return 0;
        struct stat st;
        uint8_t bytes[4096];
        ssize_t count = 0;
        if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode)) count = read(fd, bytes, sizeof(bytes));
        close(fd);
        if (count <= 0) return 0;
        NSString *text = [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
        // A 4096-byte read can split the last UTF-8 scalar.
        if (!text && count == sizeof(bytes)) {
            for (size_t cut = 1; cut <= 3 && !text; ++cut) {
                text = [[NSString alloc] initWithBytes:bytes length:count - cut encoding:NSUTF8StringEncoding];
            }
        }
        text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!text.length || [text containsString:@"sk-"] || [text containsString:@"AIza"] ||
            [text containsString:@"gho_"] || [text containsString:@"BEGIN PRIVATE KEY"]) return 0;
        NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
        const uint8_t *data = utf8.bytes;
        size_t size = MIN(utf8.length, 600UL);
        while (size && size < utf8.length && (data[size] & 0xc0) == 0x80) --size;
        if (!out || cap < size) return -(int64_t)size;
        memcpy(out, data, size);
        return (int64_t)size;
    } @catch (NSException *ex) { return 0; } }
}

void bf_get_permissions(bf_perms *out) {
    @autoreleasepool { @try {
        if (!out) return;
        *out = (bf_perms){0};
        out->accessibility = AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{@"AXTrustedCheckOptionPrompt": @NO});
        out->screen_recording = CGPreflightScreenCaptureAccess();
        out->microphone = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized;
        out->speech_recognition = SFSpeechRecognizer.authorizationStatus == SFSpeechRecognizerAuthorizationStatusAuthorized;
    } @catch (NSException *ex) { return; } }
}

int32_t bf_is_app_bundle(void) {
    @autoreleasepool { @try {
        NSString *path = NSBundle.mainBundle.bundlePath;
        return (path && [path hasSuffix:@".app"]) ? 1 : 0;
    } @catch (NSException *ex) { return 0; } }
}
