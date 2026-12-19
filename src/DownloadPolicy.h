#pragma once
#import <Foundation/Foundation.h>
#include <string.h>

// Only direct downloadable media from Facebook's own delivery hosts.
// Never forward cookies, credentials, request headers or a browser session.
static inline NSURL *RSFileURL(id value) {
    NSURL *url=[value isKindOfClass:NSURL.class]?value:
        ([value isKindOfClass:NSString.class]?[NSURL URLWithString:value]:nil);
    if (![url.scheme.lowercaseString isEqualToString:@"https"] || url.user || url.password ||
        (url.port && url.port.integerValue!=443)) return nil;
    NSString *host=url.host.lowercaseString;
    if (!host.length || [@[@"mpd",@"m3u8",@"m3u",@"m4s",@"ts"] containsObject:url.pathExtension.lowercaseString]) return nil;
    for (NSString *domain in @[@"fbcdn.net",@"facebook.com",@"fbsbx.com",@"cdninstagram.com",@"fbcdn.com"])
        if ([host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]]) return url;
    return nil;
}
static inline NSString *RSFileType(NSData *header) {
    if (header.length<12) return nil;
    const unsigned char *b=header.bytes;
    if (b[0]==0xff && b[1]==0xd8 && b[2]==0xff) return @"jpg";
    if (!memcmp(b,"\211PNG\r\n\032\n",8)) return @"png";
    if (!memcmp(b,"RIFF",4) && !memcmp(b+8,"WEBP",4)) return @"webp";
    if (!memcmp(b,"GIF89a",6) || !memcmp(b,"GIF87a",6)) return @"gif";
    if (memcmp(b+4,"ftyp",4)) return nil;
    if (!memcmp(b+8,"heic",4) || !memcmp(b+8,"mif1",4)) return @"heic";
    if (!memcmp(b+8,"avif",4)) return @"avif";
    if (!memcmp(b+8,"qt  ",4)) return @"mov";
    if (!memcmp(b+8,"iso",3) || !memcmp(b+8,"mp4",3) || !memcmp(b+8,"avc1",4) ||
        !memcmp(b+8,"M4V ",4) || !memcmp(b+8,"MSNV",4)) return @"mp4";
    return nil;
}
