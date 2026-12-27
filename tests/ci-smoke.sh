#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
OVERLAY="$ROOT/postcopy-overlay"

scripts=(
  "$ROOT/tools/apply-plug-overlay.sh"
  "$ROOT/tools/build-preinstalled-usb-image.sh"
  "$ROOT/tools/build-hardware-test-image.sh"
  "$ROOT/tools/build-plug-image.sh"
  "$ROOT/tools/build-plug-iso.sh"
  "$ROOT/tools/audit-upstream-readiness.sh"
  "$ROOT/tools/host-audit.sh"
  "$ROOT/tests/systemd-verify.sh"
  "$ROOT/postcopy-overlay/usr/local/bin/plug-grow-home"
  "$ROOT/postcopy-overlay/usr/local/bin/plug-user-init"
  "$ROOT/postcopy-overlay/usr/local/bin/plug-hw-prep"
  "$ROOT/postcopy-overlay/usr/local/bin/plug-oobe-guard"
  "$ROOT/postcopy-overlay/usr/local/bin/plug-gamescope-dispatch"
  "$ROOT/postcopy-overlay/usr/local/bin/plug-gamescope-session"
  "$ROOT/postcopy-overlay/usr/local/bin/plug-oobe-finish"
  "$ROOT/postcopy-overlay/usr/local/bin/plug-oobe-fallback"
)
for script in "${scripts[@]}"; do
  bash -n "$script"
done

python3 - "$ROOT/tools/apply-plug-branding.py" <<'PY'
import pathlib
import sys
source = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
compile(source, sys.argv[1], "exec")
namespace = {"__name__": "branding_helper"}
exec(compile(source, sys.argv[1], "exec"), namespace)
release = namespace["OS_RELEASE"]
assert 'PRETTY_NAME=\\"Plug OS\\"' in release
assert "LOGO=plug" in release
assert "HoloISO" not in release
import tempfile
from pathlib import Path
with tempfile.TemporaryDirectory() as tmp:
    preset = Path(tmp) / "beta.sh"
    preset.write_text('export DISTRO_NAME="HoloISO"\nexport OS_RELEASE="old"\n'
                      'export FLAVOR_PLYMOUTH_THEME="steamos"\n'
                      'export UI_BOOTSTRAP="base parted"\nexport HOLOISO_RELEASE="x"\n',
                      encoding="utf-8")
    assert namespace["patch_file"](preset)
    assert "gptfdisk" in preset.read_text(encoding="utf-8")
    assert not namespace["patch_file"](preset)
PY
grep -Fq 'LOGO=plug' "$ROOT/patches/holoiso-reborn/plug-branding.patch"
if grep -Fq 'HoloISO Reborn community derivative' "$ROOT/patches/holoiso-reborn/plug-branding.patch"; then
  echo "User-facing HoloISO name found in the Plug branding patch." >&2
  exit 1
fi

"$ROOT/tools/build-preinstalled-usb-image.sh" --help >/dev/null
"$ROOT/tools/build-hardware-test-image.sh" --help >/dev/null
"$ROOT/tools/build-plug-image.sh" --help >/dev/null
"$ROOT/tools/build-plug-iso.sh" --help >/dev/null
"$ROOT/tools/audit-upstream-readiness.sh" --help >/dev/null
set +e
"$ROOT/tools/build-preinstalled-usb-image.sh" >/dev/null 2>&1
status=$?
set -e
if [[ "$status" -ne 2 ]]; then
  echo "Expected missing-argument status 2, got $status" >&2
  exit 1
fi
set +e
"$ROOT/tools/build-hardware-test-image.sh" >/dev/null 2>&1
status=$?
set -e
if [[ "$status" -ne 2 ]]; then
  echo "Expected hardware-test builder missing-argument status 2, got $status" >&2
  exit 1
fi
set +e
"$ROOT/tools/build-plug-image.sh" >/dev/null 2>&1
status=$?
set -e
if [[ "$status" -ne 2 ]]; then
  echo "Expected Plug image builder missing-argument status 2, got $status" >&2
  exit 1
fi
set +e
"$ROOT/tools/build-plug-iso.sh" >/dev/null 2>&1
status=$?
set -e
if [[ "$status" -ne 2 ]]; then
  echo "Expected hybrid ISO builder missing-argument status 2, got $status" >&2
  exit 1
