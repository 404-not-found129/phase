/* Every behaviour the core promises, checked on the simulated bike. */
#include "sim.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static int checks, failed;
static const char *now = "";
#define CHECK(cond, ...) do { checks++; if (!(cond)) { failed++; printf("  FAIL %s, line %d: %s  ", now, __LINE__, #cond); printf(__VA_ARGS__); printf("\n"); } } while (0)

static sim fresh(void) {
    const motor_config c = sim_config();
    sim s;
    sim_init(&s, &c);
    sim_run(&s, 0.4);
    return s;
}
static sim riding(double throttle, double seconds) {
    sim s = fresh();
    s.volts = throttle;
    sim_run(&s, seconds);
    return s;
}
static bool dead(const sim *s, uint32_t why) { return !s->applied.on && s->m.state == STATE_FAULT && (motor_faults(&s->m) & why); }

static void maths(void) {
    double worst = 0;
    for (double x = -6.28; x < 6.28; x += 0.0007) {
        float si, co;
        m_sincos((float)x, &si, &co);
        worst = fmax(worst, fmax(fabs(si - sin(x)), fabs(co - cos(x))));
    }
    CHECK(worst < 2e-4, "error %g", worst);
    for (int i = 0; i < 360; i++) {
        const double a = i * M_PI / 180, v = 48 / sqrt(3) * 0.999;
        float d[3];
        m_svpwm((float)(v * cos(a)), (float)(v * sin(a)), 48, d);
        const double mean = (d[0] + d[1] + d[2]) / 3.0;
        CHECK(fabs((d[0] - mean) * 48 - v * cos(a)) < 0.01 && fabs((d[1] - d[2]) / sqrt(3) * 48 - v * sin(a)) < 0.01, "at %d deg", i);
    }
}

static void launch(void) {
    sim s = riding(3.9, 10);
    printf("  full throttle, 10 s: %.0f rpm, %.0f km/h, peak motor %.0f A, peak battery %.1f A\n", sim_rpm(&s), sim_kmh(&s), s.peak_phase, s.peak_bat);
    CHECK(motor_faults(&s.m) == 0, "faults %x", (unsigned)motor_faults(&s.m));
    CHECK(sim_kmh(&s) > 45, "%.1f", sim_kmh(&s));
    CHECK(s.peak_phase < 150 * 1.2, "%.1f", s.peak_phase);
    CHECK(s.peak_phase > 150 * 0.9, "%.1f", s.peak_phase);
    CHECK(s.peak_bat < 50 * 1.1, "%.1f", s.peak_bat);
    CHECK(s.w <= 2450 * 1.02, "%.0f", s.w);
    CHECK(!s.pushed_back, "-");
}

static void every_start_angle(void) {
    for (int i = 0; i < 36; i++) {
        sim s = fresh();
        s.theta = i * M_PI / 18;
        s.volts = 2.0;
        sim_run(&s, 1.0);
        CHECK(s.w > 50 && motor_faults(&s.m) == 0, "from %d deg: %.0f rad/s, faults %x", i * 10, s.w, (unsigned)motor_faults(&s.m));
    }
}

static void modes(void) {
    double v[3];
    for (int i = 0; i < 3; i++) {
        sim s = fresh();
        s.mode = i;
        s.volts = 3.9;
        sim_run(&s, 10);
        v[i] = s.w;
        CHECK(s.w < s.m.cfg.mode_speed[i] * 1.02, "mode %d %.0f", i, s.w);
        CHECK(s.peak_phase < 150 * s.m.cfg.mode_share[i] * 1.25, "mode %d %.0f A", i, s.peak_phase);
    }
    CHECK(v[0] < v[1] && v[1] < v[2], "-");
}

