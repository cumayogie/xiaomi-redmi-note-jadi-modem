<#
  Redmi Note modem - one-shot installer (Windows, PowerShell 5.1+).
  Turns a rooted Redmi Note into a 24/7 USB-tether modem: Magisk modules (auto tethering with a fixed
  gateway, internet watchdog, Modem WebUI), ACC charge limit, NetBird remote, debloat, network mode / band
  lock and (optionally) auto power-on when the charger is plugged in.

  Usage:   install.cmd [options]   (one confirmation after the plan, then everything automatic)
           powershell -ExecutionPolicy Bypass -File install.ps1 [options]
  Options: -Yes                     no questions after the plan (auto power-on: yes); install.cmd passes it
           -Ask                     ask before each risky step instead (overrides -Yes)
           -Serial <adb serial>     pick a phone when several are connected
           -BootImage <file.img>    phone not rooted yet: flash this Magisk-patched boot image with fastboot
           -AutoBoot yes|no|ask     override config.ps1
           -SkipDownloads           use only files already in .cache\
           -DryRun                  check phone + config and show the plan, change nothing
  Settings: config.ps1, plus profiles\<codename>.ps1 for tested phones (applied automatically)
#>
param(
  [switch]$Yes,
  [switch]$Ask,
  [string]$Serial,
  [string]$BootImage,
  [ValidateSet('', 'yes', 'no', 'ask')][string]$AutoBoot = '',
  [switch]$SkipDownloads,
  [switch]$DryRun
)
# 'Continue': in Windows PowerShell, stderr from adb would otherwise abort the script. Errors are checked explicitly.
$ErrorActionPreference = 'Continue'
$Root = $PSScriptRoot
. (Join-Path $Root 'config.ps1')
if ($Ask) { $Yes = $false }
if ($Yes -and $Config.AutoBoot -eq 'ask') { $Config.AutoBoot = 'yes' }
if ($AutoBoot) { $Config.AutoBoot = $AutoBoot }
$AccCfg = Join-Path $Root 'config\acc-config.txt'
$Cache = Join-Path $Root '.cache'
New-Item -ItemType Directory -Force $Cache | Out-Null

function Say([string]$t, [string]$c = 'Cyan') { Write-Host $t -ForegroundColor $c }
function Ok([string]$t) { Write-Host "   OK  $t" -ForegroundColor Green }
function Warn([string]$t) { Write-Host "   !!  $t" -ForegroundColor Yellow }
function Die([string]$t) { Write-Host "`nGAGAL: $t" -ForegroundColor Red; exit 1 }

function Get-File([string]$url, [string]$name) {
  $f = Join-Path $Cache $name
  if (Test-Path $f) { return $f }
  if ($SkipDownloads) { Die "$name tidak ada di .cache\ (jalankan tanpa -SkipDownloads)" }
  Write-Host "   ..  unduh $name"
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $ProgressPreference = 'SilentlyContinue'
  try { Invoke-WebRequest $url -OutFile "$f.part" -UseBasicParsing -ErrorAction Stop }
  catch { Remove-Item "$f.part" -ErrorAction SilentlyContinue; Die "gagal mengunduh $url ($($_.Exception.Message))" }
  Move-Item "$f.part" $f
  return $f
}

# ---------- adb / fastboot ----------
Say '== ADB'
$adbCmd = Get-Command adb -ErrorAction SilentlyContinue
$script:Adb = if ($adbCmd) { $adbCmd.Source } else { Join-Path $Root 'tools\platform-tools\adb.exe' }
if (-not (Test-Path $script:Adb)) {
  $z = Get-File 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' 'platform-tools.zip'
  Expand-Archive $z (Join-Path $Root 'tools') -Force
}
$script:Fastboot = Join-Path (Split-Path $script:Adb) 'fastboot.exe'
Ok $script:Adb

function adbx { & $script:Adb -s $script:Dev @args }
function Sh([string]$cmd) { (& $script:Adb -s $script:Dev shell $cmd) -join "`n" }
function Su([string]$cmd) { (& $script:Adb -s $script:Dev shell "su -c '$cmd'") -join "`n" }
function Wait-Device([int]$sec = 180) {
  $t = (Get-Date).AddSeconds($sec)
  while ((Get-Date) -lt $t) {
    if ((& $script:Adb -s $script:Dev get-state 2>$null) -eq 'device') { return $true }
    Start-Sleep 3
  }
  return $false
}

