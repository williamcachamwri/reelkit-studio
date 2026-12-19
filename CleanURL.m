#import <Foundation/Foundation.h>
// Preserve byte-for-byte encoding of every non-tracking parameter, including
// order, repeated keys and fragments. Only ordinary Facebook share links qualify.
NSString *RSCleanURL(NSString *input) {
    if (![input isKindOfClass:NSString.class] || input.length>8192 ||
        ![input containsString:@"?"] || [input rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound) return input;
    NSURLComponents *c=[NSURLComponents componentsWithString:input];
    NSString *host=c.host.lowercaseString;
    if (![c.scheme.lowercaseString isEqual:@"https"] || c.user || c.password || c.port ||
        ![@[@"facebook.com",@"www.facebook.com",@"m.facebook.com",@"web.facebook.com",@"fb.watch",@"fb.com"] containsObject:host?:@""]) return input;
    NSString *path=c.path.lowercaseString;
    if (![host isEqual:@"fb.watch"] &&
        ![path hasPrefix:@"/reel/"] && ![path hasPrefix:@"/reels/"] &&
        ![path hasPrefix:@"/share/"] && ![path hasPrefix:@"/watch"] &&
        ![path hasPrefix:@"/story.php"] && ![path hasPrefix:@"/permalink.php"] &&
        ![path hasPrefix:@"/photo"] && ![path hasPrefix:@"/groups/"] &&
        ![path hasPrefix:@"/events/"] && ![path containsString:@"/posts/"] &&
        ![path containsString:@"/videos/"]) return input;
    NSRange q=[input rangeOfString:@"?"],hash=[input rangeOfString:@"#"];
    NSUInteger end=hash.location==NSNotFound?input.length:hash.location;
    if (end<=q.location+1) return input;
    NSString *raw=[input substringWithRange:NSMakeRange(q.location+1,end-q.location-1)];
    NSMutableArray *kept=[NSMutableArray array];BOOL changed=NO;
    for (NSString *pair in [raw componentsSeparatedByString:@"&"]) {
        NSString *key=[[[[pair componentsSeparatedByString:@"="] firstObject] stringByRemovingPercentEncoding] lowercaseString];
        if (!key || [@[@"sig",@"signature",@"access_token",@"token",@"code",@"state",@"auth",@"signed_request",@"expires",@"hmac",@"hash"] containsObject:key]) return input;
        if ([key hasPrefix:@"utm_"] || [@[@"fbclid",@"mibextid",@"__tn__",@"__cft__",@"__cft__[0]",@"refsrc",@"refid",@"_rdr",@"rdid"] containsObject:key]) changed=YES;
        else [kept addObject:pair];
    }
    if (!changed) return input;
    NSString *result=[NSString stringWithFormat:@"%@%@%@%@",[input substringToIndex:q.location],
        kept.count?@"?":@"",[kept componentsJoinedByString:@"&"],[input substringFromIndex:end]];
    return [NSURL URLWithString:result]?result:input;
}
