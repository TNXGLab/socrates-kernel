#!/usr/bin/env bash
# Flash a boot image into one slot and (optionally) switch to it.
#
# Usage: flash-boot.sh <boot.img> <a|b> [--activate]
#
# The inactive slot is flashed first so the currently working slot stays intact:
#   - boot failure  -> `fastboot --set-active=<old slot>` gets you back
#   - bad kernel    -> re-flash stock image (stock/boot_<slot>.img)
set -euo pipefail

IMG="${1:?boot image}"; SLOT="${2:?slot a|b}"
ACTIVATE="${3:-}"
[ -f "$IMG" ] || { echo "missing $IMG" >&2; exit 1; }
case "$SLOT" in a|b) ;; *) echo "slot must be a or b" >&2; exit 1;; esac

fastboot flash "boot_$SLOT" "$IMG"
if [ "$ACTIVATE" = "--activate" ]; then
    fastboot --set-active="$SLOT"
fi
fastboot reboot