& $script:Adb start-server | Out-Null
$usb = @(& $script:Adb devices | Select-String '^(\S+)\s+device$' | ForEach-Object { $_.Matches[0].Groups[1].Value } | Where-Object { $_ -notmatch ':' })
if ($Serial) { $script:Dev = $Serial }
elseif ($usb.Count -eq 1) { $script:Dev = $usb[0] }
elseif ($usb.Count -gt 1) { Die "Ada beberapa HP: $($usb -join ', '). Pilih dengan -Serial <serial>." }
else { Die 'HP tidak terdeteksi lewat USB. Nyalakan USB debugging, colok kabel data, izinkan komputer ini di HP.' }

# ---------- phone info ----------
Say "`n== HP ($script:Dev)"
$model = Sh 'getprop ro.product.model'; $code = Sh 'getprop ro.product.device'
$sdk = Sh 'getprop ro.build.version.sdk'; $rom = Sh 'getprop ro.build.version.incremental'; $plat = Sh 'getprop ro.board.platform'
Ok "$model ($code), Android SDK $sdk, ROM $rom, chip $plat"
if ($Config.ExpectDevice -and $code -ne $Config.ExpectDevice) {
  Warn "config.ps1 dibatasi untuk '$($Config.ExpectDevice)', HP ini '$code'."
  if ($Yes -or (Read-Host '   Tetap lanjut? (y/N)') -ne 'y') { exit 1 }
}
# Tested phones: profiles\<codename>.ps1 overrides config.ps1 with the settings that were verified on that phone.
$profFile = Join-Path $Root "profiles\$code.ps1"
if ($Config.UseProfile -and (Test-Path $profFile)) {
  . $profFile
  foreach ($k in $DeviceProfile.Keys) { if ($k -notin 'Name', 'Tested') { $Config[$k] = $DeviceProfile[$k] } }
  $p = Join-Path $Root "profiles\$code\acc-config.txt"; if (Test-Path $p) { $AccCfg = $p }
  Ok "profil $($DeviceProfile.Name): SUDAH DIUJI ($($DeviceProfile.Tested))"
} else {
  Warn "belum ada profil untuk '$code': dipakai setelan umum config.ps1 (HP ini belum diuji, coba -DryRun dulu)"
}

# ---------- root ----------
Say "`n== Root (Magisk)"
function Test-Root { (Su 'id -u') -match '^0' }
if (-not (Test-Root)) {
  if ($BootImage) {
    if (-not (Test-Path $BootImage)) { Die "Boot image tidak ditemukan: $BootImage" }
    if ($DryRun) { Warn "DryRun: akan flash $BootImage lewat fastboot" }
    else {
      Warn "HP akan masuk fastboot lalu boot image Magisk ditulis: $BootImage"
      if (-not $Yes -and (Read-Host '   Lanjut flash? Bootloader HARUS sudah unlock. (y/N)') -ne 'y') { exit 1 }
      adbx reboot bootloader; Start-Sleep 10
      & $script:Fastboot flash boot $BootImage; if ($LASTEXITCODE) { Die 'fastboot flash gagal' }
      & $script:Fastboot reboot | Out-Null
      if (-not (Wait-Device 240)) { Die 'HP tidak kembali setelah flash' }
      while ((Sh 'getprop sys.boot_completed') -ne '1') { Start-Sleep 3 }
    }
  }
  if (-not (Sh "pm path com.topjohnwu.magisk")) {
    $apk = Get-File "https://github.com/topjohnwu/Magisk/releases/download/$($Config.MagiskVersion)/Magisk-$($Config.MagiskVersion).apk" "Magisk-$($Config.MagiskVersion).apk"
    if (-not $DryRun) { adbx install -r $apk | Out-Null; Ok 'aplikasi Magisk dipasang' }
  }
  if (-not $DryRun) {
    Warn 'Buka aplikasi Magisk di HP. Saat muncul permintaan Superuser untuk "Shell", tekan IZINKAN.'
    $t = (Get-Date).AddMinutes(3)
    while (-not (Test-Root) -and (Get-Date) -lt $t) { Start-Sleep 4 }
  }
  if (-not (Test-Root)) {
    Die @'
HP belum root. Langkah manual (sekali saja, lihat README bagian "Root"):
  1. Unlock bootloader dengan Mi Unlock Tool.
  2. Patch boot.img firmware yang sama lewat aplikasi Magisk, lalu jalankan:
     install.cmd -BootImage <magisk_patched.img>
  3. Izinkan Superuser untuk Shell di HP.
'@
  }
}
$mv = Su 'magisk -v'
Ok "root: Magisk $mv"
if ($Config.MagiskVersion -and $mv -notmatch "^$([regex]::Escape($Config.MagiskVersion.TrimStart('v')))[:.]") {
  Warn "profil ini diuji dengan Magisk $($Config.MagiskVersion), terpasang $mv (lihat README kalau auto power-on bermasalah)"
}

