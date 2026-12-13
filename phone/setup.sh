#!/system/bin/sh
# Redmi Note modem - on-phone installer (runs as root, started by install.ps1, detached because USB
# re-enumerates when tethering is switched on). Reads setup.conf next to this folder.
# Every step is idempotent: running the installer again repairs/updates the setup.
B=/data/local/tmp/rnm
LOG=$B/setup.log
OUT=/sdcard/redmi-modem
BB=/data/adb/magisk/busybox
export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
exec >> "$LOG" 2>&1
. "$B/setup.conf"
mkdir -p "$OUT"

step() { echo; echo "== $*"; }
ok()   { echo "   OK  $*"; }
warn() { echo "   !!  $*"; }
info() { echo "   ..  $*"; }

SDK=$(getprop ro.build.version.sdk)
CODENAME=$(getprop ro.product.device)
PLATFORM=$(getprop ro.board.platform)
MTK=0; [ -S /dev/socket/rild-atci ] && MTK=1

step "Perangkat: $(getprop ro.product.model) ($CODENAME), Android $(getprop ro.build.version.release) (SDK $SDK), chip $PLATFORM, MediaTek-AT=$MTK"
[ "$(id -u)" = 0 ] || { warn "bukan root"; echo "SETUP-DONE 1"; exit 1; }
[ -x "$BB" ] || { warn "busybox Magisk tidak ada ($BB): Magisk belum terpasang dengan benar"; echo "SETUP-DONE 1"; exit 1; }

# ---------- 1. modules ----------
start_service() {   # $1 module id
  M=/data/adb/modules/$1
  for p in $(pgrep -f "modules/$1/service.sh"); do
    $BB tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | $BB grep -q "modules/$1/service.sh" && kill "$p" 2>/dev/null
  done
  [ "$1" = modem-webui ] && { pkill -f 'busybox httpd -f -p 80' 2>/dev/null; sleep 1; }
  $BB setsid sh "$M/service.sh" </dev/null >/dev/null 2>&1 &
}
step "Modul Magisk"
for d in "$B"/modules/*; do
  [ -f "$d/module.prop" ] || continue
  id=$($BB sed -n 's/^id=//p' "$d/module.prop"); M=/data/adb/modules/$id
  mkdir -p "$M"
  # Keep the modules' own logs; replace everything else.
  for f in "$M"/*; do case "$(basename "$f")" in *.log|disable|remove) ;; *) rm -rf "$f" ;; esac; done
  cp -r "$d"/. "$M/"
  rm -f "$M/remove" "$M/disable"
  find "$M" -name '*.sh' -exec chmod 755 {} \;
  [ -f "$M/www/cgi-bin/api" ] && chmod 755 "$M/www/cgi-bin/api"
  chcon -R u:object_r:system_file:s0 "$M" 2>/dev/null
  ok "$id $($BB sed -n 's/^version=//p' "$M/module.prop")"
done

# ---------- 2. web password ----------
if [ -n "$WEB_PASS_HASH" ]; then
  mkdir -p /data/adb/modem-webui && echo "$WEB_PASS_HASH" > /data/adb/modem-webui/passwd && chmod 600 /data/adb/modem-webui/passwd
  ok "password WebUI diset"
fi

# ---------- 3. ACC (battery charge limit) ----------
if [ "$ACC" = 1 ]; then
  step "ACC (pembatas pengisian baterai)"
  if [ -d /data/adb/modules/acc ]; then info "ACC sudah terpasang"
  elif [ -f "$B/acc.zip" ]; then magisk --install-module "$B/acc.zip" >/dev/null 2>&1 && ok "ACC terpasang" || warn "gagal pasang ACC"
  else warn "acc.zip tidak ada"; fi
  A=/data/adb/modules/acc/acc.sh
  if [ -f "$B/acc-config.txt" ]; then
    mkdir -p /data/adb/vr25/acc-data && cp "$B/acc-config.txt" /data/adb/vr25/acc-data/config.txt && ok "config ACC disalin (persis)"
  fi
  if [ -f "$A" ]; then
    sh "$A" -D restart >/dev/null 2>&1 || $BB setsid sh /data/adb/modules/acc/service.sh </dev/null >/dev/null 2>&1 &
    sleep 5
  fi
  if [ ! -f "$B/acc-config.txt" ] && [ -n "$ACC_PAUSE" ] && [ -f "$A" ]; then
    sh "$A" -s pause_capacity="$ACC_PAUSE" resume_capacity="$ACC_RESUME" >/dev/null 2>&1 && ok "ACC berhenti di $ACC_PAUSE%, lanjut di $ACC_RESUME%"
  fi
fi

# ---------- 4. NetBird ----------
NB=io.netbird.client
if [ "$NETBIRD" = 1 ]; then
  step "NetBird (remote)"
  if pm path $NB >/dev/null 2>&1; then
    dumpsys deviceidle whitelist +$NB >/dev/null 2>&1
    cmd appops set $NB RUN_ANY_IN_BACKGROUND allow
    cmd appops set $NB RUN_IN_BACKGROUND allow
    cmd appops set $NB ACTIVATE_VPN allow
    settings put secure always_on_vpn_app $NB
    settings put secure always_on_vpn_lockdown 0
    ok "izin latar belakang, VPN, always-on VPN"
    info "login NetBird tetap harus dilakukan sekali di aplikasinya"
  else warn "aplikasi NetBird tidak terpasang"; fi
fi

# ---------- 5. system settings ----------
step "Setelan sistem"
dumpsys deviceidle whitelist +com.android.phone >/dev/null 2>&1
if [ -n "$ADB_TCP" ]; then setprop persist.adb.tcp.port "$ADB_TCP"; ok "ADB jaringan permanen di port $ADB_TCP (diblokir dari sisi seluler)"; fi
settings put system screen_off_timeout 2147483647; ok "layar tidak pernah mati otomatis"
settings put global mobile_data 1

# ---------- 6. debloat ----------
if [ "$DEBLOAT" = 1 ] && [ -f "$B/debloat.txt" ]; then
  step "Debloat (pm uninstall --user 0, bisa dikembalikan)"
  T=$OUT/debloat-log.tsv; R=$OUT/restore-debloat.sh
  [ -f "$R" ] || echo '#!/system/bin/sh' > "$R"
  ime=$(settings get secure default_input_method)
  case "$ime" in com.facemoji*)
    if pm path com.google.android.inputmethod.latin >/dev/null 2>&1; then
      ime set com.google.android.inputmethod.latin/com.android.inputmethod.latin.LatinIME >/dev/null 2>&1 && info "keyboard dipindah ke Gboard"
    fi ;;
  esac
  browsers=0
  for b in com.brave.browser org.mozilla.firefox com.kiwibrowser.browser mark.via.gp com.opera.browser; do pm path $b >/dev/null 2>&1 && browsers=1; done
  $BB sed -e 's/#.*//' -e 's/[[:space:]]//g' "$B/debloat.txt" | $BB sed "s/@CODENAME@/$CODENAME/" | while read -r p; do
    [ -n "$p" ] || continue
    [ "$p" = com.android.chrome ] && [ $browsers = 0 ] && { info "Chrome disimpan (tidak ada browser lain)"; continue; }
    pm list packages --user 0 "$p" 2>/dev/null | $BB grep -qx "package:$p" || continue
    r=$(pm uninstall -k --user 0 "$p" 2>&1)
    echo "$(date '+%F %T')	$p	$r" >> "$T"
    case "$r" in Success*) echo "cmd package install-existing $p" >> "$R"; ok "$p" ;; *) warn "$p: $r" ;; esac
  done
  info "log: $T  |  kembalikan: su -c sh $R"
