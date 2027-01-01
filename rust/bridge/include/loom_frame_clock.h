#ifndef LOOM_FRAME_CLOCK_H
#define LOOM_FRAME_CLOCK_H

#include "loom_scroll.h"
#include "loom_vectors.h"

typedef struct {
    int64_t divisor, transitions;
    uint8_t reason;
    double recovery_delay, level, trend, peak;
    uint64_t late, missed, overrun, overdue, hot;
    int64_t observed, projected_run;
    double last, changed_at;
    uint8_t stepped_up;
    double warm_since, recovery_since;
    int64_t recovery_count, recovery_warm, probe;
} LoomPacer;

bool loom_pacer_step(LoomPacer *_Nonnull state, double timestamp, double period, double end, double work, double native_period);

typedef struct { float minimum, maximum, preferred; bool valid; } LoomRateChoice;
typedef struct { LoomRateChoice choice; double timer; int64_t divisor; float nativeRate; bool pace; double shared; } LoomClockSchedule;
LoomClockSchedule loom_clock_schedule(float screen, float cap, float threshold, bool automatic, double rate, bool capped, int64_t divisor, bool fast, const double *_Nonnull intervals, size_t count, bool low_power, bool scroll);
typedef struct { intptr_t rate; double refresh, period, beat, target, stepped; } LoomClockWindow;
typedef struct { float minimum, maximum, preferred; double made, last, target, timestamp; bool due, changed; } LoomClockLink;
typedef struct { double wait, grace, patience; bool changed; } LoomClockFrame;
LoomClockFrame loom_clock_window(LoomClockWindow *_Nonnull state, LoomClockLink *_Nonnull links, size_t count, double time, double refresh, bool drawn);

double loom_clock_bezier(double a, double b, double c, double d, double progress);
typedef struct {
    size_t pathStart, pathLength;
    double begin, duration, speed, first, second, a, b, c, d;
    bool residual, hasPoint, spring, eased;
} LoomResidualTrack;
typedef struct { double x, y, width, height; bool starts, moves, changesHeight, changesWidth, folded; } LoomResidualShift;
LoomResidualShift loom_residual_motion(double fx, double fy, double tx, double ty, double ow, double oh, double nw, double nh, double now, const LoomResidualTrack *_Nullable tracks, size_t count, const uint8_t *_Nullable paths, size_t pathsLength);

#endif
