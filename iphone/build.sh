#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export APP_BUNDLE_ID="${APP_BUNDLE_ID:-com.biatwo.armanvpn}"
export APP_GROUP="${APP_GROUP:-group.$APP_BUNDLE_ID}"
export APP_VERSION="$(sed -nE 's/^version: ([^+]+)\+.*/\1/p' app/pubspec.yaml)"
export BUILD_NUMBER="$(sed -nE 's/^version: [^+]+\+([0-9]+).*/\1/p' app/pubspec.yaml)"
# Generate only Apple's Flutter host skeleton from the release paired with the app.
flutter create --no-pub --platforms=ios --project-name arman_vpn "$tmp/template"
mkdir -p app/ios
cp -R "$tmp/template/ios/." app/ios/
swift iphone/icons.swift
native="$root/app/ios/Native"
mkdir -p "$native" dist/iphone
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
clang="$(xcrun --sdk iphoneos --find clang)"
export ARCH_FLAGS="-target arm64-apple-ios15.0 -isysroot $sdk"
(cd core && go test ./mobile && CGO_ENABLED=1 GOOS=ios GOARCH=arm64 CC="$clang" CGO_CFLAGS="$ARCH_FLAGS" CGO_LDFLAGS="$ARCH_FLAGS"     go build -trimpath -buildmode=c-archive -ldflags "-s -w -X github.com/armanlife/arman-vpn-client/core/internal/version.Current=$APP_VERSION" -o "$native/libArman.a" ./cmd/iphone-core)
# HEV's Apple build, restricted to the arm64 iPhone device slice.
curl --fail --location --retry 3 -o "$tmp/hev.tar.xz" https://github.com/heiher/hev-socks5-tunnel/releases/download/2.20.0/hev-socks5-tunnel-2.20.0.tar.xz
echo "bc2ce746a0beeb71030d3ffe299f5a9d48e2895902d3883c2cac1a551ee128e9  $tmp/hev.tar.xz" | shasum -a 256 -c -
mkdir "$tmp/hev"
tar -xf "$tmp/hev.tar.xz" -C "$tmp/hev" --strip-components=1
(cd "$tmp/hev" && make -s -j4 CC="$clang" PP="$clang" CFLAGS="$ARCH_FLAGS" static &&     xcrun libtool -static -o "$native/libHev.a" bin/libhev-socks5-tunnel.a third-part/{lwip/bin/liblwip,yaml/bin/libyaml,hev-task-system/bin/libhev-task-system}.a)
cp "$tmp/hev/src/hev-main.h" "$native/"
# Exercise HEV's Apple packet framing and mapped DNS without a VPN profile.
packet_test() {
    mac_clang="$(xcrun --sdk macosx --find clang)"
    mac_flags="-target $(uname -m)-apple-macos13.0 -isysroot $(xcrun --sdk macosx --show-sdk-path)"
    (cd "$tmp/hev" && make -s clean && make -s -j4 CC="$mac_clang" PP="$mac_clang" CFLAGS="$mac_flags" static &&
        "$mac_clang" $mac_flags -dynamiclib -Wl,-u,_hev_socks5_tunnel_main_from_str -Wl,-u,_hev_socks5_tunnel_quit -o "$tmp/libHevTest.dylib" bin/libhev-socks5-tunnel.a third-part/{lwip/bin/liblwip,yaml/bin/libyaml,hev-task-system/bin/libhev-task-system}.a)
    (cd core && ARMAN_HEV_TEST_LIBRARY="$tmp/libHevTest.dylib" go test -count=1 -v -run '^TestDarwinMappedDNS
}
packet_test &
packet_test_pid=$!
cp iphone/{Shared,PacketTunnel,Host}.swift "$native/"
cp iphone/Extension-Bridge.h "$native/"
# Some runner images install the CocoaPods gems using Homebrew's private Ruby.
ruby -rxcodeproj -e 'puts Xcodeproj::VERSION' || gem install --user-install --no-document xcodeproj -v 1.27.0
ruby iphone/project.rb
(cd app && flutter pub get)
if ! (cd app && flutter build ios --release --no-codesign -v --dart-define=APP_VERSION="$APP_VERSION" --dart-define=IPHONE_RUN="${GITHUB_RUN_ID:-0}" --dart-define=IPHONE_REPO="${GITHUB_REPOSITORY:-Biatwo1/arman-vpn-client}") > "$tmp/xcode.log" 2>&1; then
    grep -Ei -C 3 'error:|error \(Xcode\)|multiple commands produce|note: target|cycle inside|undefined symbol|could not build|failed to build' "$tmp/xcode.log" | tail -230 || true
    exit 1
fi
wait "$packet_test_pid"
mkdir -p "$tmp/package/Payload"
ditto app/build/ios/iphoneos/Runner.app "$tmp/package/Payload/Runner.app"
(cd "$tmp/package" && /usr/bin/zip -qry "$root/dist/iphone/Arman-iPhone-unsigned.ipa" Payload)
cp app/ios/Native/{Host,Tunnel}.entitlements dist/iphone/
cp iphone/INSTALL.md dist/iphone/
python3 iphone/verify.py dist/iphone/Arman-iPhone-unsigned.ipa
(cd dist/iphone && shasum -a 256 *.ipa > SHA256SUMS)
 ./mobile)
}
packet_test &
packet_test_pid=$!
cp iphone/{Shared,PacketTunnel,Host}.swift "$native/"
cp iphone/Extension-Bridge.h "$native/"
# Some runner images install the CocoaPods gems using Homebrew's private Ruby.
ruby -rxcodeproj -e 'puts Xcodeproj::VERSION' || gem install --user-install --no-document xcodeproj -v 1.27.0
ruby iphone/project.rb
(cd app && flutter pub get)
if ! (cd app && flutter build ios --release --no-codesign -v --dart-define=APP_VERSION="$APP_VERSION" --dart-define=IPHONE_RUN="${GITHUB_RUN_ID:-0}" --dart-define=IPHONE_REPO="${GITHUB_REPOSITORY:-Biatwo1/arman-vpn-client}") > "$tmp/xcode.log" 2>&1; then
    grep -Ei -C 3 'error:|error \(Xcode\)|multiple commands produce|note: target|cycle inside|undefined symbol|could not build|failed to build' "$tmp/xcode.log" | tail -230 || true
    exit 1
fi
wait "$packet_test_pid"
mkdir -p "$tmp/package/Payload"
ditto app/build/ios/iphoneos/Runner.app "$tmp/package/Payload/Runner.app"
(cd "$tmp/package" && /usr/bin/zip -qry "$root/dist/iphone/Arman-iPhone-unsigned.ipa" Payload)
cp app/ios/Native/{Host,Tunnel}.entitlements dist/iphone/
cp iphone/INSTALL.md dist/iphone/
python3 iphone/verify.py dist/iphone/Arman-iPhone-unsigned.ipa
(cd dist/iphone && shasum -a 256 *.ipa > SHA256SUMS)