# ---------- downloads ----------
Say "`n== Unduhan"
$accZip = $null; $nbApk = $null
if ($Config.Acc -and -not (Su 'ls /data/adb/modules/acc/module.prop 2>/dev/null')) {
  $accZip = Get-File "https://github.com/VR-25/acc/releases/download/$($Config.AccVersion)/$($Config.AccFile)" $Config.AccFile
}
if ($Config.NetBird -and -not (Sh 'pm path io.netbird.client')) {
  $nbApk = Get-File "https://github.com/netbirdio/android-client/releases/download/$($Config.NetBirdVersion)/netbird-$($Config.NetBirdVersion).apk" "netbird-$($Config.NetBirdVersion).apk"
}
Ok 'siap'

# ---------- plan ----------
Say "`n== Rencana"
$feat = if ((Su 'ls /dev/socket/rild-atci 2>/dev/null')) { 'MediaTek (kunci band tersedia)' } else { 'non-MediaTek (kunci band tidak tersedia)' }
Write-Host "   Modul       : $((Get-ChildItem (Join-Path $Root 'modules') -Directory).Name -join ', ')"
Write-Host "   Chip        : $feat"
Write-Host "   ACC         : $(if ($Config.Acc) { if (Test-Path $AccCfg) { "ya, config persis ($($AccCfg.Substring($Root.Length + 1)))" } else { "ya, berhenti $($Config.AccPause)% / lanjut $($Config.AccResume)%" } } else { 'tidak' })"
Write-Host "   NetBird     : $(if ($Config.NetBird) { 'ya' } else { 'tidak' })"
Write-Host "   Debloat     : $(if ($Config.Debloat) { 'ya (config\debloat.txt)' } else { 'tidak' })"
Write-Host "   Mode jaring : $(if ($Config.NetMode) { $Config.NetMode } else { 'tidak diubah' })   Band: $(if ($Config.BandLock.Count) { ($Config.BandLock | ForEach-Object { "B$_" }) -join '+' } else { 'semua' })"
Write-Host "   ADB jaringan: $(if ($Config.AdbTcpPort) { "port $($Config.AdbTcpPort)" } else { 'tidak' })"
Write-Host "   Auto-boot   : $($Config.AutoBoot)"
if ($DryRun) { Say "`nDryRun: tidak ada yang diubah." Green; exit 0 }
if ($Yes) {
  Say "`nSemua langkah di atas akan dijalankan otomatis (internet HP putus beberapa menit, HP bisa restart)." Yellow
  Read-Host '   Tekan ENTER untuk mulai, atau tutup jendela ini untuk batal' | Out-Null
}

# ---------- NetBird app ----------
if ($nbApk) { Say "`n== Pasang NetBird"; adbx install -r $nbApk | Out-Null; Ok 'NetBird terpasang' }

