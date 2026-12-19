#pragma once
#include <math.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    double x;
    double y;
    double size;
} RSQSRect;

static inline double rsqsClamp(double v, double lo, double hi) {
    if (!isfinite(v)) return lo;
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

// Quicksnap / Instants frame is 1:1 square (verified via
// MSGQuicksnapSquovalPath curvedSquarePathMaskWithSize:,
// instantsSquirclePathMaskWithSize:, and
// MSGQuicksnapSquircleProvider squareImageMaskPathForSize:).
// Offset values are normalized in [-1, 1] across the available slack.
static inline RSQSRect RSQuicksnapCropRect(double width, double height,
                                           double zoom,
                                           double offsetX, double offsetY) {
    RSQSRect empty = {0.0, 0.0, 0.0};
    if (!isfinite(width) || !isfinite(height) || width <= 0.0 || height <= 0.0)
        return empty;
    double base = width < height ? width : height;
    double z = rsqsClamp(zoom, 1.0, 6.0);
    double side = base / z;
    if (side > base) side = base;
    if (side < 1.0) side = base;
    double maxX = width - side;
    double maxY = height - side;
    double ox = rsqsClamp(offsetX, -1.0, 1.0);
    double oy = rsqsClamp(offsetY, -1.0, 1.0);
    double x = (maxX * 0.5) + (ox * maxX * 0.5);
    double y = (maxY * 0.5) + (oy * maxY * 0.5);
    RSQSRect out = {rsqsClamp(x, 0.0, maxX), rsqsClamp(y, 0.0, maxY), side};
    return out;
}

static inline RSQSRect RSQuicksnapSquareRect(double width, double height) {
    return RSQuicksnapCropRect(width, height, 1.0, 0.0, 0.0);
}

// Keep uploaded square images sharp (minimum 1080, capped at 1440).
static inline int RSQuicksnapTargetSize(int64_t serverSize) {
    if (serverSize >= 1080 && serverSize <= 1440) return (int)serverSize;
    if (serverSize > 1440) return 1440;
    return 1080;
}
