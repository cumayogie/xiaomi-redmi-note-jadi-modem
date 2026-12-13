#!/system/bin/sh
# Modem WebUI - starts busybox httpd (port 80) and the data-usage counter.
MODDIR=${0%/*}
BB=/data/adb/magisk/busybox
DATA=/data/adb/modem-webui
RUN=/dev/modem-webui
PORT=80
LOG=$DATA/webui.log

log() { echo "$($BB date '+%F %T') $*" >> "$LOG"; }

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 5; done
sleep 10

mkdir -p "$DATA/usage" "$RUN"
chmod 700 "$DATA"
chmod 755 "$MODDIR/www/cgi-bin/api"
log "service start"

# Never expose the UI (or network ADB) on the cellular side, only to tethered/VPN clients.
# Cellular interfaces: ccmni* (MediaTek), rmnet* (Qualcomm), seth_lte* (Unisoc).
for t in iptables ip6tables; do
  for i in ccmni+ rmnet+ seth_lte+; do
    for p in $PORT 5555; do
      $t -C INPUT -i $i -p tcp --dport $p -j DROP 2>/dev/null || $t -I INPUT -i $i -p tcp --dport $p -j DROP
    done
  done
done

# Web server (restarts itself if it dies).
(
  while true; do
    $BB httpd -f -p $PORT -h "$MODDIR/www"
    log "httpd exited ($?), restarting"
    sleep 5
  done
) &

# Re-apply a saved LTE band lock once per boot (/dev is cleared on reboot, so module updates don't re-trigger it).
if [ ! -e "$RUN/band_booted" ]; then
  touch "$RUN/band_booted"
  # Saved 2G/3G/4G choice per SIM: telephony applies its own stored mode at boot, then we correct it if needed
  # (once now, once more after things settle).
  # After that every 10 min, since MIUI can also lower the standby SIM later (only acts when LTE is gone).
  $BB setsid sh -c "sh '$MODDIR/netmode.sh' reapply; sleep 60; while true; do sh '$MODDIR/netmode.sh' reapply; sleep 600; done" </dev/null >/dev/null 2>&1 &
  [ -S /dev/socket/rild-atci ] && $BB setsid sh "$MODDIR/bandlock.sh" boot </dev/null >/dev/null 2>&1 &
fi

# Data-usage counter: add cellular traffic deltas to per-day files every 30 s.
# ccmni* (MediaTek), rmnet_data* (Qualcomm; not rmnet_ipa*, which carries the same bytes again), seth_lte* (Unisoc).
sample() { $BB awk '/^ *(ccmni|rmnet_data|seth_lte)[0-9]*:/ { sub(/^[^:]*:/, ""); rx += $1; tx += $9 } END { printf "%.0f %.0f\n", rx, tx }' /proc/net/dev; }
[ -s "$RUN/last" ] || sample > "$RUN/last"

# Band monitor history: every 60 s log serving EARFCN, signal and cellular throughput (kept ~7 days).
# Line: epoch earfcn rsrp rsrq sinr dstate rx_Bps tx_Bps   (skipped while bandtest.sh forces bands)
(
  H=$DATA/bandhist
  set -- $(sample); lr=$1; lt=$2
  while true; do
    sleep 60
    set -- $(sample); cr=$1; ct=$2
    p=$(cat "$RUN/bandtest.pid" 2>/dev/null)
    if [ -z "$p" ] || ! $BB tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | $BB grep -q 'bandtest.sh _run'; then
      J=$(sh "$MODDIR/www/cgi-bin/api" radio 2>/dev/null)
      g() { v=$(echo "$J" | $BB sed -n "s/.*\"$1\":\([-0-9]*\)[,}].*/\1/p"); echo "${v:--}"; }
      # Only LTE EARFCNs map to a band; a 2G/3G channel number would otherwise look like B1.
      e=$(g earfcn); case "$(echo "$J" | $BB sed -n 's/^[^[]*"rat":"\([^"]*\)".*/\1/p')" in LTE*) ;; *) e=- ;; esac
      echo "$($BB date +%s) $e $(g rsrp) $(g rsrq) $(g sinr) $(g dstate) $($BB awk -v c="$cr" -v l="$lr" -v d="$ct" -v m="$lt" 'BEGIN { printf "%.0f %.0f", (c >= l ? c - l : 0) / 60, (d >= m ? d - m : 0) / 60 }')" >> "$H"
      [ "$($BB wc -l < "$H")" -gt 11000 ] && $BB tail -n 10080 "$H" > "$H.tmp" && mv "$H.tmp" "$H"
    fi
    lr=$cr; lt=$ct
  done
) &
while true; do
  sleep 30
  set -- $(sample); cr=$1; ct=$2
  set -- $(cat "$RUN/last"); lr=$1; lt=$2
  f="$DATA/usage/$($BB date +%F)"
  set -- $(cat "$f" 2>/dev/null)
  $BB awk -v cr="$cr" -v ct="$ct" -v lr="$lr" -v lt="$lt" -v r="${1:-0}" -v t="${2:-0}" 'BEGIN {
    dr = (cr >= lr) ? cr - lr : cr; dt = (ct >= lt) ? ct - lt : ct
    printf "%.0f %.0f\n", r + dr, t + dt }' > "$f.tmp" && mv "$f.tmp" "$f"
  echo "$cr $ct" > "$RUN/last"
  if [ "$($BB wc -c < "$LOG")" -gt 65536 ]; then $BB tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"; fi
  # keep ~400 days of history
  ls "$DATA/usage" | $BB sort | $BB head -n -400 | while read o; do rm -f "$DATA/usage/$o"; done
done
