#!/usr/bin/env bash
# Assemble a preinstalled, UEFI-bootable Plug system-disk image from a HoloISO
# Reborn Btrfs snapshot stream. This writes only a regular image file, never a
# physical target disk. Run from a disposable Linux build host as root.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: build-preinstalled-usb-image.sh --payload FILE --snapshot NAME --output FILE [--size 32G] [--compress]

Creates a GPT/UEFI disk image containing the preinstalled system, persistent
/var and /home partitions, and a first-boot account setup. Flash the resulting
.img to the USB system drive. The installer media is not part of this image.

Options:
  --payload FILE    zstd-compressed Btrfs send stream from HoloISO Reborn buildroot
  --snapshot NAME   exact received subvolume name, normally IMAGEFILE in .releasemeta
  --output FILE     new regular image file; existing paths are never overwritten
  --size SIZE       raw image capacity, default 32G (IEC units accepted)
  --compress        additionally create OUTPUT.zst and remove the raw working image
  --help            show this help

Disk layout: 512 MiB EFI, 18 GiB Btrfs system, 2 GiB ext4 /var, remaining ext4 /home.
On first boot /home is expanded into any space beyond the image's original size.
EOF
}

PAYLOAD=""
SNAPSHOT=""
OUTPUT=""
SIZE="32G"
COMPRESS=0
while (($#)); do
  case "$1" in
    --payload)  (($# >= 2)) || { usage >&2; exit 2; }; PAYLOAD=$2; shift 2 ;;
    --snapshot) (($# >= 2)) || { usage >&2; exit 2; }; SNAPSHOT=$2; shift 2 ;;
    --output)   (($# >= 2)) || { usage >&2; exit 2; }; OUTPUT=$2; shift 2 ;;
    --size)     (($# >= 2)) || { usage >&2; exit 2; }; SIZE=$2; shift 2 ;;
    --compress) COMPRESS=1; shift ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$PAYLOAD" || -z "$SNAPSHOT" || -z "$OUTPUT" ]]; then
  usage >&2
  exit 2
fi
if (( EUID != 0 )); then
  echo "Run this image assembly script as root on a disposable Linux build host." >&2
  exit 1
fi
if [[ ! -f "$PAYLOAD" || ! -r "$PAYLOAD" ]]; then
  echo "Payload must be a readable regular file: $PAYLOAD" >&2
  exit 1
fi
if [[ "$SNAPSHOT" == */* || -z "$SNAPSHOT" ]]; then
  echo "Snapshot must be a subvolume name, not a path." >&2
  exit 1
fi
PAYLOAD=$(realpath -- "$PAYLOAD")
OUTPUT=$(realpath -m -- "$OUTPUT")
if [[ -e "$OUTPUT" || -b "$OUTPUT" ]]; then
  echo "Refusing to overwrite an existing path or block device: $OUTPUT" >&2
  exit 1
fi
FINAL_OUTPUT="$OUTPUT"
(( COMPRESS )) && FINAL_OUTPUT="${OUTPUT}.zst"
CHECKSUM_PATH="${FINAL_OUTPUT}.sha256"
if [[ "$PAYLOAD" == "$OUTPUT" || "$PAYLOAD" == "$FINAL_OUTPUT" || "$PAYLOAD" == "$CHECKSUM_PATH" ]]; then
  echo "Output and checksum paths must not overwrite the payload." >&2
  exit 1
fi
if [[ -e "$FINAL_OUTPUT" || -b "$FINAL_OUTPUT" || -e "$CHECKSUM_PATH" || -b "$CHECKSUM_PATH" ]]; then
  echo "Refusing to overwrite an existing final image or checksum: $FINAL_OUTPUT" >&2
  exit 1
fi

for tool in numfmt truncate parted losetup udevadm mkfs.fat mkfs.btrfs mkfs.ext4 \
            mount umount mountpoint btrfs zstd arch-chroot grub-install grub-mkconfig \
            resize2fs partprobe lsblk; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool: $tool" >&2; exit 1; }
done

IMAGE_BYTES=$(numfmt --from=iec "$SIZE")
MIN_BYTES=$((22 * 1024 * 1024 * 1024))
if (( IMAGE_BYTES < MIN_BYTES )); then
  echo "Image size must be at least 22 GiB for the fixed EFI/system/var layout." >&2
  exit 1
fi

mkdir -p "$(dirname "$OUTPUT")"
TMP=$(mktemp -d /tmp/plug-image.XXXXXX)
LOOP=""
cleanup() {
  set +e
  for target in "$TMP/root/boot/efi" "$TMP/root/home" "$TMP/root/var" "$TMP/root" "$TMP/btrfs"; do
    if mountpoint -q "$target"; then umount "$target"; fi
  done
  if [[ -n "$LOOP" ]]; then losetup -d "$LOOP"; fi
  rm -rf "$TMP"
}
trap cleanup EXIT INT TERM

# The output is always a regular image file, not a user-selected /dev device.
truncate -s "$IMAGE_BYTES" "$OUTPUT"
parted --script "$OUTPUT" \
  mklabel gpt \
  mkpart PlugEFI fat32 1MiB 513MiB \
  set 1 esp on \
  name 1 PlugEFI \
  mkpart PlugSystem btrfs 513MiB 18945MiB \
  name 2 PlugSystem \
  mkpart PlugVar ext4 18945MiB 20993MiB \
  name 3 PlugVar \
  mkpart PlugData ext4 20993MiB 100% \
  name 4 PlugData

LOOP=$(losetup --find --show --partscan "$OUTPUT")
udevadm settle
P1="${LOOP}p1"
P2="${LOOP}p2"
P3="${LOOP}p3"
P4="${LOOP}p4"
for attempt in {1..30}; do
  [[ -b "$P1" && -b "$P2" && -b "$P3" && -b "$P4" ]] && break
  sleep 0.2
  udevadm settle
 done
if [[ ! -b "$P1" || ! -b "$P2" || ! -b "$P3" || ! -b "$P4" ]]; then
  echo "Partition devices did not appear for loop image $LOOP" >&2
  exit 1
fi

mkfs.fat -F 32 -n HOLO_EFI "$P1"
mkfs.btrfs -f -L holo_root "$P2"
mkfs.ext4 -F -L holo_var "$P3"
mkfs.ext4 -F -m 0 -L holo_home "$P4"

mkdir -p "$TMP/btrfs"
mount "$P2" "$TMP/btrfs"
btrfs subvolume create "$TMP/btrfs/rootfs"
zstd --decompress --stdout -- "$PAYLOAD" | btrfs receive "$TMP/btrfs/rootfs"
ROOT_SUBVOL="$TMP/btrfs/rootfs/$SNAPSHOT"
if [[ ! -d "$ROOT_SUBVOL" ]]; then
  echo "Expected received subvolume not found: $SNAPSHOT" >&2
  exit 1
fi
# Received send-stream snapshots are read-only. Make this private image's
# installed root writable for GRUB generation and first-boot provisioning.
btrfs property set "$ROOT_SUBVOL" ro false

mkdir -p "$TMP/root"
umount "$TMP/btrfs"
mount -o "subvol=rootfs/$SNAPSHOT" "$P2" "$TMP/root"
mkdir -p "$TMP/root/boot/efi" "$TMP/root/var" "$TMP/root/home"
mount "$P3" "$TMP/root/var"
mount "$P4" "$TMP/root/home"
mount "$P1" "$TMP/root/boot/efi"

for script in plug-grow-home plug-user-init plug-hw-prep plug-oobe-guard \
              plug-gamescope-dispatch plug-gamescope-session plug-oobe-finish \
              plug-oobe-fallback; do
  if [[ ! -x "$TMP/root/usr/local/bin/$script" ]]; then
    echo "Plug boot pipeline component is missing from the OS payload: $script" >&2
    exit 1
  fi
done
for required in \
  "$TMP/root/etc/systemd/system/multi-user.target.wants/plug-grow-home.service" \
  "$TMP/root/etc/systemd/system/plug-grow-home.service" \
  "$TMP/root/etc/systemd/system/plug-user-init.service" \
  "$TMP/root/etc/systemd/system/plug-hw-prep.service" \
  "$TMP/root/etc/systemd/system/plug-oobe-guard.service" \
  "$TMP/root/etc/systemd/system/plug-gamescope-dispatch.service" \
  "$TMP/root/etc/systemd/system/gamescope-session@.service" \
  "$TMP/root/etc/systemd/system/plug-oobe-fallback.service" \
  "$TMP/root/etc/systemd/system/display-manager.service.d/plug-session.conf"; do
  if [[ ! -e "$required" ]]; then
    echo "Required Plug first-boot integration is missing from the payload: $required" >&2
    exit 1
  fi
done
if ! grep -Eq '^ID=plug$' "$TMP/root/etc/os-release"; then
  echo "OS payload is not branded as Plug (ID=plug); apply the Plug branding patch first." >&2
  exit 1
fi
if ! awk -v snap="$SNAPSHOT" '
  $1 == "LABEL=holo_root" && $2 == "/" && $3 == "btrfs" {
    n = split($4, opts, ",")
    for (i = 1; i <= n; i++) if (opts[i] == "subvol=rootfs/" snap) root_ok = 1
  }
  $1 == "LABEL=holo_var" && $2 == "/var" && $3 == "ext4" { var_ok = 1 }
  $1 == "LABEL=holo_home" && $2 == "/home" && $3 == "ext4" { home_ok = 1 }
  END { exit !(root_ok && var_ok && home_ok) }
' "$TMP/root/etc/fstab"; then
  echo "Payload fstab does not match the expected root snapshot, /var, and persistent /home layout." >&2
  exit 1
fi
FSTAB_TMP="$TMP/fstab"
awk '$1 ~ /^#/ || NF < 2 || $2 != "/boot/efi" { print }' "$TMP/root/etc/fstab" > "$FSTAB_TMP"
printf '\nLABEL=HOLO_EFI /boot/efi vfat umask=0077 0 2\n' >> "$FSTAB_TMP"
install -m 0644 "$FSTAB_TMP" "$TMP/root/etc/fstab"

arch-chroot "$TMP/root" grub-install \
  --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=Plug \
  --removable --no-nvram --recheck
arch-chroot "$TMP/root" grub-mkconfig -o /boot/grub/grub.cfg

sync
for target in "$TMP/root/boot/efi" "$TMP/root/home" "$TMP/root/var" "$TMP/root"; do
  umount "$target"
done
losetup -d "$LOOP"
LOOP=""

if (( COMPRESS )); then
  zstd --threads=0 --ultra -12 -- "$OUTPUT" -o "$OUTPUT.zst"
  rm -- "$OUTPUT"
  OUTPUT="$OUTPUT.zst"
fi
sha256sum "$OUTPUT" > "$OUTPUT.sha256"
printf 'Created image: %s\n' "$OUTPUT"
printf 'SHA-256 file: %s.sha256\n' "$OUTPUT"
printf 'Flash this image to the USB system drive; first boot grows /home, creates the local user, prepares graphics, and enters the upstream SDDM Gamescope session.\n'
