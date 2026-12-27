#!/usr/bin/env bash
# Build a pinned HoloISO Reborn Btrfs payload, then assemble a Plug test disk image.
# This script only writes beneath its dedicated disposable work directory and the
# explicitly selected output path; never point --workdir at valuable data.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
AUDIT="$ROOT/tools/audit-upstream-readiness.sh"
OVERLAY_TOOL="$ROOT/tools/apply-plug-overlay.sh"
HARDWARE_BUILDER="$ROOT/tools/build-hardware-test-image.sh"
BUILDROOT_URL="https://github.com/HoloISO-Reborn/buildroot.git"
POSTCOPY_URL="https://github.com/HoloISO-Reborn/postcopy.git"
BUILDROOT_PIN_FILE="$ROOT/patches/holoiso-reborn/upstream-base.txt"
POSTCOPY_PIN_FILE="$ROOT/patches/holoiso-reborn/postcopy-base.txt"
WORK_PARENT=""
OUTPUT=""
SIZE="32G"
SNAPSHOT_VERSION="plug-$(date -u +%Y%m%d)"
ALLOW_UNSIGNED=0
KEEP_WORK=0

usage() {
  cat <<'EOF'
Usage: sudo build-plug-image.sh --workdir DIR --output FILE [options]

Fetches the pinned HoloISO Reborn buildroot and postcopy sources, applies the
versioned Plug branding patch and first-boot overlay, audits readiness, builds
the beta Btrfs send-stream payload, then assembles a raw UEFI GPT system image
and hardware-test manifest. It does not create the requested hybrid ISO and
cannot certify boot or hardware compatibility.

Required:
  --workdir DIR       dedicated parent for a new temporary build directory
  --output FILE       new raw image path (existing paths are refused)
Options:
  --size SIZE         image capacity, default 32G
  --snapshot-ver VER  release metadata label, default plug-YYYYMMDD UTC
  --allow-unsigned    explicitly waive only package-signature policy gate
  --keep-work         retain temporary source/build files after completion
  --help              show this help

WARNING: unsigned/untrusted packages may execute as root. Use --allow-unsigned
only when you consciously accept this supply-chain risk. The output manifest
will record whether the waiver was used. This script requires a disposable
Linux host with root, network access, Arch build tools, Btrfs, loop devices,
and the image tools listed by build-preinstalled-usb-image.sh.
EOF
}

