#!/system/bin/sh
# USB Auto Tethering - watchdog: keep USB tethering on whenever a USB host (PC/router) is connected,
# with a FIXED address where the Android version allows it:
#   Android 11+ (SDK 30+): random 192.168.x.0/24 by default -> we request FIXED_GW / FIXED_CLIENT through
#                          ITetheringConnector.startTethering (binder code 4) with a static TetheringRequestParcel.
#   Android 10 and older : USB tethering already uses the legacy fixed 192.168.42.129 -> plain RNDIS.
MODDIR=${0%/*}
LOG=$MODDIR/tether.log
PAUSE=/sdcard/notether
FIXED_GW=192.168.42.1
FIXED_CLIENT=192.168.42.2
PREFIX=24
SDK=$(getprop ro.build.version.sdk)

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }
# First IPv4 on a USB tethering interface (rndis0 on most phones; usb0 / ncm0 on some).
tif() { for i in rndis0 usb0 ncm0; do ip -4 addr show "$i" 2>/dev/null | grep -q 'inet ' && { echo "$i"; return; }; done; }
rndis_ip() { i=$(tif); [ -n "$i" ] && ip -4 addr show "$i" | grep -o 'inet [0-9.]*' | cut -d' ' -f2; }
tether_up() { [ -n "$(rndis_ip)" ]; }
usb_host() { [ "$(cat /sys/class/udc/*/state 2>/dev/null | head -n 1)" = "configured" ]; }

# IPv4 as the int a Parcel's byte[4] holds (bytes in order = little-endian int), kept in signed 32-bit range.
ip_le() {
  IFS=. read -r a b c d <<EOF
$1
EOF
  [ "$d" -ge 128 ] && d=$((d - 256))
  echo $((d * 16777216 + c * 65536 + b * 256 + a))
}

# startTethering(TetheringRequestParcel{USB, localIPv4Address, staticClientAddress, exempt, noUi[, scope]},
#                callerPkg[, attributionTag], listener). Android 12 added the scope field and the attribution tag.
# Android 16 put requestType in front and appended softApConfig, uid, packageName, interfaceName.
# $1 = "b" (Android 16+), "s" (Android 12-15) or "r" (Android 11). The request is used by the next USB tether only.
start_fixed() {
  gw=$(ip_le $FIXED_GW); cl=$(ip_le $FIXED_CLIENT)
  if [ "$1" = b ]; then
    # requestType 0 (legacy), USB, gw, client, exempt, noUi, scope global, softAp null, uid 0, pkg, iface null
    service call tethering 4 i32 1 i32 156 i32 0 i32 1 \
      i32 1 i32 4 i32 "$gw" i32 $PREFIX i32 0 i32 0 i64 -1 i64 -1 \
      i32 1 i32 4 i32 "$cl" i32 $PREFIX i32 0 i32 0 i64 -1 i64 -1 \
      i32 1 i32 0 i32 1 i32 0 i32 0 s16 com.android.shell i32 -1 \
      s16 com.android.shell i32 -1 null >> "$LOG" 2>&1
  elif [ "$1" = r ]; then
    service call tethering 4 i32 1 i32 96 i32 1 \
      i32 1 i32 4 i32 "$gw" i32 $PREFIX i32 0 i32 0 i64 -1 i64 -1 \
      i32 1 i32 4 i32 "$cl" i32 $PREFIX i32 0 i32 0 i64 -1 i64 -1 \
      i32 1 i32 0 \
      s16 com.android.shell null >> "$LOG" 2>&1
  else
    service call tethering 4 i32 1 i32 100 i32 1 \
      i32 1 i32 4 i32 "$gw" i32 $PREFIX i32 0 i32 0 i64 -1 i64 -1 \
      i32 1 i32 4 i32 "$cl" i32 $PREFIX i32 0 i32 0 i64 -1 i64 -1 \
      i32 1 i32 0 i32 0 \
      s16 com.android.shell i32 -1 null >> "$LOG" 2>&1
  fi
}
# Layout to try first; on failure the others are tried (a tethering module updated via Play may differ).
LAYOUT=s; [ "$SDK" -lt 31 ] && LAYOUT=r; [ "$SDK" -ge 36 ] && LAYOUT=b
other() { for x in b s r; do [ "$x" != "$1" ] && echo "$x"; done; }

wait_up() { for k in 1 2 3 4 5 6; do sleep 3; tether_up && return 0; done; return 1; }
plain_rndis() { /system/bin/svc usb setFunctions rndis >> "$LOG" 2>&1; sleep 12; }

# Start tethering with the fixed address; tries both parcel layouts. 0 = up on FIXED_GW.
fixed_up() {
  for L in $LAYOUT $(other $LAYOUT); do
    start_fixed $L
    wait_up
    if [ "$(rndis_ip)" = "$FIXED_GW" ]; then LAYOUT=$L; return 0; fi
    tether_up && return 1          # came up, but not on our address
    /system/bin/svc usb setFunctions mtp >> "$LOG" 2>&1; sleep 4
  done
  return 1
}

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 5; done
sleep 20

FIXED=1; [ "$SDK" -lt 30 ] && FIXED=0
if [ $FIXED = 1 ]; then log "service start (SDK $SDK, fixed gateway $FIXED_GW, client $FIXED_CLIENT)"
else log "service start (SDK $SDK, legacy tethering address)"; fi
/system/bin/svc data enable

paused=0
fixfail=0
while true; do
  # Pause when the module is switched off in Magisk (disable/remove marker) or /sdcard/notether exists.
  if [ -e "$MODDIR/disable" ] || [ -e "$MODDIR/remove" ] || [ -e "$PAUSE" ]; then
    [ "$paused" = "0" ] && log "paused (module off in Magisk or $PAUSE present)"
    paused=1
    sleep 5
    continue
  fi
  if [ "$paused" = "1" ]; then
    log "resumed"
    paused=0
  fi
  # Act only when a USB host has configured the port, not on a plain wall charger.
  if ! usb_host; then
    fixfail=0
  elif ! tether_up; then
    log "usb host connected, no tethering IP (config=$(getprop sys.usb.config)) -> start tethering"
    if [ $FIXED = 1 ] && [ $fixfail -lt 3 ]; then
      fixed_up || { tether_up || plain_rndis; }
    else
      plain_rndis
      tether_up || { /system/bin/svc usb setFunctions mtp >> "$LOG" 2>&1; sleep 4; plain_rndis; }
    fi
    if tether_up; then log "tethering up: $(rndis_ip)"; else log "tethering still down"; fi
  elif [ $FIXED = 1 ] && [ "$(rndis_ip)" != "$FIXED_GW" ] && [ $fixfail -lt 3 ]; then
    # Tethered by Android itself (e.g. after re-plug) with a random address -> redo it with the fixed one.
    log "tethering on random $(rndis_ip) -> restarting with $FIXED_GW"
    /system/bin/svc usb setFunctions mtp >> "$LOG" 2>&1
    sleep 4
    if fixed_up; then
      log "tethering up: $(rndis_ip)"; fixfail=0
    else
      fixfail=$((fixfail + 1)); log "fixed address failed ($fixfail/3), now: $(rndis_ip)"
      tether_up || plain_rndis
    fi
  fi
  if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ]; then
    tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
  fi
  sleep 15
done
