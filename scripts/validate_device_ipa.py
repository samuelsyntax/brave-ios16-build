"""Validate the device bundle before publishing a pre-signing IPA."""

import argparse
import plistlib
import struct
import zipfile
from pathlib import PurePosixPath


ARM64 = 0x0100000C
ARM64E = 2
IPHONE_OS = 2
IOS_VERSION_MIN = 0x25
BUILD_VERSION = 0x32
ENCRYPTION_COMMANDS = {0x21, 0x2C}
PAYLOAD_APP = PurePosixPath("Payload/Client.app")
EXPECTED_ID = "com.brave.ios.browser.ios16backport"
EXPECTED_VERSION = ("1.101", "65")
V2_ID = "com.brave.ios.browser"


def version_text(number):
    return f"{number >> 16}.{number >> 8 & 255}.{number & 255}"


def arm64_offset(binary):
    magic = struct.unpack(">I", binary.read(4))[0]
    if magic == 0xCFFAEDFE:
        return 0
    if magic not in (0xCAFEBABE, 0xCAFEBABF):
        raise ValueError("expected a 64-bit iOS Mach-O")
    count = struct.unpack(">I", binary.read(4))[0]
    layout = ">IIQQII" if magic == 0xCAFEBABF else ">IIIII"
    for _ in range(count):
        cpu, subtype, offset, *_ = struct.unpack(layout, binary.read(struct.calcsize(layout)))
        if cpu == ARM64 and subtype & 0xffffff != ARM64E:
            return offset
    raise ValueError("universal binary is missing arm64")


def inspect_arm64(binary):
    binary.seek(arm64_offset(binary))
    magic, cpu, subtype, _, command_count, command_size, _, _ = struct.unpack(
        "<8I", binary.read(32)
    )
    if (magic, cpu) != (0xFEEDFACF, ARM64) or subtype & 0xffffff == ARM64E:
        raise ValueError("expected an arm64 device slice compatible with the iPhone X")
    blob = binary.read(command_size)
    offset = 0
    versions = []
    for _ in range(command_count):
        command, size = struct.unpack_from("<II", blob, offset)
        if size < 8 or offset + size > len(blob):
            raise ValueError("invalid Mach-O load command")
        if command == BUILD_VERSION:
            platform, minimum = struct.unpack_from("<II", blob, offset + 8)
            if platform != IPHONE_OS:
                raise ValueError(f"slice declares platform {platform} instead of iOS device")
            versions.append(minimum)
        if command == IOS_VERSION_MIN:
            versions.append(struct.unpack_from("<I", blob, offset + 8)[0])
        if command in ENCRYPTION_COMMANDS and struct.unpack_from("<I", blob, offset + 16)[0]:
            raise ValueError("the device slice is encrypted")
        offset += size
    if not versions:
        raise ValueError("the device slice has no minimum iOS version")
    return max(versions)


def validate(archive, expected_id, maximum):
    names = set(archive.namelist())
    app_info = PAYLOAD_APP / "Info.plist"
    found = set()
    issues = []
    for name in sorted(names):
        plist_path = PurePosixPath(name)
        if plist_path.name != "Info.plist" or PAYLOAD_APP not in plist_path.parents:
            continue
        bundle = plist_path.parent
        if bundle.suffix not in {".app", ".appex", ".framework"}:
            continue
        info = plistlib.loads(archive.read(name))
        bundle_id = info.get("CFBundleIdentifier")
        version = (info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"))
        if plist_path == app_info:
            if bundle_id != expected_id or bundle_id == V2_ID:
                issues.append(f"{bundle}: unexpected or conflicting bundle ID {bundle_id}")
            if version != EXPECTED_VERSION:
                issues.append(f"{bundle}: expected Brave 1.101.65, found {version}")
        if bundle.suffix == ".appex":
            if not (bundle_id or "").startswith(expected_id + "."):
                issues.append(f"{bundle}: extension ID {bundle_id} does not follow the app ID")
            if version != EXPECTED_VERSION:
                issues.append(f"{bundle}: extension version {version} does not match the app")
        if bundle.name == "AutoFillProvider.appex":
            issues.append(f"{bundle}: the system AutoFill extension is still embedded")
        executable = bundle / info.get("CFBundleExecutable", "")
        if str(executable) not in names:
            issues.append(f"{bundle}: no bundle executable")
            continue
        try:
            with archive.open(str(executable)) as binary:
                minimum = inspect_arm64(binary)
        except (ValueError, struct.error) as error:
            issues.append(f"{bundle}: {error}")
            continue
        found.add(bundle.name)
        print(f"{bundle.name}: arm64, minimum iOS {version_text(minimum)}")
        if minimum > maximum:
            issues.append(f"{bundle}: minimum iOS {version_text(minimum)} is too new")
    for required in {"Client.app", "BraveCore.framework"} - found:
        issues.append(f"{required}: missing inspected executable")
    resource_dir = PAYLOAD_APP / "Frameworks" / "BraveCore.framework"
    for resource in (
        "en.lproj/locale.pak",
        "resources.pak",
        "chrome_100_percent.pak",
        "chrome_200_percent.pak",
        "chrome_300_percent.pak",
        "brave_resources.pak",
    ):
        name = str(resource_dir / resource)
        if name not in names or not archive.getinfo(name).file_size:
            issues.append(f"{name}: missing or empty startup resource")
    for name in sorted(names):
        path = PurePosixPath(name)
        if path.suffix != ".dylib" or PAYLOAD_APP not in path.parents:
            continue
        try:
            with archive.open(name) as binary:
                minimum = inspect_arm64(binary)
        except (ValueError, struct.error) as error:
            issues.append(f"{path}: {error}")
            continue
        print(f"{path.name}: arm64, minimum iOS {version_text(minimum)}")
        if minimum > maximum:
            issues.append(f"{path}: minimum iOS {version_text(minimum)} is too new")
    if issues:
        raise SystemExit("\n".join(issues))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa")
    parser.add_argument("--bundle-id", default=EXPECTED_ID)
    parser.add_argument("--max-ios", default="16.7.16")
    args = parser.parse_args()
    major, minor, patch = map(int, args.max_ios.split("."))
    with zipfile.ZipFile(args.ipa) as package:
        validate(package, args.bundle_id, (major << 16) | (minor << 8) | patch)
