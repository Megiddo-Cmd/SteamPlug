# SteamPlug

SteamPlug is the development project for **Plug**, a community derivative built from HoloISO Reborn. It is not Valve's official SteamOS and is not endorsed by Valve.

The target deliverable is `PlugOS-x86_64.iso`, a preinstalled UEFI-bootable hybrid image with persistent OS and user data on the same USB drive. `tools/build-plug-iso.sh` creates an ISO9660 volume and four appended GPT partitions copied from the preinstalled Plug disk image; it is not a renamed `.img` and is not a small optical-disc installer.

## Current status

This repository contains image-building tools, a first-boot pipeline, a HoloISO Reborn branding patch, and static CI checks. A synthetic ISO fixture passed structural validation, but no real Plug OS disk image or release ISO has been built. USB boot, cross-PC portability, game installation, and hardware compatibility have not been tested.

The CI workflow checks source syntax, service integration, and the pinned upstream patch. It does not run the privileged HoloISO rootfs build or produce a release image. The upstream package configuration currently contains repositories with signature verification disabled; the build remains blocked unless an operator explicitly accepts that supply-chain risk with `--allow-unsigned`.

## First-boot pipeline

The systemd startup chain is ordered as follows:

1. `plug-grow-home.service` verifies the mounted Plug root and `/home` are on the same disk, confirms `/home` is the final partition, relocates the backup GPT to the USB's actual end, then grows ext4 partition 4 (raw image) or 5 (hybrid ISO) and its filesystem. It records `/var/lib/plug/grow-home-done` after success.
2. `plug-user-init.service` creates the local PC account on tty1 and writes `/var/lib/plug/user-init-done`. It does not ask for, read, or save Steam credentials.
3. `plug-hw-prep.service` waits for udev and checks the DRM device plus the upstream Gamescope and Steam launch prerequisites; it records `/var/lib/plug/hw-prep-done`.
4. `plug-oobe-guard.service` prepares SDDM autologin to the upstream `gamescope-wayland.desktop` session and records `/var/lib/plug/oobe-guard-done`. When `/var/lib/plug/oobe-done` is absent, the normal Steam/Gamescope first-run and sign-in UI is expected to appear.
5. `plug-gamescope-dispatch.service` starts `gamescope-session@<username>.service`. That template is a preflight/arming unit only; SDDM starts the actual upstream Gamescope session, avoiding a duplicate session process. A successful preflight records `/var/lib/plug/gamescope-session-done`.

Each stage has an `OnFailure` route to `plug-oobe-fallback.service`, which stops the display manager and starts `getty@tty1.service`. The display-manager unit itself also has a failure route. This covers startup/preflight failures; it cannot guarantee recovery from every failure inside the Steam or Gamescope process after SDDM has launched it.

After completing Steam's first-run setup, the user may mark OOBE complete from a terminal with `sudo plug-oobe-finish`. This records only a local completion marker and timestamp; the command does not inspect Steam files or credentials. Steam sign-in remains inside Steam.

Markers live under `/var/lib/plug/`: `grow-home-done`, `user-init-done`, `hw-prep-done`, `oobe-guard-done`, `gamescope-session-done`, `oobe-done`, and (on failure) `oobe-fallback-done`.

## USB system layout

| Partition | Format and size | Mount | Purpose |
|---|---|---|---|
| EFI | FAT32, 512 MiB | `/boot/efi` | UEFI boot |
| System | Btrfs, 18 GiB | `/` | Preinstalled OS snapshot |
| Variable data | ext4, 2 GiB | `/var` | Persistent system state and first-boot markers |
| User data | ext4, remaining capacity | `/home` | User files, Steam settings, games, Proton data |

The hybrid ISO has an ISO9660 volume at the start of the image. xorriso's GPT layout contains p1 as a reserved ISO/system-area gap, then p2 EFI, p3 system root, p4 `/var`, and p5 `/home`. The EFI system partition is also the El Torito UEFI boot image; legacy BIOS boot is not provided. The builder removes xorriso's generated empty trailing `Gap1` entry so p5 is last and expandable. On first boot, `/home` growth verifies the mounted devices share a parent disk, relocates the backup GPT after flashing a larger USB, then derives `/home`'s start offset dynamically. This structure has only been synthetically tested; no OS build or boot test has been completed.

