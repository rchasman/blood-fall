#import "bf.h"
#import <Foundation/Foundation.h>

#if !__has_feature(objc_arc)
#error "bf_net.m requires ARC"
#endif

@interface BFRequest : NSObject
@property NSCondition *condition;
@property NSMutableArray<NSData *> *chunks;
@property NSURLSessionDataTask *task;
@property int32_t status;
@property int32_t terminal;
@property NSUInteger buffered;
@property BOOL paused;
@end
@implementation BFRequest
@end

@interface BFSession : NSObject <NSURLSessionDataDelegate>
@property NSURLSession *session;
@property NSMutableDictionary<NSNumber *, BFRequest *> *requests;
@end

@implementation BFSession
- (instancetype)init {
    if ((self = [super init])) {
        _requests = [NSMutableDictionary dictionary];
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.HTTPMaximumConnectionsPerHost = 4;
        config.timeoutIntervalForRequest = 15.0;
        config.timeoutIntervalForResource = 25.0;
        config.URLCache = nil;
        _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    }
    return self;
}
- (BFRequest *)request:(NSUInteger)identifier remove:(BOOL)remove {
    @synchronized (self) {
        BFRequest *request = _requests[@(identifier)];
        if (remove) [_requests removeObjectForKey:@(identifier)];
        return request;
    }
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
    BFRequest *request = [self request:task.taskIdentifier remove:NO];
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
    BOOL success = request && status >= 200 && status < 300;
    [request.condition lock];
    request.status = (int32_t)status;
    if (!success) request.terminal = 3;
    [request.condition broadcast];
    [request.condition unlock];
    handler(success ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    BFRequest *request = [self request:task.taskIdentifier remove:NO];
    if (!request || !data.length) return;
    [request.condition lock];
    if (!request.terminal) {
        // Bound in-flight callbacks too. Never block the shared session delegate queue.
        if (request.chunks.count >= 128 || data.length > 8388608 - request.buffered) {
            request.terminal = 3;
            [task cancel];
        } else {
            [request.chunks addObject:data.copy];
            request.buffered += data.length;
            if (!request.paused && (request.chunks.count >= 64 || request.buffered >= 4194304)) {
                request.paused = YES;
                [task suspend];
            }
        }
        [request.condition broadcast];
    }
    [request.condition unlock];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    BFRequest *request = [self request:task.taskIdentifier remove:NO];
    [request.condition lock];
    if (!request.terminal) request.terminal = error ? 3 : 2;
    [request.condition broadcast];
    [request.condition unlock];
}
@end

static BFSession *client(void) {
    static dispatch_once_t once;
    static BFSession *session;
    dispatch_once(&once, ^{ session = [BFSession new]; });
    return session;
}

uint64_t bf_http_stream_start(const uint8_t *url, size_t url_len, const uint8_t *headers_json,
                              size_t headers_len, const uint8_t *body, size_t body_len) {
    @autoreleasepool { @try {
        if (!url || (headers_len && !headers_json) || (body_len && !body)) return 0;
        NSString *address = [[NSString alloc] initWithBytes:url length:url_len encoding:NSUTF8StringEncoding];
        NSURL *endpoint = [NSURL URLWithString:address];
        if (!endpoint.host.length || ![@[@"http", @"https"] containsObject:endpoint.scheme.lowercaseString]) return 0;
        NSDictionary *headers = @{};
        if (headers_len) {
            NSData *json = [NSData dataWithBytes:headers_json length:headers_len];
            headers = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
            if (![headers isKindOfClass:NSDictionary.class]) return 0;
        }
        NSMutableURLRequest *message = [NSMutableURLRequest requestWithURL:endpoint];
        for (NSString *key in headers) {
            if (![headers[key] isKindOfClass:NSString.class]) return 0;
            [message setValue:headers[key] forHTTPHeaderField:key];
        }
        if (body_len) {
            message.HTTPMethod = @"POST";
            message.HTTPBody = [NSData dataWithBytes:body length:body_len];
        }
        BFSession *session = client();
        BFRequest *request = [BFRequest new];
        request.chunks = [NSMutableArray array];
        request.condition = [NSCondition new];
        request.task = [session.session dataTaskWithRequest:message];
        NSUInteger identifier = request.task.taskIdentifier;
        @synchronized (session) { session.requests[@(identifier)] = request; }
        [request.task resume];
        return identifier;
    } @catch (NSException *ex) { return 0; } }
}

int64_t bf_http_stream_poll(uint64_t request_id, uint64_t timeout_ms, int32_t *state_out,
                            int32_t *http_status_out, uint8_t *out, size_t cap) {
    @autoreleasepool { @try {
        if (!state_out || !http_status_out) return BF_ERR;
        *state_out = 3;
        *http_status_out = 0;
        BFRequest *request = [client() request:request_id remove:NO];
        if (!request) return BF_ERR;
        uint64_t start = bf_now_ms();
        [request.condition lock];
        @try {
            while (!request.chunks.count && !request.terminal && timeout_ms) {
                uint64_t elapsed = bf_now_ms() - start;
                if (elapsed >= timeout_ms) break;
                uint64_t rem = timeout_ms - elapsed;
                uint64_t slice = rem > 16 ? 16 : rem;
                NSDate *until = [NSDate dateWithTimeIntervalSinceNow:slice / 1000.0];
                [request.condition waitUntilDate:until];
                if (!request.chunks.count && !request.terminal) {
                    [request.condition unlock];
                    bf_ui_pump();
                    [request.condition lock];
                }
            }
            *http_status_out = request.status;
            NSData *chunk = request.chunks.firstObject;
            if (!chunk) {
                *state_out = request.terminal;
                if (request.terminal) [client() request:request_id remove:YES];
                return 0;
            }
            *state_out = 1;
            if (chunk.length > cap) return -(int64_t)chunk.length;
            if (!out) return BF_ERR;
            memcpy(out, chunk.bytes, chunk.length);
            [request.chunks removeObjectAtIndex:0];
            request.buffered -= chunk.length;
            if (request.paused && request.chunks.count < 32 && request.buffered < 2097152) {
                request.paused = NO;
                [request.task resume];
            }
            return chunk.length;
        } @finally { [request.condition unlock]; }
    } @catch (NSException *ex) { return BF_ERR; } }
}

void bf_http_stream_cancel(uint64_t request_id) {
    @autoreleasepool { @try {
        BFRequest *request = [client() request:request_id remove:YES];
        [request.condition lock];
        request.terminal = 3;
        [request.chunks removeAllObjects];
        [request.condition broadcast];
        [request.condition unlock];
        [request.task cancel];
    } @catch (NSException *ex) { return; } }
}
