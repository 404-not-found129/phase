#include "motor.h"

#define SQRT3 1.73205081f
#define SECTOR (PI_F / 3.0f)
#define MODULATION 0.95f       /* share of the available voltage that gets used */
#define SLOW_LIMIT_S 0.020f    /* fast loop gives up if the slow one is silent this long */

/* ---- small maths ------------------------------------------------------- */

static float m_abs(float x) { return x < 0 ? -x : x; }
static float m_min(float a, float b) { return a < b ? a : b; }
static float m_max(float a, float b) { return a > b ? a : b; }
static float m_clamp(float x, float lo, float hi) { return x < lo ? lo : (x > hi ? hi : x); }
static float m_sqrt(float x) { return x > 0 ? __builtin_sqrtf(x) : 0; }

/* False for NaN and infinity as well as absurd values. */
static bool m_sane(float x, float limit) { return x >= -limit && x <= limit; }

static float m_wrap(float x) {
    if (x > PI_F) x -= TWO_PI_F;
    if (x < -PI_F) x += TWO_PI_F;
    return x;
}

/* x within -2pi..2pi. Error under 0.0002. */
void m_sincos(float x, float *s, float *c) {
    for (int i = 0; i < 2; i++) {
        float a = m_wrap(m_wrap(i ? x + PI_F / 2 : x));
        if (a > PI_F / 2) a = PI_F - a;
        if (a < -PI_F / 2) a = -PI_F - a;
        const float q = a * a;
        const float v = a * (1.0f + q * (-0.166666667f + q * (0.00833333333f + q * (-0.000198412698f + q * 2.6e-6f))));
        *(i ? c : s) = v;
    }
}

/* Space-vector modulation: centres the three phases in the supply so the
 * full line voltage can be used. */
void m_svpwm(float va, float vb, float vbus, float duty[3]) {
    const float half = -0.5f * va, side = 0.5f * SQRT3 * vb;
    const float p[3] = {va, half + side, half - side};
    const float hi = m_max(p[0], m_max(p[1], p[2])), lo = m_min(p[0], m_min(p[1], p[2]));
    const float mid = 0.5f * (hi + lo), k = vbus > 1.0f ? 1.0f / vbus : 0.0f;
    for (int i = 0; i < 3; i++) duty[i] = m_clamp(0.5f + (p[i] - mid) * k, 0.0f, 1.0f);
}

/* ---- configuration ----------------------------------------------------- */

static bool config_ok(const motor_config *c) {
    bool ok = c->pole_pairs >= 1 && c->pole_pairs <= 64 && c->resistance > 0 && c->ld > 0 && c->lq > 0 && c->flux > 0;
    ok = ok && c->fast_dt > 0 && c->fast_dt <= 0.0005f && c->slow_dt >= c->fast_dt && c->slow_dt <= 0.01f;
    ok = ok && c->current_bandwidth > 0 && c->current_bandwidth * c->fast_dt < 0.35f;
    ok = ok && c->phase_limit > 0 && c->phase_trip > c->phase_limit * 1.1f && c->battery_limit > 0;
    ok = ok && c->weaken_limit >= 0 && c->weaken_limit < c->phase_limit;
    ok = ok && c->vbus_empty > 0 && c->vbus_low > c->vbus_empty && c->vbus_trip > c->vbus_low;
    ok = ok && c->throttle_min > 0 && c->throttle_closed > c->throttle_min && c->throttle_open > c->throttle_closed + 0.5f &&
         c->throttle_max > c->throttle_open;
    ok = ok && c->throttle_curve >= 0 && c->throttle_curve <= 1 && c->rise_time > 0 && c->fall_time > 0;
    ok = ok && c->motor_hot > c->motor_warm && c->bridge_hot > c->bridge_warm;
    for (int i = 0; i < 3; i++) {
        ok = ok && c->mode_share[i] >= 0 && c->mode_share[i] <= 1 && c->mode_speed[i] > 0;
        /* Above this speed the motor alone, with the gates open, would push
         * more than the trip voltage back through the diodes. No amount of
         * control software can stop that, so it must never be reachable. */
        ok = ok && c->mode_speed[i] * c->flux * SQRT3 <= 0.9f * c->vbus_trip;
    }
    /* All six sectors must be present exactly once. */
    uint8_t seen = 0;
    for (int i = 0; i < 8; i++) {
        const uint8_t s = c->hall_sector[i];
        if (s == NO_SECTOR) continue;
        if (s > 5 || (seen & (1 << s))) return false;
        seen |= (uint8_t)(1 << s);
    }
    return ok && seen == 0x3F;
}

