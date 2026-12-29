#!/usr/bin/env bash
set -euo pipefail
APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRIDGE_SOURCE="$APP_DIR/android_bridge/MainActivity.kt"

if ! command -v flutter >/dev/null 2>&1; then
  echo "ERROR: Flutter SDK is not installed or not on PATH." >&2
  echo "Install Flutter and Android SDK, then run this script again." >&2
  exit 127
fi
if [[ ! -f "$BRIDGE_SOURCE" ]]; then
  echo "ERROR: Native Bluetooth bridge source is missing: $BRIDGE_SOURCE" >&2
  exit 3
fi

if [[ ! -f "$APP_DIR/android/gradlew" ]]; then
  echo "Generating Android Gradle scaffold with the installed Flutter SDK..."
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT
  flutter create --platforms=android --org com.zirtech --project-name zirtech_scanner "$TMP_DIR/generated"
  mkdir -p "$APP_DIR/android"
  cp -a "$TMP_DIR/generated/android/." "$APP_DIR/android/"
fi

MANIFEST="$APP_DIR/android/app/src/main/AndroidManifest.xml"
if [[ ! -f "$MANIFEST" ]]; then
  echo "ERROR: Flutter did not generate $MANIFEST" >&2
  exit 2
fi
python3 - "$MANIFEST" <<'PY'
import pathlib, re, sys
path = pathlib.Path(sys.argv[1])
s = path.read_text()
permissions = [
    '    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />',
    '    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />',
    '    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />',
    '    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />',
    '    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />',
    '    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />',
]
for permission in permissions:
    name = re.search(r'android:name="([^"]+)"', permission).group(1)
    if f'android:name="{name}"' not in s:
        s = s.replace('<application', permission + '\n    <application', 1)
if 'android.hardware.bluetooth' not in s:
    feature = '    <uses-feature android:name="android.hardware.bluetooth" android:required="false" />\n'
    s = s.replace('<application', feature + '    <application', 1)
s = re.sub(r'android:label="[^"]*"', 'android:label="Zirtech Scanner"', s, count=1)
path.write_text(s)
PY

KOTLIN_DIR="$APP_DIR/android/app/src/main/kotlin/com/zirtech/zirtech_scanner"
mkdir -p "$KOTLIN_DIR"
cp "$BRIDGE_SOURCE" "$KOTLIN_DIR/MainActivity.kt"

cd "$APP_DIR"
flutter pub get
flutter build apk --release
DIST_DIR="$(dirname "$APP_DIR")/dist"
mkdir -p "$DIST_DIR"
cp "$APP_DIR/build/app/outputs/flutter-apk/app-release.apk" "$DIST_DIR/Zirtech_Scanner_v3.22.2.apk"
printf '\nBuild complete. APK: %s\n' "$DIST_DIR/Zirtech_Scanner_v3.22.2.apk"
