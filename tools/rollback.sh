#!/usr/bin/env bash
# Recover from a bad kernel: boot the other slot (stock fallback) or restore images.
#
#   rollback.sh slot a|b  -> fastboot --set-active that slot and reboot
#   rollback.sh restore   -> flash stock boot + init_boot of both slots
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKUP="${BACKUP:-$HOME/phone-backups/socrates-OS3.0.304.0.WMKCNXM-wWzBNyGc/live-partitions}"

case "${1:-}" in
  slot)
    fastboot --set-active="${2:?target slot a|b}"
    fastboot reboot
    ;;
  restore)
    fastboot flash boot_a "$BACKUP/boot_a.img"
    fastboot flash boot_b "$BACKUP/boot_b.img"
    fastboot flash init_boot_a "$BACKUP/init_boot_a.img"
    fastboot flash init_boot_b "$BACKUP/init_boot_b.img"
    fastboot --set-active=a
    fastboot reboot
    ;;
  *)
    echo "usage: $0 slot|restore" >&2
    exit 1
    ;;
esac
