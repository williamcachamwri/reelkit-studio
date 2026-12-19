#include "QuicksnapPolicy.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static int eq(double a, double b) { return fabs(a - b) < 1e-6; }

int main(void) {
    // Portrait photo -> centered 1:1 square
    RSQSRect r = RSQuicksnapSquareRect(1000, 2000);
    assert(eq(r.x, 0) && eq(r.y, 500) && eq(r.size, 1000));

    // Landscape photo -> centered 1:1 square
    r = RSQuicksnapSquareRect(2000, 1000);
    assert(eq(r.x, 500) && eq(r.y, 0) && eq(r.size, 1000));

    // Already square
    r = RSQuicksnapSquareRect(1080, 1080);
    assert(eq(r.x, 0) && eq(r.y, 0) && eq(r.size, 1080));

    // Zoom + pan clamping stays strictly inside bounds
    r = RSQuicksnapCropRect(1200, 1600, 2.0, -5.0, 5.0);
    assert(eq(r.size, 600) && eq(r.x, 0) && eq(r.y, 1000));

    // Zoom limits and invalid inputs
    r = RSQuicksnapCropRect(1000, 1000, 0.2, NAN, INFINITY);
    assert(eq(r.size, 1000) && eq(r.x, 0) && eq(r.y, 0));
    r = RSQuicksnapCropRect(0, 1000, 1.0, 0, 0);
    assert(eq(r.size, 0));

    // Target resolution stays sharp and capped
    assert(RSQuicksnapTargetSize(0) == 1080);
    assert(RSQuicksnapTargetSize(512) == 1080);
    assert(RSQuicksnapTargetSize(1080) == 1080);
    assert(RSQuicksnapTargetSize(1280) == 1280);
    assert(RSQuicksnapTargetSize(4096) == 1440);

    puts("PASS quicksnap square crop, zoom clamping and target sizing");
    return 0;
}
