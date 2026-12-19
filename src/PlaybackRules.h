#pragma once
#include <stdbool.h>
#include <math.h>
static inline double rsSpeed(double x) { return isfinite(x) && x>=0.5 && x<=3 ? x : 1; }
static inline bool rsSeekable(bool same,double t,double duration) {
    return same && isfinite(t) && t>=1 && isfinite(duration) && duration>t+0.6;
}
static inline bool rsLooped(double before,double current,double length,double delay) {
    return isfinite(length) && length>=2 && before>length*.88 && before<=length+1 &&
           current>=0 && current<fmin(1.5,length*.12) && delay>=0 && delay<1.5;
}
static inline bool rsNextPage(double y,double height,double maxY,double *next) {
    if (!isfinite(y) || !isfinite(height) || !isfinite(maxY) || height<120 || maxY-y<height*.65) return false;
    *next=fmin(y+height,maxY); return true;
}
static inline bool rsShouldCaptureThumb(bool hasThumb,bool isFirstFrameFallback,double savedAt,
                                        double current,bool forcePause,double now,double lastAttempt) {
    if (!isfinite(current) || current<0.0) return false;
    if (forcePause) {
        if (!hasThumb || isFirstFrameFallback) return true;
        return !isfinite(savedAt) || fabs(current-savedAt)>=0.8;
    }
    return !hasThumb && current>=1.0 && (!isfinite(lastAttempt) || now-lastAttempt>=4.0);
}
