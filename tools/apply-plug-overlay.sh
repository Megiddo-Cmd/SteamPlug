#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
OVERLAY="$ROOT/postcopy-overlay"
POSTCOPY=""

usage() {
  echo "Usage: apply-plug-overlay.sh --postcopy DIR"
  echo "Merge Plug's first-boot pipeline into a HoloISO Reborn postcopy tree."
}
while (($#)); do
  case "$1" in
    --postcopy) (($# >= 2)) || { usage >&2; exit 2; }; POSTCOPY=$2; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$POSTCOPY" || ! -d "$POSTCOPY" ]]; then
  usage >&2
  exit 2
fi
POSTCOPY="$(realpath -- "$POSTCOPY")"
if [[ "$POSTCOPY" == "$OVERLAY" || "$POSTCOPY" == "$ROOT" ]]; then
  echo "Refusing to use the project overlay or project root as the postcopy target." >&2
  exit 1
fi
if [[ ! -d "$POSTCOPY/etc" || ! -d "$POSTCOPY/usr" ]]; then
  echo "Target does not look like a postcopy root: $POSTCOPY" >&2
  exit 1
fi

# Remove obsolete units/scripts from earlier prototype overlays before merging.
rm -f "$POSTCOPY/etc/systemd/system/plug-firstboot.service" \
      "$POSTCOPY/etc/systemd/system/plug-expand-home.service" \
      "$POSTCOPY/etc/systemd/system/multi-user.target.wants/plug-firstboot.service" \
      "$POSTCOPY/etc/systemd/system/multi-user.target.wants/plug-expand-home.service" \
      "$POSTCOPY/usr/local/bin/plug-firstboot" \
      "$POSTCOPY/usr/local/bin/plug-expand-home"
cp -a "$OVERLAY/." "$POSTCOPY/"

for script in "$POSTCOPY"/usr/local/bin/plug-*; do
  [[ -f "$script" ]] && chmod 0755 "$script"
done
# The only target entry point is grow-home; subsequent stages are pulled in
# through explicit Wants/Requires and After/Before edges in their unit files.
wants="$POSTCOPY/etc/systemd/system/multi-user.target.wants"
mkdir -p "$wants"
rm -f "$wants/plug-grow-home.service"
ln -s ../plug-grow-home.service "$wants/plug-grow-home.service"
echo "Applied Plug postcopy overlay to: $POSTCOPY"
echo "Review the resulting diff before building the rootfs payload."
