#!/system/bin/sh
# Auto Power-on Guard: once per boot, make sure the boot image still carries the auto power-on overlay
# (overlay.d/autoboot.rc + overlay.d/sbin/autoboot.sh). Re-patching Magisk (e.g. the Install button in
# the Magisk app) rebuilds the ramdisk and drops it; this puts it back so the NEXT power-off + charger
# boots Android by itself again. Every write: backup first, verify after, roll back on mismatch.
MODDIR=${0%/*}
LOG=$MODDIR/guard.log
W=/data/adb/autoboot-guard
MB=/data/adb/magisk/magiskboot
WANT_MAGISK=30700   # Magisk 31.x breaks off-mode charging on legacy system-as-root (ginkgo) -> fastboot
KEEP_BACKUPS=3

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ]; then
  tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
fi

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 5; done
sleep 60
[ -e "$MODDIR/disable" ] || [ -e "$MODDIR/remove" ] && exit 0

ver=$(magisk -V 2>/dev/null)
# Only Redmi Note 8 (ginkgo/willow) is affected; other phones (e.g. MediaTek Note 9 on Magisk 31.x) are fine.
case "$(getprop ro.product.device)" in
  ginkgo|willow)
    [ "$ver" = "$WANT_MAGISK" ] || log "PERINGATAN: Magisk $ver terpasang (seharusnya $WANT_MAGISK). Mode charger bisa jatuh ke fastboot." ;;
esac

for f in autoboot.rc autoboot.sh; do
  [ -s "$MODDIR/$f" ] || { log "error: $f tidak ada di modul, dilewati"; exit 1; }
done
[ -x "$MB" ] || { log "error: magiskboot tidak ada"; exit 1; }

SUF=$(getprop ro.boot.slot_suffix)
P=
for d in /dev/block/by-name /dev/block/bootdevice/by-name /dev/block/platform/bootdevice/by-name; do
  [ -e "$d/boot$SUF" ] && { P=$(readlink -f "$d/boot$SUF"); break; }
done
[ -n "$P" ] || { log "error: partisi boot tidak ditemukan"; exit 1; }

mkdir -p "$W/tmp"; chmod 700 "$W"
cd "$W/tmp" || exit 1
rm -rf "$W/tmp/"*
dd if="$P" of=cur.img bs=1M 2>/dev/null || { log "error: gagal membaca $P"; exit 1; }
cp cur.img work.img
$MB unpack work.img >/dev/null 2>&1 && [ -f ramdisk.cpio ] || { log "error: gagal unpack boot image"; exit 1; }
$MB cpio ramdisk.cpio "exists .backup/.magisk" >/dev/null 2>&1 || { log "boot image belum di-patch Magisk, dilewati"; rm -rf "$W/tmp"; exit 0; }

same=1
for pair in "overlay.d/autoboot.rc:autoboot.rc" "overlay.d/sbin/autoboot.sh:autoboot.sh"; do
  rm -f x
  $MB cpio ramdisk.cpio "extract ${pair%%:*} x" >/dev/null 2>&1 && cmp -s x "$MODDIR/${pair##*:}" || same=0
done
if [ $same = 1 ]; then
  log "OK: auto power-on ada di boot image (Magisk $ver)"
  rm -rf "$W/tmp"; exit 0
fi

ro=$(blockdev --getro "$P")
if [ "$ro" = 1 ] && ! { blockdev --setrw "$P" 2>/dev/null && [ "$(blockdev --getro "$P")" = 0 ]; }; then
  # MediaTek write-protects boot while Android runs: only fastboot can write it.
  log "PERHATIAN: auto power-on hilang/versi lama di boot image, dan partisi boot terkunci saat Android jalan. Colok ke PC lalu jalankan install.cmd (menulis lewat fastboot)."
  rm -rf "$W/tmp"; exit 0
fi
blockdev --setro "$P" 2>/dev/null; [ "$ro" = 0 ] && blockdev --setrw "$P" 2>/dev/null
log "auto power-on hilang/berbeda di boot image -> pasang ulang"
$MB cpio ramdisk.cpio \
  "mkdir 0750 overlay.d" "mkdir 0750 overlay.d/sbin" \
  "add 0644 overlay.d/autoboot.rc $MODDIR/autoboot.rc" \
  "add 0755 overlay.d/sbin/autoboot.sh $MODDIR/autoboot.sh" >/dev/null 2>&1 || { log "error: cpio gagal"; exit 1; }
$MB repack work.img new.img >/dev/null 2>&1 || { log "error: repack gagal"; exit 1; }
sz=$(stat -c %s new.img)
[ "$sz" -le "$(blockdev --getsize64 "$P")" ] || { log "error: image baru lebih besar dari partisi"; exit 1; }

bk="$W/backup-$(date +%Y%m%d-%H%M%S).img"
cp cur.img "$bk" || { log "error: backup gagal, dibatalkan"; exit 1; }
chmod 600 "$bk"
ls -1t "$W"/backup-*.img 2>/dev/null | tail -n +$((KEEP_BACKUPS + 1)) | while read -r old; do rm -f "$old"; done

# MediaTek keeps the boot partition read-only (writes are silently dropped): unlock, write, lock again.
ro=$(blockdev --getro "$P"); blockdev --setrw "$P" 2>/dev/null
dd if=new.img of="$P" bs=1M conv=fsync 2>/dev/null; sync
a=$(md5sum < new.img | cut -d' ' -f1)
b=$(head -c "$sz" "$P" | md5sum | cut -d' ' -f1)
if [ "$a" = "$b" ]; then
  log "OK: auto power-on dipasang ulang (aktif mulai boot berikutnya). Backup: $bk"
else
  dd if=cur.img of="$P" bs=1M conv=fsync 2>/dev/null; sync
  log "error: verifikasi gagal, boot lama dikembalikan"
fi
[ "$ro" = 1 ] && blockdev --setro "$P" 2>/dev/null
rm -rf "$W/tmp"
