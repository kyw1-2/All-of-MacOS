#import "AOMLinkHTTP.h"
#import <curl/curl.h>
#import <arpa/inet.h>
#import <netdb.h>
#import <fcntl.h>
#import <unistd.h>
#import <stdlib.h>
#import <dispatch/dispatch.h>

// libcurl and its headers are supplied by the macOS SDK. No bundled HTTP or
// TLS implementation. All options used here are available on macOS 14.
@interface AOMLinkHTTPReply ()
@property(nonatomic, readwrite, strong) NSData *body;
@property(nonatomic, readwrite) NSInteger status;
@property(nonatomic, readwrite, copy, nullable) NSString *contentType;
@property(nonatomic, readwrite, copy, nullable) NSString *location;
@end
@implementation AOMLinkHTTPReply
@end

@interface AOMLinkHTTPState : NSObject
@property(nonatomic, strong) NSMutableData *data;
@property(nonatomic) NSUInteger limit;
@property(nonatomic) BOOL full;
@property(nonatomic, copy) BOOL (^permits)(NSString *, NSInteger);
@property(nonatomic, copy) BOOL (^cancelled)(void);
@end
@implementation AOMLinkHTTPState
@end

static curl_socket_t openApproved(void *context, curlsocktype purpose, struct curl_sockaddr *address) {
    AOMLinkHTTPState *state = (__bridge AOMLinkHTTPState *)context;
    if (purpose != CURLSOCKTYPE_IPCXN || state.cancelled() ||
        (address->family != AF_INET && address->family != AF_INET6)) return CURL_SOCKET_BAD;
    char host[NI_MAXHOST], port[NI_MAXSERV];
    if (getnameinfo(&address->addr, (socklen_t)address->addrlen, host, sizeof(host), port, sizeof(port),
                    NI_NUMERICHOST | NI_NUMERICSERV) != 0) return CURL_SOCKET_BAD;
    NSString *peer = [NSString stringWithUTF8String:host];
    if (!peer || !state.permits(peer, strtol(port, NULL, 10))) return CURL_SOCKET_BAD;
    int fd = socket(address->family, address->socktype, address->protocol);
    if (fd >= 0 && fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) { close(fd); return CURL_SOCKET_BAD; }
    return fd;
}

static size_t receiveBody(char *bytes, size_t size, size_t count, void *context) {
    AOMLinkHTTPState *state = (__bridge AOMLinkHTTPState *)context;
    if (state.cancelled() || (size && count > SIZE_MAX / size)) return 0;
    size_t amount = size * count;
    size_t take = MIN(amount, state.limit - state.data.length);
    [state.data appendBytes:bytes length:take];
    if (state.data.length == state.limit) { state.full = YES; return 0; }
    return amount;
}

static int progress(void *context, curl_off_t total, curl_off_t received, curl_off_t upload, curl_off_t sent) {
    return ((__bridge AOMLinkHTTPState *)context).cancelled() ? 1 : 0;
}

