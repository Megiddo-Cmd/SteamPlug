#!/usr/bin/env bash
# Build a Plug image intended for manual boot and hardware compatibility testing.
# The actual image assembly is delegated to build-preinstalled-usb-image.sh.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
ASSEMBLER="$ROOT/tools/build-preinstalled-usb-image.sh"

usage() {
  cat <<'EOF'
Usage: build-hardware-test-image.sh --payload FILE --snapshot NAME --output FILE [--size SIZE] [--compress]

Builds a UEFI-bootable Plug system-disk image from an already-built HoloISO
Reborn Btrfs send stream, then writes a hardware-test manifest beside it.
This does not build the upstream OS payload or certify hardware compatibility.

Required:
  --payload FILE    zstd-compressed Btrfs send stream from the upstream build
  --snapshot NAME   exact subvolume name received from that stream
  --output FILE     new image path; existing image, checksum, or manifest is refused

Options:
  --size SIZE       raw image capacity, default 32G
  --compress        create OUTPUT.zst and remove the raw working image
  --help            show this help

The build requires root and the Linux image tools documented by
build-preinstalled-usb-image.sh. The resulting manifest includes checksums and
manual test guidance. Always verify the target device before flashing; writing
an image to the wrong disk can destroy data.
EOF
}

PAYLOAD=""
SNAPSHOT=""
OUTPUT=""
SIZE="32G"
COMPRESS=0
ASSEMBLER_ARGS=()
while (($#)); do
  case "$1" in
    --payload)
      (($# >= 2)) || { usage >&2; exit 2; }
      PAYLOAD=$2; ASSEMBLER_ARGS+=(--payload "$2"); shift 2 ;;
    --snapshot)
      (($# >= 2)) || { usage >&2; exit 2; }
      SNAPSHOT=$2; ASSEMBLER_ARGS+=(--snapshot "$2"); shift 2 ;;
    --output)
      (($# >= 2)) || { usage >&2; exit 2; }
      OUTPUT=$2; ASSEMBLER_ARGS+=(--output "$2"); shift 2 ;;
    --size)
      (($# >= 2)) || { usage >&2; exit 2; }
      SIZE=$2; ASSEMBLER_ARGS+=(--size "$2"); shift 2 ;;
    --compress)
      COMPRESS=1; ASSEMBLER_ARGS+=(--compress); shift ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$PAYLOAD" || -z "$SNAPSHOT" || -z "$OUTPUT" ]]; then
  usage >&2
  exit 2
fi
if [[ ! -f "$PAYLOAD" || ! -r "$PAYLOAD" ]]; then
  printf 'Payload must be a readable regular file: %s\n' "$PAYLOAD" >&2
  exit 1
fi
if [[ ! -x "$ASSEMBLER" ]]; then
  printf 'Image assembler is missing or not executable: %s\n' "$ASSEMBLER" >&2
  exit 1
fi

OUTPUT=$(realpath -m -- "$OUTPUT")
FINAL_IMAGE="$OUTPUT"
(( COMPRESS )) && FINAL_IMAGE="${OUTPUT}.zst"
MANIFEST="${FINAL_IMAGE}.hardware-test.txt"
if [[ -e "$MANIFEST" || -b "$MANIFEST" ]]; then
  printf 'Refusing to overwrite existing hardware-test manifest: %s\n' "$MANIFEST" >&2
  exit 1
fi

"$ASSEMBLER" "${ASSEMBLER_ARGS[@]}"

# The assembler writes the final image and its .sha256 sidecar. Keep the test
# manifest separate so the image hash remains directly usable by sha256sum -c.
PAYLOAD=$(realpath -- "$PAYLOAD")
{
  printf 'Plug hardware-test image\n'
  printf '========================\n'
  printf 'Built (UTC): %s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
  printf 'Image: %s\n' "$FINAL_IMAGE"
  printf 'Image SHA-256: %s\n' "$(sha256sum -- "$FINAL_IMAGE" | awk '{print $1}')"
  printf 'Payload: %s\n' "$PAYLOAD"
  printf 'Payload SHA-256: %s\n' "$(sha256sum -- "$PAYLOAD" | awk '{print $1}')"
  printf 'Received snapshot: %s\n' "$SNAPSHOT"
  printf 'Image capacity requested: %s\n' "$SIZE"
  printf '\n'
  printf 'Manual hardware test checklist\n'
  printf '------------------------------\n'
  printf '[ ] Verify the image checksum before flashing.\n'
  printf '[ ] Flash to a disposable USB/system drive; double-check the target device.\n'
  printf '[ ] Boot in UEFI mode and complete first-run account setup.\n'
  printf '[ ] Check display/GPU initialization, Steam/Gamescope startup, and input.\n'
  printf '[ ] Check network, audio, suspend/resume, and persistent /home after reboot.\n'
  printf '[ ] Record the host hardware, observed results, and failures separately.\n'
  printf '\n'
  printf 'This manifest records build inputs; it does not assert that any hardware test passed.\n'
} > "$MANIFEST"

printf 'Hardware-test manifest: %s\n' "$MANIFEST"
