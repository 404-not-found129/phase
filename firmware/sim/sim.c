#include "sim.h"
#include <math.h>
#include <string.h>

/* Example figures for a small 48 V bike. They are NOT measured from a Yozma. */
#define WHEEL_M 0.25
#define GEAR 7.0
#define MASS_KG 110.0
static const uint8_t CODE[6] = {5, 4, 6, 2, 3, 1}; /* Hall code in each sector */

motor_config sim_config(void) {
    motor_config c = {
        .pole_pairs = 5, .resistance = 0.012f, .ld = 60e-6f, .lq = 80e-6f, .flux = 0.0125f,
        .fast_dt = 1.0f / 16000, .slow_dt = 0.001f, .current_bandwidth = 4000,
        .phase_limit = 150, .phase_trip = 260, .battery_limit = 50, .weaken_limit = 60,
        .mode_share = {0.5f, 0.8f, 1.0f}, .mode_speed = {1200, 1800, 2450},
        .vbus_empty = 40, .vbus_low = 43, .vbus_trip = 63,
        .throttle_min = 0.4f, .throttle_closed = 0.95f, .throttle_open = 3.9f, .throttle_max = 4.6f,
        .throttle_curve = 0.35f, .rise_time = 0.15f, .fall_time = 0.03f,
        .motor_warm = 100, .motor_hot = 130, .bridge_warm = 75, .bridge_hot = 95,
    };
    memset(c.hall_sector, NO_SECTOR, sizeof c.hall_sector);
    for (int i = 0; i < 6; i++) c.hall_sector[CODE[i]] = (uint8_t)i;
    return c;
}

void sim_init(sim *s, const motor_config *c) {
    memset(s, 0, sizeof *s);
    motor_init(&s->m, c);
    s->r = 0.012, s->ld = 60e-6, s->lq = 80e-6, s->flux = 0.0125, s->pp = 5;
    s->inertia = MASS_KG * (WHEEL_M / GEAR) * (WHEEL_M / GEAR);
    s->voc = 52, s->rbat = 0.06, s->vbus = s->voc;
    s->volts = 0.85, s->motor_temp = 30, s->bridge_temp = 30, s->mode = 2;
    s->noise = 1.0, s->offset = 0.8, s->hall_error = 3 * M_PI / 180;
    s->hall_stuck = s->hall_force = -1;
    s->ibat_gain = 1, s->rng = 12345;
    s->applied = (fast_out){false, {0.5f, 0.5f, 0.5f}};
    sim_reset_records(s);
}

void sim_reset_records(sim *s) {
    s->peak_phase = s->peak_bat = s->min_bat = s->peak_vbus = s->peak_braking = 0;
    s->pushed_back = false;
}

double sim_rpm(const sim *s) { return s->w / s->pp * 60 / (2 * M_PI); }
double sim_kmh(const sim *s) { return s->w / s->pp / GEAR * WHEEL_M * 3.6; }

static double noise(sim *s) {
    s->rng = s->rng * 1664525u + 1013904223u;
    return ((double)(s->rng >> 8) / 8388608.0 - 1.0) * s->noise;
}

static uint8_t hall_code(const sim *s) {
    if (s->hall_force >= 0) return (uint8_t)s->hall_force;
    /* Each sensor sits a little off its ideal place. */
    static const double off[6] = {1, -0.6, 0.3, -1, 0.7, -0.2};
    double a = fmod(s->theta + M_PI / 6, 2 * M_PI);
    if (a < 0) a += 2 * M_PI;
    int k = (int)(a / (M_PI / 3)) % 6;
    const double into = a - k * M_PI / 3;
    if (into < off[k] * s->hall_error) k = (k + 5) % 6;
    else if (into - M_PI / 3 > off[(k + 1) % 6] * s->hall_error) k = (k + 1) % 6;
    uint8_t code = CODE[k];
    if (s->hall_stuck >= 0) {
        const uint8_t bit = (uint8_t)(1 << (s->hall_stuck & 15));
        code = (s->hall_stuck >> 4) ? code | bit : code & (uint8_t)~bit;
    }
    return code;
}

