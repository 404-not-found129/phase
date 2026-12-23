/* What the core needs from a GD32F303 controller board.
 *
 * This deliberately does not compile. Every line below must be measured on the
 * actual board, not guessed: a wrong gate pin, polarity or dead time shorts
 * the battery through the power transistors the first time it switches on.
 * See README.md in this folder for what is known and how to find the rest.
 */
#ifndef PHASE_BOARD_H
#define PHASE_BOARD_H

#if !defined(BOARD_GATE_PINS)        /* six timer outputs, and which phase each drives */ || \
    !defined(BOARD_GATE_ACTIVE_HIGH) /* polarity, high and low side */ || \
    !defined(BOARD_DEAD_TIME_NS)     /* from the transistors and drivers fitted */ || \
    !defined(BOARD_TRIP_INPUT)       /* hardware over-current shut-off, tested */ || \
    !defined(BOARD_PHASE_A_ADC) || !defined(BOARD_PHASE_C_ADC) || !defined(BOARD_PHASE_AMPS_PER_COUNT) || \
    !defined(BOARD_BATTERY_ADC) || !defined(BOARD_BATTERY_AMPS_PER_COUNT) || \
    !defined(BOARD_VBUS_ADC) || !defined(BOARD_VBUS_VOLTS_PER_COUNT) || \
    !defined(BOARD_BRIDGE_TEMP_ADC)  /* which sensor is fitted, and where */
#error "This board has not been mapped. Phase firmware cannot be built for real hardware yet."
#endif

#endif
