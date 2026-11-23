#!/usr/bin/env python3
"""Writes the files the App Store build needs into release/build/.

Day-to-day builds use xtool. App Store builds need Xcode on macOS, so the
release workflow generates an Xcode project from release/project.yml with
XcodeGen. This script writes the files that project uses:

- Info.plist: the app's Info.plist, without the exceptions for plain-HTTP
  local development sites, plus the keys xtool normally adds.
- Assets.xcassets: the app icon in an asset catalog, which the App Store
  requires, made from Resources/AppIcon.png.
- Release.xcconfig: the version and signing settings.
- ExportOptions.plist and ExportOptions-upload.plist: how xcodebuild exports
  the archive, to an .ipa file or straight to App Store Connect.

Usage:
  release/prepare.py --version-name 1.2.3 --version-code 1002003 \\
      [--team TEAMID --profile "Profile name"]

Without --team and --profile, the build is unsigned, to check it compiles.
"""

import argparse
import json
import plistlib
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "release" / "build"
BUNDLE_ID = "org.mobyapp.ios"

# Keys only local development needs. Release builds connect over HTTPS only,
# like the Android app's.
DEVELOPMENT_ONLY_KEYS = ["NSAppTransportSecurity", "NSLocalNetworkUsageDescription"]


def info_plist() -> dict:
    with open(ROOT / "Info.plist", "rb") as f:
        info = plistlib.load(f)
    for key in DEVELOPMENT_ONLY_KEYS:
        info.pop(key, None)
    info.update({
        "CFBundleDevelopmentRegion": "en",
        "CFBundleExecutable": "$(EXECUTABLE_NAME)",
        "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "$(PRODUCT_NAME)",
        "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "LSRequiresIPhoneOS": True,
        "UILaunchScreen": {},
        "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
        # The app only uses HTTPS, which is exempt from export compliance
        # documentation, so App Store Connect doesn't ask about it each time.
        "ITSAppUsesNonExemptEncryption": False,
    })
    return info


def write_plist(path: Path, value: dict) -> None:
    with open(path, "wb") as f:
        plistlib.dump(value, f)


def write_json(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2) + "\n")


def asset_catalog() -> None:
    catalog = BUILD / "Assets.xcassets"
    write_json(catalog / "Contents.json", {"info": {"author": "xcode", "version": 1}})
    icon = catalog / "AppIcon.appiconset"
    # One 1024 × 1024 image, which Xcode 14 and later scale to every size.
    write_json(icon / "Contents.json", {
        "images": [{"filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
        "info": {"author": "xcode", "version": 1},
    })
    shutil.copyfile(ROOT / "Resources" / "AppIcon.png", icon / "AppIcon.png")


def xcconfig(version_name: str, version_code: str, team: str | None, profile: str | None) -> str:
    lines = [
        f"MARKETING_VERSION = {version_name}",
        f"CURRENT_PROJECT_VERSION = {version_code}",
    ]
    if team and profile:
        lines += [
            "CODE_SIGN_STYLE = Manual",
            f"DEVELOPMENT_TEAM = {team}",
            "CODE_SIGN_IDENTITY = Apple Distribution",
            f"PROVISIONING_PROFILE_SPECIFIER = {profile}",
        ]
    else:
        lines += ["CODE_SIGNING_ALLOWED = NO", "CODE_SIGNING_REQUIRED = NO"]
    return "\n".join(lines) + "\n"


def export_options(team: str, profile: str, destination: str) -> dict:
    return {
        "method": "app-store-connect",
        "destination": destination,
        "teamID": team,
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {BUNDLE_ID: profile},
        "uploadSymbols": True,
        "manageAppVersionAndBuildNumber": False,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--version-name", required=True)
    parser.add_argument("--version-code", required=True)
    parser.add_argument("--team")
    parser.add_argument("--profile")
    args = parser.parse_args()
    if bool(args.team) != bool(args.profile):
        parser.error("--team and --profile go together")

    if BUILD.exists():
        shutil.rmtree(BUILD)
    BUILD.mkdir(parents=True)
    write_plist(BUILD / "Info.plist", info_plist())
    asset_catalog()
    (BUILD / "Release.xcconfig").write_text(xcconfig(args.version_name, args.version_code, args.team, args.profile))
    if args.team:
        write_plist(BUILD / "ExportOptions.plist", export_options(args.team, args.profile, "export"))
        write_plist(BUILD / "ExportOptions-upload.plist", export_options(args.team, args.profile, "upload"))


if __name__ == "__main__":
    main()
