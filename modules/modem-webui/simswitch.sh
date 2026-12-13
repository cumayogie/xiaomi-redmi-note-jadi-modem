#!/system/bin/sh
# Switch the mobile-data SIM. MIUI: tested on Android 12 / MediaTek (below). AOSP / custom ROM: ISub.setDefaultDataSubId
# (tested on Redmi Note 8, Android 16).
# MIUI's DefaultSimManager keeps the data slot in com.android.phone's prefs (key_preferred_data_slot) and resets
# any other change, so we write that pref + persist.radio.default.data + multi_sim_data_call, enable data for the
# target subscription, and restart com.android.phone so it reloads. Re-attach takes ~2-4 min.
# Safety: if the new SIM has no internet within ~4 min, switch back to the previous SIM.
# Usage: simswitch.sh list | set <subId>
BB=/data/adb/magisk/busybox
unset REQUEST_METHOD QUERY_STRING CONTENT_LENGTH HTTP_X_AUTH
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
DATA=/data/adb/modem-webui
RUN=/dev/modem-webui
PREFS=/data/user_de/0/com.android.phone/shared_prefs/com.android.phone_preferences.xml
PIDF=$RUN/simswitch.pid
REVERT=$DATA/simswitch.reverted
LOG=$DATA/webui.log
WD_PAUSE=/sdcard/nowatchdog
mkdir -p "$DATA" "$RUN"

log() { echo "$($BB date '+%F %T') simswitch: $*" >> "$LOG"; }
alive() { p=$(cat "$PIDF" 2>/dev/null); [ -n "$p" ] && $BB tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | $BB grep -q 'simswitch.sh _run'; }
MIUI=0; [ -n "$(getprop ro.miui.ui.version.name)" ] && MIUI=1
# Non-MIUI (AOSP / custom ROM): ISub.setDefaultDataSubId binder code, read from the ROM's framework.jar
# (ISub$Stub.TRANSACTION_setDefaultDataSubId). Only verified versions are listed.
isub_set_code() { case "$(getprop ro.build.version.sdk)" in 36) echo 31 ;; esac; }
# Default data subscription. Android 14+ keeps the real value in SubscriptionManagerService (dumpsys isub);
# the global setting is only a copy there. Older versions: the setting.
cur_sub() {
  v=$(dumpsys isub 2>/dev/null | $BB sed -n 's/^ *defaultDataSubId=\(-*[0-9]*\).*/\1/p' | $BB head -1)
  [ -n "$v" ] && echo "$v" || settings get global multi_sim_data_call
}
online() { for k in $(seq 1 "$1"); do ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1 && return 0; sleep 3; done; return 1; }

# Active SIMs: "subId slot name" per line (inactive/old SIMs have sim_id -1).
sims() {
  content query --uri content://telephony/siminfo --projection _id:sim_id:display_name 2>/dev/null |
    $BB sed -n 's/.*_id=\([0-9]*\), sim_id=\([0-9]*\), display_name=\(.*\)$/\1 \2 \3/p'
}
slot_of() { sims | $BB awk -v s="$1" '$1 == s { print $2; exit }'; }

apply() {   # $1 subId $2 slot
  if [ $MIUI = 0 ]; then
    # AOSP: the framework call switches data directly (no phone-process restart needed). Mobile data must be
    # enabled AFTER the switch has happened (it applies to the current default-data SIM); writing the
    # mobile_data<sub> setting directly is ignored and reset by telephony.
    service call isub "$(isub_set_code)" i32 "$1" >/dev/null 2>&1
    for k in 1 2 3 4 5 6 7 8 9 10; do [ "$(cur_sub)" = "$1" ] && break; sleep 1; done
    svc data enable
    return
  fi
  [ -f "$PREFS" ] && $BB sed -i "s/\(key_preferred_data_slot\" value=\"\)[0-9]*/\1$2/" "$PREFS"
  setprop persist.radio.default.data "$2"
  settings put global multi_sim_data_call "$1"
  settings put global "mobile_data$1" 1
  settings put global mobile_data 1
  kill -9 $(pidof com.android.phone) 2>/dev/null
}

# Wait for internet on the new SIM; nudge data on halfway. Returns 0 when online.
# MIUI re-ranks the SIMs' 2G/3G/4G modes when the data SIM changes, so put the saved choices back first.
settle() {
  sleep 20; sh "${0%/*}/netmode.sh" reapply
  online 20 && return 0     # ~2 min
  sh "${0%/*}/netmode.sh" reapply
  svc data enable
  online 24                 # ~2 more min
}

run() {
  echo $$ > "$PIDF"
  to=$1; from=$(cur_sub); fslot=$(slot_of "$from"); tslot=$(slot_of "$to")
  wd=0; [ -e "$WD_PAUSE" ] || { touch "$WD_PAUSE"; wd=1; }
  log "switch data SIM sub $from (slot $fslot) -> sub $to (slot $tslot)"
  # The target SIM may still be on GSM from its standby time: put it back on 4G first.
  sh "${0%/*}/netmode.sh" reapply
  apply "$to" "$tslot"
  if settle; then
    log "sub $to online"
    # MIUI may lower the now-standby SIM a bit later; check once more.
    sleep 30; sh "${0%/*}/netmode.sh" reapply
  else
    log "sub $to: no internet after switch -> back to sub $from"
    echo "$($BB date '+%F %T') Pindah ke SIM $((tslot + 1)) dibatalkan otomatis: tidak ada internet dalam 4 menit, kembali ke SIM $((fslot + 1))." > "$REVERT"
    apply "$from" "$fslot"
    settle || log "still offline after switching back (net-watchdog takes over)"
  fi
  [ $wd = 1 ] && rm -f "$WD_PAUSE"
  rm -f "$PIDF"
}

case "$1" in
  list) echo "cur $(cur_sub)"; sims ;;
  set)
    alive && { echo "sedang memindahkan SIM"; exit 1; }
    case "$2" in ''|*[!0-9]*) echo "sub?"; exit 1 ;; esac
    [ -n "$(slot_of "$2")" ] || { echo "SIM tidak aktif"; exit 1; }
    [ $MIUI = 1 ] || [ -n "$(isub_set_code)" ] || { echo "pindah SIM belum didukung di Android $(getprop ro.build.version.release) non-MIUI"; exit 1; }
    [ "$2" = "$(cur_sub)" ] && { echo OK; exit 0; }
    rm -f "$REVERT"
    $BB setsid sh "$0" _run "$2" </dev/null >/dev/null 2>&1 &
    echo OK ;;
  _run) run "$2" ;;
  running) alive && echo yes || echo no ;;
  *) echo "usage: $0 list|set <subId>"; exit 1 ;;
esac
