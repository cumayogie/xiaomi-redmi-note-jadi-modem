#!/system/bin/sh
# Band test: lock the data SIM to each LTE band in turn, measure signal / ping / download / upload,
# then restore the previous band setting. Progress and results go to $OUT for the WebUI.
# Usage: bandtest.sh start "<band> <band> ..."   (runs detached)
#        bandtest.sh stop
BB=/data/adb/magisk/busybox
# Started from the CGI: drop the web request's environment so "api radio" runs in local CLI mode.
unset REQUEST_METHOD QUERY_STRING CONTENT_LENGTH HTTP_X_AUTH
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
MOD=/data/adb/modules/modem-webui
API=$MOD/www/cgi-bin/api
BL=$MOD/bandlock.sh
DATA=/data/adb/modem-webui
OUT=$DATA/bandtest
RUN=/dev/modem-webui
PIDF=$RUN/bandtest.pid
LOG=$DATA/webui.log
WD_PAUSE=/sdcard/nowatchdog
ATTACH_MAX=90
DL_URL='https://speed.cloudflare.com/__down?bytes=50000000'   # Cloudflare refuses >~50 MB (403)
UL_URL='https://speed.cloudflare.com/__up'
mkdir -p "$OUT" "$RUN"

log() { echo "$($BB date '+%F %T') bandtest: $*" >> "$LOG"; }
step() { echo "$*" > "$OUT/step"; }
# PIDs wrap quickly here (pid_max 32768): only trust a pid file if the process is still the expected script.
alive() { p=$(cat "$1" 2>/dev/null); [ -n "$p" ] && $BB tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | $BB grep -q "$2"; }
running() { alive "$PIDF" "bandtest.sh _run"; }

band_of() {
  e=$1; [ -z "$e" ] || [ "$e" = null ] && return
  for r in "1 0 599" "2 600 1199" "3 1200 1949" "4 1950 2399" "5 2400 2649" "7 2750 3449" "8 3450 3799" \
           "20 6150 6449" "28 9210 9659" "38 37750 38249" "40 38650 39649" "41 39650 41589"; do
    set -- $r; [ "$e" -ge "$2" ] && [ "$e" -le "$3" ] && { echo "$1"; return; }
  done
}
radio() { J=$(sh "$API" radio 2>/dev/null); }
f() { echo "$J" | $BB sed -n "s/.*\"$1\":\([-0-9]*\)[,}].*/\1/p"; }
rat() { echo "$J" | $BB sed -n 's/^[^[]*"rat":"\([^"]*\)".*/\1/p'; }   # serving RAT (before the "sims" array)
# 8 s like net-watchdog: shorter cycles sometimes left the data SIM without a connection.
airplane_cycle() { cmd connectivity airplane-mode enable; sleep 8; cmd connectivity airplane-mode disable; }
online() { for k in $(seq 1 "$1"); do ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1 && return 0; sleep 3; done; return 1; }

# Allowed network types as the 20-char bitmask "cmd phone set-allowed-network-types-for-users" takes (bit = type - 1).
types_mask() {
  echo "$1" | $BB tr '|' '\n' | $BB awk 'BEGIN { split("GPRS EDGE UMTS CDMA EVDO_0 EVDO_A 1xRTT HSDPA HSUPA HSPA IDEN EVDO_B LTE EHRPD HSPA+ GSM TD_SCDMA IWLAN LTE_CA NR", n, " "); for (i in n) t[n[i]] = i }
    t[$1] { m[t[$1]] = 1 } END { s = ""; for (i = 20; i >= 1; i--) s = s (m[i] ? "1" : "0"); print s }'
}
LTE_ONLY=01000001000000000000
mask_of() { if [ "$1" -le 32 ]; then echo "$((1 << ($1 - 1))) 0"; else echo "0 $((1 << ($1 - 33)))"; fi; }

restore() {
  trap '' INT TERM
  step "Mengembalikan setelan band…"
  if [ -s "$DATA/bandlock" ]; then set -- $(cat "$DATA/bandlock"); else set -- $(sh "$BL" defaults); fi
  tm=$(cat "$RUN/bandtest.types" 2>/dev/null)
  [ -n "$tm" ] && cmd phone set-allowed-network-types-for-users -s "$SLOT" "$tm" >/dev/null 2>&1 && { rm -f "$RUN/bandtest.types"; sleep 8; }
  for k in 1 2 3 4; do r=$(sh "$BL" raw "$1" "$2"); [ "$r" = OK ] && break; sleep 5; done
  airplane_cycle
  # Re-attach after many band changes can take 1-2 min; give it time before forcing another radio cycle.
  sleep 20
  if ! online 40; then
    log "not online after restore, retrying radio"
    svc data enable; airplane_cycle; online 40 || log "still offline after restore (net-watchdog will take over)"
  fi
  [ "$(cat "$RUN/bandtest.wdpaused" 2>/dev/null)" = 1 ] && rm -f "$WD_PAUSE" "$RUN/bandtest.wdpaused"
  log "finished ($(cat "$OUT/status")), restored mask $1 $2: $r"
  $BB date +%s > "$OUT/finished"; step ""
  rm -f "$PIDF"
}

