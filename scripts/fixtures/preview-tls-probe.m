// CI-only isolated binary. It compiles the same transfer implementation as
// AOM, with a per-handle test CA. Nothing here is linked into the app; the
// shipping client has no trust override, test environment flag or test root.
#import <Foundation/Foundation.h>
#import <curl/curl.h>

static const char *fixtureRoot = NULL;
static CURL *fixtureEasyInit(void) {
    CURL *handle = curl_easy_init();
    if (handle && fixtureRoot && curl_easy_setopt(handle, CURLOPT_CAINFO, fixtureRoot) != CURLE_OK) {
        curl_easy_cleanup(handle);
        return NULL;
    }
    return handle;
}
#define curl_easy_init() fixtureEasyInit()
#import "../../AOMMenuBarNative/AOMLinkHTTP.m"
#undef curl_easy_init

static AOMLinkHTTPReply *fetch(NSURL *url, NSInteger port, uint32_t limit, BOOL *approved) {
    __block BOOL observed = NO;
    AOMLinkHTTPReply *reply = [AOMLinkHTTP readURL:url host:url.host port:port addresses:@[@"127.0.0.1"]
                                            accept:@"text/html" limit:limit timeoutMS:4000
                                           permits:^BOOL(NSString *peer, NSInteger peerPort) {
        BOOL exact = [peer isEqualToString:@"127.0.0.1"] && peerPort == port;
        observed |= exact;
        return exact;
    } cancelled:^BOOL { return NO; }];
    *approved = observed;
    return reply;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSInteger port = [[NSString stringWithUTF8String:argv[1]] integerValue];
        if (port <= 0 || port > 65535) return 2;
        NSString *origin = [NSString stringWithFormat:@"https://aom-preview.invalid:%ld", (long)port];
        NSURL *first = [NSURL URLWithString:[origin stringByAppendingString:@"/first"]];
        NSString *second = [origin stringByAppendingString:@"/page"];
        BOOL approved = NO;
        // Default system trust must not admit our freshly minted certificate.
        if (fetch(first, port, 512, &approved) || !approved) return 3;
        fixtureRoot = argv[2];
        NSURL *mismatch = [NSURL URLWithString:[NSString stringWithFormat:@"https://wrong.invalid:%ld/", (long)port]];
        if (fetch(mismatch, port, 512, &approved) || !approved) return 4;
        // Exactly one hop per call; follow the returned URL as a freshly
        // approved hop. The server observes Host/SNI at both ends.
        AOMLinkHTTPReply *redirect = fetch(first, port, 512, &approved);
        if (!approved || redirect.status != 302 || ![redirect.location isEqualToString:second]) return 5;
        AOMLinkHTTPReply *page = fetch([NSURL URLWithString:redirect.location], port, 512, &approved);
        NSData *body = [@"<title>CI fixture</title>" dataUsingEncoding:NSUTF8StringEncoding];
        if (!approved || page.status != 200 || ![page.contentType isEqualToString:@"text/html"] ||
            ![page.body isEqualToData:body]) return 6;
        AOMLinkHTTPReply *limited = fetch([NSURL URLWithString:[origin stringByAppendingString:@"/bounded"]], port, 64, &approved);
        NSData *sixtyFour = [[@"" stringByPaddingToLength:64 withString:@"A" startingAtIndex:0] dataUsingEncoding:NSUTF8StringEncoding];
        if (!approved || limited.status != 200 || ![limited.body isEqualToData:sixtyFour]) return 7;
        return 0;
    }
}
