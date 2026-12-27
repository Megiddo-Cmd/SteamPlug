#!/usr/bin/env bash
# Compose a direct-boot UEFI hybrid ISO from Plug's raw system disk image.
# ISO9660 occupies the front; the original ESP/root/var/home filesystems are
# appended as GPT partitions so flashing the complete file preserves persistence.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_BUILDER="$ROOT/tools/build-plug-image.sh"
WORK_PARENT=""
OUTPUT="$PWD/PlugOS-x86_64.iso"
SYSTEM_IMAGE=""
SIZE="32G"
SNAPSHOT_VERSION="plug-$(date -u +%Y%m%d)"
ALLOW_UNSIGNED=0
KEEP_WORK=0

usage() {
  cat <<'EOF'
Usage: sudo build-plug-iso.sh --workdir DIR [--output PlugOS-x86_64.iso] [options]

Builds a UEFI-bootable hybrid ISO9660/GPT disk image. When flashed as a whole
to a USB drive, it boots the existing Plug OS from an appended EFI partition
and preserves the appended Btrfs system, ext4 /var, and ext4 /home filesystems.
The ISO does not merely contain or rename a .img file. It targets UEFI x86_64;
legacy BIOS boot is not provided.

By default, builds the pinned Plug OS raw image first. To reuse an existing
uncompressed raw image, provide --system-image FILE.

Required:
  --workdir DIR       dedicated parent for disposable build/intermediate files
Options:
  --output FILE       ISO destination (default: ./PlugOS-x86_64.iso)
  --system-image FILE existing raw GPT image from build-plug-image.sh
  --size SIZE         raw image size when building (default: 32G)
  --snapshot-ver VER  release label when building (default: plug-YYYYMMDD UTC)
  --allow-unsigned    explicitly waive the upstream package-signature gate
  --keep-work         retain temporary files for diagnosis
  --help              show this help

The output is a large USB-flashable disk image (default about 32 GiB), not a
small optical-disc installer. Flash the entire ISO to a disposable USB drive;
never select an image file as the target device by mistake. QEMU/physical boot
and hardware tests are not performed by this script.
EOF
}

