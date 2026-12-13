#!/system/bin/sh
# LTE band lock for the mobile-data SIM, via MediaTek AT+EPBSE over the rild-atci socket.
# Usage: bandlock.sh get              -> "gsm umts low high slot"
#        bandlock.sh set <low> <high> -> write mask, restart radio, auto-revert if internet stays down
#        bandlock.sh default          -> all supported bands
#        bandlock.sh boot             -> re-apply a saved lock after boot (called by service.sh)
#        bandlock.sh defaults         -> "low high" of this phone's stock band mask
# LTE mask: low bit n = band n+1 (B1..B32), high bit n = band n+33 (B33..B64).
# The stock ("all bands") mask differs per phone: it is read from the modem the first time (while no lock is
# active) and kept in $DATA/band.default.
BB=/data/adb/magisk/busybox
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
DATA=/data/adb/modem-webui
RUN=/dev/modem-webui
LOCK=$DATA/bandlock          # "low high" while a non-default lock is active
REVERT=$DATA/bandlock.reverted
LOG=$DATA/webui.log
SOCK=/dev/socket/rild-atci
DEFF=$DATA/band.default      # "low high" stock mask of this phone
VERIFY_AFTER=120
mkdir -p "$DATA" "$RUN"

log() { echo "$($BB date '+%F %T') bandlock: $*" >> "$LOG"; }

