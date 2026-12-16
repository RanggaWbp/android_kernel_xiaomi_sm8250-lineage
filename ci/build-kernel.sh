#!/usr/bin/env bash
# Build one Xiaomi SM8250 kernel and pack it with AnyKernel3.
# Usage: ci/build-kernel.sh <device>
set -euo pipefail

DEVICE="${1:?usage: $0 <device>}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="arch/arm64/configs/vendor/xiaomi/${DEVICE}.config"
[ -f "$CONFIG" ] || { echo "unknown device: $DEVICE" >&2; exit 1; }

OUT="$ROOT/out"
STAGE="$ROOT/anykernel-stage"
DIST="$ROOT/dist"
rm -rf "$OUT" "$STAGE"
mkdir -p "$DIST"

MAKE_ARGS=(
  O=out ARCH=arm64
  LLVM=1 LLVM_IAS=1
  CROSS_COMPILE=aarch64-linux-gnu-
  HOSTCC=gcc HOSTCXX=g++
)

echo "==> defconfig"
make "${MAKE_ARGS[@]}" vendor/kona-perf_defconfig

echo "==> merge fragments"
scripts/kconfig/merge_config.sh -O out \
  arch/arm64/configs/vendor/debugfs.config \
  arch/arm64/configs/vendor/xiaomi/sm8250-common.config \
  "$CONFIG"

scripts/config --file out/.config -e LTO_CLANG -e THINLTO
make "${MAKE_ARGS[@]}" olddefconfig

if ! grep -qx 'CONFIG_THINLTO=y' out/.config; then
  echo "ThinLTO did not stick; check clang/lld detection" >&2
  exit 1
fi

echo "==> build Image"
make "${MAKE_ARGS[@]}" -j"$(nproc)" Image

KREL="$(cat out/include/config/kernel.release)"
KREL_SAFE="$(printf '%s' "$KREL" | tr -c 'A-Za-z0-9._-' '_')"
SHA7="${GITHUB_SHA:-$(git rev-parse HEAD)}"
SHA7="${SHA7:0:7}"
DATE="$(date -u +%Y%m%d)"
ZIP="FinaSU-SUSFS_${DEVICE}_${KREL_SAFE}_${DATE}_${SHA7}.zip"

echo "==> pack $ZIP"
cp -a AnyKernel3 "$STAGE"
rm -rf "$STAGE/.git"
cp out/arch/arm64/boot/Image "$STAGE/Image"

cat > "$STAGE/anykernel.sh" <<EOF
### AnyKernel3 Ramdisk Mod Script
### FinaSU-SUSFS

properties() { '
kernel.string=FinaSU-SUSFS ${KREL} for Xiaomi ${DEVICE}
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=${DEVICE}
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; }

BLOCK=/dev/block/bootdevice/by-name/boot;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

. tools/ak3-core.sh;

dump_boot;
write_boot;
EOF

( cd "$STAGE" && zip -r9 "$DIST/$ZIP" . -x '.git*' >/dev/null )
echo "$DIST/$ZIP"
