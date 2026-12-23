/* A simulated bike: motor, battery, sensors and rider weight. */
#ifndef PHASE_SIM_H
#define PHASE_SIM_H
#include "../core/motor.h"

typedef struct {
    motor m;
    /* plant */
    double r, ld, lq, flux, pp, inertia, voc, rbat, grade;
    double id, iq, theta, w; /* electrical */
    double vbus, ibat;
    fast_out applied; /* acts one period after it is computed, as on a chip */
    double volts, motor_temp, bridge_temp;
    int mode;
    bool brake, locked, stop_slow, stop_fast;
    double noise, offset, hall_error; /* amps, amps, radians */
    int hall_stuck;                   /* -1, or bit | level << 4 */
    int hall_force;                   /* -1, or a fixed code */
    double ibat_gain;
    uint32_t rng;
    long tick;
    /* records */
    double peak_phase, peak_bat, min_bat, peak_vbus, peak_braking, t;
    bool pushed_back; /* gates open while the motor made more than the battery */
} sim;

motor_config sim_config(void);
void sim_init(sim *s, const motor_config *c);
void sim_run(sim *s, double seconds);
void sim_reset_records(sim *s);
double sim_rpm(const sim *s);
double sim_kmh(const sim *s);
slow_in sim_slow_in(const sim *s);
#endif