run() {
  echo $$ > "$PIDF"
  bands=$1
  : > "$OUT/results"; echo running > "$OUT/status"; $BB date +%s > "$OUT/started"; rm -f "$OUT/finished"
  echo "$bands" > "$OUT/bands"
  log "start: bands $bands"
  # Keep the watchdog and a pending band-lock check from fighting the test.
  [ -e "$WD_PAUSE" ] || { touch "$WD_PAUSE"; echo 1 > "$RUN/bandtest.wdpaused"; }
  alive "$RUN/bandverify.pid" "bandlock.sh _verify" && kill "$p" 2>/dev/null
  trap 'echo cancelled > "$OUT/status"; restore; exit 0' INT TERM
  # LTE only while testing, otherwise the modem may camp on 2G instead of searching the locked band.
  SLOT=$(sh "$BL" get | $BB awk '{print $5}'); SLOT=${SLOT:-0}
  types_mask "$(cmd phone get-allowed-network-types-for-users -s "$SLOT" 2>/dev/null | $BB head -1)" > "$RUN/bandtest.types"
  [ "$(cat "$RUN/bandtest.types")" = 00000000000000000000 ] && rm -f "$RUN/bandtest.types"
  [ -s "$RUN/bandtest.types" ] && { cmd phone set-allowed-network-types-for-users -s "$SLOT" "$LTE_ONLY" >/dev/null 2>&1; sleep 8; }

  for b in $bands; do
    echo "$b" > "$OUT/current"
    step "B$b: mengunci band…"
    set -- $(mask_of "$b")
    # The modem rejects writes while it is busy re-configuring: retry a few times.
    for k in 1 2 3; do r=$(sh "$BL" raw "$1" "$2"); [ "$r" = OK ] && break; sleep 5; done
    if [ "$r" != OK ]; then log "B$b: write rejected: $r"; echo "$b 0 - - - - - - - - - modem_menolak" >> "$OUT/results"; continue; fi
    airplane_cycle
    t0=$($BB date +%s); att=""; e=""; good=0
    step "B$b: mencari sinyal…"
    # Attached = LTE on this band, data connected and pinging, twice in a row (the first connect can drop right away).
    while [ $(( $($BB date +%s) - t0 )) -lt $ATTACH_MAX ]; do
      sleep 3; radio; e=$(f earfcn)
      case "$(rat)" in LTE*) ;; *) good=0; continue ;; esac
      if [ "$(f dstate)" = 2 ] && [ "$(band_of "$e")" = "$b" ] && ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1; then
        good=$((good + 1)); [ $good -ge 2 ] && { att=$(( $($BB date +%s) - t0 )); break; }
      else good=0; fi
    done
    if [ -z "$att" ]; then
      echo "$b 0 ${e:--} - - - - - - - - tidak_ada_sinyal" >> "$OUT/results"; log "B$b: no service"; continue
    fi
    step "B$b: mengukur sinyal & ping…"
    s=""; for k in 1 2 3; do radio; a=$(f rsrp); q=$(f rsrq); n=$(f sinr); s="$s ${a:-x} ${q:-x} ${n:-x}"; sleep 2; done
    set -- $(echo "$s" | $BB awk '{ for (i = 1; i <= NF; i += 3) {
        if ($i != "x") { p += $i; np++ } if ($(i+1) != "x") { q += $(i+1); nq++ } if ($(i+2) != "x") { s += $(i+2); ns++ } }
      printf "%s %s %s", (np ? int(p / np) : "-"), (nq ? int(q / nq) : "-"), (ns ? int(s / ns) : "-") }')
    rsrp=$1; rsrq=$2; sinr=$3
    for k in 1 2 3; do
      pg=$(ping -c 6 -i 0.4 -W 2 1.1.1.1 2>/dev/null)
      loss=$(echo "$pg" | $BB sed -n 's/.* \([0-9]*\)% packet loss.*/\1/p'); ping=$(echo "$pg" | $BB sed -n 's/^rtt[^=]*= [0-9.]*\/\([0-9.]*\)\/.*/\1/p')
      [ -n "$ping" ] && break
      step "B$b: koneksi putus, menunggu…"; online 6
    done
    if [ -z "$ping" ]; then
      echo "$b 0 $e $att $rsrp $rsrq $sinr - 100 - - koneksi_putus" >> "$OUT/results"; log "B$b: attached but no data"; continue
    fi
    step "B$b: tes download…"
    dl=$(curl -s -o /dev/null -m 8 -w '%{speed_download}' "$DL_URL" 2>/dev/null)
    step "B$b: tes upload…"
    ul=$(head -c 60000000 /dev/zero | curl -s -o /dev/null -m 6 -X POST -T - -w '%{speed_upload}' "$UL_URL" 2>/dev/null)
    dl=$(echo "${dl:-0}" | $BB awk '{printf "%.2f", $1 * 8 / 1e6}'); ul=$(echo "${ul:-0}" | $BB awk '{printf "%.2f", $1 * 8 / 1e6}')
    echo "$b 1 $e $att $rsrp $rsrq $sinr ${ping:--} ${loss:--} $dl $ul ok" >> "$OUT/results"
    log "B$b: earfcn $e rsrp $rsrp sinr $sinr ping $ping dl $dl ul $ul"
  done
  echo done > "$OUT/status"
  restore
}

case "$1" in
  start)
    running && { echo "uji band sedang berjalan"; exit 1; }
    bands=$(echo "$2" | $BB tr -c '0-9\n' ' ' | $BB tr -s ' ')
    [ -n "$(echo $bands)" ] || { echo "pilih band"; exit 1; }
    $BB setsid sh "$0" _run "$bands" </dev/null >/dev/null 2>&1 &
    echo OK ;;
  stop)
    running || { echo "tidak berjalan"; exit 1; }
    kill "$(cat "$PIDF")"; echo OK ;;
  _run) run "$2" ;;
  *) echo "usage: $0 start \"1 3 5\"|stop"; exit 1 ;;
esac
