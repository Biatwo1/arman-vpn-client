#!/usr/bin/env python3
"""Adds the TunnelExtension target and the ArmanCore framework to the
Runner Xcode project (app/ios/Runner.xcodeproj).

The extension is the VPN (ios/TunnelExtension): PacketTunnelProvider.swift,
the C bridge to hev-socks5-tunnel (app/android/hev-socks5-tunnel, compiled
into the extension), and the Go core behind ArmanCore.xcframework (gomobile's
build of core/mobile, put in ios/Frameworks by scripts/build-ios.sh). The
framework is linked by both the Runner and the extension, and embedded in
the Runner; the extension reaches it through the app's Frameworks folder.

Run again after regenerating the project (flutter create): it adds what is
missing and rewrites nothing else. python3 app/ios/tool/add_tunnel_target.py
"""

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]  # the repository root
HEV = ROOT / "app/android/hev-socks5-tunnel"
PROJECT = ROOT / "app/ios/Runner.xcodeproj/project.pbxproj"

BUNDLE_ID = "com.arman.firefoxvpn"
EXTENSION_ID = BUNDLE_ID + ".tunnel"
APP_GROUP = "group.com.arman.firefoxvpn"


def uuid(name: str) -> str:
    """A stable 24-hex-digit ID (Xcode's are the same shape) for [name]."""
    return hashlib.sha1(("arman:" + name).encode()).hexdigest()[:24].upper()


def rel(path: Path) -> str:
    """The path relative to app/ios, as the project refers to it."""
    return os.path.relpath(path, ROOT / "app/ios").replace(os.sep, "/")


# The C sources of the engine (hev-socks5-tunnel), the set Android builds
# (its Android.mk's rwildcard) minus the Android JNI and the Windows
# tunnel. The platform files are guarded; on iOS they compile empty.
EXCLUDE = {"src/hev-jni.c", "src/misc/hev-wintun.c"}


def hev_sources() -> list[Path]:
    out = []
    for base in [
        HEV / "src",
        HEV / "src/core/src",
        HEV / "src/misc",
        HEV / "third-part/hev-task-system/src",
        HEV / "third-part/lwip/src",
        HEV / "third-part/yaml/src",
    ]:
        for p in sorted(base.rglob("*.c")):
            rel_to_hev = p.relative_to(HEV).as_posix()
            if rel_to_hev in EXCLUDE:
                continue
            if rel_to_hev.startswith("third-part/hev-task-system/src/lib/misc/"):
                # Windows debugger and stack detector: darwin-needs-none.
                continue
            out.append(p)
    return out


def file_type(path: str) -> str:
    if path.endswith(".c"):
        return "sourcecode.c.c"
    if path.endswith(".h"):
        return "sourcecode.c.h"
    if path.endswith(".swift"):
        return "sourcecode.swift"
    if path.endswith(".xcframework"):
        return "wrapper.xcframework"
    raise ValueError(path)


class Edit:
    def __init__(self, text: str) -> None:
        self.text = text

    def insert_before(self, marker: str, block: str) -> None:
        i = self.text.index(marker)
        self.text = self.text[:i] + block + self.text[i:]

    def replace_once(self, old: str, new: str) -> None:
        assert self.text.count(old) == 1, old
        self.text = self.text.replace(old, new, 1)


