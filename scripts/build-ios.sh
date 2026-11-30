#!/bin/bash
# Builds the iOS app and its VPN tunnel extension into an unsigned IPA
# (Payload/Runner.app), for signing afterwards: an enterprise certificate,
# as the user of this port does. macOS with Xcode only; Windows cannot
# build for iOS.
#
#   scripts/build-ios.sh [--out-dir DIR]
#
# What it builds:
#   core/mobile (Go) -> app/ios/Frameworks/ArmanCore.xcframework  (gomobile:
#     this version of gomobile outputs nothing else)
#   the Runner app  (Flutter, app/ios) — links and embeds the framework
#   the TunnelExtension (app/ios/TunnelExtension) — the VPN: the Go core
#     and hev-socks5-tunnel (app/android/hev-socks5-tunnel) in the
#     extension's process, on the packets of NEPacketTunnelFlow
#   Runner.app + PlugIns/TunnelExtension.appex -> dist/Arman-VPN-<v>-iOS-unsigned.ipa
#
# The IPA has no signature: sign it with the entitlements it needs
# (docs/IOS.md): the app group, and networking.vpn for the app and the
# extension.

set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${OUT_DIR:-dist}"
VERSION="$(sed -n 's/^version:[[:space:]]*\([0-9]*\.[0-9]*\.[0-9]*\).*/\1/p' app/pubspec.yaml)"
LD_FLAGS="-s -w -X github.com/armanlife/arman-vpn-client/core/internal/version.Current=$VERSION"

# The gomobile of the other builds (.github/workflows/build.yml); set
# GOMOBILE_VERSION to move it together with that file.
GOMOBILE_VERSION="${GOMOBILE_VERSION:-v0.0.0-20260908204917-8b95e45f8d3e}"

command -v flutter >/dev/null || { echo "flutter is not in PATH"; exit 1; }
command -v gomobile >/dev/null || {
    echo "installing gomobile/gobind $GOMOBILE_VERSION"
    go install "golang.org/x/mobile/cmd/gomobile@$GOMOBILE_VERSION" "golang.org/x/mobile/cmd/gobind@$GOMOBILE_VERSION"
}

echo "== the Go core: ArmanCore.xcframework"
mkdir -p app/ios/Frameworks
rm -rf app/ios/Frameworks/ArmanCore.xcframework
(cd core && gomobile bind -target=ios -trimpath -ldflags "$LD_FLAGS" \
    -o ../app/ios/Frameworks/ArmanCore.xcframework ./mobile)

echo "== the app"
(cd app && flutter pub get)
(cd app && flutter build ios --release --no-codesign --dart-define=APP_VERSION=$VERSION)
APP="app/build/ios/iphoneos/Runner.app"

echo "== the tunnel extension"
# -derivedDataPath needs -scheme (which the Flutter project gives only its
# own targets), so the products go to SYMROOT/Release-iphoneos instead.
BUILD="$PWD/app/build/xcode"
xcodebuild -project app/ios/Runner.xcodeproj -target TunnelExtension \
    -configuration Release -sdk iphoneos \
    SYMROOT="$BUILD" OBJROOT="$BUILD/obj" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="" \
    -quiet build
APEX="$BUILD/Release-iphoneos/TunnelExtension.appex"

echo "== the IPA"
rm -rf "$OUT/ios-ipa" && mkdir -p "$OUT/ios-ipa/Payload"
cp -R "$APP" "$OUT/ios-ipa/Payload/Runner.app"
mkdir -p "$OUT/ios-ipa/Payload/Runner.app/PlugIns"
cp -R "$APEX" "$OUT/ios-ipa/Payload/Runner.app/PlugIns/"
mkdir -p "$OUT"
rm -f "$OUT/Arman-VPN-$VERSION-iOS-unsigned.ipa"
(cd "$OUT/ios-ipa" && zip -qry "../Arman-VPN-$VERSION-iOS-unsigned.ipa" Payload)
rm -r "$OUT/ios-ipa"
echo "built $OUT/Arman-VPN-$VERSION-iOS-unsigned.ipa"
