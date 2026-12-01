#!/usr/bin/env bash
# Build a GKI 5.15.194 kernel for Redmi K60 Pro (socrates) with
# SukiSU Nova (builtin) + KPM + SUSFS, then repack it into a boot image.
#
# Everything is derived from the *stock* device config, so vendor_dlkm module
# symbol CRCs stay compatible (GKI android13-5.15 ABI).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC="$ROOT/src/common"
NOVA="$ROOT/src/Nova-builtin/kernel"
SUSFS="$ROOT/src/susfs4ksu/kernel_patches"
# locate the prebuilt clang (bin/clang) under toolchain/
if [ -z "${CLANG_DIR:-}" ]; then
    CLANG_DIR="$(dirname "$(dirname "$(find "$ROOT/toolchain" -maxdepth 4 -type f -name clang -perm -u+x 2>/dev/null | head -1)")")"
fi
OUT="$ROOT/out"
JOBS="${JOBS:-$(nproc)}"
HOSTCC="${HOSTCC:-gcc}"

export PATH="$CLANG_DIR/bin:$PATH"
export ARCH=arm64
export LLVM=1
export HOSTCC
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-tnxg}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-hoshiuta}"
export KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-3-TNXG}"

die() { echo "ERROR: $*" >&2; exit 1; }

[ -d "$SRC" ] || die "kernel source missing: $SRC"
[ -f "$NOVA/Kconfig" ] || die "Nova builtin tree missing: $NOVA"
[ -f "$SUSFS/50_add_susfs_in_gki-android13-5.15.patch" ] || die "susfs patch missing"
[ -x "$CLANG_DIR/bin/clang" ] || die "clang missing: $CLANG_DIR/bin/clang"
"$CLANG_DIR/bin/clang" --version | head -1

# ---------------------------------------------------------------- integrate KSU
rm -rf "$SRC/drivers/kernelsu"
cp -a "$NOVA" "$SRC/drivers/kernelsu"
rm -rf "$SRC/drivers/kernelsu/.git"
grep -q 'kernelsu/' "$SRC/drivers/Makefile" || \
    printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$SRC/drivers/Makefile"
grep -q 'drivers/kernelsu/Kconfig' "$SRC/drivers/Kconfig" || \
    sed -i '/^endmenu$/i source "drivers/kernelsu/Kconfig"' "$SRC/drivers/Kconfig"

# ---------------------------------------------------------------- integrate SUSFS
cp "$SUSFS/fs/susfs.c" "$SRC/fs/susfs.c"
cp "$SUSFS/include/linux/"*.h "$SRC/include/linux/"
if ! grep -q 'susfs.o' "$SRC/fs/Makefile"; then
    ( cd "$SRC" && patch -p1 --forward < "$SUSFS/50_add_susfs_in_gki-android13-5.15.patch" )
else
    echo "susfs patch already applied, skipping"
fi
# 5.15 predates i_user_ns(); fs/susfs.c must use &init_user_ns there
python3 "$ROOT/tools/susfs_idmap_compat.py" "$SRC/fs/susfs.c"
python3 "$ROOT/tools/susfs_guard_priority_helpers.py" "$SRC/fs/susfs.c"

# ---------------------------------------------------------------- host tool fix
# scripts/extract-cert.c uses the pre-3.0 ENGINE API for pkcs11: URIs; OpenSSL 3+
# dropped it. We never sign modules (CONFIG_MODULE_SIG_ALL=n), so make that
# branch a clean error instead of a link failure.
python3 - "$SRC/scripts/extract-cert.c" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = "#ifdef OPENSSL_IS_BORINGSSL\n\t\tERR(1, \"BoringSSL does not support extracting from PKCS#11\");"
new = "#if defined(OPENSSL_IS_BORINGSSL) || OPENSSL_VERSION_NUMBER >= 0x30000000L\n\t\tERR(1, \"this OpenSSL does not support extracting from PKCS#11\");"
if old in s:
    open(p, "w").write(s.replace(old, new))
    print("patched extract-cert for OpenSSL 3+")
PY

# ---------------------------------------------------------------- config
mkdir -p "$OUT"
cp "$ROOT/config/stock.config" "$OUT/.config"
cat "$ROOT/config/deltas.config" >> "$OUT/.config"
make -s -C "$SRC" O="$OUT" ARCH=arm64 LLVM=1 CC=clang olddefconfig

for opt in CONFIG_KSU=y CONFIG_KPM=y CONFIG_KSU_SUSFS=y CONFIG_KSU_SUSFS_SUS_PATH=y \
           CONFIG_LTO_CLANG_THIN=y CONFIG_CFI_CLANG=y CONFIG_DEBUG_INFO_BTF=y; do
    grep -qx "$opt" "$OUT/.config" || die "config sanity failed: $opt not set"
done
grep -q '^# CONFIG_TRIM_UNUSED_KSYMS is not set' "$OUT/.config" || die "TRIM_UNUSED_KSYMS still on"

# ---------------------------------------------------------------- build
make -C "$SRC" O="$OUT" ARCH=arm64 LLVM=1 \
     CC=clang LD=ld.lld NM=llvm-nm OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump \
     STRIP=llvm-strip AR=llvm-ar READELF=llvm-readelf \
     -j"$JOBS" Image modules

python3 "$ROOT/tools/check_abi.py" --symvers "$OUT/Module.symvers" \
    --modules "$ROOT/stock/vendor_dlkm_modules" || true
ls -l "$OUT/arch/arm64/boot/Image"
strings -a "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 5\.15" || true

# ---------------------------------------------------------------- repack boot
BOOT_STOCK="$ROOT/stock/boot_a.img"
if [ -f "$BOOT_STOCK" ]; then
    python3 "$ROOT/tools/repack_boot.py" "$BOOT_STOCK" "$OUT/arch/arm64/boot/Image" \
        "$OUT/boot_socrates_ksu_susfs_kpm.img"
else
    echo "stock boot image not found at $BOOT_STOCK - skipping repack"
fi