# ---------- stage + push ----------
Say "`n== Kirim file ke HP"
$stage = Join-Path $env:TEMP 'rnm-stage'
Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
New-Item -ItemType Directory $stage | Out-Null
Copy-Item -Recurse (Join-Path $Root 'modules'), (Join-Path $Root 'phone'), (Join-Path $Root 'autoboot') $stage
# autoboot-guard re-adds auto power-on after a Magisk re-patch; it carries its own copy of the autoboot files.
$guard = Join-Path $stage 'modules\autoboot-guard'
if ($Config.AutoBoot -eq 'no') { Remove-Item -Recurse -Force $guard -ErrorAction SilentlyContinue }
elseif (Test-Path $guard) { Copy-Item (Join-Path $Root 'autoboot\*') $guard }
if (Test-Path (Join-Path $Root 'config\debloat.txt')) { Copy-Item (Join-Path $Root 'config\debloat.txt') $stage }
if ($Config.Acc -and (Test-Path $AccCfg)) { Copy-Item $AccCfg (Join-Path $stage 'acc-config.txt') }
$hash = ''
if ($Config.WebPassword) {
  $sha = [Security.Cryptography.SHA256]::Create()
  $hash = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("modemwebui:$($Config.WebPassword)"))) -replace '-', '').ToLower()
}
function Q([string]$v) { "'" + ($v -replace "'", "'\''") + "'" }
$conf = @(
  "ACC=$(if ($Config.Acc) { 1 } else { 0 })", "ACC_PAUSE=$(Q "$($Config.AccPause)")", "ACC_RESUME=$(Q "$($Config.AccResume)")",
  "NETBIRD=$(if ($Config.NetBird) { 1 } else { 0 })", "DEBLOAT=$(if ($Config.Debloat) { 1 } else { 0 })",
  "ADB_TCP=$(Q "$($Config.AdbTcpPort)")", "NETMODE=$(Q $Config.NetMode)", "BANDS=$(Q ($Config.BandLock -join ' '))",
  "WEB_PASS_HASH=$(Q $hash)"
) -join "`n"
[IO.File]::WriteAllText((Join-Path $stage 'setup.conf'), "$conf`n")
Get-ChildItem -Recurse -File $stage | Where-Object { $_.Extension -notin '.zip', '.apk', '.img' } | ForEach-Object {
  $t = [IO.File]::ReadAllText($_.FullName)
  [IO.File]::WriteAllText($_.FullName, ($t -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding $false))
}
if ($accZip) { Copy-Item $accZip (Join-Path $stage 'acc.zip') }
Su 'rm -rf /data/local/tmp/rnm' | Out-Null
adbx push $stage /data/local/tmp/rnm 2>$null | Out-Null
Remove-Item -Recurse -Force $stage
Ok 'terkirim ke /data/local/tmp/rnm'

# ---------- run setup on the phone (detached: USB re-enumerates when tethering starts) ----------
Say "`n== Pasang di HP"
Su 'rm -f /data/local/tmp/rnm/setup.log; /data/adb/magisk/busybox setsid sh /data/local/tmp/rnm/phone/setup.sh </dev/null >/dev/null 2>&1 &' | Out-Null
$shown = 0; $done = $null; $deadline = (Get-Date).AddMinutes(15)
while (-not $done -and (Get-Date) -lt $deadline) {
  Start-Sleep 3
  if (-not (Wait-Device 60)) { continue }
  $log = @(& $script:Adb -s $script:Dev shell "su -c 'cat /data/local/tmp/rnm/setup.log 2>/dev/null'" 2>$null)
  for ($i = $shown; $i -lt $log.Count; $i++) {
    $l = $log[$i]
    if ($l -match '^SETUP-DONE (\d+)') { $done = $Matches[1]; continue }
    $c = if ($l -match '^\s+OK') { 'Green' } elseif ($l -match '^\s+!!') { 'Yellow' } elseif ($l -match '^==') { 'Cyan' } else { 'Gray' }
    Write-Host $l -ForegroundColor $c
  }
  $shown = $log.Count
}
if ($done -ne '0') { Die 'setup di HP tidak selesai (lihat /sdcard/redmi-modem/setup.log)' }