bool motor_init(motor *m, const motor_config *cfg) {
    /* Assigned rather than memset: there is no C library here. */
    *m = (motor){.cfg = *cfg, .state = STATE_WAIT_RELEASE, .trim = 1.0f};
    if (config_ok(cfg)) return true;
    m->slow_faults = FAULT_CONFIG;
    m->state = STATE_FAULT;
    return false;
}

uint32_t motor_faults(const motor *m) { return m->fast_faults | m->slow_faults; }

static void stop(motor *m) {
    m->state = STATE_FAULT;
    m->gates = false;
    m->want_d = m->want_q = 0;
    m->int_d = m->int_q = 0;
}

static void fast_trip(motor *m, uint32_t why) {
    m->fast_faults |= why;
    stop(m);
}

static void slow_trip(motor *m, uint32_t why) {
    m->slow_faults |= why;
    stop(m);
}

/* ---- rotor position ---------------------------------------------------- */

static float sector_centre(const motor_config *c, uint8_t s) { return m_wrap(m_wrap(c->hall_offset + s * SECTOR)); }

static void hall_step(motor *m, uint8_t code) {
    hall_track *h = &m->hall;
    const motor_config *c = &m->cfg;
    const float dt = c->fast_dt;
    const uint8_t s = c->hall_sector[code & 7];

    h->since = m_min(h->since + dt, 10.0f);
    h->slips = m_max(0, h->slips - 10.0f * dt);

    if (s == NO_SECTOR) {
        if (++h->bad >= 8) {
            h->bad = 8;
            fast_trip(m, FAULT_HALL);
        }
    } else {
        h->bad = 0;
        if (!h->seen) {
            h->seen = true;
            h->sector = s;
        } else if (s == h->sector) {
            h->count = 0;
        } else if (s != h->candidate || h->count == 0) {
            h->candidate = s; /* one sample can be switching noise; believe the second */
            h->count = 1;
        } else {
            const uint8_t step = (uint8_t)((s + 6 - h->sector) % 6);
            const int8_t dir = step == 1 ? 1 : (step == 5 ? -1 : 0);
            if (dir == 0) {
                h->slips += 1.0f;
                h->n = 0;
                if (h->slips > 5.0f) fast_trip(m, FAULT_HALL);
            } else {
                if (dir != h->dir) h->n = 0;
                /* The first edge after a stop ends an interval of unknown start. */
                if (h->dir == dir && h->since < 0.2f) {
                    h->times[h->head] = h->since;
                    h->head = (uint8_t)((h->head + 1) % 6);
                    if (h->n < 6) h->n++;
                }
                float sum = 0;
                for (uint8_t i = 1; i <= h->n; i++) sum += h->times[(h->head + 6 - i) % 6];
                h->speed = h->n ? dir * SECTOR * h->n / sum : 0;
            }
            h->dir = dir;
            h->sector = s;
            h->since = 0;
            h->count = 0;
            /* The edge fell, on average, half a period before the first sample
             * that showed it, and this is the second: 1.5 periods ago. One of
             * those is added below, with every other step. */
            if (h->n && dir != 0) h->angle = m_wrap(sector_centre(c, s) - dir * SECTOR / 2 + h->speed * dt * 0.5f);
        }
    }

    /* No edge for longer than the speed predicts means it has slowed down. */
    if (h->since > 0.2f) {
        h->speed = 0;
        h->n = 0;
        h->dir = 0;
    } else if (h->n && h->since > 0) {
        const float top = SECTOR / h->since;
        h->speed = m_clamp(h->speed, -top, top);
    }

    const float centre = sector_centre(c, h->sector);
    if (h->n == 0) {
        h->angle = centre;
    } else {
        /* Run on between edges, but no further than the sector the sensors say
         * the rotor is in, plus the two periods it takes to notice the next. */
        const float ahead = m_wrap(m_wrap(h->angle + h->speed * dt) - centre);
        const float edge = SECTOR / 2 + m_min(2.0f * m_abs(h->speed) * dt, SECTOR / 2);
        h->angle = m_wrap(m_wrap(centre + m_clamp(ahead, -edge, edge)));
    }
}