@implementation AOMLinkHTTP
+ (AOMLinkHTTPReply *)readURL:(NSURL *)url host:(NSString *)host port:(NSInteger)port
                    addresses:(NSArray<NSString *> *)addresses accept:(NSString *)accept
                        limit:(uint32_t)limit timeoutMS:(NSInteger)timeoutMS
                      permits:(BOOL (^)(NSString *, NSInteger))permits cancelled:(BOOL (^)(void))cancelled {
    if (![url.scheme.lowercaseString isEqualToString:@"https"] || url.user || url.password ||
        ![url.host.lowercaseString isEqualToString:host] || port != (url.port ? url.port.integerValue : 443) ||
        !addresses.count || addresses.count > 32 || !host.length || limit == 0 || limit > (2U << 20) ||
        port < 1 || port > 65535 || timeoutMS < 1 || timeoutMS > 15000 || cancelled()) return nil;
    static dispatch_once_t once;
    static CURLcode global;
    dispatch_once(&once, ^{ global = curl_global_init(CURL_GLOBAL_DEFAULT); });
    if (global != CURLE_OK) return nil;

    NSMutableArray<NSString *> *literals = [NSMutableArray arrayWithCapacity:addresses.count];
    for (NSString *ip in addresses) {
        [literals addObject:[ip containsString:@":"] ? [NSString stringWithFormat:@"[%@]", ip] : ip];
    }
    NSString *rule = [NSString stringWithFormat:@"%@:%ld:%@", host, (long)port, [literals componentsJoinedByString:@","]];
    struct curl_slist *pins = curl_slist_append(NULL, rule.UTF8String);
    struct curl_slist *headers = curl_slist_append(NULL, [@"Accept: " stringByAppendingString:accept].UTF8String);
    CURL *handle = curl_easy_init();
    AOMLinkHTTPReply *reply = nil;
    __attribute__((objc_precise_lifetime)) AOMLinkHTTPState *state = nil;
    if (handle && pins && headers) {
        state = [AOMLinkHTTPState new];
        state.data = [NSMutableData data]; state.limit = limit;
        state.permits = permits; state.cancelled = cancelled;
        void *context = (__bridge void *)state;
        // If a protection or even the address pin cannot be applied, never
        // call perform. No redirect or proxy may make its own DNS decision.
#define SET(option, value) (curl_easy_setopt(handle, (option), (value)) == CURLE_OK)
        if (SET(CURLOPT_URL, url.absoluteString.UTF8String) && SET(CURLOPT_RESOLVE, pins)
            && SET(CURLOPT_PROTOCOLS_STR, "https") && SET(CURLOPT_PROXY, "")
            && SET(CURLOPT_DISALLOW_USERNAME_IN_URL, 1L) && SET(CURLOPT_FOLLOWLOCATION, 0L)
            && SET(CURLOPT_OPENSOCKETFUNCTION, openApproved) && SET(CURLOPT_OPENSOCKETDATA, context)
            && SET(CURLOPT_SSL_VERIFYHOST, 2L) && SET(CURLOPT_SSL_VERIFYPEER, 1L)
            && SET(CURLOPT_SSLVERSION, (long)CURL_SSLVERSION_TLSv1_2)
            // Original ATS transport required forward secrecy. Use common
            // macOS backend aliases for TLS 1.2; TLS 1.3 uses its own suites.
            && SET(CURLOPT_SSL_CIPHER_LIST, "ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES128-GCM-SHA256:"
                                           "ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-AES256-GCM-SHA384")
            && SET(CURLOPT_HTTPHEADER, headers) && SET(CURLOPT_ACCEPT_ENCODING, "")
            && SET(CURLOPT_TIMEOUT_MS, (long)timeoutMS) && SET(CURLOPT_CONNECTTIMEOUT_MS, MIN((long)timeoutMS, 8000L))
            && SET(CURLOPT_NOSIGNAL, 1L) && SET(CURLOPT_NOPROGRESS, 0L)
            && SET(CURLOPT_XFERINFOFUNCTION, progress) && SET(CURLOPT_XFERINFODATA, context)
            && SET(CURLOPT_WRITEFUNCTION, receiveBody) && SET(CURLOPT_WRITEDATA, context)) {
            CURLcode status = curl_easy_perform(handle);
            long code = 0; char *mime = NULL, *next = NULL;
            if (!cancelled() && (status == CURLE_OK || (status == CURLE_WRITE_ERROR && state.full))
                && curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &code) == CURLE_OK && code > 0) {
                curl_easy_getinfo(handle, CURLINFO_CONTENT_TYPE, &mime);
                curl_easy_getinfo(handle, CURLINFO_REDIRECT_URL, &next);
                reply = [AOMLinkHTTPReply new]; reply.status = code; reply.body = state.data;
                if (mime) reply.contentType = [NSString stringWithUTF8String:mime];
                if (next) reply.location = [NSString stringWithUTF8String:next];
            }
        }
#undef SET
    }
    if (handle) curl_easy_cleanup(handle);
    curl_slist_free_all(headers);
    curl_slist_free_all(pins);
    return reply;
}
@end
