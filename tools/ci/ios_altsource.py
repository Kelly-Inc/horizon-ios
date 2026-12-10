#!/usr/bin/env python3
"""The AltStore/SideStore source for one published iOS release, as JSON on stdout.

Every release carries it as `altsource.json`, so one address always names the newest:
https://github.com/Kelly-Inc/horizon-ios/releases/latest/download/altsource.json
"""
import argparse
import datetime
import json
import plistlib
import zipfile
from pathlib import Path

PAGE = "https://github.com/Kelly-Inc/horizon-ios"
ICON = "https://raw.githubusercontent.com/Kelly-Inc/horizon-ios/main/packaging/ios/AppIcon-source.png"


def source(ipa, tag, date):
    with zipfile.ZipFile(ipa) as archive:
        path, = [name for name in archive.namelist()
                 if name.startswith("Payload/") and name.endswith(".app/Info.plist") and name.count("/") == 2]
        info = plistlib.loads(archive.read(path))
    return {
        "name": "Horizon iOS",
        "identifier": "dev.horizon.ios.source",
        "website": PAGE,
        "iconURL": ICON,
        "apps": [{
            "name": "Horizon",
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": "Kelly-Inc",
            "subtitle": "Minecraft: Java Edition, rewritten in Rust.",
            "localizedDescription": "Horizon for iPhone and iPad.",
            "iconURL": ICON,
            "category": "games",
            # AltStore refuses an app whose permissions its source doesn't list.
            "appPermissions": {
                "entitlements": [],
                "privacy": {key: text for key, text in sorted(info.items()) if key.endswith("UsageDescription")},
            },
            "versions": [{
                "version": info["CFBundleShortVersionString"],
                "buildVersion": info["CFBundleVersion"],
                "date": date,
                "localizedDescription": f"{PAGE}/releases/tag/{tag}",
                "downloadURL": f"{PAGE}/releases/download/{tag}/{Path(ipa).name}",
                "size": Path(ipa).stat().st_size,
                "minOSVersion": info["MinimumOSVersion"],
            }],
        }],
        "news": [],
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("ipa", type=Path)
    parser.add_argument("tag")
    args = parser.parse_args()
    today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    print(json.dumps(source(args.ipa, args.tag, today), indent=2))
