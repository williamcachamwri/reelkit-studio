#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "SplitRules.h"

int main(void) {
    assert(rsSplitClampRatio(0.1) == 0.28);
    assert(rsSplitClampRatio(0.9) == 0.72);
    assert(rsSplitClampRatio(0.5) == 0.5);
    assert(rsSplitClampRatio(NAN) == 0.5);
    assert(rsSplitClampRatio(INFINITY) == 0.5);
    assert(rsSplitClampRatio(-INFINITY) == 0.5);

    double topY = 0, topH = 0, divY = 0, botY = 0, botH = 0;
    assert(rsSplitLayout(844, 59, 34, 30, 0.5, &topY, &topH, &divY, &botY, &botH));
    assert(topY == 0);
    assert(topH >= 59 + 100);
    assert(divY == topH);
    assert(botY == divY + 30);
    assert(fabs((topH + 30 + botH) - 844.0) < 0.01);

    assert(rsSplitLayout(844, 59, 34, 30, 0.05, &topY, &topH, &divY, &botY, &botH));
    double usable = 844.0 - 59.0 - 34.0 - 30.0;
    assert(fabs((topH - 59.0) - floor(usable * 0.28)) < 1.01);
    assert(fabs((botH - 34.0) - (usable - (topH - 59.0))) < 0.01);

    assert(!rsSplitLayout(150, 59, 34, 30, 0.5, &topY, &topH, &divY, &botY, &botH));
    assert(!rsSplitLayout(NAN, 59, 34, 30, 0.5, &topY, &topH, &divY, &botY, &botH));
    assert(!rsSplitLayout(844, 59, 34, -5, 0.5, &topY, &topH, &divY, &botY, &botH));

    double r = rsSplitRatioFromTouch(59 + usable * 0.6 + 15.0, 844, 59, 34, 30);
    assert(fabs(r - 0.6) < 0.01);
    assert(rsSplitRatioFromTouch(0, 844, 59, 34, 30) == 0.28);
    assert(rsSplitRatioFromTouch(9999, 844, 59, 34, 30) == 0.72);
    assert(rsSplitRatioFromTouch(100, 120, 59, 34, 30) == 0.5);
    assert(rsSplitRatioFromTouch(NAN, 844, 59, 34, 30) == 0.5);

    double fitHalf = rsSplitAspectFitScale(393, 360, 393, 852);
    assert(fabs(fitHalf - (360.0 / 852.0)) < 0.001);
    assert(rsSplitAspectFitScale(393, 900, 393, 852) == 1.0);
    assert(rsSplitAspectFitScale(0, 360, 393, 852) == 1.0);
    assert(rsSplitAspectFitScale(393, 20, 393, 852) == 0.1);

    puts("PASS split ratio clamping, pane bounds, safe areas, aspect-fit scale and touch mapping");
}
