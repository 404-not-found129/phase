#!/usr/bin/env bash
# Runs the core against the simulated bike, then compiles it for the
# controller's processor type to show it fits. Uses the C compiler in the
# Android NDK if the computer has none of its own.
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d); trap 'rm -rf -- "$out"' EXIT
warn=(-std=c11 -Wall -Wextra -Wconversion -Wno-sign-conversion -Werror)

ndk=$(ls -d "${ANDROID_HOME:-$HOME/Android/Sdk}"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1 || true)
if [ -n "${CC:-}" ]; then cc=("$CC"); elif [ -n "$ndk" ]; then cc=("$ndk/clang" --target=x86_64-linux-android26 -static)
else cc=(cc); fi
"${cc[@]}" "${warn[@]}" -O2 -fsanitize=undefined -fsanitize-trap=undefined -Wdouble-promotion -c core/motor.c -o "$out/motor.o"
"${cc[@]}" -std=c11 -D_GNU_SOURCE -Wall -Wextra -Werror -O2 "$out/motor.o" sim/sim.c sim/test.c -lm -o "$out/test"
"$out/test"

if [ -n "$ndk" ]; then
  "$ndk/clang" --target=thumbv7em-none-eabihf -mcpu=cortex-m4 -mfpu=fpv4-sp-d16 -mfloat-abi=hard -ffreestanding -fno-math-errno \
    "${warn[@]}" -Wdouble-promotion -O2 -c core/motor.c -o "$out/arm.o"
  echo "For the controller's processor (Cortex-M4F):"
  "$ndk/llvm-size" "$out/arm.o"
  "$ndk/llvm-nm" -u "$out/arm.o"
fi
