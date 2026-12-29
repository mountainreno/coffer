#!/usr/bin/env bash
# Builds coffer.apk with the plain Android SDK tools. Needs ANDROID_HOME and KEYSTORE (a .p12 file, alias coffer) with KEY_PASS set.
set -euo pipefail
trap 'echo "::error::build.sh stopped at line $LINENO"' ERR
cd "$(dirname "$0")"
BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
JAR=$(ls -d "$ANDROID_HOME"/platforms/android-*/android.jar | grep -E 'android-[0-9]+/' | sort -V | tail -1)
rm -rf out && mkdir -p out/classes
"$BT/aapt2" compile --dir res -o out/res.zip
"$BT/aapt2" link -o out/base.apk -I "$JAR" --manifest AndroidManifest.xml --replace-version --version-code "${VERSION:-1}" --version-name "1.${VERSION:-0}" out/res.zip
javac -source 11 -target 11 -classpath "$JAR" -d out/classes $(find src -name '*.java') 2> out/javac.txt || { grep -A2 'error:' out/javac.txt | head -20 | while read -r l; do echo "::error::$l"; done; exit 1; }
"$BT/d8" --release --lib "$JAR" --min-api 29 --output out $(find out/classes -name '*.class')
(cd out && zip -q base.apk classes.dex)
"$BT/zipalign" -f 4 out/base.apk out/aligned.apk
"$BT/apksigner" sign --ks "$KEYSTORE" --ks-type PKCS12 --ks-key-alias coffer --ks-pass env:KEY_PASS --out out/coffer.apk out/aligned.apk
"$BT/apksigner" verify --print-certs out/coffer.apk
