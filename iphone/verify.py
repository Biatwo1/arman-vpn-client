"""Check the device IPA before GitHub publishes it for on-device signing."""
import os
import plistlib
import sys
import zipfile
from pathlib import Path

ipa = Path(sys.argv[1])
app = "Payload/Runner.app/"
extension = app + "PlugIns/PacketTunnel.appex/"
with zipfile.ZipFile(ipa) as archive:
    assert archive.testzip() is None
    def info(root):
        return plistlib.loads(archive.read(root + "Info.plist"))
    host, tunnel = info(app), info(extension)
    assert host["CFBundleIdentifier"] == os.environ["APP_BUNDLE_ID"]
    assert tunnel["CFBundleIdentifier"] == host["CFBundleIdentifier"] + ".tunnel"
    assert host["ArmanAppGroup"] == tunnel["ArmanAppGroup"] == os.environ["APP_GROUP"]
    assert host["CFBundleVersion"] == tunnel["CFBundleVersion"]
    assert host["CFBundleShortVersionString"] == tunnel["CFBundleShortVersionString"]
    assert tunnel["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.networkextension.packet-tunnel"
    assert tunnel["NSExtension"]["NSExtensionPrincipalClass"].endswith(".PacketTunnel")
    for prefix, bundle in ((app, host), (extension, tunnel)):
        assert bundle["CFBundleSupportedPlatforms"] == ["iPhoneOS"]
        name = prefix + bundle["CFBundleExecutable"]
        with archive.open(name) as binary:
            header = binary.read(8)
        assert header == bytes.fromhex("cffaedfe0c000001"), (name, header.hex())
    for name in ("Flutter", "App"):
        assert archive.getinfo(app + f"Frameworks/{name}.framework/{name}").file_size > 0
for name in ("Host", "Tunnel"):
    rights = plistlib.loads((ipa.parent / (name + ".entitlements")).read_bytes())
    assert rights["com.apple.developer.networking.networkextension"] == ["packet-tunnel-provider"]
    assert rights["com.apple.security.application-groups"] == [os.environ["APP_GROUP"]]
print("Verified device binaries, embedded extension, Flutter frameworks, bundle identifiers, and signing templates.")
