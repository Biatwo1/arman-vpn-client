# The iOS port (the unsigned IPA)

iOS has neither the Android VPN's VpnService nor the desktop's TUN: a VPN
is a Network Extension the app configures and the system runs as its own
process. The port follows the Android app (app/README.md):

* the UI is the same Flutter app; its platform side is the method channel
  `app/ios` (AppDelegate.swift), MainActivity.kt's
* the Go core (core/mobile, gomobile: ArmanCore.xcframework) runs in the
  app's process while the UI is open (the proxy off, so settings and
  accounts work), and in the extension's process while the VPN is up,
  which iOS keeps running with the UI closed
* the extension (ios/TunnelExtension) is CoreService.kt and Tun2Socks.kt
  in one: PacketTunnelProvider.swift runs the core with the proxy on, and
  hev-socks5-tunnel (the same C library as Android's, compiled into the
  extension) turns the packets iOS hands it into SOCKS5 connections to the
  core. The library reads and writes the "interface" through a datagram
  socketpair in the utun protocol's form; the provider pumps the other
  end into and out of NEPacketTunnelFlow
* the data folder is in the app group `group.com.arman.firefoxvpn`,
  which both processes see: the core's HTTP API address and token
  (local-api.address, local-api.token) are written there, so the UI
  talks to whichever core runs through the same loopback API as everywhere

What does not exist on iOS: routing single apps through the VPN (Android's
app routing, which iOS does not allow), and the phone's country from the
telephony network.

## Building

A Mac with Xcode builds iOS; nothing else does, Windows included. Without
one, build in the cloud with GitHub Actions (a macOS runner):

1. Push this repository to your own GitHub one (the upstream one cannot
   run your code)
2. Actions -> iOS -> Run workflow
3. Take the artifact `ios-ipa`: `Arman-VPN-<version>-iOS-unsigned.ipa`

With a Mac: `scripts/build-ios.sh` (Flutter, Go, gomobile and Xcode
installed) builds the same IPA into dist/.

## Signing with an enterprise certificate

The IPA is unsigned: it installs on nothing yet. Sign the app and the
extension with the entitlements in this repository (the artifact
`ios-entitlements` has them), which need the provisioning profile of the
certificate to allow:

* `com.apple.security.application-groups`: `group.com.arman.firefoxvpn`
  (both the app and the extension) — without it, neither can find the
  data folder and the app cannot start
* `com.apple.developer.networking.vpn` (both): without it the app cannot
  configure the VPN; the profile's owners must have granted it to the
  enterprise program. Profiles without it sign, but the VPN never comes
  up. (An enterprise distribution profile cannot be created for network
  extensions at all on some accounts: there the App Store, or a developer
  or ad-hoc profile, is the only way)

On a Mac, signing an unpacked IPA with an enterprise identity and its
profile:

```bash
unzip Arman-VPN-*-iOS-unsigned.ipa
APP=Payload/Runner.app
PROFILE=enterprise.mobileprofile  # the extension's profile: it has the
                                 # app group and networking.vpn in it

codesign -f --entitlements app/ios/TunnelExtension/TunnelExtension.entitlements \
    --sign "Enterprise Identity" "$APP/PlugIns/TunnelExtension.appex"
codesign -f --entitlements app/ios/Runner/Runner.entitlements \
    --sign "Enterprise Identity" "$APP"
zip -qry Arman-VPN-iOS.ipa Payload
```

(The bundle identifiers are already right: the app
com.arman.firefoxvpn, the extension com.arman.firefoxvpn.tunnel. Both
profiles — one for the app, one for the extension — must cover them, and
the app's profile must have the app group and the VPN entitlement too.)

With a signing service instead, give it the entitlements above for both
the app and the appex; one that re-signs only the outer app leaves the
extension's signature broken and iOS drops the VPN on install.

## The known risks

What has not been built yet anywhere (no Mac was at hand) — the first
cloud build checks it, and the fixes are local:

* gomobile's generated method names in the Swift calls (Mobile.*): the
  form is the usual gomobile one; the compiler settles any difference at
  once
* the cross-process loopback: the UI (the app's process) reaching the
  extension's core over 127.0.0.1. iOS allows it; if a sandbox blocked it,
  the UI would lose the API while the VPN is up (the VPN itself is
  untouched: the extension's engine talks to its own core in the same
  process)
* Go's root certificates: on iOS they come through a private API
  (SecTrustCopyCertificates), which the App Store rejects and enterprise
  signing does not. If TLS to Mozilla failed, the fix is to bundle the
  root set as core/mobile/roots.go does for Android
