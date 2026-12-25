#import <Foundation/Foundation.h>
#include <math.h>

static NSString *setting(NSString *name) {
    NSString *value = NSProcessInfo.processInfo.environment[name];
    if (value.length) return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *path = [@"~/.config/blood-fall/env" stringByExpandingTildeInPath];
    NSString *file = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSString *prefix = [name stringByAppendingString:@"="];
    for (NSString *rawLine in [file componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([line hasPrefix:@"export "]) line = [[line substringFromIndex:7] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([line hasPrefix:prefix]) return [[line substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:
                                            [NSCharacterSet characterSetWithCharactersInString:@" \t\"'"]];
    }
    return nil;
}

NSString *gatewayKey(void) {
    static NSString *key;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ key = setting(@"AI_GATEWAY_API_KEY"); });
    return key;
}

int32_t bf_ws_stt_enabled(void) {
    static BOOL enabled;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ enabled = [setting(@"BLOODFALL_STT") isEqualToString:@"mai-streaming"] && gatewayKey().length; });
    return enabled;
}

@interface BFWsSttSession : NSObject {
    dispatch_queue_t _queue;
    NSURLSessionWebSocketTask *_socket;
    dispatch_source_t _deadline;
    void (^_partial)(NSString *);
    void (^_final)(NSString *);
    dispatch_block_t _error;
    NSString *_committed, *_latest;
    NSUInteger _revision;
}
@end

@implementation BFWsSttSession
- (instancetype)init {
    if ((self = [super init])) _queue = dispatch_queue_create("bloodfall.mai", DISPATCH_QUEUE_SERIAL);
    return self;
}

- (void)finish:(NSString *)text {
    if (_deadline) {
        dispatch_source_cancel(_deadline);
        _deadline = nil;
    }
    [_socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
    _socket = nil;
    _partial = nil;
    if (_final && text.length) _final(text);
    else if (_error) _error();
    _final = nil;
    _error = nil;
}

- (void)close {
    dispatch_async(_queue, ^{
        self->_final = nil;
        self->_error = nil;
        [self finish:nil];
    });
}

- (void)acceptText:(NSString *)text delta:(BOOL)delta final:(BOOL)final {
    // MAI commits a prefix as deltas, then revises only the uncommitted suffix.
    NSString *combined = [(_committed ?: @"") stringByAppendingString:text];
    if (delta) {
        _committed = combined;
        if ([_latest hasPrefix:combined] && ![_latest isEqualToString:combined]) return;
    }
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return;
    _latest = final ? text : combined;
    if (final) return;
    NSUInteger revision = ++_revision;
    _partial(_latest);
    if (!_final) return;
    // The gateway can leave the socket open after end. Close on a settled
    // post-end update, never on a stale partial from before VAD end.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 550 * NSEC_PER_MSEC), _queue, ^{
        if (self->_socket && self->_revision == revision) [self finish:self->_latest];
    });
}

- (void)receive {
    [_socket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        dispatch_async(self->_queue, ^{
            if (!self->_socket) return;
            if (error || !message) {
                BOOL normal = self->_socket.closeCode == NSURLSessionWebSocketCloseCodeNormalClosure;
                [self finish:normal ? self->_latest : nil];
                return;
            }
            NSData *data = message.data ?: [message.string dataUsingEncoding:NSUTF8StringEncoding];
            id event = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if (![event isKindOfClass:NSDictionary.class] || [event[@"type"] isEqual:@"error"]) {
                [self finish:nil];
                return;
            }
            NSString *type = event[@"type"];
            BOOL final = [type isEqual:@"transcript-final"];
            BOOL delta = [type isEqual:@"transcript-delta"];
            if (final || delta || [type isEqual:@"transcript-partial"]) {
                NSString *text = event[@"text"] ?: event[@"delta"];
                if ([text isKindOfClass:NSString.class] && text.length) {
                    [self acceptText:text delta:delta final:final];
                }
            }
            if (self->_final && (final || [type isEqual:@"finish"] || [type isEqual:@"stream-end"])) {
                [self finish:self->_latest];
                return;
            }
            [self receive];
        });
    }];
}

- (void)send:(NSURLSessionWebSocketMessage *)message {
    [_socket sendMessage:message completionHandler:^(NSError *error) {
        if (error) dispatch_async(self->_queue, ^{ [self finish:nil]; });
    }];
}

- (void)startWithApiKey:(NSString *)key onPartial:(void (^)(NSString *))partial {
    dispatch_async(_queue, ^{
        NSString *model = setting(@"BLOODFALL_STT_MODEL");
        if (!model.length) model = @"microsoft/mai-transcribe-2-streaming";
        NSCharacterSet *unreserved = [NSCharacterSet characterSetWithCharactersInString:
                                      @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._~-"];
        NSString *encoded = [model stringByAddingPercentEncodingWithAllowedCharacters:unreserved];
        NSString *url = [@"wss://ai-gateway.vercel.sh/v4/ai/transcription-model?ai-model-id=" stringByAppendingString:encoded];
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
        [request setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
        [request setValue:@"0.0.1" forHTTPHeaderField:@"ai-gateway-protocol-version"];
        [request setValue:@"4" forHTTPHeaderField:@"ai-transcription-model-specification-version"];
        self->_partial = [partial copy];
        self->_socket = [NSURLSession.sharedSession webSocketTaskWithRequest:request];
        [self->_socket resume];
        [self send:[[NSURLSessionWebSocketMessage alloc] initWithString:
                    @"{\"type\":\"transcription-stream.start\",\"inputAudioFormat\":{\"type\":\"audio/pcm\",\"rate\":16000}}"]];
        [self receive];
    });
}

- (void)sendFloat16k:(const float *)samples count:(size_t)count {
    NSMutableData *data = [NSMutableData dataWithLength:count * sizeof(int16_t)];
    int16_t *pcm = data.mutableBytes;
    for (size_t i = 0; i < count; ++i) pcm[i] = lrintf(fminf(32767, fmaxf(-32768, samples[i] * 32768)));
    dispatch_async(_queue, ^{
        if (self->_socket) [self send:[[NSURLSessionWebSocketMessage alloc] initWithData:data]];
    });
}

// A failure before VAD end still needs the remainder of the utterance for Whisper.
- (void)endUtterance:(void (^)(NSString *))final onError:(dispatch_block_t)error {
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, 2500 * NSEC_PER_MSEC);
    dispatch_async(_queue, ^{
        if (!self->_socket) { error(); return; }
        self->_final = [final copy];
        self->_error = [error copy];
        // Flush the streaming decoder with trailing silence before ending input.
        static const int16_t silence[1600];
        NSData *quiet = [NSData dataWithBytes:silence length:sizeof(silence)];
        for (int i = 0; i < 8; ++i) [self send:[[NSURLSessionWebSocketMessage alloc] initWithData:quiet]];
        [self send:[[NSURLSessionWebSocketMessage alloc] initWithString:@"{\"type\":\"transcription-stream.end\"}"]];
        self->_deadline = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, self->_queue);
        dispatch_source_set_timer(self->_deadline, deadline, DISPATCH_TIME_FOREVER, 0);
        __weak BFWsSttSession *weakSession = self;
        dispatch_source_set_event_handler(self->_deadline, ^{ [weakSession finish:nil]; });
        dispatch_resume(self->_deadline);
    });
}
@end
