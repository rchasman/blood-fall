#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <math.h>
#include <stdatomic.h>
#include <stddef.h>

// whisper.cpp 1.9.6 returns defaults by reference, but init and full still copy
// both records by value. Preserve the untouched suffixes, including padding.
typedef struct {
    bool use_gpu;
    uint8_t defaults[47];
} __attribute__((aligned(8))) BFContextParams;

typedef struct {
    int strategy, n_threads, n_max_text_ctx, offset_ms, duration_ms;
    bool translate, no_context, no_timestamps, single_segment;
    bool print_special, print_progress, print_realtime, print_timestamps;
    bool token_timestamps;
    float thold_pt, thold_ptsum;
    int max_len;
    bool split_on_word;
    int max_tokens;
    bool debug_mode;
    int audio_ctx;
    bool tdrz_enable;
    const char *suppress_regex, *initial_prompt;
    bool carry_initial_prompt;
    const int32_t *prompt_tokens;
    int prompt_n_tokens;
    const char *language;
    bool detect_language, suppress_blank;
    uint8_t defaults[190];
} BFFullParams;

_Static_assert(sizeof(BFContextParams) == 48 && sizeof(BFFullParams) == 304 &&
               offsetof(BFFullParams, initial_prompt) == 72 && offsetof(BFFullParams, language) == 104 &&
               offsetof(BFFullParams, suppress_blank) == 113, "Unexpected whisper.cpp ABI");

struct whisper_context;
static struct whisper_context *context;
static BFFullParams params;
static int (*full)(struct whisper_context *, BFFullParams, const float *, int);
static int (*segmentCount)(struct whisper_context *);
static const char *(*segmentText)(struct whisper_context *, int);
static float (*segmentNoSpeechProb)(struct whisper_context *, int);
static dispatch_queue_t queue;
static _Atomic bool ready;

static BOOL loadModel(void *lib, NSString *model) {
    const char *(*version)(void) = dlsym(lib, "whisper_version");
    if (!version || strcmp(version(), "1.9.6")) return NO;
    BFContextParams *(*contextDefaults)(void) = dlsym(lib, "whisper_context_default_params_by_ref");
    BFFullParams *(*fullDefaults)(int) = dlsym(lib, "whisper_full_default_params_by_ref");
    void (*freeContextParams)(BFContextParams *) = dlsym(lib, "whisper_free_context_params");
    void (*freeParams)(BFFullParams *) = dlsym(lib, "whisper_free_params");
    struct whisper_context *(*init)(const char *, BFContextParams) = dlsym(lib, "whisper_init_from_file_with_params");
    void (*release)(struct whisper_context *) = dlsym(lib, "whisper_free");
    full = dlsym(lib, "whisper_full");
    segmentCount = dlsym(lib, "whisper_full_n_segments");
    segmentText = dlsym(lib, "whisper_full_get_segment_text");
    segmentNoSpeechProb = dlsym(lib, "whisper_full_get_segment_no_speech_prob");
    if (!contextDefaults || !fullDefaults || !freeContextParams || !freeParams || !init || !release ||
        !full || !segmentCount || !segmentText) return NO;

    // Homebrew ships Metal and CPU as separate GGML plugins. Whisper aborts
    // inside model initialization if no CPU device has been registered.
    void (*loadBackends)(const char *) = dlsym(lib, "ggml_backend_load_all_from_path");
    void *(*device)(int) = dlsym(lib, "ggml_backend_dev_by_type");
    if (!device) return NO;
    if (!device(0) && loadBackends) {
        Dl_info info;
        if (!dladdr(loadBackends, &info)) return NO;
        NSString *root = @(info.dli_fname).stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
        loadBackends([root stringByAppendingPathComponent:@"libexec"].fileSystemRepresentation);
    }
    if (!device(0)) return NO;
    BFContextParams *options = contextDefaults();
    if (!options) return NO;
    options->use_gpu = true;
    context = init(model.fileSystemRepresentation, *options);
    freeContextParams(options);
    if (!context) return NO;
    BFFullParams *defaults = fullDefaults(0); // WHISPER_SAMPLING_GREEDY
    if (defaults) {
        params = *defaults;
        freeParams(defaults);
        params.n_threads = 4;
        params.language = "en";
        params.no_context = params.single_segment = params.suppress_blank = true;
        params.print_progress = params.print_realtime = params.print_special = params.print_timestamps = false;
        static const float silence[16000];
        if (full(context, params, silence, 16000) == 0 && atexit_b(^{
            atomic_store(&ready, false);
            dispatch_sync(queue, ^{
                release(context);
                context = NULL;
            });
        }) == 0) return YES;
    }
    release(context);
    context = NULL;
    return NO;
}

