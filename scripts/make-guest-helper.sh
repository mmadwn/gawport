#!/bin/bash
# Build Resources/guest-helper.dex from tools/guest-helper. Needs the Android SDK and a JDK, so
# the result is committed and check.sh leaves it alone.
set -euo pipefail
cd "$(dirname "$0")/.."

SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
TOOLS="$SDK/build-tools/36.0.0"
[ -d "$TOOLS" ] || TOOLS="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
JAVA="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"

OUT="$(mktemp -d)"
trap 'rm -r "$OUT"' EXIT
"$JAVA/bin/javac" -Xlint:-options -source 11 -target 11 -g:none -classpath "$JAR" -d "$OUT" tools/guest-helper/Helper.java
JAVA_HOME="$JAVA" "$TOOLS/d8" --release --lib "$JAR" --min-api 28 --output "$OUT" "$OUT"/*.class
cp "$OUT/classes.dex" Resources/guest-helper.dex
# For check.sh, which has no Android SDK to see whether the two still belong together.
shasum -a 256 tools/guest-helper/Helper.java > Resources/guest-helper.sha256
echo "built Resources/guest-helper.dex ($(stat -f %z Resources/guest-helper.dex) bytes)"
