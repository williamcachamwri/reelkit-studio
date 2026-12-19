#pragma once
#include <math.h>

static inline double rsDanmakuClampOpacity(double v) {
    if (!isfinite(v) || v < 0.30) return 0.30;
    if (v > 1.0) return 1.0;
    return v;
}

static inline double rsDanmakuClampSpeed(double v) {
    if (!isfinite(v) || v <= 0.0) return 1.0;
    if (v < 0.5) return 0.5;
    if (v > 2.0) return 2.0;
    return v;
}

static inline double rsDanmakuClampFontSize(double v) {
    if (!isfinite(v) || v <= 0.0) return 15.0;
    if (v < 12.0) return 12.0;
    if (v > 22.0) return 22.0;
    return v;
}

static inline double rsDanmakuRegionRatio(int region) {
    if (region == 1) return 0.52; // upper half
    if (region == 2) return 0.80; // full screen minus bottom controls
    return 0.34;                  // upper third (default)
}

static inline int rsDanmakuLaneCount(double areaHeight, double lineHeight, int maxLanes) {
    if (!isfinite(areaHeight) || areaHeight <= 0.0 || !isfinite(lineHeight) || lineHeight <= 0.0 || maxLanes <= 0)
        return 0;
    int fit = (int)floor(areaHeight / lineHeight);
    if (fit < 1) return 1;
    return fit < maxLanes ? fit : maxLanes;
}

static inline double rsDanmakuDuration(double screenWidth, double textWidth, double speedMult) {
    if (!isfinite(screenWidth) || screenWidth <= 0.0) return 6.0;
    double tw = (isfinite(textWidth) && textWidth > 0.0) ? textWidth : 0.0;
    double mult = rsDanmakuClampSpeed(speedMult);
    double dur = (screenWidth + tw) / (95.0 * mult);
    if (dur < 2.5) return 2.5;
    if (dur > 18.0) return 18.0;
    return dur;
}

static inline double rsDanmakuClearTime(double now, double screenWidth, double textWidth,
                                        double duration, double gapPx) {
    double dist = screenWidth + textWidth;
    if (!isfinite(dist) || dist <= 0.0 || !isfinite(duration) || duration <= 0.0) return now;
    double velocity = dist / duration;
    double gap = (isfinite(gapPx) && gapPx > 0.0) ? gapPx : 0.0;
    return now + (textWidth + gap) / velocity;
}

// Returns 1 if launching a bullet of duration `newDuration` at `now` won't overlap
// the trailing edge on entry or catch up to the previous bullet before exiting.
static inline int rsDanmakuCanUseLane(double now, double screenWidth, double textWidth,
                                      double newDuration, double laneClearAt, double laneEndAt) {
    if (!isfinite(now) || !isfinite(screenWidth) || screenWidth <= 0.0 ||
        !isfinite(newDuration) || newDuration <= 0.0)
        return 0;
    if (isfinite(laneClearAt) && now < laneClearAt) return 0;
    double tw = (isfinite(textWidth) && textWidth > 0.0) ? textWidth : 0.0;
    if (isfinite(laneEndAt) && laneEndAt > now) {
        double velocity = (screenWidth + tw) / newDuration;
        if (velocity <= 0.0) return 0;
        double arriveLeft = now + screenWidth / velocity;
        if (arriveLeft < laneEndAt) return 0;
    }
    return 1;
}

static inline int rsDanmakuPickLane(const double *laneClearAt, const double *laneEndAt,
                                    int laneCount, double now, double screenWidth,
                                    double textWidth, double newDuration) {
    if (!laneClearAt || !laneEndAt || laneCount <= 0) return -1;
    for (int i = 0; i < laneCount; i++) {
        if (rsDanmakuCanUseLane(now, screenWidth, textWidth, newDuration, laneClearAt[i], laneEndAt[i]))
            return i;
    }
    return -1;
}
