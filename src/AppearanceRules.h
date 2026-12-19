#pragma once
#include <stdbool.h>
#include <math.h>

// Target opaque, nearly neutral charcoal surfaces. Exclude translucent shades,
// clear/black, tinted elements and the brighter shades used for separators.
static inline bool RSCharcoal(double r,double g,double b,double a) {
    double hi=fmax(r,fmax(g,b)),lo=fmin(r,fmin(g,b));
    return isfinite(r)&&isfinite(g)&&isfinite(b)&&isfinite(a)&&a>=.995 &&
           lo>=.05 && hi<=.173 && hi-lo<=.0236;
}
typedef enum { RSClearUnchanged, RSClearApply, RSClearUndo } RSClearAction;
static inline RSClearAction RSClearDecision(bool wanted,bool prior,bool owned) {
    if (wanted && !prior && !owned) return RSClearApply;
    if (!wanted && prior && owned) return RSClearUndo;
    return RSClearUnchanged;
}
