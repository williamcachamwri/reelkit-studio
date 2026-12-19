#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "DanmakuRules.h"

int main(void) {
    assert(fabs(rsDanmakuClampOpacity(0.1) - 0.30) < 1e-6);
    assert(fabs(rsDanmakuClampOpacity(1.5) - 1.0) < 1e-6);
    assert(fabs(rsDanmakuClampOpacity(0.88) - 0.88) < 1e-6);
    assert(fabs(rsDanmakuClampOpacity(NAN) - 0.30) < 1e-6);

    assert(fabs(rsDanmakuClampSpeed(0.0) - 1.0) < 1e-6);
    assert(fabs(rsDanmakuClampSpeed(0.2) - 0.5) < 1e-6);
    assert(fabs(rsDanmakuClampSpeed(3.0) - 2.0) < 1e-6);
    assert(fabs(rsDanmakuClampSpeed(1.25) - 1.25) < 1e-6);

    assert(fabs(rsDanmakuClampFontSize(0.0) - 15.0) < 1e-6);
    assert(fabs(rsDanmakuClampFontSize(8.0) - 12.0) < 1e-6);
    assert(fabs(rsDanmakuClampFontSize(30.0) - 22.0) < 1e-6);

    assert(fabs(rsDanmakuRegionRatio(0) - 0.34) < 1e-6);
    assert(fabs(rsDanmakuRegionRatio(1) - 0.52) < 1e-6);
    assert(fabs(rsDanmakuRegionRatio(2) - 0.80) < 1e-6);

    assert(rsDanmakuLaneCount(200.0, 26.0, 12) == 7);
    assert(rsDanmakuLaneCount(200.0, 26.0, 4) == 4);
    assert(rsDanmakuLaneCount(10.0, 26.0, 4) == 1);
    assert(rsDanmakuLaneCount(0.0, 26.0, 4) == 0);

    double d1 = rsDanmakuDuration(390.0, 180.0, 1.0);
    double dFast = rsDanmakuDuration(390.0, 180.0, 2.0);
    assert(d1 >= 2.5 && d1 <= 18.0);
    assert(dFast < d1);

    double clearAt = rsDanmakuClearTime(10.0, 390.0, 190.0, 5.8, 28.0);
    assert(clearAt > 10.0 && clearAt < 15.8);

    double clears[3] = {12.0, 0.0, 15.0};
    double ends[3] = {16.0, 0.0, 19.0};
    assert(rsDanmakuPickLane(clears, ends, 3, 10.0, 390.0, 160.0, 5.0) == 1);

    double busyClears[2] = {12.0, 14.0};
    double busyEnds[2] = {18.0, 20.0};
    assert(rsDanmakuPickLane(busyClears, busyEnds, 2, 10.0, 390.0, 160.0, 5.0) == -1);

    // Prevent faster bullet from overtaking slower bullet before left edge exit.
    // screenWidth=390, textWidth=110 => dist=500.
    // dur=3.0 => arriveLeft = 10 + 390*(3/500) = 12.34 < 15.0 (blocked).
    // dur=8.0 => arriveLeft = 10 + 390*(8/500) = 16.24 >= 15.0 (allowed).
    assert(rsDanmakuCanUseLane(10.0, 390.0, 110.0, 3.0, 9.0, 15.0) == 0);
    assert(rsDanmakuCanUseLane(10.0, 390.0, 110.0, 8.0, 9.0, 15.0) == 1);

    puts("PASS danmaku clamping, lane allocation, and overlap prevention");
    return 0;
}
