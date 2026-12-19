#import <Foundation/Foundation.h>
// Preserve byte-for-byte encoding of every non-tracking parameter, including
// order, repeated keys and fragments. Exclude auth/sensitive paths and signed URLs.
static BOOL isTrackingParam(NSString *key) {
    if (!key.length) return NO;
    if ([key hasPrefix:@"utm_"] || [key hasPrefix:@"__cft__"]) return YES;
    static NSSet<NSString *> *params;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        params=[NSSet setWithArray:@[
            @"fbclid",@"mibextid",@"__tn__",@"refsrc",@"refid",@"_rdr",@"rdid",
            @"sfnsn",@"paipv",@"eav",@"wtsid",@"fs",@"ref",@"from_xma_click",
            @"hrc",@"notif_id",@"notif_t",@"aref",@"source",@"entry_point",
            @"share_url",@"s",@"app",@"locale"]];
    });
    return [params containsObject:key];
}
NSString *RSCleanURL(NSString *input) {
    if (![input isKindOfClass:NSString.class] || input.length>8192 ||
        ![input containsString:@"?"] || [input rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound) return input;
    NSURLComponents *c=[NSURLComponents componentsWithString:input];
    NSString *host=c.host.lowercaseString;
    if (![c.scheme.lowercaseString isEqual:@"https"] || c.user || c.password || c.port ||
        ![@[@"facebook.com",@"www.facebook.com",@"m.facebook.com",@"web.facebook.com",@"mbasic.facebook.com",@"fb.watch",@"fb.com"] containsObject:host?:@""]) return input;
    NSString *path=c.path.lowercaseString ?: @"/";
    for (NSString *blocked in @[@"/login",@"/logout",@"/recover",@"/checkpoint",@"/dialog",@"/oauth",@"/two_step",@"/confirm",@"/reset",@"/ajax",@"/api/"]) {
        if ([path hasPrefix:blocked]) return input;
    }
    NSRange q=[input rangeOfString:@"?"],hash=[input rangeOfString:@"#"];
    NSUInteger end=hash.location==NSNotFound?input.length:hash.location;
    if (end<=q.location+1) return input;
    NSString *raw=[input substringWithRange:NSMakeRange(q.location+1,end-q.location-1)];
    NSMutableArray *kept=[NSMutableArray array];BOOL changed=NO;
    for (NSString *pair in [raw componentsSeparatedByString:@"&"]) {
        NSString *key=[[[[pair componentsSeparatedByString:@"="] firstObject] stringByRemovingPercentEncoding] lowercaseString];
        if (!key || [@[@"sig",@"signature",@"access_token",@"token",@"code",@"state",@"auth",@"signed_request",@"expires",@"hmac",@"hash"] containsObject:key]) return input;
        if (isTrackingParam(key)) changed=YES;
        else [kept addObject:pair];
    }
    if (!changed) return input;
    NSString *result=[NSString stringWithFormat:@"%@%@%@%@",[input substringToIndex:q.location],
        kept.count?@"?":@"",[kept componentsJoinedByString:@"&"],[input substringFromIndex:end]];
    return [NSURL URLWithString:result]?result:input;
}
NSString *RSCleanText(NSString *input) {
    if (![input isKindOfClass:NSString.class] || !input.length || input.length>16384) return input;
    if (![input containsString:@"?"]) return input;
    if ([input rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location==NSNotFound)
        return RSCleanURL(input);
    static NSRegularExpression *regex;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        regex=[NSRegularExpression regularExpressionWithPattern:@"https://(?:[a-z0-9-]+\\.)?(?:facebook\\.com|fb\\.watch|fb\\.com)/[^\\s\"'<>]+"
            options:NSRegularExpressionCaseInsensitive error:nil];
    });
    if (!regex) return input;
    NSArray<NSTextCheckingResult *> *matches=[regex matchesInString:input options:0 range:NSMakeRange(0,input.length)];
    if (!matches.count) return input;
    NSMutableString *out=nil;
    for (NSTextCheckingResult *m in matches.reverseObjectEnumerator) {
        NSString *orig=[input substringWithRange:m.range];
        NSString *clean=RSCleanURL(orig);
        if (![clean isEqual:orig]) {
            if (!out) out=input.mutableCopy;
            [out replaceCharactersInRange:m.range withString:clean];
        }
    }
    return out ?: input;
}
