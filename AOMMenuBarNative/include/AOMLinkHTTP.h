#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A single direct HTTPS hop. No proxy, redirect, cookies, netrc or stored
/// credentials. The URL's hostname remains the Host header and TLS identity.
@interface AOMLinkHTTPReply : NSObject
@property(nonatomic, readonly, strong) NSData *body;
@property(nonatomic, readonly) NSInteger status;
@property(nonatomic, readonly, copy, nullable) NSString *contentType;
@property(nonatomic, readonly, copy, nullable) NSString *location;
@end

/// Runs synchronously on the caller's bounded background queue. The resolver
/// result is fixed for this easy handle; the actual address is checked again
/// *before opening each socket*, including any IPv4/IPv6 fallback.
@interface AOMLinkHTTP : NSObject
+ (nullable AOMLinkHTTPReply *)readURL:(NSURL *)url
                                  host:(NSString *)host
                                  port:(NSInteger)port
                             addresses:(NSArray<NSString *> *)addresses
                                accept:(NSString *)accept
                                 limit:(uint32_t)limit
                             timeoutMS:(NSInteger)timeoutMS
                               permits:(BOOL (^)(NSString *, NSInteger))permits
                             cancelled:(BOOL (^)(void))cancelled
    NS_SWIFT_NAME(read(_:host:port:addresses:accept:limit:timeoutMS:permits:cancelled:));
@end

NS_ASSUME_NONNULL_END
