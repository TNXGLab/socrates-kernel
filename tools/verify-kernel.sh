#!/usr/bin/env bash
# Post-boot verification of the self-built kernel.
set -uo pipefail
SERIAL="${SERIAL:-$(adb devices | awk '/\tdevice$/{print $1; exit}')}"
[ -n "$SERIAL" ] || { echo "no adb device"; exit 1; }
r() { adb -s "$SERIAL" shell "su -c \"$1\"" 2>&1 | tr -d '\r'; }

echo "== release";        adb -s "$SERIAL" shell 'uname -r; getprop ro.boot.slot_suffix'
echo "== kernel banner";  adb -s "$SERIAL" shell 'cat /proc/version'
echo "== ksud";           r 'ksud -V'
echo "== modules loaded"; adb -s "$SERIAL" shell 'wc -l < /proc/modules'
echo "== ksu dmesg";      r 'dmesg | grep -iE "KernelSU|kernelsu|KPM" | head -12'
echo "== susfs sysfs";    r 'ls /sys/kernel/ | grep -i susfs; ls /sys/fs 2>/dev/null | grep -i susfs'
echo "== susfs dmesg";    r 'dmesg | grep -i susfs | head -12'
echo "== susfs status";   r 'ksud susfs status 2>&1 | head -20'
echo "== kpm list";       r 'ksud kpm list 2>&1 | head -10'
echo "== extensions";     r 'ksud extension list 2>&1 | head -20'
echo "== manager";        adb -s "$SERIAL" shell 'pm list packages | grep -i sukisu'
echo "== selinux";        adb -s "$SERIAL" shell 'getenforce; id' 2>/dev/null | head -2
