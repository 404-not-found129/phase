# Phase

A tuner for electric bikes with a FarDriver motor controller: the Yozma IN10 and
IN10 Pro, Tuttio Soleil01, Heybike Villain, Arctic Leopard XE Pro S, and others.
It connects through the controller's Bluetooth dongle, shows live data, applies
ready-made or hand-built tunes as a trial you can ride before saving, and keeps
backups of everything it touches.

Phase is independent. It is not made or endorsed by FarDriver or by any bike maker.

**[Download the latest version](https://github.com/404-not-found129/phase/releases/latest)**
for Android 8 or newer. After that, Phase finds new versions by itself.

## Read this first

- **Real-world use is very limited.** The automated tests run against a recorded
  Bluetooth capture from a real FarDriver controller and a simulated one. The app
  has been used with one real bike; not every tune has been tried on hardware.
  Treat the first connection to your bike as a test.
- More power means more heat and wear, and a wrong setting can damage a
  controller, motor or battery. Use it at your own risk.
- Tuning stays locked on a controller until it passes the in-app checks: stock
  backup, plausibility, a comparison against the official app, and a write test
  that changes nothing.
- Installing firmware on a real controller is switched off
  (`hardwareFlashingVerified` in `packages/fardriver/lib/src/firmware.dart`).
  The update handshake has not been confirmed on hardware and a failed attempt
  can leave a controller that will not start. Firmware files can be inspected,
  and the full install can be run on the demo bike.
- Motor self-learning, factory reset and restoring a whole settings file to the
  controller are left to the official app.

## Using it

1. Bike on a stand or held still, dongle plugged in, bike switched on.
2. Garage, then Add a bike. Or press **Open the demo bike** to look around with no hardware.
3. The first read is saved as the stock tune. Work through the tuning checks when asked.
4. Tune: pick a preset (see below) or adjust by hand,
   review, hold to apply. The bike now runs the tune as a trial.
5. Ride it. Save to controller if you like it, Revert if you do not. Switching
   the bike off also brings back what was saved.
6. Unplug the dongle before riding: off, unplug, on.

Current limits cannot go past stock until the battery's continuous discharge
rating is entered under Service, Bike settings.

Torque, Speed and Max reach for limits that start out closed: battery current
past what the bike already ran (needs the pack's rating), motor current up to
the controller's own rating, and top speed past the reference. Picking one of
them asks which to open, with the risk of each spelled out. Left closed, the
preset stays inside what the bike already does.

The tunes come in three groups. Starting points: Stock, Learner, Half power,
Backyard. For the ride: Trail, Street, Pit bike, Enduro, Motocross, Three in
one, Mud and wet, Long range, Get home. More power: Torque, Wheelie, Hill climb,
Deep sand, Race, Speed, Max, Overclock. The ones that suit your bike come first. None carries fixed
currents or speeds; each is worked out from the connected bike's own reference
tune. Overclock is the only one that raises the power curve (field weakening).

The Overclock screen, at the top of the Tune tab, raises only the power settings
and leaves the rest of the tune alone. Small, Medium and Big boost use a
third, two thirds and all of the room the bike has; motor current, battery current, top speed and the power curve
can also be set one by one. The same limits apply as everywhere else, and the
controller's temperature protection is never changed.

### Bikes

The listed bikes are ones sold with a FarDriver controller, going by makers'
and dealers' own pages. Only a Yozma has been used with Phase so far. Any other
bike with a current FarDriver controller, including one fitted as an upgrade,
goes under Other bike. Other makes of controller do not work.

Choosing a bike only changes which tunes are shown first and which voltage is
expected. Limits always come from the connected controller.

### Updating the app

Phase looks for `update.json` at the address set under Service, Updates, then
downloads the APK it names, checks size and SHA-256, and hands it to Android's
installer. It never installs while a bike is connected.

1. Raise the version in `pubspec.yaml` and `lib/core/version.dart`.
2. `tool/release.sh "What changed"` builds `dist/phase-N.apk` and
   `dist/update.json`.
3. Either `tool/serve.sh` offers them to phones on the same Wi-Fi, or attach
   both files to a GitHub release and use `owner/repo` as the address.

Updates only install if signed with `android/keys/phase.keystore`. Keep a copy
of that file somewhere safe and never publish it: without it, a new version can
only be installed by removing the old one, which deletes the backups in it.

### Firmware

Phase tunes the settings of the controller's own firmware. It does not contain
replacement firmware: no source or open replacement for these controllers is
known to exist, and the update handshake is unconfirmed on real hardware.

`firmware/` holds an experimental motor-control program written from scratch. It
runs only against a simulated bike and cannot be built for a real controller. It
is not part of the app.

### The "settings read sensibly" check

It looks for signs that Phase is reading the controller's memory wrongly:
current limits, rated voltage, pole pairs, speeds and throttle voltages that
disagree with each other, with the model name or with the live battery voltage.
That locks tuning, because writing through a wrong reading puts values in the
wrong settings; the page offers a report file to work out why.

A setting that is merely outside the range Phase offers (another app may have
set it that way) locks nothing. Phase lists it, leaves it exactly as it is and
tunes the rest.

### A bike already tuned with another app

Close the other app first: the dongle talks to one app at a time. When Phase
asks whether the bike has been tuned before, say yes. It keeps the settings it
found as "Old tune, from the other app" (shareable as a `.heb` file the
FarDriver app can load), then **Replace the old tune** walks through unlocking,
choosing a Phase tune, applying it as a trial and saving it.

A preset is a complete tune: every setting Phase manages is written, so
nothing is left half-and-half. What Phase cannot do is see the factory values
once another app has overwritten them. Its tunes are then worked out from the
power and speeds the bike was already running and never go above them without a
battery rating. If a settings file saved before the bike was tuned exists, it
can be given to Phase as the factory reference instead; only tunable settings
are taken from it, and it is refused if it comes from a different controller.

## Building

Needs Flutter 3.50 or newer, a JDK and the Android SDK.

    flutter pub get
    flutter build apk --release

The APK lands in `build/app/outputs/flutter-apk/app-release.apk`. Without the
project's signing key, which is not published, it is signed with your own debug
key: fine for your phone, but it will not install over a copy from the releases
page. The iOS folder is generated but has never been built.

## Tests

    cd packages/fardriver && dart test     # protocol, safety policy, simulator
    flutter test test/app_test.dart        # app behaviour on the simulator
    flutter test test/screenshots_test.dart  # re-renders screenshots/

## Layout

    packages/fardriver/   pure Dart: frames, memory map, fields, limits, session, simulator, firmware
    lib/core/             app state, storage, Bluetooth, models
    lib/screens/          Garage, Live, Tune, Profiles, Service and their sub-pages
    lib/theme.dart        colours and type
    firmware/             experimental motor control, simulation only
    screenshots/          every main screen, rendered by the tests

Data lives as JSON files in the app's documents folder. Profiles are shared as
`.phase.json`, backups as `.phase-backup.json` and, where the controller
supplied the full image, as `.heb` for the official tools.

## Limits worth knowing

- Android first. Dark theme only. Portrait only.
- Only the current FarDriver protocol is supported. Older controllers are
  recognised and refused.
- Each written value is read back twice before it counts, so a tune of several
  settings takes a few seconds per setting on real hardware.

See `THIRD_PARTY_NOTICES.md` for credits and licences.
