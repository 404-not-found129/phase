# Phase motor firmware (experimental, cannot be installed)

A motor-control program written from scratch for a FarDriver-class controller.
**It runs only in simulation. It has never driven a real motor, and it cannot be
built for a real controller:** the circuit that switches the motor has not been
mapped on any FarDriver board. `port/gd32f303/` says what is known and missing,
and stops the build until it is filled in.

Do not try to install any part of this on a bike.

## What is here

    core/    the program: motor control, throttle, limits, faults
    sim/     a simulated bike, and the tests
    port/    the unfinished connection to real hardware
    test.sh  runs everything

The core does field-oriented control from Hall sensors, with field weakening,
motor and battery current limits, three modes, temperature and low-battery
derating, stall protection, and coasting without braking when the throttle
closes. It does no regenerative braking.

It cuts the motor on: over-current, over- and under-voltage, broken or crossed
Hall wires, throttle wire faults, impossible sensor readings, a dead battery
current sensor, an over-hot bridge, and either control loop stopping. Faults
stay latched. The throttle must be seen closed before the motor can start, and
a configuration whose top speed could push more than the trip voltage back
through the diodes is refused.

## What the simulation shows, and does not

`./test.sh` checks these behaviours, including with motor data up to 40% wrong
and noisy sensors. The compiled core is about 7.5 KB for the controller's
processor type.

The simulated motor and battery use example figures, not measurements from a
Yozma. The model leaves out transistor switching, dead time, ripple, magnetic
saturation and heat building up. **Nothing here shows that this is better than the
firmware FarDriver ships**, and no comparison has been made.

Letting go of the throttle at the very top of the speed range gives a light drag
of about 5 A that fades over two seconds, because the motor is then at the limit
of the battery's voltage.

## Before it could go near a bike

Besides the board map: a hardware watchdog, start-up self-tests, a Hall and
motor measurement routine, a settings store, the dongle protocol, a bootloader
that survives a failed update, and bench testing by someone experienced with
high-current motor drives.