/* ---- fast loop --------------------------------------------------------- */

fast_out motor_fast(motor *m, const fast_in *in) {
    const motor_config *c = &m->cfg;
    fast_out out = {.on = false, .duty = {0.5f, 0.5f, 0.5f}};
    if (m->slow_faults & FAULT_CONFIG) return out;
    m->fast_ticks++;
    m->ticks_since_slow++;

    if (!m_sane(in->ia, 5000) || !m_sane(in->ic, 5000) || !m_sane(in->vbus, 500) || !m_sane(in->ibat, 5000)) {
        fast_trip(m, FAULT_SENSOR);
        return out;
    }
    const float ib = -in->ia - in->ic;
    if (m_abs(in->ia) > c->phase_trip || m_abs(ib) > c->phase_trip || m_abs(in->ic) > c->phase_trip) fast_trip(m, FAULT_PHASE_CURRENT);
    if (in->vbus > c->vbus_trip) fast_trip(m, FAULT_OVER_VOLTAGE);
    if ((float)m->ticks_since_slow * c->fast_dt > SLOW_LIMIT_S && m->state != STATE_WAIT_RELEASE) fast_trip(m, FAULT_TIMING);
    hall_step(m, in->hall);

    float s, co;
    m_sincos(m->hall.angle, &s, &co);
    const float al = in->ia, be = (ib - in->ic) * (1.0f / SQRT3);
    m->id = al * co + be * s;
    m->iq = be * co - al * s;
    m->ibat_f += 0.05f * (in->ibat - m->ibat_f);
    m->vbus_f += 0.02f * (in->vbus - m->vbus_f);

    const float w = m->hall.speed;
    /* The faults themselves decide, whatever the slow loop has just written. */
    const bool on = m->gates && m->state == STATE_RUN && motor_faults(m) == 0;
    if (!on) {
        /* Start from the voltage the motor is already making, so switching on
         * at speed does not kick. */
        m->int_d = 0;
        m->int_q = w * c->flux;
        m->vd = m->vq = m->vd_f = m->vq_f = m->id_f = m->iq_f = 0;
        return out;
    }

    const float ed = m->want_d - m->id, eq = m->want_q - m->iq;
    const float bw = c->current_bandwidth;
    const float ff_d = -w * c->lq * m->iq, ff_q = w * c->ld * m->id;
    const float vmax = m_max(in->vbus, 0) / SQRT3 * MODULATION;

    /* d first: it is what keeps the voltage within reach at speed. */
    const float raw_d = bw * c->ld * ed + m->int_d + ff_d;
    const float vd = m_clamp(raw_d, -vmax, vmax);
    const float room = m_sqrt(vmax * vmax - vd * vd);
    const float raw_q = bw * c->lq * eq + m->int_q + ff_q;
    const float vq = m_clamp(raw_q, -room, room);

    /* Integrate only when it does not push further into a limit. */
    const float ki = bw * c->resistance * c->fast_dt;
    /* A faster integral than plant cancellation needs, to track back-EMF
     * error and Hall misplacement. */
    const float kx = 0.05f * bw * bw * c->fast_dt;
    if (raw_d == vd || (raw_d > vd) != (ed > 0)) m->int_d += (ki + kx * c->ld) * ed;
    if (raw_q == vq || (raw_q > vq) != (eq > 0)) m->int_q += (ki + kx * c->lq) * eq;
    m->int_d = m_clamp(m->int_d, -vmax, vmax);
    m->int_q = m_clamp(m->int_q, -vmax, vmax);

    m->vd = vd;
    m->vq = vq;
    m->vd_f += 0.05f * (vd - m->vd_f);
    m->vq_f += 0.05f * (vq - m->vq_f);
    m->id_f += 0.05f * (m->id - m->id_f);
    m->iq_f += 0.05f * (m->iq - m->iq_f);

    /* The new duty acts from the next period on, centred 1.5 periods ahead. */
    m_sincos(m_wrap(m->hall.angle + m_clamp(1.5f * w * c->fast_dt, -1.0f, 1.0f)), &s, &co);
    m_svpwm(vd * co - vq * s, vd * s + vq * co, in->vbus, out.duty);
    out.on = true;
    return out;
}

