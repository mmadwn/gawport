#!/bin/bash
# Build Resources/gawport-home.apk from tools/gawport-home. Needs the Android SDK and a JDK, so
# the result is committed and check.sh leaves it alone.
set -euo pipefail
cd "$(dirname "$0")/.."

SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
TOOLS="$SDK/build-tools/36.0.0"
[ -d "$TOOLS" ] || TOOLS="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"

SOURCE=tools/gawport-home
OUT="$(mktemp -d)"
trap 'rm -r "$OUT"' EXIT
"$TOOLS/aapt2" compile --dir "$SOURCE/res" -o "$OUT/res.zip"
"$TOOLS/aapt2" link -I "$JAR" --manifest "$SOURCE/AndroidManifest.xml" --java "$OUT" -o "$OUT/plain.apk" "$OUT/res.zip"
"$JAVA_HOME/bin/javac" -Xlint:-options -source 11 -target 11 -g:none -classpath "$JAR" -d "$OUT/classes" "$SOURCE"/*.java "$OUT"/com/mmadwn/gawport/home/R.java
"$TOOLS/d8" --release --lib "$JAR" --min-api 28 --output "$OUT" $(find "$OUT/classes" -name '*.class')
(cd "$OUT" && zip -q plain.apk classes.dex)
"$TOOLS/zipalign" -f 4 "$OUT/plain.apk" "$OUT/aligned.apk"
# Android wants a signature and Gawport never updates the app in place, so nobody needs to keep the key.
SECRET="$(uuidgen)"
"$JAVA_HOME/bin/keytool" -genkeypair -keystore "$OUT/key" -storepass "$SECRET" -keypass "$SECRET" -alias home \
    -keyalg EC -groupname secp256r1 -validity 36500 -dname "CN=Gawport Home" 2>/dev/null
"$TOOLS/apksigner" sign --ks "$OUT/key" --ks-pass "pass:$SECRET" --v1-signing-enabled false --v4-signing-enabled false --out "$OUT/home.apk" "$OUT/aligned.apk"
cp "$OUT/home.apk" Resources/gawport-home.apk
# For check.sh, which has no Android SDK to see whether the two still belong together.
{ find "$SOURCE" -type f ! -name .DS_Store | LC_ALL=C sort; echo Resources/gawport-home.apk; } | xargs shasum -a 256 > Resources/gawport-home.sha256
echo "built Resources/gawport-home.apk ($(stat -f %z Resources/gawport-home.apk) bytes)"
