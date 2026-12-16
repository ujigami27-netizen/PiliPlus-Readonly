#!/usr/bin/env bash
set -euo pipefail

# PiliPeace local Android Release build script
# Usage:
#   ./scripts/build_android_local.sh              # Build arm64-v8a release APK (default)
#   ./scripts/build_android_local.sh --all-abis   # Build split APKs for arm64-v8a + armeabi-v7a

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

TARGET_PLATFORMS="android-arm64"
if [[ "${1:-}" == "--all-abis" ]]; then
  TARGET_PLATFORMS="android-arm64,android-arm"
fi

if ! command -v flutter >/dev/null 2>&1; then
  echo "[ERROR] 'flutter' not found in PATH. Please install Flutter 3.50.x or export PATH." >&2
  exit 1
fi

if [[ -z "${JAVA_HOME:-}" ]]; then
  echo "[WARN] JAVA_HOME is not set; Gradle will use system default Java (JDK 21 required by AGP 9.0)."
fi

if [[ ! -f "$ROOT_DIR/android/key.properties" ]]; then
  echo "[WARN] android/key.properties not found. Release build may fall back to debug signing or fail."
  echo "       Create android/key.properties with storeFile, storePassword, keyAlias, keyPassword."
fi

echo "==> Running flutter pub get..."
flutter pub get

echo "==> Building PiliPeace Android Release APK (${TARGET_PLATFORMS})..."
bash "$ROOT_DIR/android/gradlew" -p "$ROOT_DIR/android" assembleRelease \
  -Ptarget-platform="$TARGET_PLATFORMS" \
  -Psplit-per-abi=true \
  -Ptree-shake-icons=false \
  --no-daemon

OUT_DIR="$ROOT_DIR/build/app/outputs/flutter-apk"
echo "==> Build complete. Output APKs:"
ls -lh "$OUT_DIR"/*-release.apk
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "$OUT_DIR"/*-release.apk
fi