static void weakening(void) {
    motor_config c = sim_config();
    sim with, without;
    sim_init(&with, &c);
    c.weaken_limit = 0;
    sim_init(&without, &c);
    sim *both[2] = {&with, &without};
    for (int i = 0; i < 2; i++) {
        both[i]->voc = 45;
        sim_run(both[i], 0.4);
        both[i]->volts = 3.9;
        sim_run(both[i], 14);
        CHECK(motor_faults(&both[i]->m) == 0, "%d: %x", i, (unsigned)motor_faults(&both[i]->m));
    }
    printf("  45 V pack, top speed: %.1f km/h, or %.1f without field weakening\n", sim_kmh(&with), sim_kmh(&without));
    CHECK(with.w > without.w * 1.02, "%.0f vs %.0f", with.w, without.w);
    /* Letting go at speed must not brake or charge hard. */
    sim_reset_records(&with);
    with.volts = 0.85;
    sim_run(&with, 1.5);
    CHECK(motor_faults(&with.m) == 0, "%x", (unsigned)motor_faults(&with.m));
    CHECK(with.peak_braking < 30, "%.0f A", with.peak_braking);
    CHECK(with.min_bat > -8, "%.1f A", with.min_bat);
    CHECK(with.peak_vbus < 63, "%.1f", with.peak_vbus);
    CHECK(!with.pushed_back, "gates opened while the motor made more than the battery");
    sim_run(&with, 8);
    CHECK(!with.applied.on, "must coast freely once slow enough");
}

static void throttle_faults(void) {
    /* Switched on with the throttle already open. */
    const motor_config c = sim_config();
    sim s;
    sim_init(&s, &c);
    s.volts = 3.0;
    sim_run(&s, 2);
    CHECK(s.w == 0 || fabs(s.w) < 1, "moved %.1f", s.w);
    CHECK(s.m.state == STATE_WAIT_RELEASE, "%d", s.m.state);
    s.volts = 0.85;
    sim_run(&s, 0.4);
    s.volts = 3.0;
    sim_run(&s, 1);
    CHECK(s.w > 50, "%.1f", s.w);

    const double broken[] = {0, 5, NAN};
    for (int i = 0; i < 3; i++) {
        s = riding(3.0, 1.5);
        CHECK(s.applied.on, "-");
        s.volts = broken[i];
        sim_run(&s, 0.045);
        CHECK(dead(&s, FAULT_THROTTLE), "%g V", broken[i]);
        s.volts = 3.0; /* contact comes back: must stay off */
        sim_run(&s, 0.5);
        CHECK(!s.applied.on, "%g V", broken[i]);
    }
}

static void brake_and_release(void) {
    for (int i = 0; i < 2; i++) {
        sim s = riding(3.0, 1.0);
        CHECK(s.iq > 40, "%.0f", s.iq);
        if (i) s.brake = true; else s.volts = 0.85;
        sim_run(&s, 0.06);
        CHECK(!s.applied.on && fabs(s.iq) < 3, "%d: %.1f A", i, s.iq);
        CHECK(motor_faults(&s.m) == 0, "-");
        CHECK(s.peak_braking < 15, "%.0f", s.peak_braking);
    }
}

static void hall_faults(void) {
    for (int bit = 0; bit < 3; bit++) for (int level = 0; level < 2; level++) {
        sim s = riding(3.0, 1.5);
        sim_reset_records(&s);
        s.hall_stuck = bit | level << 4;
        sim_run(&s, 0.1);
        CHECK(dead(&s, FAULT_HALL | FAULT_PHASE_CURRENT), "wire %d stuck %d, faults %x", bit, level, (unsigned)motor_faults(&s.m));
        CHECK(s.peak_phase < 300, "wire %d stuck %d: %.0f A", bit, level, s.peak_phase);
    }
    const int unplugged[2] = {0, 7};
    for (int i = 0; i < 2; i++) {
        sim s = riding(3.0, 1.5);
        s.hall_force = unplugged[i];
        sim_run(&s, 0.002);
        CHECK(dead(&s, FAULT_HALL), "%d", unplugged[i]);
    }
}

/* Possible codes in an impossible order, as from two crossed or noisy wires. */
static void hall_order(void) {
    sim s = riding(3.0, 1.5);
    const uint8_t opposite[2] = {5, 2};
    for (int i = 0; i < 40 && s.applied.on; i++) {
        s.hall_force = opposite[i & 1];
        sim_run(&s, 0.0005);
    }
    CHECK(dead(&s, FAULT_HALL | FAULT_PHASE_CURRENT), "%x", (unsigned)motor_faults(&s.m));
    /* And with the wheel still, where no current gives it away. */
    sim q = fresh();
    for (int i = 0; i < 40; i++) {
        q.hall_force = opposite[i & 1];
        sim_run(&q, 0.0005);
    }
    CHECK(motor_faults(&q.m) == FAULT_HALL, "%x", (unsigned)motor_faults(&q.m));
}