slow_in sim_slow_in(const sim *s) {
    return (slow_in){(float)s->volts, (float)s->motor_temp, (float)s->bridge_temp, (uint8_t)s->mode, s->brake};
}

static void plant(sim *s, double dt) {
    double torque = 0;
    if (s->applied.on) {
        const double a = s->applied.duty[0], b = s->applied.duty[1], c = s->applied.duty[2], mean = (a + b + c) / 3;
        const double va = (a - mean) * s->vbus, vbe = (b - c) / sqrt(3) * s->vbus;
        const double co = cos(s->theta), si = sin(s->theta);
        const double vd = va * co + vbe * si, vq = vbe * co - va * si;
        const double did = (vd - s->r * s->id + s->w * s->lq * s->iq) / s->ld;
        const double diq = (vq - s->r * s->iq - s->w * (s->ld * s->id + s->flux)) / s->lq;
        s->id += did * dt;
        s->iq += diq * dt;
        s->ibat = 1.5 * (vd * s->id + vq * s->iq) / s->vbus;
    } else {
        /* Diodes empty the windings into the battery within microseconds. */
        s->id *= exp(-dt / 100e-6);
        s->iq *= exp(-dt / 100e-6);
        s->ibat = 0;
        if (sqrt(3) * s->flux * fabs(s->w) > s->vbus) s->pushed_back = true;
    }
    torque = 1.5 * s->pp * (s->flux * s->iq + (s->ld - s->lq) * s->id * s->iq);
    s->vbus = s->voc - s->rbat * s->ibat;
    if (s->locked) {
        s->w = 0;
        return;
    }
    const double v = s->w / s->pp / GEAR * WHEEL_M;
    double drag = 0.36 * v * fabs(v) + MASS_KG * 9.81 * s->grade;
    drag += v > 0.05 ? 15 : (v < -0.05 ? -15 : 300 * v);
    s->w += (torque - drag * WHEEL_M / GEAR) / s->inertia * s->pp * dt;
    s->theta = fmod(s->theta + s->w * dt, 2 * M_PI);
}

void sim_run(sim *s, double seconds) {
    const double dt = s->m.cfg.fast_dt;
    const long n = lround(seconds / dt), slow = lround(s->m.cfg.slow_dt / dt);
    enum { SUB = 8 };
    for (long i = 0; i < n; i++, s->tick++) {
        const double co = cos(s->theta), si = sin(s->theta);
        const double al = s->id * co - s->iq * si, be = s->id * si + s->iq * co;
        const double c = -al / 2 - be * sqrt(3) / 2;
        fast_in in = {
            .ia = (float)(al + noise(s) + s->offset), .ic = (float)(c + noise(s) - s->offset),
            .vbus = (float)(s->vbus + 0.1 * noise(s)), .ibat = (float)(s->ibat * s->ibat_gain + noise(s)),
            .hall = hall_code(s),
        };
        fast_out next = s->stop_fast ? (fast_out){false, {0.5f, 0.5f, 0.5f}} : motor_fast(&s->m, &in);
        if (s->tick % slow == 0 && !s->stop_slow) {
            const slow_in si_ = sim_slow_in(s);
            motor_slow(&s->m, &si_);
        }
        if (!next.on) s->applied = next; /* switching off is immediate */
        for (int k = 0; k < SUB; k++) plant(s, dt / SUB);
        s->applied = next;
        s->t += dt;
        const double mag = sqrt(s->id * s->id + s->iq * s->iq);
        if (mag > s->peak_phase) s->peak_phase = mag;
        if (s->m.ibat_f > s->peak_bat) s->peak_bat = s->m.ibat_f;
        if (s->m.ibat_f < s->min_bat) s->min_bat = s->m.ibat_f;
        if (s->vbus > s->peak_vbus) s->peak_vbus = s->vbus;
        if (-s->iq > s->peak_braking) s->peak_braking = -s->iq;
    }
}
