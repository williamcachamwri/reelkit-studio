#import "Studio.h"
extern NSString *RSCleanURL(NSString *);
static IMP textWrite,urlWrite,itemsWrite,optionsWrite;
static id cleaned(id value) {
    if ([value isKindOfClass:NSString.class]) return RSCleanURL(value);
    if ([value isKindOfClass:NSURL.class]) {
        NSString *url=[value absoluteString],*s=RSCleanURL(url);
        if (![url isEqual:s]) return [NSURL URLWithString:s]?:value;
    }
    return value;
}
static id filtered(NSArray *items) {
    if (![items isKindOfClass:NSArray.class] || items.count!=1 ||
        ![items.firstObject isKindOfClass:NSDictionary.class]) return items;
    NSDictionary *item=items.firstObject;
    NSMutableDictionary *replacement=nil;
    for (NSString *key in @[@"public.url",@"public.utf8-plain-text",@"public.text",@"public.plain-text"]) {
        id value=item[key];
        if (!value) continue;
        id copy=cleaned(value);
        if (copy!=value) {
            if (!replacement) replacement=item.mutableCopy;
            replacement[key]=copy;
        }
    }
    return replacement?@[replacement]:items;
}
static void setValue(id obj,SEL cmd,id value) {
    BOOL isItems=cmd==@selector(setItems:);
    IMP old=isItems?itemsWrite:cmd==@selector(setString:)?textWrite:urlWrite;
    if (RSOn(@"links")) value=isItems?filtered(value):cleaned(value);
    ((void(*)(id,SEL,id))old)(obj,cmd,value);
}
static void writeItems(id obj,SEL cmd,NSArray *values,NSDictionary *options) {
    ((void(*)(id,SEL,id,id))optionsWrite)(obj,cmd,RSOn(@"links")?filtered(values):values,options);
}
void RSInstallLinks(void) {
    // Observe only new values sent by this app. Never read the clipboard.
    Class pb=UIPasteboard.class;
    RKReplace(pb,"setURL:","v24@0:8@16",(IMP)setValue,&urlWrite);
    RKReplace(pb,"setString:","v24@0:8@16",(IMP)setValue,&textWrite);
    RKReplace(pb,"setItems:","v24@0:8@16",(IMP)setValue,&itemsWrite);
    RKReplace(pb,"setItems:options:","v32@0:8@16@24",(IMP)writeItems,&optionsWrite);
}