static void electrical_faults(void) {
    sim s = riding(3.0, 1.5);
    s.offset = 400; /* a current sensor failing to one end */
    sim_run(&s, 0.0002);
    CHECK(dead(&s, FAULT_PHASE_CURRENT), "-");
    s = riding(3.0, 1.5);
    s.voc = 75;
    sim_run(&s, 0.001);
    CHECK(dead(&s, FAULT_OVER_VOLTAGE), "-");
    s = riding(3.0, 1.5);
    s.voc = 30;
    sim_run(&s, 0.1);
    CHECK(dead(&s, FAULT_UNDER_VOLTAGE), "%x", (unsigned)motor_faults(&s.m));
    s = riding(3.0, 1.5);
    s.offset = NAN;
    sim_run(&s, 0.0002);
    CHECK(dead(&s, FAULT_SENSOR), "-");
    s = riding(3.9, 4);
    s.ibat_gain = 0; /* battery current sensor dead */
    sim_run(&s, 0.3);
    CHECK(dead(&s, FAULT_BATTERY_SENSE), "%x", (unsigned)motor_faults(&s.m));
}

static void timing_faults(void) {
    sim s = riding(3.0, 1.5);
    s.stop_slow = true;
    sim_run(&s, 0.03);
    CHECK(dead(&s, FAULT_TIMING), "slow loop");
    s = riding(3.0, 1.5);
    s.stop_fast = true;
    sim_run(&s, 0.02);
    CHECK(motor_faults(&s.m) & FAULT_TIMING, "fast loop");
    /* A fast-loop fault landing in the middle of a slow update, which then
     * writes its idea of the state over it. */
    s = riding(3.0, 1.5);
    s.m.fast_faults |= FAULT_PHASE_CURRENT;
    s.m.state = STATE_RUN;
    s.m.gates = true;
    fast_in in = {.vbus = 50, .hall = 5};
    CHECK(!motor_fast(&s.m, &in).on, "the very next period must be off");
    sim_run(&s, 0.1);
    CHECK(s.m.state == STATE_FAULT, "-");
}

static void heat(void) {
    sim cold = riding(3.9, 1.0);
    double last = cold.m.request;
    const double temps[] = {115, 125, 131};
    for (int i = 0; i < 3; i++) {
        sim s = fresh();
        s.motor_temp = temps[i];
        s.volts = 3.9;
        sim_run(&s, 1.0);
        CHECK(s.m.request < last, "%.0f C: %.0f A", temps[i], s.m.request);
        last = s.m.request;
    }
    CHECK(last == 0, "%.0f", last);
    sim s = fresh();
    s.motor_temp = NAN;
    s.volts = 3.9;
    sim_run(&s, 1.0);
    CHECK(s.m.request > 10 && s.m.request <= 76, "no sensor: %.0f A", s.m.request);
    s.bridge_temp = NAN;
    sim_run(&s, 0.01);
    CHECK(dead(&s, FAULT_SENSOR), "-");
    s = riding(3.0, 1);
    s.bridge_temp = 110;
    sim_run(&s, 0.01);
    CHECK(dead(&s, FAULT_HOT), "-");
}

static void stall(void) {
    sim s = fresh();
    s.locked = true;
    s.volts = 3.9;
    sim_run(&s, 1);
    CHECK(s.m.request > 140, "%.0f", s.m.request);
    sim_run(&s, 9);
    CHECK(s.m.request < 100, "%.0f", s.m.request);
    CHECK(s.peak_phase < 180, "%.0f", s.peak_phase);
}

static void hill(void) {
    sim s = fresh();
    s.grade = 0.25;
    s.w = -60; /* rolled back before the rider opened it */
    s.volts = 3.9;
    sim_run(&s, 5);
    printf("  25%% slope: %.0f km/h after 5 s\n", sim_kmh(&s));
    CHECK(s.w > 100 && motor_faults(&s.m) == 0, "%.0f, %x", s.w, (unsigned)motor_faults(&s.m));
}