fi
grep -Fq -- '--allow-unsigned' "$ROOT/tools/build-plug-image.sh"
grep -Fq -- 'Package signature verification waiver:' "$ROOT/tools/build-plug-image.sh"
grep -Fq -- 'apply-plug-branding.py' "$ROOT/tools/build-plug-image.sh"
grep -Fq -- '-appended_part_as_gpt' "$ROOT/tools/build-plug-iso.sh"
grep -Fq -- '-append_partition 4 0x83' "$ROOT/tools/build-plug-iso.sh"
grep -Fq -- 'parted --script "$OUTPUT" rm 6' "$ROOT/tools/build-plug-iso.sh"
grep -Fq -- 'sgdisk --move-second-header' "$OVERLAY/usr/local/bin/plug-grow-home"
grep -Fq -- 'partition_number" != "5"' "$OVERLAY/usr/local/bin/plug-grow-home"
set +e
"$ROOT/tools/audit-upstream-readiness.sh" >/dev/null 2>&1
status=$?
set -e
if [[ "$status" -ne 2 ]]; then
  echo "Expected upstream readiness audit missing-argument status 2, got $status" >&2
  exit 1
fi
"$ROOT/tools/host-audit.sh" >/dev/null

# Assert each link in the required startup order, not just that units exist.
grep -Fq 'Before=plug-user-init.service' "$OVERLAY/etc/systemd/system/plug-grow-home.service"
grep -Fq 'Requires=plug-grow-home.service' "$OVERLAY/etc/systemd/system/plug-user-init.service"
grep -Fq 'Before=plug-hw-prep.service' "$OVERLAY/etc/systemd/system/plug-user-init.service"
grep -Fq 'Requires=plug-user-init.service' "$OVERLAY/etc/systemd/system/plug-hw-prep.service"
grep -Fq 'Before=plug-oobe-guard.service' "$OVERLAY/etc/systemd/system/plug-hw-prep.service"
grep -Fq 'Requires=plug-hw-prep.service' "$OVERLAY/etc/systemd/system/plug-oobe-guard.service"
grep -Fq 'Requires=plug-oobe-guard.service' "$OVERLAY/etc/systemd/system/gamescope-session@.service"
grep -Fq 'Requires=plug-oobe-guard.service' "$OVERLAY/etc/systemd/system/plug-gamescope-dispatch.service"

# The scripts mention Steam only as the destination UI, never as a credential source.
for marker in grow-home-done user-init-done hw-prep-done oobe-guard-done \
              gamescope-session-done oobe-done oobe-fallback-done; do
  grep -R -Fq "/var/lib/plug/$marker" "$OVERLAY"
done
if grep -RIEq 'loginusers\.vdf|ssfn[0-9]*|read[^#]*(steam|account)[^#]*(pass|credential)|steam[^#]*(pass|credential)[^#]*(read|tee)' \
     "$OVERLAY/usr/local/bin"; then
  echo "Steam credential or login-state handling found in Plug scripts." >&2
  exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/postcopy/etc/systemd/system/multi-user.target.wants" "$TMP/postcopy/etc" "$TMP/postcopy/usr/local/bin"
# Seed obsolete prototype files to verify that the overlay removes them.
touch "$TMP/postcopy/etc/systemd/system/plug-firstboot.service"
touch "$TMP/postcopy/etc/systemd/system/plug-expand-home.service"
touch "$TMP/postcopy/usr/local/bin/plug-firstboot"
touch "$TMP/postcopy/usr/local/bin/plug-expand-home"
"$ROOT/tools/apply-plug-overlay.sh" --postcopy "$TMP/postcopy" >/dev/null
for script in plug-grow-home plug-user-init plug-hw-prep plug-oobe-guard \
              plug-gamescope-dispatch plug-gamescope-session plug-oobe-finish \
              plug-oobe-fallback; do
  [[ -x "$TMP/postcopy/usr/local/bin/$script" ]]
done
[[ -L "$TMP/postcopy/etc/systemd/system/multi-user.target.wants/plug-grow-home.service" ]]
[[ ! -e "$TMP/postcopy/etc/systemd/system/plug-firstboot.service" ]]
[[ ! -e "$TMP/postcopy/etc/systemd/system/plug-expand-home.service" ]]
[[ ! -e "$TMP/postcopy/usr/local/bin/plug-firstboot" ]]
[[ ! -e "$TMP/postcopy/usr/local/bin/plug-expand-home" ]]
[[ -f "$TMP/postcopy/etc/systemd/system/gamescope-session@.service" ]]
[[ -f "$TMP/postcopy/etc/systemd/system/display-manager.service.d/plug-session.conf" ]]

# The session template is only a preflight; SDDM runs the real upstream session.
grep -Fiq 'preflight/arming only' "$OVERLAY/usr/local/bin/plug-gamescope-session"
grep -Fq 'Session=gamescope-wayland.desktop' "$OVERLAY/usr/local/bin/plug-oobe-guard"
grep -Fq 'getty@tty1.service' "$OVERLAY/usr/local/bin/plug-oobe-fallback"

bash "$ROOT/tests/systemd-verify.sh"

echo "Plug static smoke tests passed."
