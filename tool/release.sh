#!/usr/bin/env bash
# Builds a release into dist/: the APK and the update.json that installed
# copies of Phase look for.
#
#   tool/release.sh "What changed" "Another change"
#
# Raise `version:` in pubspec.yaml and lib/core/version.dart first. Set
# UPDATE_FEED to build in a default update address.
set -euo pipefail
cd "$(dirname "$0")/.."

export JAVA_HOME="${JAVA_HOME:-$HOME/development/jdk}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/Sdk}"
export PATH="$HOME/development/flutter/bin:$JAVA_HOME/bin:$PATH"

# The certificate on every copy of Phase installed so far. Android refuses an
# update signed with anything else, so a build that differs is useless.
CERT=1165f10cae556f46c5a37d707c34184254177d3721e3d74cdfeef31440ddbc83

line=$(sed -n 's/^version: //p' pubspec.yaml)
version=${line%+*}
build=${line#*+}
grep -q "appVersion = '$version'" lib/core/version.dart && grep -q "appBuild = $build;" lib/core/version.dart || {
  echo "pubspec.yaml says $line but lib/core/version.dart does not." >&2; exit 1; }

# Phones only: leaving out the emulator's processor type keeps the download small.
# Flutter writes the project's full path into the app, and that path holds the
# name of whoever built it. So build a throwaway copy in a folder that does not.
work=$(mktemp -d /tmp/phase-build.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
tar -c --exclude=./build --exclude=./dist --exclude=./.dart_tool --exclude=./android/.gradle \
    --exclude=./ios --exclude=./screenshots --exclude=./test --exclude=./firmware . | tar -x -C "$work"
(cd "$work" && flutter build apk --release --target-platform android-arm,android-arm64 --dart-define=UPDATE_FEED="${UPDATE_FEED:-}")
apk=$work/build/app/outputs/flutter-apk/app-release.apk

python3 -I - "$apk" "$HOME" "$(id -un)" <<'PY'
import sys, zipfile
apk, *private = sys.argv[1:]
z = zipfile.ZipFile(apk)
bad = [n for n in z.namelist() for d in [z.read(n).lower()] if any(p.lower().encode() in d for p in private)]
if bad:
    sys.exit('This build contains your home folder or user name, in: ' + ', '.join(bad))
PY

tools=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
"$tools/apksigner" verify --print-certs "$apk" | grep -q "SHA-256 digest: $CERT" || {
  echo "Signed with the wrong key. Restore android/keys/phase.keystore." >&2; exit 1; }

mkdir -p dist
rm -f dist/phase-*.apk
cp "$apk" "dist/phase-$build.apk"
python3 -I - "$version" "$build" "$@" <<'PY'
import hashlib, json, pathlib, sys
version, build, notes = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
apk = pathlib.Path(f'dist/phase-{build}.apk')
data = apk.read_bytes()
pathlib.Path('dist/update.json').write_text(json.dumps({
    'app': 'app.phasetuner', 'build': build, 'version': version, 'apk': apk.name,
    'size': len(data), 'sha256': hashlib.sha256(data).hexdigest(), 'notes': notes,
}, indent=1) + '\n')
PY
ls -lh dist