static void tired_battery(void) {
    sim s = fresh();
    s.voc = 43.5;
    s.rbat = 0.12;
    s.volts = 3.9;
    double low = 99;
    for (int i = 0; i < 80; i++) {
        sim_run(&s, 0.1);
        low = fmin(low, s.vbus);
    }
    CHECK(motor_faults(&s.m) == 0, "%x", (unsigned)motor_faults(&s.m));
    CHECK(low > 38.5, "%.1f V", low);
    CHECK(s.w > 200, "%.0f", s.w);
}

static void clearing(void) {
    sim s = riding(3.0, 1.0);
    s.voc = 75;
    sim_run(&s, 0.01);
    s.voc = 52;
    slow_in in = sim_slow_in(&s);
    CHECK(!motor_clear_faults(&s.m, &in), "throttle open");
    s.volts = 0.85;
    in = sim_slow_in(&s);
    CHECK(!motor_clear_faults(&s.m, &in), "still rolling");
    s.w = 0;
    sim_run(&s, 0.5);
    in = sim_slow_in(&s);
    CHECK(motor_clear_faults(&s.m, &in), "-");
    sim_run(&s, 0.4);
    s.volts = 3.0;
    sim_run(&s, 0.5);
    CHECK(s.applied.on && motor_faults(&s.m) == 0, "%x", (unsigned)motor_faults(&s.m));
}

static void bad_config(void) {
    for (int i = 0; i < 9; i++) {
        motor_config c = sim_config();
        switch (i) {
            case 0: c.flux = 0; break;
            case 1: c.flux = NAN; break;
            case 2: c.hall_sector[0] = 2; break;
            case 3: c.hall_sector[5] = NO_SECTOR; break;
            case 4: c.phase_trip = c.phase_limit; break;
            case 5: c.throttle_open = c.throttle_closed; break;
            case 6: c.mode_speed[2] = 4000; break; /* back-EMF past the trip voltage */
            case 7: c.current_bandwidth = 20000; break;
            case 8: memset(&c, 0, sizeof c); break;
        }
        sim s;
        motor m;
        CHECK(!motor_init(&m, &c), "case %d", i);
        const motor_config good = sim_config();
        sim_init(&s, &good);
        s.m = m;
        s.m.cfg.fast_dt = good.fast_dt, s.m.cfg.slow_dt = good.slow_dt;
        sim_run(&s, 0.3);
        s.volts = 3;
        sim_run(&s, 0.2);
        CHECK(!s.applied.on, "case %d", i);
    }
}

/* Motor facts wrong by a fifth, more sensor noise: limits must still hold. */
static void wrong_motor(void) {
    for (int i = 0; i < 16; i++) {
        sim s = fresh();
        s.r *= i & 1 ? 1.4 : 0.8;
        s.ld *= i & 2 ? 1.2 : 0.8, s.lq *= i & 2 ? 1.2 : 0.8;
        s.flux *= i & 4 ? 1.1 : 0.9;
        s.hall_error *= i & 8 ? 2 : 0;
        s.noise = 3;
        s.volts = 3.9;
        sim_run(&s, 8);
        CHECK(motor_faults(&s.m) == 0, "case %d faults %x", i, (unsigned)motor_faults(&s.m));
        CHECK(s.peak_phase < 200 && s.peak_bat < 58, "case %d: %.0f A, %.1f A", i, s.peak_phase, s.peak_bat);
        CHECK(sim_kmh(&s) > 40, "case %d: %.0f km/h", i, sim_kmh(&s));
    }
}

int main(void) {
    const struct { const char *name; void (*run)(void); } all[] = {
        {"maths", maths}, {"launch", launch}, {"every start angle", every_start_angle}, {"modes", modes},
        {"field weakening", weakening}, {"throttle faults", throttle_faults}, {"brake and release", brake_and_release},
        {"hall faults", hall_faults}, {"hall order", hall_order}, {"electrical faults", electrical_faults}, {"timing faults", timing_faults},
        {"heat", heat}, {"stall", stall}, {"hill", hill}, {"tired battery", tired_battery}, {"clearing", clearing},
        {"bad config", bad_config}, {"wrong motor data", wrong_motor},
    };
    for (unsigned i = 0; i < sizeof all / sizeof *all; i++) {
        const int before = failed;
        now = all[i].name;
        all[i].run();
        printf("%s %s\n", failed == before ? "ok  " : "FAIL", now);
    }
    printf("%d checks, %d failed\n", checks, failed);
    return failed ? 1 : 0;
}
