#!/usr/bin/env bash
# Re-root after an OTA installed into the inactive slot (virtual A/B), before reboot.
#
#   1. detect active/inactive slot
#   2. dump the *new* (inactive) slot's stock boot image from the device
#   3. repack it with our built Image
#   4. flash it into the inactive slot and switch to it
#
# If the OTA changed the kernel release, rebuild first:  ./build.sh
# (GKI android13-5.15 has a frozen module ABI, so a branch-tip build normally
# keeps loading the new vendor modules; verify with tools/check_abi.py.)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERIAL="${SERIAL:-$(adb devices | awk '/\tdevice$/{print $1; exit}')}"
[ -n "$SERIAL" ] || { echo "no adb device" >&2; exit 1; }

ACTIVE=$(adb -s "$SERIAL" shell getprop ro.boot.slot_suffix | tr -d '\r')
case "$ACTIVE" in _a) TARGET=b;; _b) TARGET=a;; *) echo "unexpected slot '$ACTIVE'" >&2; exit 1;; esac
echo "active: $ACTIVE -> OTA target slot: $TARGET"
read -r -p "Continue? (OTA has been downloaded, not yet rebooted) [y/N] " ok
[ "$ok" = y ] || exit 1

IMG="$ROOT/out/arch/arm64/boot/Image"
[ -f "$IMG" ] || { echo "build first: ./build.sh" >&2; exit 1; }
mkdir -p "$ROOT/ota"
STOCK="$ROOT/ota/boot_${TARGET}_new.img"
adb -s "$SERIAL" exec-out su -c "cat /dev/block/by-name/boot_$TARGET" > "$STOCK"
sha256sum "$STOCK"
python3 "$ROOT/tools/repack_boot.py" "$STOCK" "$IMG" "$ROOT/ota/boot_${TARGET}_patched.img"

echo "rebooting to bootloader"
adb -s "$SERIAL" reboot bootloader
sleep 5
fastboot flash "boot_$TARGET" "$ROOT/ota/boot_${TARGET}_patched.img"
fastboot --set-active="$TARGET"
fastboot reboot
