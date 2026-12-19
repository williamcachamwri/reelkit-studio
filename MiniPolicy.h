#pragma once
#include <math.h>
#include <stdbool.h>
typedef enum { RKStay, RKLeave, RKRestore, RKReload } RKRoute;
static inline RKRoute RKDecide(bool known, bool before, bool after, bool explicitTap, bool fromMini) {
    if (!known || before==after) return RKStay;
    if (before) return RKLeave;
    return explicitTap && !fromMini ? RKReload : RKRestore;
}
static inline bool RKMayResume(bool sameVideo, double time, double age) {
    return sameVideo && isfinite(time) && time>=0 && age>=0 && age<7;
}
static inline double RKTime(double candidate,double previous) {
    return isfinite(candidate) && candidate>=0 ? candidate : previous;
}
static inline bool RKCanFloat(bool playing,bool pip,bool enabled,bool hasSource,double age) {
    return playing && !pip && enabled && hasSource && age>=0 && age<4;
}
