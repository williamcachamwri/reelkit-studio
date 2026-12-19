#import <Foundation/Foundation.h>
#include <assert.h>
extern NSString *RSCleanURL(NSString *);
extern NSString *RSCleanText(NSString *);
int main(void) { @autoreleasepool {
    NSDictionary *cases=@{
        @"https://www.facebook.com/reel/123?mibextid=q":@"https://www.facebook.com/reel/123",
        @"https://m.facebook.com/story.php?story_fbid=17&id=55&fbclid=a#x":@"https://m.facebook.com/story.php?story_fbid=17&id=55#x",
        @"https://www.facebook.com/groups/12/posts/21/?utm_source=test&comment_id=07&v=a%2Fb+z":@"https://www.facebook.com/groups/12/posts/21/?comment_id=07&v=a%2Fb+z",
        @"https://fb.watch/test/?fbclid=q&v=1&v=2":@"https://fb.watch/test/?v=1&v=2",
        @"https://www.facebook.com/zuck?mibextid=wwXIfr&rdid=abc":@"https://www.facebook.com/zuck",
        @"https://www.facebook.com/profile.php?id=1000123&sfnsn=mo&paipv=0&eav=xyz":@"https://www.facebook.com/profile.php?id=1000123",
        @"https://www.facebook.com/share/r/1AbCdEf/?mibextid=wwXIfr&wtsid=rdr_123":@"https://www.facebook.com/share/r/1AbCdEf/"
    };
    for (NSString *s in cases) {
        assert([RSCleanURL(s) isEqual:cases[s]]);
        assert([RSCleanURL(cases[s]) isEqual:cases[s]]);
    }
    assert([RSCleanText(@"Check https://www.facebook.com/share/r/1A/?mibextid=abc now") isEqual:@"Check https://www.facebook.com/share/r/1A/ now"]);
    assert([RSCleanText(@"Auth https://www.facebook.com/watch?v=1&token=x&fbclid=y") isEqual:@"Auth https://www.facebook.com/watch?v=1&token=x&fbclid=y"]);
    for (NSString *s in @[@"https://facebook.com.invalid/reels/12?fbclid=z",
        @"https://www.facebook.com/login/?fbclid=z",@"https://www.facebook.com/watch?v=1&signature=a&fbclid=b",
        @"https://www.facebook.com/reel/1#ok?fbclid=a",@"text https://facebook.com/reel/1?fbclid=x",
        @"https://www.facebook.com/watch?v=2&token=x&utm_medium=a",@"https://fbcdn.net/1.mp4?fbclid=q"])
        assert([RSCleanURL(s) isEqual:s]);
    puts("PASS link cleaner: public sharing, profiles, embedded text, preserved IDs, fragments, encoding, unrelated and signed URLs");
} }