/* ---- slow loop --------------------------------------------------------- */

/* 1 below warm, 0 at hot. */
static float cool(float t, float warm, float hot) { return m_clamp((hot - t) / (hot - warm), 0, 1); }

/* 0..1, or -1 while the reading is outside what a working throttle gives. */
static float read_throttle(const motor_config *c, float v) {
    if (!(v >= c->throttle_min && v <= c->throttle_max)) return -1;
    const float x = m_clamp((v - c->throttle_closed) / (c->throttle_open - c->throttle_closed), 0, 1);
    return x * (1 - c->throttle_curve) + x * x * x * c->throttle_curve;
}

void motor_slow(motor *m, const slow_in *in) {
    const motor_config *c = &m->cfg;
    const float dt = c->slow_dt;
    if (m->slow_faults & FAULT_CONFIG) return;
    m->ticks_since_slow = 0;

    /* The fast loop must be alive too. */
    if (m->fast_ticks == m->last_fast_ticks) {
        if (++m->stalled_fast > 5) {
            m->stalled_fast = 5;
            slow_trip(m, FAULT_TIMING);
        }
    } else {
        m->stalled_fast = 0;
    }
    m->last_fast_ticks = m->fast_ticks;

    /* A bad throttle reading cuts the request at once and trips after 30 ms. */
    const float raw = read_throttle(c, in->throttle_volts);
    if (raw < 0) {
        m->throttle = 0;
        if (++m->throttle_bad >= 30) {
            m->throttle_bad = 30;
            slow_trip(m, FAULT_THROTTLE);
        }
    } else {
        m->throttle_bad = 0;
        m->throttle = raw;
    }

    /* A missing temperature sensor counts as warm, not as cold. */
    m->motor_temp = in->motor_temp;
    m->bridge_temp = in->bridge_temp;
    const bool no_motor_sense = !(in->motor_temp > -40 && in->motor_temp < 220);
    const bool no_bridge_sense = !(in->bridge_temp > -40 && in->bridge_temp < 180);
    if (no_bridge_sense) slow_trip(m, FAULT_SENSOR);
    else if (in->bridge_temp > c->bridge_hot + 10) slow_trip(m, FAULT_HOT);
    float derate = m_min(no_motor_sense ? 0.5f : cool(in->motor_temp, c->motor_warm, c->motor_hot), cool(in->bridge_temp, c->bridge_warm, c->bridge_hot));

    if (motor_faults(m)) {
        stop(m);
        return;
    }

    /* Power-up interlock: throttle closed for a quarter of a second first. */
    if (m->state == STATE_WAIT_RELEASE) {
        m->released_for = (raw >= 0 && raw < 0.01f) ? m->released_for + dt : 0;
        if (m->released_for < 0.25f) return;
        m->state = STATE_READY;
    }

    const float w = m->hall.speed, vbus = m->vbus_f;
    if (vbus < c->vbus_empty * 0.85f) {
        slow_trip(m, FAULT_UNDER_VOLTAGE);
        return;
    }
    derate = m_min(derate, m_clamp((vbus - c->vbus_empty) / (c->vbus_low - c->vbus_empty), 0, 1));

    /* Full current into a rotor that will not turn heats one phase only. */
    const uint8_t mode = in->mode > 2 ? 0 : in->mode;
    const bool stuck = m_abs(w) < 20 && m->iq_f > 0.5f * c->phase_limit;
    m->stall_heat = m_clamp(m->stall_heat + (stuck ? dt / 2.5f : -dt / 5.0f), 0, 1);
    if (m->stall_heat > 0.5f) derate = m_min(derate, 1.4f - 0.8f * m->stall_heat);

    const float top = c->mode_speed[mode];
    derate = m_min(derate, m_clamp((top - w) / (0.05f * top), 0, 1));

    float target = in->brake ? 0 : m->throttle * c->mode_share[mode] * c->phase_limit * derate;

    /* Field weakening: push d current negative while the voltage is nearly
     * used up. It follows the voltage and not the throttle, because above
     * base speed letting go of it would brake the bike hard. */
    const float vmax = vbus / SQRT3 * MODULATION;
    const float used = vmax > 1 ? m_sqrt(m->vd_f * m->vd_f + m->vq_f * m->vq_f) / vmax : 0;
    m->weaken = m_clamp(m->weaken + (used - 0.93f) * c->weaken_limit * 40.0f * dt, 0, c->weaken_limit);
    target = m_min(target, m_sqrt(c->phase_limit * c->phase_limit - m->weaken * m->weaken));

    /* Battery current: predicted from the power now being used, then trimmed
     * by what the battery sensor really shows. */
    const float d_power = 1.5f * m->vd_f * m->id_f;
    const float over = (c->battery_limit - m->ibat_f) / c->battery_limit;
    m->trim = m_clamp(m->trim + over * 4.0f * dt, 0.5f, 1.0f);
    if (m->vq_f > 1.0f) target = m_min(target, m_max(0, (c->battery_limit * m->trim * vbus - d_power) / (1.5f * m->vq_f)));

    const float up = c->phase_limit / c->rise_time * dt, down = c->phase_limit / c->fall_time * dt;
    m->request = m_clamp(target, m->request - down, m->request + up);

    /* The two ways of knowing battery current must roughly agree. */
    if (m->gates) {
        const float expect = vbus > 1 ? (d_power + 1.5f * m->vq_f * m->iq_f) / vbus : 0;
        const bool differs = m_abs(expect - m->ibat_f) > 0.35f * c->battery_limit + 5;
        m->sense_bad = differs ? (uint8_t)(m->sense_bad + 1) : 0;
        if (m->sense_bad >= 50) {
            slow_trip(m, FAULT_BATTERY_SENSE);
            return;
        }
    }

    /* Coast with the gates open, except where the motor makes nearly battery
     * voltage: there, staying in control is what prevents braking. */
    const bool fast = m_abs(w) * c->flux * SQRT3 > (m->gates ? 0.75f : 0.85f) * vbus;
    const bool run = m->request > 0 || (m->state == STATE_RUN && fast);
    if (!run) m->weaken = 0;
    m->want_d = -m->weaken;
    m->want_q = m->request;
    m->state = run ? STATE_RUN : STATE_READY;
    m->gates = run;
    if (motor_faults(m)) stop(m); /* one may have arrived during the lines above */
}

bool motor_clear_faults(motor *m, const slow_in *in) {
    if (m->state != STATE_FAULT || (m->slow_faults & FAULT_CONFIG)) return false;
    const float t = read_throttle(&m->cfg, in->throttle_volts);
    if (t < 0 || t > 0.01f || m_abs(m->hall.speed) > 1 || m->hall.bad) return false;
    m->fast_faults = m->slow_faults = 0;
    m->released_for = 0;
    m->request = m->weaken = 0;
    m->trim = 1;
    m->hall.slips = 0;
    m->state = STATE_WAIT_RELEASE; /* whatever is still wrong trips again */
    return true;
}