fi

# ---------- 7. network: mode + band lock ----------
data_slot() {
  sub=$(settings get global multi_sim_data_call)
  content query --uri content://telephony/siminfo --projection sim_id --where "_id=$sub" 2>/dev/null | $BB sed -n 's/.*sim_id=\([0-9]*\).*/\1/p' | $BB head -1
}
wait_reg() { for i in $(seq 1 30); do dumpsys telephony.registry 2>/dev/null | $BB grep -q 'mDataRegState=0' && return 0; sleep 4; done; return 1; }
W=/data/adb/modules/modem-webui
if [ -n "$NETMODE" ] || [ -n "$BANDS" ]; then
  step "Jaringan seluler"
  if wait_reg; then
    sl=$(data_slot)
    if [ -n "$NETMODE" ] && [ -n "$sl" ] && [ -f "$W/netmode.sh" ]; then
      r=$(sh "$W/netmode.sh" set "$sl" "$NETMODE" 2>&1 | tail -n 1)
      case "$r" in OK*) ok "mode jaringan SIM $((sl + 1)): $NETMODE" ;; *) warn "mode jaringan: $r" ;; esac
    fi
    if [ -n "$BANDS" ]; then
      if [ $MTK = 1 ] && [ -f "$W/bandlock.sh" ]; then
        low=0; high=0
        for b in $BANDS; do if [ "$b" -le 32 ]; then low=$((low | (1 << (b - 1)))); else high=$((high | (1 << (b - 33)))); fi; done
        r=$(sh "$W/bandlock.sh" set "$low" "$high" 2>&1 | tail -n 1)
        [ "$r" = OK ] && ok "band dikunci: $BANDS (aman: kembali otomatis kalau 2 menit tanpa internet)" || warn "kunci band: $r"
      else info "kunci band hanya untuk HP MediaTek, dilewati"; fi
    fi
  else warn "SIM belum terdaftar ke jaringan, mode jaringan/band dilewati (atur nanti di WebUI)"; fi
fi

# ---------- 8. start services ----------
step "Menjalankan layanan"
for id in modem-webui net-watchdog usb-autotether; do
  [ -f /data/adb/modules/$id/service.sh ] && { start_service $id; ok "$id jalan"; }
done
sleep 15
netstat -tln 2>/dev/null | $BB grep -q ':80 ' && ok "WebUI mendengarkan di port 80" || warn "WebUI belum mendengarkan port 80"

cp "$LOG" "$OUT/setup.log" 2>/dev/null
echo
echo "SETUP-DONE 0"
