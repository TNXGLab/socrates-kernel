#!/usr/bin/env bash
# Snapshot every boot-critical partition (both slots) + vendor_dlkm modules +
# kernel config off the phone into a timestamped, hashed directory.
#
# Usage: pull-backup.sh [adb-serial]
set -euo pipefail

SERIAL="${1:-$(adb devices | awk '/\tdevice$/{print $1; exit}')}"
[ -n "$SERIAL" ] || { echo "no adb device" >&2; exit 1; }
adb -s "$SERIAL" get-state >/dev/null

MODEL=$(adb -s "$SERIAL" shell getprop ro.product.device | tr -d '\r')
VER=$(adb -s "$SERIAL" shell getprop ro.build.version.incremental | tr -d '\r')
NAME="$MODEL-$VER-$(date +%Y%m%d-%H%M%S)"
DEST="${DEST:-$HOME/phone-backups/$NAME}"
mkdir -p "$DEST/partitions"

adb -s "$SERIAL" shell 'getprop' > "$DEST/props.txt"
adb -s "$SERIAL" shell 'uname -a' > "$DEST/uname.txt"
adb -s "$SERIAL" shell 'su -c "zcat /proc/config.gz"' > "$DEST/kernel.config" 2>/dev/null || true

for p in boot_a boot_b init_boot_a init_boot_b vendor_boot_a vendor_boot_b \
         dtbo_a dtbo_b vbmeta_a vbmeta_b vbmeta_system_a vbmeta_system_b; do
    echo "pulling $p"
    adb -s "$SERIAL" exec-out su -c "cat /dev/block/by-name/$p" > "$DEST/partitions/$p.img"
done

echo "pulling vendor_dlkm modules"
adb -s "$SERIAL" pull -a /vendor_dlkm/lib/modules "$DEST/vendor_dlkm-modules" >/dev/null

echo "pulling /sdcard (shared storage)"
adb -s "$SERIAL" pull /sdcard "$DEST/sdcard" >/dev/null

( cd "$DEST" && sha256sum $(find . -type f ! -name SHA256SUMS | sort) > SHA256SUMS )
echo "backup written to $DEST"
echo "restore: fastboot flash <partition> $DEST/partitions/<partition>.img"
