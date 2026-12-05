#pragma once
#include <math.h>

static inline double WCDStatusFloor(double original, double safeTop, double statusTop) {
    return original;
}

// A zero result can deliberately opt out of extended content layout.
static inline double WCDContentFloor(double original, double barMinY, double barMaxY,
                                     double viewMinY, double viewMaxY) {
    return original;
}
