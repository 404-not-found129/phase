/* Phase motor control core.
 *
 * Field-oriented control for a permanent-magnet motor with Hall sensors, plus
 * the throttle handling, limits and fault logic around it. It has no hardware
 * access of its own: a board layer samples the sensors, calls the two
 * functions at the bottom, and turns the result into gate signals.
 *
 * Units are SI: volts, amps, seconds, electrical radians. Phase currents and
 * voltages are peak values. Plain C11, no heap, no library beyond the memcpy
 * and memset a compiler may emit.
 */
#ifndef PHASE_MOTOR_H
#define PHASE_MOTOR_H

#include <stdbool.h>
#include <stdint.h>

#define PI_F 3.14159265f
#define TWO_PI_F 6.28318531f
#define NO_SECTOR 0xFF

typedef struct {
    /* motor */
    float pole_pairs, resistance, ld, lq, flux;
    uint8_t hall_sector[8]; /* Hall code -> sector 0..5, NO_SECTOR if impossible */
    float hall_offset;      /* centre of sector 0 */

    /* timing */
    float fast_dt, slow_dt;
    float current_bandwidth; /* rad/s */

    /* power limits */
    float phase_limit, phase_trip;      /* motor current */
    float battery_limit;                /* from the battery */
    float weaken_limit;                 /* most negative d current, as a positive number */
    float mode_share[3], mode_speed[3]; /* share of phase_limit; electrical rad/s */

    /* voltages */
    float vbus_empty, vbus_low; /* no power at empty, full power above low */
    float vbus_trip;            /* over-voltage trip; must be under the part ratings */

    /* throttle, volts at the input */
    float throttle_min, throttle_closed, throttle_open, throttle_max;
    float throttle_curve;      /* 0 linear .. 1 cubic */
    float rise_time, fall_time; /* seconds for zero to full and back */

    /* temperatures, deg C */
    float motor_warm, motor_hot, bridge_warm, bridge_hot;
} motor_config;

typedef enum {
    FAULT_CONFIG = 1 << 0,
    FAULT_PHASE_CURRENT = 1 << 1,
    FAULT_OVER_VOLTAGE = 1 << 2,
    FAULT_UNDER_VOLTAGE = 1 << 3,
    FAULT_HALL = 1 << 4,
    FAULT_THROTTLE = 1 << 5,
    FAULT_SENSOR = 1 << 6, /* a reading that cannot be real */
    FAULT_BATTERY_SENSE = 1 << 7,
    FAULT_TIMING = 1 << 8, /* one of the two loops stopped */
    FAULT_HOT = 1 << 9,
} motor_fault;

typedef enum {
    STATE_WAIT_RELEASE, /* throttle must be seen closed before anything moves */
    STATE_READY,
    STATE_RUN,
    STATE_FAULT,
} motor_state;

typedef struct {
    float ia, ic;       /* motor current out of phases A and C */
    float vbus, ibat;   /* ibat is positive out of the battery */
    uint8_t hall;
} fast_in;

typedef struct {
    bool on;       /* false: all six switches open */
    float duty[3]; /* high-side on time, 0..1 */
} fast_out;

typedef struct {
    float throttle_volts, motor_temp, bridge_temp;
    uint8_t mode; /* 0..2 */
    bool brake;   /* lever pulled, or side stand down */
} slow_in;

typedef struct {
    uint8_t sector, candidate, count, bad;
    bool seen;
    int8_t dir;
    uint8_t n, head; /* recent sector times */
    float times[6];
    float since, angle, speed, slips;
} hall_track;

typedef struct {
    motor_config cfg;
    motor_state state;
    /* Latched. One word per loop: the fast loop interrupts the slow one, and a
     * shared word could lose a fault raised in the middle of an update. */
    volatile uint32_t fast_faults, slow_faults;
    hall_track hall;

    /* current loop */
    float int_d, int_q, id, iq, vd, vq;

    /* requests, written by the slow loop and read by the fast one */
    volatile float want_d, want_q;
    volatile bool gates;
    volatile uint32_t fast_ticks;
    volatile uint32_t ticks_since_slow;

    /* slow loop */
    uint32_t last_fast_ticks;
    uint8_t stalled_fast, throttle_bad, sense_bad;
    float released_for;
    float throttle, request, weaken, trim;
    float vbus_f, vq_f, vd_f, iq_f, id_f, ibat_f;
    float stall_heat;
    float motor_temp, bridge_temp;
} motor;

/* False if the configuration is unsafe or incomplete. The motor then starts,
 * and stays, in STATE_FAULT. */
bool motor_init(motor *m, const motor_config *cfg);

/* Every PWM period, from the current-sample interrupt. Must not be
 * interrupted by motor_slow. The duty applies to the next period. */
fast_out motor_fast(motor *m, const fast_in *in);

/* Every slow_dt. May be interrupted by motor_fast. */
void motor_slow(motor *m, const slow_in *in);

/* Only succeeds with the throttle closed and the motor stopped. */
bool motor_clear_faults(motor *m, const slow_in *in);

/* Every latched fault, as motor_fault bits. */
uint32_t motor_faults(const motor *m);

/* exposed for tests */
void m_sincos(float x, float *s, float *c);
void m_svpwm(float va, float vb, float vbus, float duty[3]);
#endif
