#!/usr/bin/env bash
# Read-only Linux hardware and platform inventory for Plug compatibility testing.
# Prints to stdout only. Does not require root and does not read serials or user files.
set -uo pipefail

section() { printf '\n## %s\n' "$1"; }

if [[ "$(uname -s 2>/dev/null || true)" != "Linux" ]]; then
  printf 'This audit currently supports Linux hosts only.\n' >&2
  exit 2
fi

printf '# Plug host compatibility audit\n'
printf '\nThis report is a hardware inventory only; it does not certify compatibility.\n'

section 'Platform'
printf 'Kernel: %s\n' "$(uname -srmo 2>/dev/null || uname -a)"
if [[ -r /etc/os-release ]]; then
  # Print only distro identity fields; omit machine-specific identifiers.
  . /etc/os-release
  printf 'Distribution: %s\n' "${PRETTY_NAME:-unknown}"
else
  printf 'Distribution: unknown (/etc/os-release unavailable)\n'
fi
if [[ -d /sys/firmware/efi ]]; then
  printf 'Boot mode: UEFI\n'
else
  printf 'Boot mode: Legacy BIOS or EFI status unavailable\n'
fi

section 'CPU and memory'
if [[ -r /proc/cpuinfo ]]; then
  cpu_model=$(awk -F ': ' '/^model name[[:space:]]*:/ {print $2; exit}' /proc/cpuinfo)
  [[ -n "${cpu_model:-}" ]] && printf 'CPU: %s\n' "$cpu_model" || printf 'CPU: model unavailable\n'
else
  printf 'CPU: /proc/cpuinfo unavailable\n'
fi
if command -v free >/dev/null 2>&1; then
  free -h | awk 'NR==2 {printf "Memory: %s total, %s available\n", $2, $7}'
else
  printf 'Memory: free command unavailable\n'
fi

section 'Graphics adapters'
if command -v lspci >/dev/null 2>&1; then
  gpu_lines=$(lspci -nnk 2>/dev/null | grep -EA3 'VGA compatible controller|3D controller|Display controller' || true)
  if [[ -n "$gpu_lines" ]]; then
    printf '%s\n' "$gpu_lines"
  else
    printf 'No PCI graphics adapter reported by lspci.\n'
  fi
else
  printf 'lspci unavailable; install pciutils to list PCI graphics adapters.\n'
fi

section 'Storage devices'
if command -v lsblk >/dev/null 2>&1; then
  # Intentionally exclude serial numbers, UUIDs, mount paths and partition contents.
  lsblk -e 7 -d -o NAME,SIZE,TYPE,TRAN,MODEL,RM 2>/dev/null || printf 'Unable to query block devices.\n'
else
  printf 'lsblk unavailable.\n'
fi

section 'Optional graphics diagnostics'
if command -v vulkaninfo >/dev/null 2>&1; then
  if command -v timeout >/dev/null 2>&1; then
    vulkan_summary=$(timeout 15s vulkaninfo --summary 2>&1 || true)
  else
    vulkan_summary=$(vulkaninfo --summary 2>&1 || true)
  fi
  if [[ -n "$vulkan_summary" ]]; then
    printf '%s\n' "$vulkan_summary" | grep -E '^(GPU[0-9]+:|[[:space:]]*(deviceName|driverName|driverInfo|apiVersion)[[:space:]]*=)' || {
      printf 'vulkaninfo ran but did not report a recognized device summary.\n'
    }
  else
    printf 'vulkaninfo returned no summary; Vulkan capability was not confirmed.\n'
  fi
else
  printf 'vulkaninfo unavailable; Vulkan capability was not tested.\n'
fi
printf '\nNo devices were mounted, written, formatted, or modified.\n'
