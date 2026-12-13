# Profil Redmi Note 9 (merlin) - MediaTek Helio G85, MIUI 13 / Android 12. TESTED.
# Dipakai otomatis kalau HP yang dicolok ber-codename 'merlin'. Menimpa nilai di config.ps1.
$DeviceProfile = @{
  Name          = 'Redmi Note 9 (merlin)'
  Tested        = 'MIUI 13 V13.0.3.0.SJOIDXM, Android 12, Magisk 31.1'
  MagiskVersion = 'v31.1'
  BandLock      = @(3)        # B3 tercepat di lokasi uji; @() = semua band
  NetMode       = '4g'
  # ACC: config persis dari HP yang sudah jalan (profiles\merlin\acc-config.txt, saklar /proc/mtk_battery_cmd)
}
