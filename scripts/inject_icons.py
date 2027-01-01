#!/usr/bin/env python3
"""Inject loose app icons in every iPhone/iPad size into a built .app.

Usage: python3 scripts/inject_icons.py <path/to/App.app> <path/to/icon-1024.png>

Why: iOS / TrollStore can keep showing a blank or stale icon when the icon only
lives in Assets.car. Writing explicit PNG files for every scale (including the
180x180 @3x iPhone icon) and pointing Info.plist's CFBundleIcons at them makes
SpringBoard load the icon straight from the bundle. Existing config and
Assets.car stay untouched.
"""
import os
import plistlib
import subprocess
import sys

# (filename copied into the .app root, pixel size)
LEGACY_ICONS = {
    "AppIcon20x20@2x.png": 40,
    "AppIcon20x20@3x.png": 60,
    "AppIcon29x29@2x.png": 58,
    "AppIcon29x29@3x.png": 87,
    "AppIcon29x29@2x~ipad.png": 58,
    "AppIcon40x40@2x.png": 80,
    "AppIcon40x40@3x.png": 120,
    "AppIcon40x40@2x~ipad.png": 80,
    "AppIcon60x60@2x.png": 120,
    "AppIcon60x60@3x.png": 180,
    "AppIcon76x76@2x~ipad.png": 152,
    "AppIcon83.5x83.5@2x~ipad.png": 167,
}


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    app_dir, source_png = sys.argv[1], sys.argv[2]
    if not os.path.isdir(app_dir) or not os.path.isfile(source_png):
        print(f"missing app or source icon: {app_dir} / {source_png}")
        return 1

    for filename, px in LEGACY_ICONS.items():
        dst = os.path.join(app_dir, filename)
        subprocess.run(
            ["sips", "-s", "format", "png", "-z", str(px), str(px), source_png, "--out", dst],
            check=True,
            stdout=subprocess.DEVNULL,
        )

    plist_path = os.path.join(app_dir, "Info.plist")
    with open(plist_path, "rb") as f:
        info = plistlib.load(f)

    # Drop the modern asset-catalog icon pointer so SpringBoard uses the loose
    # PNG files above (works on first install and TrollStore overlay installs).
    info.pop("CFBundleIconName", None)
    info["CFBundleIcons"] = {
        "CFBundlePrimaryIcon": {
            "CFBundleIconFiles": [
                "AppIcon60x60",
                "AppIcon40x40",
                "AppIcon29x29",
                "AppIcon20x20",
            ]
        }
    }
    info["CFBundleIcons~ipad"] = {
        "CFBundlePrimaryIcon": {
            "CFBundleIconFiles": [
                "AppIcon60x60",
                "AppIcon76x76",
                "AppIcon83.5x83.5",
                "AppIcon40x40",
                "AppIcon29x29",
                "AppIcon20x20",
            ]
        }
    }
    with open(plist_path, "wb") as f:
        plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)

    print(f"injected {len(LEGACY_ICONS)} loose icons into {app_dir}")
    print("CFBundleIcons:", info["CFBundleIcons"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
