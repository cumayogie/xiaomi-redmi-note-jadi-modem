#!/system/bin/sh
# Allowed network types (2G/3G/4G) per SIM that survive reboot and data-SIM switches.
# Android re-applies settings global preferred_network_mode<subId> at boot (as the "user" reason), and MIUI may
# demote a SIM to 3G (e.g. while it is not the data SIM). So a choice is written there too, saved in
# $DATA/netmode.<subId>, and re-applied by "reapply" (boot, after a SIM switch).
# Usage: netmode.sh set <slot> <4g|43g|auto|3g|2g>  |  reapply  |  get <slot>
BB=/data/adb/magisk/busybox
unset REQUEST_METHOD QUERY_STRING CONTENT_LENGTH HTTP_X_AUTH
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
DATA=/data/adb/modem-webui
LOG=$DATA/webui.log
mkdir -p "$DATA"

log() { echo "$($BB date '+%F %T') netmode: $*" >> "$LOG"; }
DEFAULT=auto   # mode for SIMs the user has not chosen one for (standby SIM)

# mode -> "bitmask-string ril-mode" (bit = TelephonyManager.NETWORK_TYPE - 1; RIL: 11 LTE_ONLY, 12 LTE_WCDMA,
# 9 LTE_GSM_WCDMA, 2 WCDMA_ONLY, 1 GSM_ONLY)
spec() {
  case "$1" in
    4g)   echo "01000001000000000000 11" ;;
    43g)  echo "01000101001110000100 12" ;;
    auto) echo "01001101001110000111 9" ;;
    3g)   echo "00000100001110000100 2" ;;
    2g)   echo "00001000000000000011 1" ;;
    *) return 1 ;;
  esac
}
sub_of() { content query --uri content://telephony/siminfo --projection _id --where "sim_id=$1" 2>/dev/null | $BB sed -n 's/.*_id=\([0-9]*\).*/\1/p' | $BB head -1; }
slot_of() { content query --uri content://telephony/siminfo --projection sim_id --where "_id=$1" 2>/dev/null | $BB sed -n 's/.*sim_id=\([0-9]*\).*/\1/p' | $BB head -1; }

# Android 12+ (SDK 31) has "cmd phone *-allowed-network-types-for-users". Older versions only have the
# preferred_network_mode<subId> setting, which the phone process reads when it starts.
NEW=0; [ "$(getprop ro.build.version.sdk)" -ge 31 ] && NEW=1
ril_types() {   # RIL network mode -> type list like the Android 12 command prints
  case "$1" in
    11) echo "LTE" ;; 12) echo "LTE|UMTS" ;; 2) echo "UMTS" ;; 1) echo "GSM" ;; 0|3|14) echo "UMTS|GSM" ;;
    2[3-9]|33) echo "NR|LTE|UMTS|GSM" ;; *) echo "LTE|UMTS|GSM" ;;
  esac
}
types() {   # $1 slot
  if [ $NEW = 1 ]; then cmd phone get-allowed-network-types-for-users -s "$1" 2>&1 | $BB head -1
  else ril_types "$(settings get global "preferred_network_mode$(sub_of "$1")")"; fi
}

apply() {   # slot sub mode
  case "$1" in 0|1) ;; *) return 1 ;; esac
  set -- "$1" "$2" "$3" $(spec "$3")
  old=$(settings get global "preferred_network_mode$2")
  if [ $NEW = 1 ]; then r=$(cmd phone set-allowed-network-types-for-users -s "$1" "$4" 2>&1)
  else r="disimpan, proses telepon di-restart"; fi
  settings put global "preferred_network_mode$2" "$5"
  # Slot-indexed list "m0,m1" kept by the framework as well.
  l=$(settings get global preferred_network_mode)
  case "$l" in *,*) a=${l%%,*}; b=${l#*,} ;; *) a=$5; b=$5 ;; esac
  [ "$1" = 0 ] && a=$5 || b=$5
  settings put global preferred_network_mode "$a,$b"
  # Older Android: the phone process only reads the mode at start (it restarts itself, data drops ~1 min).
  [ $NEW = 0 ] && [ "$old" != "$5" ] && kill -9 $(pidof com.android.phone) 2>/dev/null
  echo "$r"
}

case "$1" in
  set)
    slot=$2; m=$3
    spec "$m" >/dev/null || { echo "mode?"; exit 1; }
    sub=$(sub_of "$slot"); [ -n "$sub" ] || { echo "SIM tidak ditemukan"; exit 1; }
    r=$(apply "$slot" "$sub" "$m")
    sleep 1
    echo "$m $(types "$slot")" > "$DATA/netmode.$sub"     # mode + resulting types, compared by reapply
    log "slot $slot (sub $sub) -> $m"
    echo "OK $r" ;;
  reapply)
    for f in "$DATA"/netmode.*; do
      [ -f "$f" ] || continue
      sub=${f##*.}; read -r m want < "$f"; slot=$(slot_of "$sub")
      case "$slot" in ''|-*) continue ;; esac          # SIM not inserted
      spec "$m" >/dev/null || continue
      have=$(types "$slot")
      [ -n "$want" ] && [ "$have" = "$want" ] && continue
      apply "$slot" "$sub" "$m" >/dev/null
      log "reapply: slot $slot (sub $sub) was [$have] -> $m"
    done
    # SIMs without a saved choice: MIUI drops the standby SIM to 3G/2G (GSM) when the data SIM changes, so it
    # starts from GSM when it later becomes the data SIM. Keep those on DEFAULT (LTE preferred, 3G/2G fallback
    # so calls/SMS still work where there is no LTE): only touched when LTE has been taken away.
    # Android 12+ only (older versions would need a phone-process restart for every correction).
    [ $NEW = 1 ] || exit 0
    content query --uri content://telephony/siminfo --projection _id:sim_id 2>/dev/null |
      $BB sed -n 's/.*_id=\([0-9][0-9]*\), sim_id=\([0-9][0-9]*\).*/\1 \2/p' | while read -r sub slot; do
        case "$slot" in ''|*[!0-9]*) continue ;; esac      # old SIMs not inserted have sim_id -1
        [ -f "$DATA/netmode.$sub" ] && continue
        have=$(types "$slot")
        case "$have" in *LTE*|'') continue ;; esac
        apply "$slot" "$sub" "$DEFAULT" >/dev/null
        log "reapply: slot $slot (sub $sub) tanpa pilihan, turun ke [$have] -> $DEFAULT"
      done ;;
  get) types "$2" ;;
  *) echo "usage: $0 set <slot> <mode> | reapply | get <slot>"; exit 1 ;;
esac
