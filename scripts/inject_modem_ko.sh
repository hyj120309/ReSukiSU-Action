#!/usr/bin/env bash
#
# Replace balong_modem.ko inside the stock modem_driver ext4 image.
#
# The vendor modem_driver partition ships a prebuilt balong_modem.ko whose
# genksyms CRCs match the stock 4.9.148 kernel only. Any rebuild of this
# kernel changes those CRCs, so the stock .ko can never load again and the
# vendor partition cannot be reflashed through fastboot here. Instead we
# build the modem as a module (CONFIG_HISI_BALONG_MODEM=m) so its CRCs come
# from the same build as the kernel, then drop that .ko into the stock
# image and flash the partition.
#
# The image is plain ext4, not sparse and not erofs, so debugfs can edit it
# in place without mounting (no root needed on the runner).
#
# usage: inject_modem_ko.sh <stock.img> <balong_modem.ko> <out.img>
set -euo pipefail

STOCK_IMG=${1:?stock image}
KO=${2:?balong_modem.ko}
OUT_IMG=${3:?output image}

STAGE=/tmp/modem_ko_stage

log() { echo "[inject] $*"; }
die() { echo "[inject] error: $*" >&2; exit 1; }

[ -f "$STOCK_IMG" ] || die "stock image not found: $STOCK_IMG"
[ -f "$KO" ] || die "module not found: $KO"

log "stock image: $STOCK_IMG ($(stat -c%s "$STOCK_IMG") bytes)"
log "module:      $KO ($(stat -c%s "$KO") bytes)"

# Sanity-check the stock image really is the ext4 we expect.
magic=$(od -An -tx1 -j $((0x438)) -N2 "$STOCK_IMG" | tr -d ' \n')
[ "$magic" = "53ef" ] || die "not an ext4 image (magic at 0x438 is $magic, expected 53ef)"

log "existing contents:"
debugfs -R "ls -l /" "$STOCK_IMG" 2>/dev/null | sed 's/^/[inject]   /'

cp "$STOCK_IMG" "$OUT_IMG"

rm -rf "$STAGE"
mkdir -p "$STAGE"
cp "$KO" "$STAGE/balong_modem.ko"

# -w opens the filesystem writable. rm/write keep the same path, so the
# module is replaced in place and lost+found is untouched.
log "writing module into image"
debugfs -w -R "rm /balong_modem.ko" "$OUT_IMG" 2>&1 | tail -1 || true
debugfs -w -R "write $STAGE/balong_modem.ko /balong_modem.ko" "$OUT_IMG" 2>&1 | tail -1

log "resulting contents:"
debugfs -R "ls -l /" "$OUT_IMG" 2>/dev/null | sed 's/^/[inject]   /'

# stat the inode to be sure the data landed; the ls listing can report a
# stale size on some e2fsprogs builds.
written=$(debugfs -R "stat /balong_modem.ko" "$OUT_IMG" 2>/dev/null \
	| awk '/^User:.*Size:/{print $NF}')
expect=$(stat -c%s "$KO")
log "written size: ${written:-unknown} (expected $expect)"
[ "$written" = "$expect" ] || die "size mismatch after write"

log "ok: $OUT_IMG"