def main() -> None:
    text = PROJECT.read_text(encoding="utf-8")

    # Already patched (the extension target is there): rewrite it from
    # scratch, so the script can be run again over a regenerated project.
    if "TunnelExtension" in text:
        start = text.index("/* Begin PBXBuildFile section */")
        end = text.index("\n/* End PBXProject section */")
        raise SystemExit(
            "the project has the TunnelExtension target already; "
            "regenerate the project (flutter create) and run this again"
        )

    e = Edit(text)
    sources = hev_sources()
    local = [
        ROOT / "app/ios/TunnelExtension/PacketTunnelProvider.swift",
        ROOT / "app/ios/TunnelExtension/hev-bridge.c",
    ]
    headers = [ROOT / "app/ios/TunnelExtension/hev-bridge.h"]
    all_refs = sources + local + headers

    # ---- file references and build files
    refs = []
    for p in all_refs:
        r = uuid("ref " + rel(p))
        kind = file_type(p.name)
        line = (
            f"\t\t{r} /* {p.name} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = {kind}; path = {rel(p)}; sourceTree = \"<group>\"; }};\n"
        )
        refs.append((r, p.name, line))
    core_ref = uuid("ref ArmanCore.xcframework")
    core_line = (
        f"\t\t{core_ref} /* ArmanCore.xcframework */ = {{isa = PBXFileReference; "
        f"lastKnownFileType = wrapper.xcframework; path = Frameworks/ArmanCore.xcframework; "
        f"sourceTree = \"<group>\"; }};\n"
    )
    ext_product = uuid("ref TunnelExtension.appex")
    ext_product_line = (
        f"\t\t{ext_product} /* TunnelExtension.appex */ = {{isa = PBXFileReference; "
        f"explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; "
        f"path = TunnelExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; }};\n"
    )
    e.insert_before(
        "/* End PBXFileReference section */",
        "".join(line for _, _, line in refs) + core_line + ext_product_line,
    )

    build_files = []
    for p in sources + local:
        r = uuid("build " + rel(p))
        build_files.append((r, p.name))
        pass
    builds = "".join(
        f"\t\t{r} /* {name} in Sources */ = {{isa = PBXBuildFile; "
        f"fileRef = {uuid('ref ' + rel(p))} /* {name} */; }};\n"
        for (r, name), p in zip(build_files, sources + local)
    )
    core_in_runner = uuid("build ArmanCore in Runner")
    core_in_ext = uuid("build ArmanCore in TunnelExtension")
    core_embed = uuid("embed ArmanCore")
    builds += (
        f"\t\t{core_in_runner} /* ArmanCore.xcframework in Frameworks */ = {{isa = PBXBuildFile; "
        f"fileRef = {core_ref} /* ArmanCore.xcframework */; }};\n"
        f"\t\t{core_in_ext} /* ArmanCore.xcframework in Frameworks */ = {{isa = PBXBuildFile; "
        f"fileRef = {core_ref} /* ArmanCore.xcframework */; }};\n"
        f"\t\t{core_embed} /* ArmanCore.xcframework in Embed Frameworks */ = {{isa = PBXBuildFile; "
        f"fileRef = {core_ref} /* ArmanCore.xcframework */; settings = {{ATTRIBUTES = (CodeSign, ); }}; }};\n"
    )
    e.insert_before("/* End PBXBuildFile section */", builds)

    # link the framework in the Runner (before the extension's phases are
    # added, so the Runner's is still the last phase in its section)
    def phase_block(phase: str) -> tuple[int, int]:
        start = e.text.index(f"\t\t{phase} /*")
        end = e.text.index("\n\t\t};", start) + len("\n\t\t};")
        return start, end

    def append_to_phase(phase: str, line: str) -> None:
        start, end = phase_block(phase)
        block = e.text[start:end]
        assert block.count("files = (") == 1, phase
        block = block.replace(
            "files = (\n", "files = (\n\t\t\t\t" + line + "\n", 1
        )
        e.text = e.text[:start] + block + e.text[end:]

    append_to_phase(
        "97C146EB1CF9000F007C117D",  # the Runner's Frameworks phase
        f"{core_in_runner} /* ArmanCore.xcframework in Frameworks */,",
    )
    append_to_phase(
        "9705A1C41CF9048500538489",  # the Runner's Embed Frameworks phase
        f"{core_embed} /* ArmanCore.xcframework in Embed Frameworks */,",
    )

    # ---- the extension's build phases
    ext_sources_phase = uuid("phase ext Sources")
    ext_frameworks_phase = uuid("phase ext Frameworks")
    sources_list = "".join(
        f"\t\t\t\t{r} /* {name} in Sources */,\n" for (r, name) in build_files
    )
    e.insert_before(
        "/* End PBXSourcesBuildPhase section */",
        f"""\t\t{ext_sources_phase} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{sources_list}\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};

""",
    )
    e.insert_before(
        "/* End PBXFrameworksBuildPhase section */",
        f"""\t\t{ext_frameworks_phase} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{core_in_ext} /* ArmanCore.xcframework in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};

""",
    )

    # ---- groups
    ext_group = uuid("group TunnelExtension")
    engine_group = uuid("group TunnelEngine")
    engine_children = "".join(
        f"\t\t\t\t{r} /* {name} */,\n" for (r, name, _) in refs
        if name.endswith(".c") or name.endswith(".h")
    )
    e.insert_before(
        "/* End PBXGroup section */",
        f"""\t\t{engine_group} /* TunnelEngine */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{engine_children}\t\t);
\t\t\tname = TunnelEngine;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{ext_group} /* TunnelExtension */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{uuid('ref ' + rel(local[0]))} /* PacketTunnelProvider.swift */,
\t\t\t\t{uuid('ref ' + rel(headers[0]))} /* hev-bridge.h */,
\t\t\t\t{uuid('ref ' + rel(local[1]))} /* hev-bridge.c */,
\t\t\t\t{uuid('ref TunnelExtension/Info.plist')} /* Info.plist */,
\t\t\t\t{uuid('ref TunnelExtension/TunnelExtension.entitlements')} /* TunnelExtension.entitlements */,
\t\t\t\t{engine_group} /* TunnelEngine */,
\t\t\t);
\t\t\tname = TunnelExtension;
\t\t\tsourceTree = "<group>";
\t\t}};

""",
    )
    # the group's own members need Info.plist and entitlements refs too
    plist_ref = uuid("ref TunnelExtension/Info.plist")
    ent_ref = uuid("ref TunnelExtension/TunnelExtension.entitlements")
    e.insert_before(
        "/* End PBXFileReference section */",
        f"\t\t{plist_ref} /* Info.plist */ = {{isa = PBXFileReference; "
        f"lastKnownFileType = text.plist.xml; path = TunnelExtension/Info.plist; sourceTree = \"<group>\"; }};\n"
        f"\t\t{ent_ref} /* TunnelExtension.entitlements */ = {{isa = PBXFileReference; "
        f"lastKnownFileType = text.plist.entitlements; path = TunnelExtension/TunnelExtension.entitlements; "
        f"sourceTree = \"<group>\"; }};\n",
    )
    e.replace_once(
        "\t\t\t\t97C146EE1CF9000F007C117D /* Runner.app */,\n"
        "\t\t\t\t331C8081294A63A400263BE5 /* RunnerTests.xctest */,\n"
        "\t\t\t);\n\t\t\tname = Products;",
        "\t\t\t\t97C146EE1CF9000F007C117D /* Runner.app */,\n"
        "\t\t\t\t331C8081294A63A400263BE5 /* RunnerTests.xctest */,\n"
        f"\t\t\t\t{ext_product} /* TunnelExtension.appex */,\n"
        "\t\t\t);\n\t\t\tname = Products;",
    )
    e.replace_once(
        "\t\t\t\t97C146F01CF9000F007C117D /* Runner */,\n"
        "\t\t\t\t97C146EF1CF9000F007C117D /* Products */,\n"
        "\t\t\t\t331C8082294A63A400263BE5 /* RunnerTests */,\n"
        "\t\t\t);",
        "\t\t\t\t97C146F01CF9000F007C117D /* Runner */,\n"
        "\t\t\t\t97C146EF1CF9000F007C117D /* Products */,\n"
        "\t\t\t\t331C8082294A63A400263BE5 /* RunnerTests */,\n"
        f"\t\t\t\t{ext_group} /* TunnelExtension */,\n"
        "\t\t\t);",
    )

    # ---- the target
    target = uuid("target TunnelExtension")
    config_list = uuid("configlist TunnelExtension")
    e.insert_before(
        "/* End PBXNativeTarget section */",
        f"""\t\t{target} /* TunnelExtension */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {config_list} /* Build configuration list for PBXNativeTarget "TunnelExtension" */;
\t\t\tbuildPhases = (
\t\t\t\t{ext_sources_phase} /* Sources */,
\t\t\t\t{ext_frameworks_phase} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = TunnelExtension;
\t\t\tproductName = TunnelExtension;
\t\t\tproductReference = {ext_product} /* TunnelExtension.appex */;
\t\t\tproductType = "com.apple.product-type.app-extension";
\t\t}};

""",
    )
    e.replace_once(
        "\t\t\ttargets = (\n"
        "\t\t\t\t97C146ED1CF9000F007C117D /* Runner */,\n"
        "\t\t\t\t331C8080294A63A400263BE5 /* RunnerTests */,\n"
        "\t\t\t);",
        "\t\t\ttargets = (\n"
        "\t\t\t\t97C146ED1CF9000F007C117D /* Runner */,\n"
        f"\t\t\t\t{target} /* TunnelExtension */,\n"
        "\t\t\t\t331C8080294A63A400263BE5 /* RunnerTests */,\n\t\t\t);",
    )
    e.replace_once(
        "\t\t\t\t\t97C146ED1CF9000F007C117D = {\n"
        "\t\t\t\t\t\tCreatedOnToolsVersion = 7.3.1;",
        f"\t\t\t\t\t{target} = {{\n\t\t\t\t\t\tCreatedOnToolsVersion = 14.0;\n\t\t\t\t\t}};\n"
        "\t\t\t\t\t97C146ED1CF9000F007C117D = {\n"
        "\t\t\t\t\t\tCreatedOnToolsVersion = 7.3.1;",
    )

    # ---- the extension's build configurations
    common = f"""\t\t\t\tCLANG_ENABLE_MODULES = NO;
\t\t\t\t"CODE_SIGN_ENTITLEMENTS" = TunnelExtension/TunnelExtension.entitlements;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = "$(FLUTTER_BUILD_NUMBER)";
\t\t\t\tDYLIB_INSTALL_NAME_BASE = "@rpath";
\t\t\t\tFRAMEWORK_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"$(SRCROOT)/Frameworks",
\t\t\t\t);
\t\t\t\tGCC_C_LANGUAGE_STANDARD = gnu99;
\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = (
\t\t\t\t\t"ENABLE_LIBRARY=1",
\t\t\t\t\t"FD_SET_DEFINED",
\t\t\t\t\t"SOCKLEN_T_DEFINED",
\t\t\t\t\t"ENABLE_STACK_OVERFLOW_DETECTION",
\t\t\t\t\t"ENABLE_IO_SPLICE_SYSCALL",
\t\t\t\t\t"ENABLE_MEMALLOC_SLICE=1",
\t\t\t\t\t"CONFIG_STACK_BACKEND=STACK_MMAP",
\t\t\t\t\t"CONFIG_STACK_OVERFLOW_DETECTION=1",
\t\t\t\t\t"CONFIG_MEMALLOC_SLICE_ALIGN=16",
\t\t\t\t\t"CONFIG_MEMALLOC_SLICE_MAX_SIZE=4096",
\t\t\t\t\t"CONFIG_MEMALLOC_SLICE_MAX_COUNT=1000",
\t\t\t\t\t"CONFIG_SCHED_CLOCK=CLOCK_NONE",
\t\t\t\t\t"YAML_VERSION_MAJOR=0",
\t\t\t\t\t"YAML_VERSION_MINOR=2",
\t\t\t\t\t"YAML_VERSION_PATCH=5",
\t\t\t\t\t"YAML_VERSION_STRING=\\"0.2.5\\"",
\t\t\t\t\t"$(inherited)",
\t\t\t\t);
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tHEADER_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/src",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/src/misc",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/src/core/include",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/third-part/yaml/include",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/third-part/yaml/src",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/third-part/lwip/src/include",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/third-part/lwip/src/ports/include",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/third-part/hev-task-system/include",
\t\t\t\t\t"$(SRCROOT)/../android/hev-socks5-tunnel/third-part/hev-task-system/src",
\t\t\t\t);
\t\t\t\tINFOPLIST_FILE = TunnelExtension/Info.plist;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 15.0;
\t\t\t\tLD_RUNPATH_INSTALL_PATH = "@executable_path/../../Frameworks";
\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {EXTENSION_ID};
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t\tSUPPORTED_PLATFORMS = iphoneos;
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = NO;
\t\t\t\tSWIFT_OBJC_BRIDGING_HEADER = TunnelExtension/TunnelExtension-Bridging-Header.h;
\t\t\t\tSWIFT_VERSION = 5.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t\tVERSIONING_SYSTEM = "apple-generic";
"""
    configs = ""
    for name, extra in [
        ("Debug", '\t\t\t\tONLY_ACTIVE_ARCH = YES;\n\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";\n'),
        ("Release", "\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;\n\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-O\";\n\t\t\t\tVALIDATE_PRODUCT = YES;\n"),
        ("Profile", "\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;\n\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-O\";\n"),
    ]:
        configs += (
            f"\t\t{uuid('config ' + name + ' ext')} /* {name} */ = {{\n"
            "\t\t\tisa = XCBuildConfiguration;\n"
            "\t\t\tbuildSettings = {\n" + common + extra + "\t\t\t};\n"
            f"\t\t\tname = {name};\n\t\t}};\n\n"
        )
    e.insert_before("/* End XCBuildConfiguration section */", configs)
    e.insert_before(
        "/* End XCConfigurationList section */",
        f"""\t\t{config_list} /* Build configuration list for PBXNativeTarget "TunnelExtension" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{uuid('config Debug ext')} /* Debug */,
\t\t\t\t{uuid('config Release ext')} /* Release */,
\t\t\t\t{uuid('config Profile ext')} /* Profile */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};

""",
    )

    # ---- the Runner's own: bundle id, entitlements, framework search
    e.text = e.text.replace(
        "PRODUCT_BUNDLE_IDENTIFIER = com.arman.armanVpn;",
        f"PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};",
    )
    e.text = e.text.replace(
        "INFOPLIST_FILE = Runner/Info.plist;",
        f"INFOPLIST_FILE = Runner/Info.plist;\n"
        "\t\t\t\tCODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;\n"
        "\t\t\t\tFRAMEWORK_SEARCH_PATHS = (\n"
        '\t\t\t\t\t"$(inherited)",\n'
        '\t\t\t\t\t"$(SRCROOT)/Frameworks",\n'
        "\t\t\t\t);\n",
    )

    PROJECT.write_text(e.text, encoding="utf-8", newline="\n")
    print(f"added the TunnelExtension target with {len(build_files)} sources")


if __name__ == "__main__":
    main()
