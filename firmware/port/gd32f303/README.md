# Board map: what is known, what is missing

The [fardriver-controllers](https://github.com/jackhumbert/fardriver-controllers)
notes (MIT) trace part of one board, an **ND84530** with a GD32F303CCT6A. The
Yozma IN10's controller names itself SM48V70A. Nobody has shown that the two
boards match, so even the known half has to be checked on the real one.

| Signal | ND84530 | Status |
|---|---|---|
| Hall A, B, C | PB8, PB5, PB4 | published for that board |
| Throttle | PA1 | published for that board |
| Motor temperature | PA0 | published for that board |
| Brake (both levers) | PB3 | published for that board |
| High / low mode switch | PA11 / PA12 | published for that board |
| Dongle serial, TX / RX | PB11 / PB10 as listed (check: the chip's own USART3 is TX PB10, RX PB11) | published for that board |
| Programming port | PA13, PA14 | published for that board |
| **Six gate drive outputs** | | **unknown** |
| **Gate polarity and dead time** | | **unknown** |
| **Hardware over-current shut-off** | | **unknown** |
| **Phase A and C current sensing, and scale** | | **unknown** |
| **Battery current and voltage sensing, and scale** | | **unknown** |
| **Transistor temperature sensor** | | **unknown** |

## Finding the rest

On a spare controller, never one that is on a bike:

1. Photograph both sides. Read the part numbers of the transistors, gate
   drivers and current sensors.
2. With no power, trace from the gate drivers back to the chip with a meter.
3. Check whether the chip is read-protected before anything else. Unlocking a
   protected chip erases it, and there is no copy of the original program to
   put back: from then on it is a development board for good.
4. Power it from a bench supply limited to 1 A, with no motor. Prove the
   over-current shut-off and the dead time with an oscilloscope.
5. Then a small motor on the bench, then the real motor with the wheel locked
   out of contact, and only then a bike.
