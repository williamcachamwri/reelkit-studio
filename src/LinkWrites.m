#import "Studio.h"
extern NSString *RSCleanURL(NSString *);
extern NSString *RSCleanText(NSString *);

static NSMapTable<Class,NSValue *> *urlMap,*urlsMap,*textMap,*textsMap,*itemsMap,*optionsMap,*valTypeMap,*dataTypeMap;
static IMP lookupPbIMP(NSMapTable<Class,NSValue *> *map,id obj) {
    Class c=object_getClass(obj);
    while (c) {
        NSValue *v=[map objectForKey:c];
        if (v) return (IMP)v.pointerValue;
        c=class_getSuperclass(c);
    }
    return NULL;
}
static id cleaned(id value) {
    if ([value isKindOfClass:NSString.class]) return RSCleanText(value);
    if ([value isKindOfClass:NSURL.class]) {
        NSString *url=[value absoluteString],*s=RSCleanURL(url);
        if (![url isEqual:s]) return [NSURL URLWithString:s]?:value;
    }
    if ([value isKindOfClass:NSData.class]) {
        NSData *data=(NSData *)value;
        if (data.length>0 && data.length<=16384) {
            NSString *str=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (str) {
                NSString *clean=RSCleanText(str);
                if (![clean isEqual:str]) return [clean dataUsingEncoding:NSUTF8StringEncoding] ?: value;
            }
        }
    }
    return value;
}
static id cleanedArray(NSArray *values) {
    if (![values isKindOfClass:NSArray.class] || !values.count) return values;
    NSMutableArray *out=nil;
    for (NSUInteger i=0;i<values.count;i++) {
        id v=values[i],c=cleaned(v);
        if (c!=v) {
            if (!out) out=values.mutableCopy;
            out[i]=c;
        }
    }
    return out ?: values;
}
static id filteredItems(NSArray *items) {
    if (![items isKindOfClass:NSArray.class] || !items.count) return items;
    NSMutableArray *outItems=nil;
    for (NSUInteger i=0;i<items.count;i++) {
        id entry=items[i];
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *item=(NSDictionary *)entry;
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
        if (replacement) {
            if (!outItems) outItems=items.mutableCopy;
            outItems[i]=replacement;
        }
    }
    return outItems ?: items;
}
static void setURLHook(id obj,SEL cmd,id value) {
    IMP orig=lookupPbIMP(urlMap,obj);
    if (RSOn(@"links")) value=cleaned(value);
    if (orig) ((void(*)(id,SEL,id))orig)(obj,cmd,value);
}
static void setURLsHook(id obj,SEL cmd,id value) {
    IMP orig=lookupPbIMP(urlsMap,obj);
    if (RSOn(@"links")) value=cleanedArray(value);
    if (orig) ((void(*)(id,SEL,id))orig)(obj,cmd,value);
}
static void setStringHook(id obj,SEL cmd,id value) {
    IMP orig=lookupPbIMP(textMap,obj);
    if (RSOn(@"links")) value=cleaned(value);
    if (orig) ((void(*)(id,SEL,id))orig)(obj,cmd,value);
}
static void setStringsHook(id obj,SEL cmd,id value) {
    IMP orig=lookupPbIMP(textsMap,obj);
    if (RSOn(@"links")) value=cleanedArray(value);
    if (orig) ((void(*)(id,SEL,id))orig)(obj,cmd,value);
}
static void setItemsHook(id obj,SEL cmd,id value) {
    IMP orig=lookupPbIMP(itemsMap,obj);
    if (RSOn(@"links")) value=filteredItems(value);
    if (orig) ((void(*)(id,SEL,id))orig)(obj,cmd,value);
}
static void setItemsOptionsHook(id obj,SEL cmd,NSArray *values,NSDictionary *options) {
    IMP orig=lookupPbIMP(optionsMap,obj);
    if (RSOn(@"links")) values=filteredItems(values);
    if (orig) ((void(*)(id,SEL,id,id))orig)(obj,cmd,values,options);
}
static void setValueForTypeHook(id obj,SEL cmd,id value,NSString *type) {
    IMP orig=lookupPbIMP(valTypeMap,obj);
    if (RSOn(@"links") && (!type || [@[@"public.url",@"public.utf8-plain-text",@"public.text",@"public.plain-text"] containsObject:type]))
        value=cleaned(value);
    if (orig) ((void(*)(id,SEL,id,id))orig)(obj,cmd,value,type);
}
static void setDataForTypeHook(id obj,SEL cmd,NSData *data,NSString *type) {
    IMP orig=lookupPbIMP(dataTypeMap,obj);
    if (RSOn(@"links") && (!type || [@[@"public.url",@"public.utf8-plain-text",@"public.text",@"public.plain-text"] containsObject:type]))
        data=cleaned(data);
    if (orig) ((void(*)(id,SEL,id,id))orig)(obj,cmd,data,type);
}
static void installOnClass(Class cls) {
    if (!cls) return;
    struct { const char *sel; const char *enc; IMP rep; NSMapTable *__strong *map; } hooks[] = {
        {"setURL:", "v24@0:8@16", (IMP)setURLHook, &urlMap},
        {"setURLs:", "v24@0:8@16", (IMP)setURLsHook, &urlsMap},
        {"setString:", "v24@0:8@16", (IMP)setStringHook, &textMap},
        {"setStrings:", "v24@0:8@16", (IMP)setStringsHook, &textsMap},
        {"setItems:", "v24@0:8@16", (IMP)setItemsHook, &itemsMap},
        {"setItems:options:", "v32@0:8@16@24", (IMP)setItemsOptionsHook, &optionsMap},
        {"setValue:forPasteboardType:", "v32@0:8@16@24", (IMP)setValueForTypeHook, &valTypeMap},
        {"setData:forPasteboardType:", "v32@0:8@16@24", (IMP)setDataForTypeHook, &dataTypeMap},
    };
    for (size_t i=0;i<sizeof(hooks)/sizeof(*hooks);i++) {
        IMP saved=NULL;
        if (RKReplace(cls,hooks[i].sel,hooks[i].enc,hooks[i].rep,&saved) && saved)
            [*hooks[i].map setObject:[NSValue valueWithPointer:saved] forKey:cls];
    }
}
void RSInstallLinks(void) {
    // Observe only new values written by this app. Never read the clipboard contents.
    // Hook the concrete runtime class (e.g. _UIConcretePasteboard), not only the abstract base class.
    NSPointerFunctionsOptions ko=NSPointerFunctionsOpaqueMemory|NSPointerFunctionsOpaquePersonality;
    urlMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    urlsMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    textMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    textsMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    itemsMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    optionsMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    valTypeMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    dataTypeMap=[NSMapTable mapTableWithKeyOptions:ko valueOptions:NSPointerFunctionsStrongMemory];
    Class base=UIPasteboard.class;
    Class concrete=object_getClass(UIPasteboard.generalPasteboard);
    installOnClass(base);
    if (concrete && concrete!=base) installOnClass(concrete);
}
