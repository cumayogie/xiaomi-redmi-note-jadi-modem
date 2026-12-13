#!/system/bin/sh
# Internet Watchdog: recover a stuck mobile-data connection.
#   - check every CHECK_INTERVAL seconds by pinging several hosts
#   - FAIL_LIMIT consecutive failures -> toggle airplane mode
#   - TOGGLE_LIMIT toggles without recovery -> reboot (at most once per REBOOT_COOLDOWN)
MODDIR=${0%/*}
LOG=$MODDIR/watchdog.log
STATE=$MODDIR/last_reboot
PAUSE=/sdcard/nowatchdog

CHECK_INTERVAL=30
FAIL_LIMIT=3
TOGGLE_LIMIT=3
AIRPLANE_SECONDS=8
GRACE_AFTER_TOGGLE=150   # LTE re-attach after airplane mode took ~2 min in testing
REBOOT_COOLDOWN=3600
LONG_WAIT=600
HOSTS="1.1.1.1 8.8.8.8 9.9.9.9"
SIMULATE=$MODDIR/simulate_offline   # test hook: while this file exists, checks always fail

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

trim_log() {
  if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 131072 ]; then
    tail -n 400 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
  fi
}

online() {
  [ -e "$SIMULATE" ] && return 1
  for h in $HOSTS; do
    ping -c 1 -W 4 "$h" >/dev/null 2>&1 && return 0
  done
  return 1
}

paused() {
  [ -e "$MODDIR/disable" ] || [ -e "$MODDIR/remove" ] || [ -e "$PAUSE" ]
}

toggle_airplane() {
  log "airplane mode ON (toggle #$toggles)"
  cmd connectivity airplane-mode enable
  sleep "$AIRPLANE_SECONDS"
  cmd connectivity airplane-mode disable
  log "airplane mode OFF"
  /system/bin/svc data enable
}

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 5; done
sleep 90
log "service start"

# Never leave the phone stuck in airplane mode (e.g. after an interrupted toggle).
if [ "$(settings get global airplane_mode_on)" = "1" ]; then
  log "airplane mode was on at start -> turning off"
  cmd connectivity airplane-mode disable
fi

fails=0
toggles=0
was_paused=0
while true; do
  trim_log
  if paused; then
    [ "$was_paused" = "0" ] && log "paused"
    was_paused=1
    sleep 5
    continue
  fi
  [ "$was_paused" = "1" ] && { log "resumed"; was_paused=0; fails=0; toggles=0; }

  if online; then
    if [ "$fails" -gt 0 ] || [ "$toggles" -gt 0 ]; then
      log "internet OK again (fails=$fails toggles=$toggles)"
    fi
    fails=0
    toggles=0
  else
    fails=$((fails + 1))
    log "check failed ($fails/$FAIL_LIMIT)"
    if [ "$fails" -ge "$FAIL_LIMIT" ]; then
      fails=0
      if [ "$toggles" -ge "$TOGGLE_LIMIT" ]; then
        now=$(date +%s)
        last=$(cat "$STATE" 2>/dev/null || echo 0)
        if [ $((now - last)) -ge "$REBOOT_COOLDOWN" ]; then
          log "still offline after $toggles toggles -> REBOOT"
          echo "$now" > "$STATE"
          sync
          sleep 2
          /system/bin/svc power reboot || reboot
          sleep 60
        else
          log "reboot skipped (cooldown, last $(( (now - last) / 60 )) min ago) -> toggling again, then waiting ${LONG_WAIT}s"
          toggles=$((toggles + 1))
          toggle_airplane
          sleep "$LONG_WAIT"
        fi
      else
        toggles=$((toggles + 1))
        toggle_airplane
        sleep "$GRACE_AFTER_TOGGLE"
      fi
      continue
    fi
  fi
  sleep "$CHECK_INTERVAL"
done