while (($#)); do
  case "$1" in
    --workdir) (($# >= 2)) || { usage >&2; exit 2; }; WORK_PARENT=$2; shift 2 ;;
    --output) (($# >= 2)) || { usage >&2; exit 2; }; OUTPUT=$2; shift 2 ;;
    --system-image) (($# >= 2)) || { usage >&2; exit 2; }; SYSTEM_IMAGE=$2; shift 2 ;;
    --size) (($# >= 2)) || { usage >&2; exit 2; }; SIZE=$2; shift 2 ;;
    --snapshot-ver) (($# >= 2)) || { usage >&2; exit 2; }; SNAPSHOT_VERSION=$2; shift 2 ;;
    --allow-unsigned) ALLOW_UNSIGNED=1; shift ;;
    --keep-work) KEEP_WORK=1; shift ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$WORK_PARENT" ]]; then usage >&2; exit 2; fi
if (( EUID != 0 )); then
  printf 'Run this build as root on a disposable Linux build host.\n' >&2
  exit 1
fi
[[ -x "$RAW_BUILDER" ]] || { printf 'Raw image builder missing/not executable: %s\n' "$RAW_BUILDER" >&2; exit 1; }
OUTPUT=$(realpath -m -- "$OUTPUT")
[[ "$OUTPUT" == *.iso ]] || { printf 'Output path must end in .iso: %s\n' "$OUTPUT" >&2; exit 2; }
for sidecar in "$OUTPUT.sha256" "$OUTPUT.manifest.txt"; do
  [[ ! -e "$sidecar" && ! -b "$sidecar" ]] || { printf 'Refusing to overwrite existing sidecar: %s\n' "$sidecar" >&2; exit 1; }
done
[[ ! -e "$OUTPUT" && ! -b "$OUTPUT" ]] || { printf 'Refusing to overwrite existing output: %s\n' "$OUTPUT" >&2; exit 1; }

mkdir -p -- "$WORK_PARENT" "$(dirname -- "$OUTPUT")"
WORK_PARENT=$(realpath -- "$WORK_PARENT")
if [[ "$WORK_PARENT" == / || "$WORK_PARENT" == "$ROOT" || "$OUTPUT" == "$WORK_PARENT"/* ]]; then
  printf 'Unsafe work/output path; use a dedicated work parent and keep output outside it.\n' >&2
  exit 1
fi
TMP=$(mktemp -d "$WORK_PARENT/plug-iso.XXXXXX")
OUTPUT_STARTED=0
cleanup() {
  local status=$?
  set +e
  if (( status != 0 && OUTPUT_STARTED )); then
    rm -f -- "$OUTPUT" "$OUTPUT.sha256" "$OUTPUT.manifest.txt"
  fi
  if (( KEEP_WORK )); then
    printf 'Retained ISO workspace: %s\n' "$TMP" >&2
  else
    rm -rf -- "$TMP"
  fi
  exit "$status"
}
trap cleanup EXIT

for tool in sha256sum realpath mktemp dd xorriso python3 blkid mdir mcopy parted; do
  command -v "$tool" >/dev/null 2>&1 || { printf 'Missing required tool: %s\n' "$tool" >&2; exit 1; }
done

if [[ -z "$SYSTEM_IMAGE" ]]; then
  RAW_ARGS=(--workdir "$TMP/raw-build" --output "$TMP/plug-system.img" --size "$SIZE" --snapshot-ver "$SNAPSHOT_VERSION")
  (( ALLOW_UNSIGNED )) && RAW_ARGS+=(--allow-unsigned)
  (( KEEP_WORK )) && RAW_ARGS+=(--keep-work)
  "$RAW_BUILDER" "${RAW_ARGS[@]}"
  SYSTEM_IMAGE="$TMP/plug-system.img"
else
  (( ALLOW_UNSIGNED == 0 )) || { printf -- '--allow-unsigned applies only when this script builds the source system image.\n' >&2; exit 2; }
  [[ -f "$SYSTEM_IMAGE" && -r "$SYSTEM_IMAGE" ]] || { printf 'System image must be a readable regular file: %s\n' "$SYSTEM_IMAGE" >&2; exit 1; }
  SYSTEM_IMAGE=$(realpath -- "$SYSTEM_IMAGE")
fi

# Parse and validate the source image's primary GPT; print byte offset/length
# for the four source partitions. No loop/partition devices are needed here.
python3 - "$SYSTEM_IMAGE" "$TMP/partition-ranges.tsv" <<'PY'
import pathlib
import struct
import sys
import zlib

image = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
size = image.stat().st_size
with image.open('rb') as f:
    f.seek(512)
    header = bytearray(f.read(512))
    if len(header) != 512 or header[:8] != b'EFI PART':
        raise SystemExit('Source image has no primary GPT header')
    header_size = struct.unpack_from('<I', header, 12)[0]
    if not 92 <= header_size <= 512:
        raise SystemExit('Source image has invalid GPT header size')
    expected = struct.unpack_from('<I', header, 16)[0]
    struct.pack_into('<I', header, 16, 0)
    if zlib.crc32(header[:header_size]) & 0xffffffff != expected:
        raise SystemExit('Source image GPT header CRC mismatch')
    entry_lba = struct.unpack_from('<Q', header, 72)[0]
    count, entry_size, array_crc = struct.unpack_from('<III', header, 80)
    if count < 4 or entry_size < 128:
        raise SystemExit('Source image must contain at least four GPT partition entries')
    f.seek(entry_lba * 512)
    entries = f.read(count * entry_size)
    if len(entries) != count * entry_size or zlib.crc32(entries) & 0xffffffff != array_crc:
        raise SystemExit('Source image GPT partition array CRC mismatch')
    ranges = []
    for i in range(4):
        entry = entries[i * entry_size:(i + 1) * entry_size]
        if entry[:16] == bytes(16):
            raise SystemExit(f'Source image partition {i + 1} is missing')
        first, last = struct.unpack_from('<QQ', entry, 32)
        if first > last or (last + 1) * 512 > size:
            raise SystemExit(f'Source image partition {i + 1} has invalid bounds')
        ranges.append((first, last))
    if any(ranges[i][1] >= ranges[i + 1][0] for i in range(3)):
        raise SystemExit('Source image partitions are not ordered/non-overlapping')
with out.open('w', encoding='ascii') as f:
    for index, (first, last) in enumerate(ranges, 1):
        f.write(f'{index}\t{first * 512}\t{(last - first + 1) * 512}\n')
PY

expected_label=(HOLO_EFI holo_root holo_var holo_home)
expected_type=(vfat btrfs ext4 ext4)
while IFS=$'\t' read -r number offset length; do
  [[ "$number" =~ ^[1-4]$ && "$offset" =~ ^[0-9]+$ && "$length" =~ ^[0-9]+$ ]] || {
    printf 'Invalid partition range record: %s %s %s\n' "$number" "$offset" "$length" >&2; exit 1;
  }
  index=$((number - 1))
  actual_label=$(blkid --probe --offset "$offset" --size "$length" --match-tag LABEL --output value "$SYSTEM_IMAGE" 2>/dev/null || true)
  actual_type=$(blkid --probe --offset "$offset" --size "$length" --match-tag TYPE --output value "$SYSTEM_IMAGE" 2>/dev/null || true)
  if [[ "$actual_label" != "${expected_label[$index]}" || "$actual_type" != "${expected_type[$index]}" ]]; then
    printf 'Partition %s must be %s labeled %s; found type=%s label=%s.\n' \
      "$number" "${expected_type[$index]}" "${expected_label[$index]}" "$actual_type" "$actual_label" >&2
    exit 1
  fi
  dd if="$SYSTEM_IMAGE" of="$TMP/partition-$number.img" \
    iflag=skip_bytes,count_bytes skip="$offset" count="$length" \
    bs=4M status=progress conv=sparse,fsync
done < "$TMP/partition-ranges.tsv"

mdir -i "$TMP/partition-1.img" ::/EFI/BOOT/BOOTX64.EFI >/dev/null || {
  printf 'Source ESP lacks removable UEFI bootloader EFI/BOOT/BOOTX64.EFI.\n' >&2
  exit 1
}

mkdir -p "$TMP/iso-root"
mkdir -p "$TMP/iso-root/EFI/BOOT"
mcopy -i "$TMP/partition-1.img" ::/EFI/BOOT/BOOTX64.EFI \
  "$TMP/iso-root/EFI/BOOT/BOOTX64.EFI"
cat > "$TMP/iso-root/PLUGOS-DISK-IMAGE.txt" <<'EOF'
PlugOS-x86_64 hybrid USB system image

This ISO9660/GPT image directly boots the appended Plug installation in UEFI
mode. Flash the entire .iso file to a USB drive of at least the image's size.
Do not copy only the visible ISO9660 filesystem. GPT entries are:
  1  ISO system-area gap reserved by the hybrid layout
  2  EFI system partition
  3  Plug Btrfs system root
  4  persistent /var
  5  persistent /home, expandable on first boot

This image has not been boot-tested. Back up important data before flashing.
EOF

OUTPUT_STARTED=1
xorriso -as mkisofs \
  -iso-level 3 -R -V PLUGOS \
  -o "$OUTPUT" \
  -appended_part_as_gpt \
  -e --interval:appended_partition_1:all:: -no-emul-boot \
  -append_partition 1 0xef "$TMP/partition-1.img" \
  -append_partition 2 0x83 "$TMP/partition-2.img" \
  -append_partition 3 0x83 "$TMP/partition-3.img" \
  -append_partition 4 0x83 "$TMP/partition-4.img" \
  "$TMP/iso-root"

# xorriso adds a trailing empty GPT Gap1 entry after the appended partitions.
# Remove it only when the table matches the expected xorriso-generated name;
# this leaves partition 5 (/home) at the end so first boot can expand it.
PARTED_TABLE=$(parted --machine --script "$OUTPUT" unit s print)
[[ "$(awk -F: '$1 == "2" {print $6}' <<< "$PARTED_TABLE")" == Appended1 &&
   "$(awk -F: '$1 == "5" {print $6}' <<< "$PARTED_TABLE")" == Appended4 &&
   "$(awk -F: '$1 == "6" {print $6}' <<< "$PARTED_TABLE")" == Gap1 &&
   -z "$(awk -F: '$1 == "6" {print $5}' <<< "$PARTED_TABLE")" ]] || {
  printf 'Unexpected xorriso GPT layout; refusing to alter its trailing partition.\n' >&2
  exit 1
}
parted --script "$OUTPUT" rm 6

# Validate ISO9660, El Torito, and both GPT copies before publishing a checksum.
python3 - "$OUTPUT" <<'PY'
import pathlib
import struct
import sys
import uuid
import zlib

path = pathlib.Path(sys.argv[1])
size = path.stat().st_size
with path.open('rb') as f:
    f.seek(16 * 2048)
    pvd = f.read(7)
    if len(pvd) != 7 or pvd[0] != 1 or pvd[1:6] != b'CD001' or pvd[6] != 1:
        raise SystemExit('Validation failed: ISO9660 primary volume descriptor missing')
    f.seek(17 * 2048)
    boot = f.read(64)
    if len(boot) < 40 or boot[0] != 0 or boot[1:6] != b'CD001' or b'EL TORITO SPECIFICATION' not in boot:
        raise SystemExit('Validation failed: El Torito boot record missing')
    f.seek(512)
    header = bytearray(f.read(512))
    if len(header) != 512 or header[:8] != b'EFI PART':
        raise SystemExit('Validation failed: GPT primary header missing')
    header_size = struct.unpack_from('<I', header, 12)[0]
    if not 92 <= header_size <= 512:
        raise SystemExit('Validation failed: invalid GPT header size')
    expected_header_crc = struct.unpack_from('<I', header, 16)[0]
    struct.pack_into('<I', header, 16, 0)
    if zlib.crc32(header[:header_size]) & 0xffffffff != expected_header_crc:
        raise SystemExit('Validation failed: GPT header CRC mismatch')
    current_lba, backup_lba, first_usable, last_usable = struct.unpack_from('<QQQQ', header, 24)
    entry_lba = struct.unpack_from('<Q', header, 72)[0]
    entry_count, entry_size, array_crc = struct.unpack_from('<III', header, 80)
    if current_lba != 1 or backup_lba * 512 + 512 > size or entry_count < 6 or entry_size < 128:
        raise SystemExit('Validation failed: incomplete GPT geometry')
    f.seek(entry_lba * 512)
    entries = f.read(entry_count * entry_size)
    if len(entries) != entry_count * entry_size or zlib.crc32(entries) & 0xffffffff != array_crc:
        raise SystemExit('Validation failed: GPT partition array CRC mismatch')
    f.seek(backup_lba * 512)
    backup = bytearray(f.read(512))
    if len(backup) != 512 or backup[:8] != b'EFI PART':
        raise SystemExit('Validation failed: GPT backup header missing')
    backup_header_size = struct.unpack_from('<I', backup, 12)[0]
    backup_crc = struct.unpack_from('<I', backup, 16)[0]
    struct.pack_into('<I', backup, 16, 0)
    if not 92 <= backup_header_size <= 512 or zlib.crc32(backup[:backup_header_size]) & 0xffffffff != backup_crc:
        raise SystemExit('Validation failed: GPT backup header CRC mismatch')
    backup_current, backup_peer = struct.unpack_from('<QQ', backup, 24)
    backup_entry_lba = struct.unpack_from('<Q', backup, 72)[0]
    backup_count, backup_size, backup_array_crc = struct.unpack_from('<III', backup, 80)
    f.seek(backup_entry_lba * 512)
    backup_entries = f.read(backup_count * backup_size)
    if (backup_current != backup_lba or backup_peer != current_lba or
            backup_count != entry_count or backup_size != entry_size or
            backup_entries != entries or zlib.crc32(backup_entries) & 0xffffffff != backup_array_crc):
        raise SystemExit('Validation failed: GPT backup partition array/header mismatch')
    populated = []
    type_guids = []
    for index in range(5):
        entry = entries[index * entry_size:(index + 1) * entry_size]
        type_guid = entry[:16]
        if type_guid == bytes(16):
            raise SystemExit(f'Validation failed: GPT partition {index + 1} is missing')
        type_guids.append(uuid.UUID(bytes_le=type_guid))
        first, last = struct.unpack_from('<QQ', entry, 32)
        if first < first_usable or last > last_usable or first > last:
            raise SystemExit(f'Validation failed: GPT partition {index + 1} has invalid bounds')
        populated.append((first, last))
    if entries[5 * entry_size:6 * entry_size] != bytes(entry_size):
        raise SystemExit('Validation failed: unexpected trailing GPT partition remains')
    basic_data = uuid.UUID('ebd0a0a2-b9e5-4433-87c0-68b6b72699c7')
    efi_system = uuid.UUID('c12a7328-f81f-11d2-ba4b-00a0c93ec93b')
    if type_guids[0] != basic_data or type_guids[1] != efi_system or any(guid != basic_data for guid in type_guids[2:]):
        raise SystemExit('Validation failed: GPT partition types do not match gap, EFI, root, /var, /home layout')
    if any(populated[i][1] >= populated[i + 1][0] for i in range(4)):
        raise SystemExit('Validation failed: appended GPT partitions overlap or are unordered')
print('Validated ISO9660 + El Torito + GPT (ISO gap, EFI, system, /var, /home).')
PY

xorriso -indev "$OUTPUT" -report_el_torito plain > "$TMP/eltorito-report.txt" 2>&1
grep -Eiq 'EFI|UEFI|Platform.*0xef' "$TMP/eltorito-report.txt" || {
  cat "$TMP/eltorito-report.txt" >&2
  printf 'Validation failed: xorriso does not report an EFI El Torito boot entry.\n' >&2
  exit 1
}
sha256sum -- "$OUTPUT" > "$OUTPUT.sha256"
{
  printf 'PlugOS hybrid ISO build manifest\n'
  printf '=================================\n'
  printf 'Created (UTC): %s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
  printf 'ISO: %s\n' "$OUTPUT"
  printf 'ISO SHA-256: %s\n' "$(sha256sum -- "$OUTPUT" | awk '{print $1}')"
  printf 'Source raw system image: %s\n' "$SYSTEM_IMAGE"
  printf 'Source image SHA-256: %s\n' "$(sha256sum -- "$SYSTEM_IMAGE" | awk '{print $1}')"
  printf 'GPT map: 1=ISO gap, 2=EFI, 3=Btrfs root, 4=ext4 /var, 5=ext4 /home\n'
  printf 'Boot mode: x86_64 UEFI, El Torito + appended GPT ESP\n'
  printf 'Package signature waiver: %s\n' "$([[ $ALLOW_UNSIGNED == 1 ]] && printf 'USED (--allow-unsigned; UNSAFE)' || printf 'not requested by this invocation')"
  if [[ -f "$SYSTEM_IMAGE.hardware-test.txt" ]]; then
    grep -E 'Buildroot commit:|Postcopy commit:|Package signature verification waiver:' \
      "$SYSTEM_IMAGE.hardware-test.txt" || true
  fi
  printf 'QEMU/physical boot and hardware validation: NOT PERFORMED.\n'
  printf 'Flash the entire ISO to a USB drive; this overwrites the target.\n'
} > "$OUTPUT.manifest.txt"
printf 'Created hybrid ISO: %s\n' "$OUTPUT"
printf 'SHA-256: %s.sha256\nManifest: %s.manifest.txt\n' "$OUTPUT" "$OUTPUT"