## Repository contents

- `tools/build-preinstalled-usb-image.sh` assembles a regular image file from a HoloISO Reborn Btrfs send stream. It refuses to write directly to block devices.
- `tools/build-hardware-test-image.sh` wraps that assembler for manual hardware testing and writes an image/payload checksum manifest with a test checklist. It requires an already-built payload; it does not test compatibility.
- `tools/build-plug-image.sh` checks out pinned buildroot and postcopy sources, applies the Plug patch/overlay, runs the readiness audit, builds a compressed Btrfs payload, and invokes the hardware-test image assembler. The privileged build is opt-in and requires a dedicated disposable work directory.
- `tools/build-plug-iso.sh` either builds a raw Plug system image or reuses one, extracts its EFI/root/var/home partitions, and appends them to a UEFI El Torito ISO9660/GPT image. It validates primary and backup GPT CRCs, ISO9660 descriptor, El Torito record, and p1–p5 layout before writing checksums. It targets UEFI x86_64, not legacy BIOS.
- `tools/apply-plug-branding.py` applies Plug identity to active build presets.
- `tools/apply-plug-overlay.sh` merges the Plug first-boot pipeline into a postcopy tree and removes obsolete prototype units.
- `tools/audit-upstream-readiness.sh` checks the pinned upstream commit, patch applicability, and package-signature policy without modifying the checkout or starting a build.
- `patches/holoiso-reborn/postcopy-base.txt` pins the corresponding upstream postcopy revision.
- `tools/host-audit.sh` reports PCI GPU driver bindings and, when available, Vulkan device/driver details without changing the host.
- `postcopy-overlay/` contains the first-boot scripts, systemd dependency chain, SDDM drop-in, and failure fallback.
- `patches/holoiso-reborn/plug-branding.patch` contains the changes to upstream presets. The patch is pinned to the commit in `upstream-base.txt`.
- `docs/phase-0-feasibility.md` records the current architecture, constraints, and validation status.
- `docs/steam-feature-port-status-2026-12.md` compares requested SteamOS features with the inspected HoloISO build and records porting decisions and test gaps.
- `docs/hybrid-iso-source-notes.md` records the HoloISO-Reborn installer/build repositories inspected and xorriso source/layout findings used by the hybrid composer.

## Applying the preset patch

The branding patch targets the exact HoloISO Reborn buildroot commit recorded in `patches/holoiso-reborn/upstream-base.txt`:

```bash
git clone https://github.com/HoloISO-Reborn/buildroot.git ../holoiso-reborn-buildroot
git -C ../holoiso-reborn-buildroot checkout --detach "$(cat patches/holoiso-reborn/upstream-base.txt)"
git -C ../holoiso-reborn-buildroot apply "$PWD/patches/holoiso-reborn/plug-branding.patch"
```

Apply the overlay to the matching local postcopy tree before building the system payload:

```bash
./tools/apply-plug-overlay.sh --postcopy ../holoiso-reborn-buildroot/postcopy_beta
```

Before any privileged upstream build, run the read-only readiness audit:

```bash
./tools/audit-upstream-readiness.sh --buildroot ../holoiso-reborn-buildroot
```

The current upstream package configuration disables signature checking for multiple repositories, so the audit blocks by default. `--allow-unsigned` is an explicit, logged waiver; it does not establish package authenticity or make the resulting image trustworthy. Unsigned packages can be substituted or malicious and may execute as root during the build. Use it only in a disposable environment and preserve the generated provenance manifest. The SteamOS/HoloISO feature comparison and implementation status are tracked in [`docs/steam-feature-port-status-2026-12.md`](docs/steam-feature-port-status-2026-12.md).

