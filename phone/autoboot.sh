#!/system/bin/sh
# Auto power-on when the charger is plugged in while the phone is off.
# Adds overlay.d/autoboot.rc + overlay.d/sbin/autoboot.sh to the CURRENT (Magisk-patched) boot image.
# Usage (root):  autoboot.sh check    -> "present" (same as these files) | "outdated" | "absent" | "error <why>"
#                autoboot.sh build    -> W/current-boot.img (backup) + W/new-boot.img
#                autoboot.sh writable -> "yes" | "no" (MediaTek write-protects boot while Android runs:
#                                        then the PC flashes W/new-boot.img with fastboot instead)
#                autoboot.sh flash    -> write W/new-boot.img to the boot partition and verify
B=/data/local/tmp/rnm
W=$B/ab
MB=/data/adb/magisk/magiskboot
SUF=$(getprop ro.boot.slot_suffix)

part() {
  for d in /dev/block/by-name /dev/block/bootdevice/by-name /dev/block/platform/bootdevice/by-name; do
    [ -e "$d/boot$SUF" ] && { readlink -f "$d/boot$SUF" 2>/dev/null || echo "$d/boot$SUF"; return; }
  done
}
P=$(part)
[ -n "$P" ] || { echo "error partisi boot tidak ditemukan"; exit 1; }
[ -x "$MB" ] || { echo "error magiskboot tidak ada"; exit 1; }
mkdir -p "$W"; cd "$W" || exit 1

unpack() {
  rm -f boot.img ramdisk.cpio kernel dtb kernel_dtb second extra recovery_dtbo
  dd if="$P" of=current-boot.img bs=1M 2>/dev/null || return 1
  cp current-boot.img boot.img
  $MB unpack boot.img >/dev/null 2>&1 && [ -f ramdisk.cpio ]
}

case "$1" in
  check)
    unpack || { echo "error tidak bisa membaca boot image"; exit 1; }
    $MB cpio ramdisk.cpio "exists overlay.d/autoboot.rc" >/dev/null 2>&1 || { echo absent; exit 0; }
    same=present
    for pair in "overlay.d/autoboot.rc:autoboot.rc" "overlay.d/sbin/autoboot.sh:autoboot.sh"; do
      rm -f x; $MB cpio ramdisk.cpio "extract ${pair%%:*} x" >/dev/null 2>&1 && cmp -s x "$B/autoboot/${pair##*:}" || same=outdated
    done
    rm -f x; echo $same ;;
  writable)
    ro=$(blockdev --getro "$P")
    [ "$ro" = 0 ] && { echo yes; exit 0; }
    blockdev --setrw "$P" 2>/dev/null && [ "$(blockdev --getro "$P")" = 0 ] && { blockdev --setro "$P"; echo yes; exit 0; }
    echo no ;;
  build)
    unpack || { echo "error tidak bisa membaca boot image"; exit 1; }
    $MB cpio ramdisk.cpio "exists .backup/.magisk" >/dev/null 2>&1 || { echo "error boot image ini belum di-patch Magisk"; exit 1; }
    $MB cpio ramdisk.cpio \
      "mkdir 0750 overlay.d" "mkdir 0750 overlay.d/sbin" \
      "add 0644 overlay.d/autoboot.rc $B/autoboot/autoboot.rc" \
      "add 0755 overlay.d/sbin/autoboot.sh $B/autoboot/autoboot.sh" >/dev/null 2>&1 || { echo "error cpio"; exit 1; }
    $MB repack boot.img new-boot.img >/dev/null 2>&1 || { echo "error repack"; exit 1; }
    [ "$(stat -c %s new-boot.img)" -le "$(blockdev --getsize64 "$P")" ] || { echo "error image lebih besar dari partisi"; exit 1; }
    echo "built $(stat -c %s new-boot.img) bytes" ;;
  flash)
    [ -s new-boot.img ] && [ -s current-boot.img ] || { echo "error jalankan build dulu"; exit 1; }
    sz=$(stat -c %s new-boot.img)
    # MediaTek keeps the boot partition read-only (writes are silently dropped): unlock, write, lock again.
    ro=$(blockdev --getro "$P"); blockdev --setrw "$P" 2>/dev/null
    dd if=new-boot.img of="$P" bs=1M conv=fsync 2>/dev/null; sync
    a=$(md5sum < new-boot.img | cut -d' ' -f1)
    b=$(head -c "$sz" "$P" | md5sum | cut -d' ' -f1)
    if [ "$a" = "$b" ]; then echo "flashed OK"; r=0
    else
      dd if=current-boot.img of="$P" bs=1M conv=fsync 2>/dev/null; sync
      echo "error verifikasi gagal, boot lama dikembalikan"; r=1
    fi
    [ "$ro" = 1 ] && blockdev --setro "$P" 2>/dev/null
    exit $r ;;
  *) echo "usage: $0 check|build|flash"; exit 1 ;;
esac
