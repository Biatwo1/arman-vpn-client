#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
HEV="$ROOT/app/android/hev-socks5-tunnel"
OUT="$ROOT/app/ios/Frameworks"
BUILD="$ROOT/app/build/hev-ios"
HEADERS="$OUT/hev-headers"

COMMON_FLAGS=(
  -O2
  -fPIC
  -DFD_SET_DEFINED
  -DSOCKLEN_T_DEFINED
  -DENABLE_LIBRARY
  -DCOMMIT_ID=\"2.19.3\"
  -DENABLE_STACK_OVERFLOW_DETECTION=1
  -DCONFIG_STACK_BACKEND=STACK_MMAP
  -DCONFIG_STACK_OVERFLOW_DETECTION=1
  -DCONFIG_MEMALLOC_SLICE_ALIGN=16
  -DCONFIG_MEMALLOC_SLICE_MAX_SIZE=4096
  -DCONFIG_MEMALLOC_SLICE_MAX_COUNT=1000
  -DCONFIG_SCHED_CLOCK=CLOCK_NONE
  -DYAML_VERSION_MAJOR=0
  -DYAML_VERSION_MINOR=2
  -DYAML_VERSION_PATCH=5
  '-DYAML_VERSION_STRING="0.2.5"'
  -I"$HEV/include"
  -I"$HEV/src"
  -I"$HEV/src/misc"
  -I"$HEV/src/core/include"
  -I"$HEV/third-part/yaml/include"
  -I"$HEV/third-part/lwip/src/include"
  -I"$HEV/third-part/lwip/src/ports/include"
  -I"$HEV/third-part/hev-task-system/include"
  -I"$HEV/third-part/hev-task-system/src"
)

rm -rf "$BUILD" "$OUT/libhev-socks5-tunnel.xcframework" "$HEADERS"
mkdir -p "$BUILD" "$OUT" "$HEADERS"
cp "$HEV/include/hev-socks5-tunnel.h" "$HEADERS/"

SOURCES=()
while IFS= read -r -d '' source; do
  SOURCES+=("$source")
done < <(
  find \
    "$HEV/src" \
    "$HEV/third-part/yaml/src" \
    "$HEV/third-part/lwip/src" \
    "$HEV/third-part/hev-task-system/src" \
    -type f \( -name '*.c' -o -name '*.S' \) \
    ! -name 'hev-jni.c' \
    -print0
)

build_slice() {
  local sdk="$1"
  local target="$2"
  local slice="$BUILD/$sdk-${target%%-*}"
  local objects=()
  local source object

  mkdir -p "$slice"
  for source in "${SOURCES[@]}"; do
    object="$slice/$(printf '%s' "$source" | shasum | cut -d' ' -f1).o"
    xcrun --sdk "$sdk" clang -target "$target" "${COMMON_FLAGS[@]}" \
      -c "$source" -o "$object"
    objects+=("$object")
  done
  libtool -static -o "$slice/libhev-socks5-tunnel.a" "${objects[@]}"
}

build_slice iphoneos arm64-apple-ios15.0
build_slice iphonesimulator arm64-apple-ios15.0-simulator
build_slice iphonesimulator x86_64-apple-ios15.0-simulator

xcodebuild -create-xcframework \
  -library "$BUILD/iphoneos-arm64/libhev-socks5-tunnel.a" -headers "$HEADERS" \
  -library "$BUILD/iphonesimulator-arm64/libhev-socks5-tunnel.a" -headers "$HEADERS" \
  -library "$BUILD/iphonesimulator-x86_64/libhev-socks5-tunnel.a" -headers "$HEADERS" \
  -output "$OUT/libhev-socks5-tunnel.xcframework"

rm -rf "$HEADERS"
