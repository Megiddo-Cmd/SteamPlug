#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
command -v systemd-analyze >/dev/null 2>&1 || {
  echo "systemd-analyze is required for unit verification." >&2
  exit 1
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/etc/systemd/system" "$TMP/usr/lib/systemd/system" \
         "$TMP/usr/local/bin" "$TMP/bin"
cp -a "$ROOT/postcopy-overlay/etc/systemd/system/." "$TMP/etc/systemd/system/"
cp -a "$ROOT/postcopy-overlay/usr/local/bin/plug-"* "$TMP/usr/local/bin/"
cp /bin/true "$TMP/bin/true"

# Minimal system target stubs keep verification isolated from the host manager.
for target in sysinit.target local-fs.target basic.target multi-user.target; do
  printf '[Unit]\nDescription=Mock %s\n' "$target" \
    > "$TMP/usr/lib/systemd/system/$target"
done
cat > "$TMP/etc/systemd/system/home.mount" <<'EOF'
[Unit]
Description=Mock /home mount
[Mount]
What=/dev/null
Where=/home
Type=none
EOF
cat > "$TMP/etc/systemd/system/display-manager.service" <<'EOF'
[Unit]
Description=Mock display manager
[Service]
Type=oneshot
ExecStart=/bin/true
EOF

systemd-analyze verify --root="$TMP" \
  /etc/systemd/system/plug-grow-home.service \
  /etc/systemd/system/plug-user-init.service \
  /etc/systemd/system/plug-hw-prep.service \
  /etc/systemd/system/plug-oobe-guard.service \
  /etc/systemd/system/plug-gamescope-dispatch.service \
  '/etc/systemd/system/gamescope-session@.service' \
  /etc/systemd/system/plug-oobe-fallback.service \
  /etc/systemd/system/display-manager.service

echo "Plug systemd unit verification passed."
