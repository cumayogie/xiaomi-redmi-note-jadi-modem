# Buka layar HP lewat jalur terbaik yang tersedia (scrcpy):
#   1) kabel USB (ADB USB)
#   2) jaringan USB tethering lokal (gateway tetap, lihat config.ps1)
#   3) NetBird (lewat internet)
# Opsi: -NoScrcpy (cek koneksi saja), -Force Usb|Lokal|NetBird (paksa satu jalur)
param([switch]$NoScrcpy, [ValidateSet('Usb', 'Lokal', 'NetBird')][string]$Force)
$Root = Split-Path $PSScriptRoot
. (Join-Path $Root 'config.ps1')

$adbCmd = Get-Command adb -ErrorAction SilentlyContinue
$adb = if ($adbCmd) { $adbCmd.Source } else { Join-Path $Root 'tools\platform-tools\adb.exe' }
if (-not (Test-Path $adb)) { Write-Host 'adb belum ada: jalankan install.cmd sekali dulu.' -ForegroundColor Red; exit 1 }

# scrcpy: unduh sekali ke tools\ kalau belum ada.
$scrcpy = Get-ChildItem (Join-Path $Root 'tools') -Filter scrcpy.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
if (-not $scrcpy -and -not $NoScrcpy) {
  Write-Host 'Mengunduh scrcpy...'
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $ProgressPreference = 'SilentlyContinue'
  $z = Join-Path $env:TEMP 'scrcpy.zip'
  Invoke-WebRequest 'https://github.com/Genymobile/scrcpy/releases/download/v5.1/scrcpy-win64-v5.1.zip' -OutFile $z -UseBasicParsing
  Expand-Archive $z (Join-Path $Root 'tools') -Force; Remove-Item $z
  $scrcpy = Get-ChildItem (Join-Path $Root 'tools') -Filter scrcpy.exe -Recurse | Select-Object -First 1 -ExpandProperty FullName
}
$env:ADB = $adb

function Test-Adb([string]$serial) { (& $adb -s $serial get-state 2>$null) -eq 'device' }
function Find-Usb {
  (& $adb devices) | Where-Object { $_ -match '^(\S+)\s+device$' -and $_ -notmatch ':' } |
    ForEach-Object { ($_ -split '\s+')[0] } | Select-Object -First 1
}
function Find-Net([string]$hostIp) {
  if (-not $hostIp) { return $null }
  $t = "${hostIp}:$($Config.AdbTcpPort)"
  $null = & $adb connect $t 2>&1
  if (Test-Adb $t) { return $t }
  & $adb disconnect $t 2>$null | Out-Null
  return $null
}

$order = if ($Force) { @($Force) } else { @('Usb', 'Lokal', 'NetBird') }
$target = $null; $via = $null
foreach ($m in $order) {
  Write-Host "Mencoba jalur $m ..." -NoNewline
  $target = switch ($m) { 'Usb' { Find-Usb } 'Lokal' { Find-Net $Config.Gateway } 'NetBird' { Find-Net $Config.NetBirdHost } }
  if ($target) { Write-Host " OK ($target)" -ForegroundColor Green; $via = $m; break }
  Write-Host ' tidak tersedia' -ForegroundColor DarkGray
}
if (-not $target) {
  Write-Host 'HP tidak bisa dijangkau lewat USB, jaringan tethering, maupun NetBird.' -ForegroundColor Red
  exit 1
}
& $adb -s $target shell 'echo "ADB OK: $(getprop ro.product.model), uptime $(cut -d. -f1 /proc/uptime)s"'
if ($NoScrcpy) { exit 0 }
$bitrate = if ($via -eq 'NetBird') { '4M' } else { '8M' }
& $scrcpy -s $target --max-size=1280 "--video-bit-rate=$bitrate" --max-fps=30 --stay-awake "--window-title=$($Config.PhoneName) ($via)"
