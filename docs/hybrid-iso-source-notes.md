# Hybrid ISO implementation source notes

Checked 2026-12-27. These notes preserve the external source findings used by `tools/build-plug-iso.sh`.

## HoloISO-Reborn repositories inspected

The public repository list for the `HoloISO-Reborn` GitHub account is available at <https://github.com/HoloISO-Reborn>. The most relevant repositories inspected were:

- [`buildroot`](https://github.com/HoloISO-Reborn/buildroot), pinned Plug base commit `5e8394fc42f6528dee0a3614a3d8b75723a981d3` (2026-10-02).
- [`postcopy`](https://github.com/HoloISO-Reborn/postcopy), pinned Plug postcopy commit `7a4d28a9afd0a05599d3ddff8064268cb87ce690` (2026-01-02).
- [`installer-image-beta`](https://github.com/HoloISO-Reborn/installer-image-beta), inspected HEAD `9a62a094c9a1fd92d7df3f2ce036bc11e5ef4b62` (2026-05-21).
- [`HoloISO_builder`](https://github.com/HoloISO-Reborn/HoloISO_builder), inspected HEAD `956a4793e28d3beba76884422255125579657ec2` (2026-05-20).
- [`holoiso-installer`](https://github.com/HoloISO-Reborn/holoiso-installer), inspected HEAD `95c0103d5c28b680ed7ff76b454756fb82c0935c` (2026-05-20).

`installer-image-beta/build.sh` reads release metadata and copies the referenced `<IMAGEFILE>.img.zst` payload into `airootfs/etc/holoinstall`, then runs `mkarchiso`. Its profile uses archiso/squashfs and declares UEFI GRUB ESP and UEFI El Torito boot modes. It is offline installer media, not a direct-boot persistent Plug disk. `HoloISO_builder` orchestrates buildroot and installer-image as separate stages, confirming that distinction.

## Hybrid partitioning source

The authoritative xorrisofs manual documents the relevant options and limits:

- [`xorrisofs(1)` — Debian manpages](https://manpages.debian.org/bookworm/xorriso/xorrisofs.1.en.html), sections “System Area, MBR, GPT” and `-append_partition`, `-appended_part_as_gpt`, `-e`.
- `-append_partition` supports appended filesystem images with partition numbers 1–4. Under GPT, type code `0xef` maps to the EFI System Partition GUID; other specified types map to Basic Data. With `-appended_part_as_gpt`, appended partitions are represented in GPT and a protective MBR is emitted.
- An El Torito EFI entry can refer to an appended ESP with `-e --interval:appended_partition_NNN:all:: -no-emul-boot`.

A synthetic xorriso 1.5.6 experiment found that `-appended_part_as_gpt` also emits a small `Gap0` GPT entry before appended partition 1 and a `Gap1` entry after the final appended partition. Thus the actual appended ESP/root/var/home entries are GPT partitions 2–5; the empty trailing `Gap1` must be removed before first-boot `/home` expansion, and the `/home` service must address partition 5 for this format while preserving partition 4 behavior for raw images.

The synthetic check was a layout/metadata experiment only. It did not use a valid Plug EFI executable and did not perform a boot test.
