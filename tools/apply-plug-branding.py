#!/usr/bin/env python3
"""Apply transparent Plug identity to a local HoloISO Reborn buildroot checkout."""
from __future__ import annotations

import argparse
from pathlib import Path

OS_RELEASE = (
    'export OS_RELEASE="NAME=\\"Plug OS\\"\\n'
    'PRETTY_NAME=\\"Plug OS\\"\\n'
    'VERSION_CODENAME=plug\\nID=plug\\nID_LIKE=arch\\n'
    'ANSI_COLOR=\\"1;35\\"\\nLOGO=plug\\n'
    'VERSION_ID=\\"${SNAPSHOTVERSION}\\"\\n'
    'VARIANT_ID=\\"$(echo ${OS_CODENAME} | tr \'[:upper:]\' \'[:lower:]\')\\"\\n'
    'BUILD_ID=\\"${RELEASETAG}\\""'
)


def patch_file(path: Path) -> bool:
    original = path.read_text(encoding="utf-8")
    lines = original.splitlines()
    changed = False
    found_distro = False
    found_os_release = False
    found_splash = False
    found_hostname = False
    output: list[str] = []

    for line in lines:
        if line.startswith('export DISTRO_NAME='):
            if line != 'export DISTRO_NAME="Plug"':
                output.append('export DISTRO_NAME="Plug"')
                changed = True
            else:
                output.append(line)
            found_distro = True
        elif line.startswith('export OS_RELEASE='):
            if line != OS_RELEASE:
                output.append(OS_RELEASE)
                changed = True
            else:
                output.append(line)
            found_os_release = True
        elif line.startswith('export FLAVOR_PLYMOUTH_THEME='):
            replacement = 'export FLAVOR_PLYMOUTH_THEME="spinner"'
            if line != replacement:
                output.append(replacement)
                changed = True
            else:
                output.append(line)
            found_splash = True
        elif line.startswith('export UI_BOOTSTRAP='):
            if not line.startswith('export UI_BOOTSTRAP="') or not line.endswith('"'):
                raise SystemExit(f"{path}: malformed UI_BOOTSTRAP package list")
            packages = line[len('export UI_BOOTSTRAP="'):-1].split()
            if 'gptfdisk' not in packages:
                output.append(line[:-1] + ' gptfdisk"')
                changed = True
            else:
                output.append(line)
        elif line.startswith('export IMAGE_HOSTNAME='):
            replacement = 'export IMAGE_HOSTNAME="plug"'
            if line != replacement:
                output.append(replacement)
                changed = True
            else:
                output.append(line)
            found_hostname = True
        else:
            output.append(line)

    missing = []
    for key, found in (("DISTRO_NAME", found_distro), ("OS_RELEASE", found_os_release),
                       ("FLAVOR_PLYMOUTH_THEME", found_splash)):
        if not found:
            missing.append(key)
    if missing:
        raise SystemExit(f"{path}: expected upstream fields missing: {', '.join(missing)}")

    if not found_hostname:
        insertion = next((i for i, line in enumerate(output) if line.startswith("export HOLOISO_RELEASE=")), None)
        if insertion is None:
            raise SystemExit(f"{path}: cannot place Plug hostname field")
        output.insert(insertion, 'export IMAGE_HOSTNAME="plug"')
        changed = True

    result = "\n".join(output) + "\n"
    if changed:
        path.write_text(result, encoding="utf-8")
    return changed


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("buildroot", type=Path, help="HoloISO Reborn buildroot checkout")
    args = parser.parse_args()
    preset_dir = args.buildroot / "presets"
    paths = sorted(preset_dir.glob("*.sh"))
    if not paths:
        raise SystemExit(f"No preset scripts found in: {preset_dir}")
    active = []
    for path in paths:
        text = path.read_text(encoding="utf-8")
        if any(line.startswith(("export DISTRO_NAME=", "export OS_RELEASE=", "export FLAVOR_PLYMOUTH_THEME="))
               for line in text.splitlines()):
            active.append(path)
        else:
            print(f"skipped (no active preset fields): {path}")
    if not active:
        raise SystemExit(f"No active preset scripts found in: {preset_dir}")
    for path in active:
        changed = patch_file(path)
        print(f"{'patched' if changed else 'unchanged'}: {path}")


if __name__ == "__main__":
    main()