while (($#)); do
  case "$1" in
    --workdir) (($# >= 2)) || { usage >&2; exit 2; }; WORK_PARENT=$2; shift 2 ;;
    --output) (($# >= 2)) || { usage >&2; exit 2; }; OUTPUT=$2; shift 2 ;;
    --size) (($# >= 2)) || { usage >&2; exit 2; }; SIZE=$2; shift 2 ;;
    --snapshot-ver) (($# >= 2)) || { usage >&2; exit 2; }; SNAPSHOT_VERSION=$2; shift 2 ;;
    --allow-unsigned) ALLOW_UNSIGNED=1; shift ;;
    --keep-work) KEEP_WORK=1; shift ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$WORK_PARENT" || -z "$OUTPUT" ]]; then
  usage >&2
  exit 2
fi
if (( EUID != 0 )); then
  printf 'Run this build as root on a disposable Linux build host.\n' >&2
  exit 1
fi
for path in "$AUDIT" "$OVERLAY_TOOL" "$HARDWARE_BUILDER" "$BUILDROOT_PIN_FILE" "$POSTCOPY_PIN_FILE"; do
  [[ -e "$path" ]] || { printf 'Required project file is missing: %s\n' "$path" >&2; exit 1; }
done
mkdir -p -- "$WORK_PARENT"
WORK_PARENT=$(realpath -- "$WORK_PARENT")
if [[ "$WORK_PARENT" == / || "$WORK_PARENT" == "$ROOT" || "$WORK_PARENT" == "$ROOT/.." ]]; then
  printf 'Refusing unsafe work parent: %s\n' "$WORK_PARENT" >&2
  exit 1
fi
OUTPUT=$(realpath -m -- "$OUTPUT")
if [[ -e "$OUTPUT" || -b "$OUTPUT" || -e "$OUTPUT.hardware-test.txt" || -e "$OUTPUT.zst" ]]; then
  printf 'Refusing to overwrite an existing output, compressed output, or manifest: %s\n' "$OUTPUT" >&2
  exit 1
fi
if [[ "$OUTPUT" == "$WORK_PARENT"/* ]]; then
  printf 'Output must be outside the temporary work parent: %s\n' "$OUTPUT" >&2
  exit 1
fi
mkdir -p -- "$(dirname -- "$OUTPUT")"
TMP=$(mktemp -d "$WORK_PARENT/plug-build.XXXXXX")
cleanup() {
  local status=$?
  if (( KEEP_WORK )); then
    printf 'Retained build workspace: %s\n' "$TMP" >&2
  else
    rm -rf -- "$TMP"
  fi
  exit "$status"
}
trap cleanup EXIT

BUILDROOT="$TMP/buildroot"
POSTCOPY="$BUILDROOT/postcopy_beta"
PAYLOAD_DIR="$TMP/payload"
mkdir -p "$PAYLOAD_DIR"
BUILDROOT_PIN=$(tr -d '\n' < "$BUILDROOT_PIN_FILE")
POSTCOPY_PIN=$(tr -d '\n' < "$POSTCOPY_PIN_FILE")
[[ "$BUILDROOT_PIN" =~ ^[0-9a-f]{40}$ && "$POSTCOPY_PIN" =~ ^[0-9a-f]{40}$ ]] || {
  printf 'Pinned upstream commit file must contain one full 40-character SHA.\n' >&2; exit 1;
}

printf 'Cloning buildroot at pinned commit %s\n' "$BUILDROOT_PIN"
git clone --no-checkout "$BUILDROOT_URL" "$BUILDROOT"
git -C "$BUILDROOT" checkout --detach "$BUILDROOT_PIN"
printf 'Cloning postcopy at pinned commit %s\n' "$POSTCOPY_PIN"
git clone --no-checkout "$POSTCOPY_URL" "$POSTCOPY"
git -C "$POSTCOPY" checkout --detach "$POSTCOPY_PIN"
mv -- "$POSTCOPY" "$BUILDROOT/postcopy_beta"

if ! git -C "$BUILDROOT" apply --check "$ROOT/patches/holoiso-reborn/plug-branding.patch"; then
  printf 'Plug branding patch does not apply to pinned buildroot.\n' >&2
  exit 1
fi
git -C "$BUILDROOT" apply "$ROOT/patches/holoiso-reborn/plug-branding.patch"
python3 "$ROOT/tools/apply-plug-branding.py" "$BUILDROOT"
"$OVERLAY_TOOL" --postcopy "$POSTCOPY"

AUDIT_ARGS=(--buildroot "$BUILDROOT")
if (( ALLOW_UNSIGNED )); then
  printf '\n*** UNSAFE BUILD OPT-IN: PACKAGE SIGNATURE VERIFICATION MAY BE DISABLED ***\n'
  AUDIT_ARGS+=(--allow-unsigned)
fi
"$AUDIT" "${AUDIT_ARGS[@]}"

printf 'Starting privileged upstream beta build. Upstream cleanup is confined to: %s\n' "$TMP/upstream-work/buildwork"
mkdir -p "$TMP/upstream-work"
(
  cd "$BUILDROOT"
  ./build.sh --flavor beta --snapshot-ver "$SNAPSHOT_VERSION" \
    --workdir "$TMP/upstream-work" --output-dir "$PAYLOAD_DIR"
)
mapfile -t PAYLOADS < <(find "$PAYLOAD_DIR" -maxdepth 1 -type f -name '*.img.zst' -print | sort)
if ((${#PAYLOADS[@]} != 1)); then
  printf 'Expected exactly one compressed upstream payload; found %d. Workspace retained for diagnosis.\n' "${#PAYLOADS[@]}" >&2
  KEEP_WORK=1
  exit 1
fi
PAYLOAD=${PAYLOADS[0]}
SNAPSHOT=$(basename -- "$PAYLOAD" .img.zst)

HARDWARE_ARGS=(--payload "$PAYLOAD" --snapshot "$SNAPSHOT" --output "$OUTPUT" --size "$SIZE")
"$HARDWARE_BUILDER" "${HARDWARE_ARGS[@]}"
MANIFEST="$OUTPUT.hardware-test.txt"
{
  printf '\nBuild provenance\n'
  printf '%s\n' '----------------'
  printf 'Buildroot commit: %s\n' "$BUILDROOT_PIN"
  printf 'Postcopy commit: %s\n' "$POSTCOPY_PIN"
  printf 'Plug branding patch SHA-256: %s\n' "$(sha256sum -- "$ROOT/patches/holoiso-reborn/plug-branding.patch" | awk '{print $1}')"
  printf 'Snapshot version label: %s\n' "$SNAPSHOT_VERSION"
  printf 'Package signature verification waiver: %s\n' "$([[ $ALLOW_UNSIGNED == 1 ]] && printf 'USED (--allow-unsigned; UNSAFE)' || printf 'not requested')"
  if (( ALLOW_UNSIGNED )); then
    printf 'Supply-chain warning: upstream pacman configuration may accept packages without signature verification; do not treat this image as trusted.\n'
  fi
  printf 'Boot/hardware validation: NOT PERFORMED by this script.\n'
  printf 'Hybrid ISO output: NOT PRODUCED; this is a raw GPT/UEFI disk image.\n'
} >> "$MANIFEST"
printf 'Plug hardware-test image complete: %s\n' "$OUTPUT"
printf 'Manifest: %s\n' "$MANIFEST"
