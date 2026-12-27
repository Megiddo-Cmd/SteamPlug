#!/usr/bin/env bash
# Read-only gate for the privileged HoloISO build. Never edits or starts a build.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PIN_FILE="$ROOT/patches/holoiso-reborn/upstream-base.txt"
PATCH_FILE="$ROOT/patches/holoiso-reborn/plug-branding.patch"
BUILDROOT=""

usage() {
  cat <<'EOF'
Usage: audit-upstream-readiness.sh --buildroot DIR

Read-only checks before any privileged HoloISO Reborn build:
  * exact upstream commit matches patches/holoiso-reborn/upstream-base.txt
  * the Plug patch is either cleanly applicable or already applied
  * active pacman configuration does not disable package signature checks

This tool never edits the checkout and never starts build.sh. It fails closed
while any active repository has SigLevel = Never or TrustAll.
EOF
}

while (($#)); do
  case "$1" in
    --buildroot)
      (($# >= 2)) || { usage >&2; exit 2; }
      BUILDROOT=$2; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$BUILDROOT" || ! -d "$BUILDROOT/.git" ]]; then
  printf 'Provide a Git checkout with --buildroot DIR.\n' >&2
  exit 2
fi
BUILDROOT=$(realpath -- "$BUILDROOT")
EXPECTED=$(tr -d '\n' < "$PIN_FILE")
ACTUAL=$(git -C "$BUILDROOT" rev-parse HEAD 2>/dev/null) || {
  printf 'Unable to read the HoloISO checkout commit.\n' >&2
  exit 2
}
BLOCKED=0

if [[ "$ACTUAL" == "$EXPECTED" ]]; then
  printf 'PASS upstream commit: %s\n' "$ACTUAL"
else
  printf 'BLOCK upstream commit: expected %s, found %s\n' "$EXPECTED" "$ACTUAL"
  BLOCKED=1
fi

if git -C "$BUILDROOT" apply --reverse --check "$PATCH_FILE" >/dev/null 2>&1; then
  printf 'PASS Plug patch: already applied\n'
elif git -C "$BUILDROOT" apply --check "$PATCH_FILE" >/dev/null 2>&1; then
  printf 'PASS Plug patch: applies cleanly\n'
else
  printf 'BLOCK Plug patch: does not apply cleanly; inspect upstream changes and rebase the patch\n'
  BLOCKED=1
fi

CONFIGS=()
for config in pacman-build-beta.conf pacman-build-rel.conf \
              pacman-hwsupport-beta.conf pacman-hwsupport-rel.conf; do
  [[ -f "$BUILDROOT/$config" ]] && CONFIGS+=("$BUILDROOT/$config")
done
if ((${#CONFIGS[@]} == 0)); then
  printf 'BLOCK package signatures: no expected pacman configuration files found\n'
  BLOCKED=1
else
  UNSAFE=$(awk '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*SigLevel[[:space:]]*=/ && tolower($0) ~ /(never|trustall)/ {
      printf "%s:%d:%s\n", FILENAME, FNR, $0
    }
  ' "${CONFIGS[@]}")
  if [[ -n "$UNSAFE" ]]; then
    printf 'BLOCK package signatures: active unsigned/trust-all policy found\n%s\n' "$UNSAFE"
    printf 'Do not run build.sh until repository signing keys and verification policy are independently established.\n'
    BLOCKED=1
  else
    printf 'PASS package signatures: no active Never/TrustAll policy found\n'
  fi
fi

if (( BLOCKED )); then
  printf 'Upstream build readiness: BLOCKED\n' >&2
  exit 1
fi
printf 'Upstream build readiness: checks passed; use a disposable work directory and review build.sh cleanup behavior.\n'
