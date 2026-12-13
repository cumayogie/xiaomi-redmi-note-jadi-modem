#!/system/bin/sh
# Runs only in off-mode charging (see autoboot.rc). Boots Android once the battery is >= MIN_CAP %.
# Log: /cache/autoboot.log (kept across reboots; /cache is mounted in charger mode too). Fallback: /dev.
MIN_CAP=10

# Wait (max ~30 s) for /cache, which the vendor "on charger" section mounts.
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do grep -q ' /cache ' /proc/mounts && break; sleep 2; done
LOG=/cache/autoboot.log
touch "$LOG" 2>/dev/null || LOG=/dev/autoboot.log
# Keep the log small.
[ "$(wc -c < "$LOG" 2>/dev/null)" -gt 32768 ] 2>/dev/null && { tail -n 100 "$LOG" > "$LOG.tmp"; mv "$LOG.tmp" "$LOG"; }
log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

log "HP mati + charger tercolok -> auto power-on mulai (baterai $(cat /sys/class/power_supply/battery/capacity 2>/dev/null)%)"
n=0
while true; do
  cap=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)
  [ -n "$cap" ] && [ "$cap" -ge "$MIN_CAP" ] && break
  # Log every ~5 minutes while waiting for the minimum charge.
  [ $((n % 10)) -eq 0 ] && log "menunggu baterai ${cap:-?}% >= $MIN_CAP%"
  n=$((n + 1)); sleep 30
done
sleep 5
log "baterai $cap% -> menyalakan Android"
sync
setprop sys.powerctl reboot
