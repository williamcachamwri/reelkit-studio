#import "DownloadPolicy.h"
#include <assert.h>
static void check(const char *bytes, NSString *expected) {
    assert([RSFileType([NSData dataWithBytes:bytes length:12]) isEqual:expected]);
}
int main(void) {
    @autoreleasepool {
        assert(RSFileURL(@"https://video.fna.fbcdn.net/test.mp4?x=1"));
        assert(RSFileURL([NSURL URLWithString:@"https://fbcdn.net/path"]));
        for (NSString *v in @[@"http://fbcdn.net/a",@"https://notfbcdn.net/example",
            @"https://fbcdn.net.not-example.com/z",@"file:///secret",
            @"https://fbcdn.net:3000/file",@"https://name@fbcdn.net/path",
            @"https://fbcdn.net/stream.M3U8?xyz",@"https://fbcdn.net/videos/a.mpd"])
            assert(!RSFileURL(v));
        assert(!RSFileURL(NSNull.null) && !RSFileURL(nil));
        assert(!RSFileType([NSData data]));
        assert(!RSFileType([@"<html>bad response</html>" dataUsingEncoding:NSUTF8StringEncoding]));
        check("....ftypmp42",@"mp4");check("....ftypisom",@"mp4");
        check("RIFF....WEBP",@"webp");check("....ftypheic",@"heic");
        check("\377\330\377.........",@"jpg");check("\211PNG\r\n\032\n....",@"png");
        puts("PASS direct media source + file detection");
    }
}