slot() {
  sub=$(settings get global multi_sim_data_call 2>/dev/null)
  s=$(content query --uri content://telephony/siminfo --projection sim_id --where "_id=$sub" 2>/dev/null | $BB sed -n 's/.*sim_id=\([0-9]*\).*/\1/p' | $BB head -1)
  echo "${s:-0}"
}

# One AT command to SIM slot $1 (rild-atci: 4-byte big-endian length + command).
at() {
  sl=$1; cmd=$2; n=$(printf '%s' "$cmd" | $BB wc -c)
  i=0; until mkdir "$RUN/atci.lock" 2>/dev/null; do i=$((i + 1)); [ $i -gt 20 ] && rmdir "$RUN/atci.lock"; sleep 0.5; done
  old=$(getprop persist.vendor.service.atci.sim)
  setprop persist.vendor.service.atci.sim "$sl"
  ( printf "\\000\\000\\000\\$(printf '%03o' "$n")%s" "$cmd"; sleep 2 ) | timeout 5 toybox nc -U "$SOCK" 2>/dev/null | $BB tr -d '\r'
  setprop persist.vendor.service.atci.sim "${old:-0}"
  rmdir "$RUN/atci.lock"
}

# Current mask "gsm umts low high"; retried because the modem may not answer while it is searching.
get() {
  for k in 1 2 3 4; do
    r=$(at "$1" 'AT+EPBSE?' | $BB sed -n 's/^+EPBSE: *\([0-9]*\),\([0-9]*\),\([0-9]*\),\([0-9]*\).*/\1 \2 \3 \4/p')
    [ -n "$r" ] && { echo "$r"; return 0; }
    sleep 2
  done
  return 1
}

# Stock mask -> DEF_LOW / DEF_HIGH (captured once, while no lock is active).
load_defaults() {
  if [ -s "$DEFF" ]; then set -- $(cat "$DEFF")
  elif [ ! -s "$LOCK" ]; then
    set -- $(get "$(slot)"); [ $# -eq 4 ] || return 1
    set -- "$3" "$4"; echo "$1 $2" > "$DEFF"
  else return 1; fi
  DEF_LOW=$1; DEF_HIGH=$2
}

# 8 s off: 3-4 s sometimes left mobile data down afterwards.
radio_restart() { cmd connectivity airplane-mode enable; sleep 8; cmd connectivity airplane-mode disable; }

# Internet within ~$1 x 10 s (default 6 -> 1 min).
online() {
  for k in $(seq 1 "${1:-6}"); do
    for h in 1.1.1.1 8.8.8.8; do ping -c 1 -W 3 $h >/dev/null 2>&1 && return 0; done
    sleep 10
  done
  return 1
}

# Write mask to the data SIM. Prints error text and returns 1 on failure.
write() {
  low=$1; high=$2; sl=$(slot)
  set -- $(get "$sl"); [ $# -eq 4 ] || { echo "modem tidak menjawab"; return 1; }
  r=$(at "$sl" "AT+EPBSE=$1,$2,$low,$high")
  echo "$r" | $BB grep -q '^OK' || { echo "modem menolak: $(echo $r)"; return 1; }
  set -- $(get "$sl")
  [ "$3" = "$low" ] && [ "$4" = "$high" ] || { echo "verifikasi gagal ($3,$4)"; return 1; }
  return 0
}

# Background: after the radio is back, fall back to all bands if the lock leaves us offline.
verify() {
  echo $$ > "$RUN/bandverify.pid"
  sleep "$VERIFY_AFTER"
  [ -s "$LOCK" ] || exit 0
  # After boot the first attach is slow (and net-watchdog may cycle the radio meanwhile): allow ~5 more min.
  [ "$1" = boot ] && n=30 || n=6
  online $n && { log "internet OK with lock $(names $(cat "$LOCK"))"; exit 0; }
  set -- $(cat "$LOCK"); names=$(names "$1" "$2")
  for k in 1 2 3 4 5; do
    e=$(write $DEF_LOW $DEF_HIGH) && break
    # The set may have landed even if the read-back timed out: accept it if the modem now reports default.
    set -- $(get "$(slot)"); [ "$3" = "$DEF_LOW" ] && [ "$4" = "$DEF_HIGH" ] && { e=""; break; }
    log "revert attempt $k failed: $e"; sleep 10
  done
  if [ -z "$e" ]; then
    log "no internet with lock $names -> reverted to all bands"
    echo "$($BB date '+%F %T') Kunci band $names dibatalkan otomatis: internet tidak tersambung 2 menit setelah dikunci." > "$REVERT"
    rm -f "$LOCK"; radio_restart
  fi
}

# "B5+B28" from a mask pair.
names() {
  r=""; i=0
  while [ $i -lt 32 ]; do
    [ $(( ($1 >> i) & 1 )) -eq 1 ] && r="$r+B$((i + 1))"
    i=$((i + 1))
  done
  i=0
  while [ $i -lt 32 ]; do
    [ $(( ($2 >> i) & 1 )) -eq 1 ] && r="$r+B$((i + 33))"
    i=$((i + 1))
  done
  echo "${r#+}"
}
start_verify() {
  # pid_max is 32768 here, so check the pid still belongs to a verify job before killing it.
  p=$(cat "$RUN/bandverify.pid" 2>/dev/null)
  [ -n "$p" ] && $BB tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | $BB grep -q 'bandlock.sh _verify' && kill "$p" 2>/dev/null
  $BB setsid sh "$0" _verify "$1" </dev/null >/dev/null 2>&1 &
}

[ -S "$SOCK" ] || { echo "kunci band hanya untuk HP MediaTek"; exit 1; }
case "$1" in get|defaults|_verify|raw|boot) ;; *) load_defaults || { echo "band bawaan modem belum terbaca"; exit 1; } ;; esac

case "$1" in
  get) set -- $(get "$(slot)"); echo "$1 $2 $3 $4 $(slot)" ;;
  defaults) load_defaults && echo "$DEF_LOW $DEF_HIGH" ;;
  set|default)
    if [ "$1" = default ]; then low=$DEF_LOW; high=$DEF_HIGH; else low=$2; high=$3; fi
    case "$low$high" in ''|*[!0-9]*) echo "mask?"; exit 1 ;; esac
    [ $((low & ~DEF_LOW)) -eq 0 ] && [ $((high & ~DEF_HIGH)) -eq 0 ] || { echo "band tidak didukung"; exit 1; }
    [ $((low | high)) -ne 0 ] || { echo "pilih minimal 1 band"; exit 1; }
    write "$low" "$high" || exit 1
    rm -f "$REVERT"
    if [ "$low" = "$DEF_LOW" ] && [ "$high" = "$DEF_HIGH" ]; then rm -f "$LOCK"; log "all bands (default)"
    else echo "$low $high" > "$LOCK"; log "lock set $(names "$low" "$high")"; fi
    # Restart the radio in the background so the HTTP reply still gets out (NetBird drops with the radio).
    $BB setsid sh -c 'sleep 2; cmd connectivity airplane-mode enable; sleep 8; cmd connectivity airplane-mode disable' </dev/null >/dev/null 2>&1 &
    [ -s "$LOCK" ] && start_verify
    echo OK ;;
  boot)
    [ -s "$LOCK" ] || exit 0
    set -- $(cat "$LOCK"); want="$1 $2"
    sleep 20
    # The modem keeps the mask across reboots; only rewrite (and restart the radio) if it was lost.
    set -- $(get "$(slot)")
    if [ "$3 $4" = "$want" ]; then log "boot: lock $(names $want) still active"; start_verify boot
    elif e=$(write $want); then log "boot: re-applied lock $want"; radio_restart; start_verify boot
    else log "boot: re-apply failed: $e"; fi ;;
  _verify) load_defaults; verify "$2" ;;
  raw) e=$(write "$2" "$3") && echo OK || { echo "$e"; exit 1; } ;;   # write only (used by bandtest.sh)
  *) echo "usage: $0 get|set <low> <high>|default|boot"; exit 1 ;;
esac