void bf_stt_warmup(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("bloodfall.whisper", DISPATCH_QUEUE_SERIAL);
        dispatch_async(queue, ^{
            @autoreleasepool {
                NSDictionary *env = NSProcessInfo.processInfo.environment;
                if ([env[@"BLOODFALL_STT"] isEqualToString:@"apple"]) return;
                NSString *configuredModel = env[@"BLOODFALL_WHISPER_MODEL"];
                NSArray<NSString *> *models = configuredModel ? @[configuredModel] : @[
                    @"~/.config/blood-fall/models/ggml-large-v3-turbo-q5_0.bin",
                    @"~/.config/blood-fall/models/ggml-small.en-q5_1.bin",
                    @"~/.config/blood-fall/models/ggml-base.en.bin"];
                NSString *override = env[@"BLOODFALL_WHISPER_LIB"];
                NSArray *paths = override ? @[override] : @[
                    @"/opt/homebrew/opt/whisper-cpp/lib/libwhisper.dylib", @"/usr/local/opt/whisper-cpp/lib/libwhisper.dylib",
                    @"/opt/homebrew/opt/whisper.cpp/lib/libwhisper.dylib", @"/usr/local/opt/whisper.cpp/lib/libwhisper.dylib",
                    @"/opt/homebrew/lib/libwhisper.dylib", @"/usr/local/lib/libwhisper.dylib"];
                for (NSString *path in paths) {
                    void *lib = dlopen(path.stringByExpandingTildeInPath.fileSystemRepresentation, RTLD_LAZY | RTLD_LOCAL);
                    if (!lib) continue;
                    for (NSString *candidate in models) {
                        NSString *model = candidate.stringByExpandingTildeInPath;
                        if (![NSFileManager.defaultManager isReadableFileAtPath:model]) continue;
                        if (loadModel(lib, model)) {
                            atomic_store(&ready, true);
                            return;
                        }
                    }
                    dlclose(lib);
                }
            }
        });
    });
}

void bf_stt_after_warmup(dispatch_block_t completion) {
    dispatch_async(queue, ^{ dispatch_async(dispatch_get_main_queue(), completion); });
}

int32_t bf_stt_available(void) { return atomic_load(&ready); }

static NSString *cleanTranscript(NSString *text) {
    NSString *pattern = @"(?i)\\[(blank_audio|inaudible|silence|music|clicking)\\]|\\((music|clicking|inaudible|silence)\\)";
    text = [text stringByReplacingOccurrencesOfString:pattern withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
    text = [text stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .,!?:;…-\"♪♫"]];
}

static NSString *transcribe(const float *samples, size_t count, NSString *biasPrompt, BOOL partial) {
    if (!samples || !count || count > INT_MAX || !bf_stt_available()) return nil;
    __block NSString *result;
    dispatch_sync(queue, ^{
        if (!context) return;
        BFFullParams request = params;
        if (partial) request.max_tokens = 24;
        /* Never inject initial_prompt: Whisper echoes prompt tails (e.g. "DevToo") on room noise. */
        (void)biasPrompt;
        request.initial_prompt = NULL;
        float peak = 0;
        for (size_t i = 0; i < count; ++i) peak = fmaxf(peak, fabsf(samples[i]));
        if (peak < 0.008f) return;
        float *normalized = NULL;
        if (peak > 0.01f && peak < 0.25f) {
            normalized = malloc(count * sizeof(float));
            if (!normalized) return;
            float gain = 0.55f / peak;
            for (size_t i = 0; i < count; ++i) normalized[i] = samples[i] * gain;
        }
        int status = full(context, request, normalized ?: samples, (int)count);
        free(normalized);
        if (status) return;
        NSMutableString *text = [NSMutableString string];
        int n = segmentCount(context);
        for (int i = 0; i < n; ++i) {
            if (segmentNoSpeechProb && segmentNoSpeechProb(context, i) >= 0.55f) continue;
            const char *segment = segmentText(context, i);
            if (segment) [text appendString:[NSString stringWithUTF8String:segment] ?: @""];
        }
        result = cleanTranscript(text);
    });
    return result;
}

NSString *bf_stt_transcribe_16k(const float *samples, size_t count, NSString *biasPrompt) {
    return transcribe(samples, count, biasPrompt, NO);
}

NSString *bf_stt_transcribe_partial_16k(const float *samples, size_t count, NSString *biasPrompt) {
    return transcribe(samples, count, biasPrompt, YES);
}