The upstream build script requires root, creates a 10 GiB working filesystem, and deletes its selected buildwork directory during cleanup. The Plug wrapper gives it a private temporary workspace under the dedicated `--workdir` parent and removes only that temporary directory on completion. Do not reuse valuable directories as build workspaces.

## Building a Plug hardware-test image

On a disposable Arch Linux build host with root access, network access, loop devices, and the tools required by the assembler, run:

```bash
sudo ./tools/build-plug-image.sh \
  --workdir /mnt/scratch/plug-builds \
  --output /mnt/artifacts/plug-hardware-test.img \
  --size 32G --allow-unsigned
```

Omitting `--allow-unsigned` intentionally leaves the build blocked by the readiness audit. The script pins both upstream repositories, applies the versioned Plug changes, builds the upstream Btrfs stream, assembles a raw GPT/UEFI image, writes SHA-256 checksums and an adjacent `.hardware-test.txt` provenance/checklist, and removes its temporary workspace. The unsigned warning is repeated in the manifest when the waiver is used. `--keep-work` retains temporary files for debugging.

This produces the intermediate raw `.img`. Actual QEMU/physical boot and hardware compatibility validation remain unfinished; the builder does not claim those tests passed.

## Building `PlugOS-x86_64.iso`

On a disposable Linux build host with root access, xorriso, parted, mtools, loop devices, and the image tools required by the raw builder, run:

```bash
sudo ./tools/build-plug-iso.sh \
  --workdir /mnt/scratch/plug-builds \
  --output /mnt/artifacts/PlugOS-x86_64.iso \
  --size 32G --allow-unsigned
```

This builds the pinned upstream OS image first, then creates a single flashable image containing ISO9660/El Torito boot metadata and appended GPT partitions: p1 reserved gap, p2 EFI, p3 Btrfs `/`, p4 ext4 `/var`, and p5 ext4 `/home`. Flash the **entire ISO file** to a USB drive; the image is roughly the size of the requested system disk (32 GiB by default), so it is not intended for CD/DVD media. It targets x86_64 UEFI only. The persistent `/home` partition grows on first boot to fill extra capacity on a larger USB drive after the backup GPT is relocated to the USB's actual end.

To compose the hybrid image from an already-built raw GPT image, add `--system-image /path/to/plug-hardware-test.img`; this skips the privileged upstream build. Existing output files and sidecars are refused. The script writes `.sha256` and `.manifest.txt` files, but does not flash a physical drive or run QEMU/real-hardware tests. The unsigned-package override warning remains applicable if the source image was built with `--allow-unsigned`; its provenance is included when the source hardware-test manifest is available. The build adds `gptfdisk` to active Plug presets because first-boot expansion uses `sgdisk` to move the backup GPT safely.

## Building a hardware-test image

After producing a HoloISO Reborn Btrfs send-stream payload from a reviewed, disposable upstream build, create the interim raw Plug disk image with:

```bash
sudo ./tools/build-hardware-test-image.sh \
  --payload /path/to/system-payload.zst \
  --snapshot IMAGEFILE \
  --output /path/to/plug-hardware-test.img \
  --size 32G --compress
```

The script delegates image assembly to `build-preinstalled-usb-image.sh`, which refuses to overwrite existing outputs and never writes to a block device. It then writes `plug-hardware-test.img.zst.hardware-test.txt` beside the image, including image and payload SHA-256 hashes and a manual test checklist. Verify the checksum and carefully identify a disposable USB/system drive before flashing. This build step does not imply that the image was booted or that its hardware passed; record actual results separately. The top-level wrapper only proceeds through the explicitly documented signature-verification waiver.

The lower-level `build-hardware-test-image.sh` produces only a raw disk image; use `build-plug-iso.sh` for the hybrid ISO output.

## Licensing and product identity

The upstream buildroot license notice is included at `licenses/HoloISO-Reborn-buildroot-MIT.txt`. This repository does not declare a project-wide license for Plug-specific files. Valve Steam Client and SteamOS terms are separate; this project does not claim permission to redistribute Valve software. Do not describe Plug as an official SteamOS release.