# ---------- auto power-on ----------
if ($Config.AutoBoot -ne 'no') {
  Say "`n== Auto power-on saat dicolok"
  $state = Su 'sh /data/local/tmp/rnm/phone/autoboot.sh check'
  if ($state -eq 'present') { Ok 'sudah terpasang di boot image (versi terbaru)' }
  elseif ($state -notin 'absent', 'outdated') { Warn "dilewati: $state" }
  else {
    if ($state -eq 'outdated') { Warn 'terpasang, tapi versi lama' } else { Warn 'belum terpasang' }
    $go = $Config.AutoBoot -eq 'yes'
    if (-not $go -and -not $DryRun) { $go = (Read-Host '   Tulis boot image dengan auto power-on? Backup disimpan di folder backup\ (y/N)') -eq 'y' }
    if ($go -and -not $DryRun) {
      $r = Su 'sh /data/local/tmp/rnm/phone/autoboot.sh build'
      if ($r -notmatch '^built') { Warn "build gagal: $r" }
      else {
        $bk = Join-Path $Root "backup\boot-$code-$(Get-Date -Format yyyyMMdd-HHmmss).img"
        $nb = Join-Path $Root "backup\boot-$code-autoboot-$(Get-Date -Format yyyyMMdd-HHmmss).img"
        New-Item -ItemType Directory -Force (Split-Path $bk) | Out-Null
        Su 'cp /data/local/tmp/rnm/ab/current-boot.img /sdcard/redmi-modem/boot-backup.img; cp /data/local/tmp/rnm/ab/new-boot.img /sdcard/redmi-modem/boot-new.img' | Out-Null
        adbx pull /sdcard/redmi-modem/boot-backup.img $bk 2>$null | Out-Null
        adbx pull /sdcard/redmi-modem/boot-new.img $nb 2>$null | Out-Null
        Sh 'rm -f /sdcard/redmi-modem/boot-backup.img /sdcard/redmi-modem/boot-new.img' | Out-Null
        if (-not (Test-Path $bk) -or (Get-Item $bk).Length -lt 1MB -or -not (Test-Path $nb) -or (Get-Item $nb).Length -lt 1MB) { Warn 'boot image gagal ditarik ke PC, flash dibatalkan' }
        else {
          Ok "backup boot: $bk"
          if ((Su 'sh /data/local/tmp/rnm/phone/autoboot.sh writable') -eq 'yes') {
            $r = Su 'sh /data/local/tmp/rnm/phone/autoboot.sh flash'
            if ($r -match 'flashed OK') { Ok 'auto power-on terpasang (aktif mulai boot berikutnya)' } else { Warn $r }
          } else {
            # MediaTek: boot is write-protected while Android runs -> flash from the bootloader.
            Warn 'partisi boot terkunci saat Android jalan (MediaTek): ditulis lewat fastboot, HP restart ~1-2 menit'
            Su 'rm -rf /data/local/tmp/rnm' | Out-Null
            adbx reboot bootloader; Start-Sleep 8
            $t0 = Get-Date; while (-not (& $script:Fastboot devices) -and ((Get-Date) - $t0).TotalSeconds -lt 60) { Start-Sleep 2 }
            & $script:Fastboot flash boot $nb
            if ($LASTEXITCODE) {
              Warn 'fastboot flash gagal, boot lama ditulis kembali'
              & $script:Fastboot flash boot $bk | Out-Null
            }
            & $script:Fastboot reboot | Out-Null
            if (-not (Wait-Device 240)) { Die "HP tidak kembali setelah flash. Kalau macet: fastboot flash boot `"$bk`"" }
            while ((Sh 'getprop sys.boot_completed') -ne '1') { Start-Sleep 3 }
            Ok 'auto power-on terpasang lewat fastboot'
          }
        }
      }
    }
  }
}
Su 'rm -rf /data/local/tmp/rnm' | Out-Null

# ---------- summary ----------
Say "`n== Selesai" Green
$gw = Sh "ip -4 addr show rndis0 2>/dev/null | grep -o 'inet [0-9.]*' | cut -d' ' -f2"
Write-Host "   WebUI   : http://$(if ($gw) { $gw } else { '192.168.42.1' })/   (password: $(if ($Config.WebPassword) { 'sesuai config.ps1' } else { 'admin, kecuali sudah pernah diganti' }))"
Write-Host "   Log HP  : /sdcard/redmi-modem/setup.log, debloat bisa dikembalikan: su -c sh /sdcard/redmi-modem/restore-debloat.sh"
if ($Config.NetBird) { Write-Host '   NetBird : buka aplikasinya di HP sekali untuk login (pakai pc\Remote-HP.bat untuk lihat layar).' }
Write-Host '   Disarankan reboot sekali untuk memastikan semua menyala sendiri:  adb reboot'
