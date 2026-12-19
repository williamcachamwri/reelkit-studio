#import <Foundation/Foundation.h>
#import <objc/runtime.h>
enum { RKReels=1, RKFeed=2, RKWatch=4, RKStories=8, RKAll=15 };
BOOL RKOn(unsigned bit);
void RKSet(unsigned mask);
void RKInstall(void);
BOOL RKReplace(Class cls, const char *name, const char *encoding, IMP replacement, IMP *saved);
BOOL RKMatch(id receiver,const char *name,const char *encoding);
