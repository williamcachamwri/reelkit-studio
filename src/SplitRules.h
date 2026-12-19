#pragma once
#include <stdbool.h>
#include <math.h>

static inline double rsSplitClampRatio(double ratio) {
    if (!isfinite(ratio)) return 0.5;
    if (ratio < 0.28) return 0.28;
    if (ratio > 0.72) return 0.72;
    return ratio;
}

static inline bool rsSplitLayout(double totalHeight, double topSafe, double bottomSafe,
                                 double dividerHeight, double ratio,
                                 double *topY, double *topH, double *divY,
                                 double *botY, double *botH) {
    if (!isfinite(totalHeight) || !isfinite(topSafe) || !isfinite(bottomSafe) ||
        !isfinite(dividerHeight) || totalHeight < 200.0 || dividerHeight < 0.0) {
        return false;
    }
    double ts = topSafe > 0.0 ? topSafe : 0.0;
    double bs = bottomSafe > 0.0 ? bottomSafe : 0.0;
    double usable = totalHeight - ts - bs - dividerHeight;
    if (usable < 80.0) return false;
    double r = rsSplitClampRatio(ratio);
    double topContent = floor(usable * r);
    double tH = ts + topContent;
    double dY = tH;
    double bY = dY + dividerHeight;
    double bH = totalHeight - bY;
    if (tH <= ts || bH <= bs) return false;
    if (topY) *topY = 0.0;
    if (topH) *topH = tH;
    if (divY) *divY = dY;
    if (botY) *botY = bY;
    if (botH) *botH = bH;
    return true;
}

static inline double rsSplitRatioFromTouch(double touchY, double totalHeight,
                                           double topSafe, double bottomSafe,
                                           double dividerHeight) {
    if (!isfinite(touchY) || !isfinite(totalHeight) || !isfinite(topSafe) ||
        !isfinite(bottomSafe) || !isfinite(dividerHeight) || dividerHeight < 0.0) {
        return 0.5;
    }
    double ts = topSafe > 0.0 ? topSafe : 0.0;
    double bs = bottomSafe > 0.0 ? bottomSafe : 0.0;
    double usable = totalHeight - ts - bs - dividerHeight;
    if (usable < 80.0) return 0.5;
    return rsSplitClampRatio((touchY - ts - dividerHeight * 0.5) / usable);
}

static inline double rsSplitAspectFitScale(double paneW, double paneH,
                                           double fullW, double fullH) {
    if (!isfinite(paneW) || !isfinite(paneH) || !isfinite(fullW) || !isfinite(fullH) ||
        paneW <= 0.0 || paneH <= 0.0 || fullW <= 0.0 || fullH <= 0.0) {
        return 1.0;
    }
    double sx = paneW / fullW;
    double sy = paneH / fullH;
    double s = sx < sy ? sx : sy;
    if (s > 1.0) s = 1.0;
    if (s < 0.1) s = 0.1;
    return s;
}
