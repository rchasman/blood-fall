#import "bf.h"
#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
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
