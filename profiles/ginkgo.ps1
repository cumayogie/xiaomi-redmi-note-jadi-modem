# Profil Redmi Note 8 (ginkgo) - Qualcomm Snapdragon 665. TESTED (custom ROM Android 16).
# Dipakai otomatis kalau HP yang dicolok ber-codename 'ginkgo' atau 'willow'. Menimpa nilai di config.ps1.
$DeviceProfile = @{
  Name          = 'Redmi Note 8 (ginkgo)'
  Tested        = 'custom ROM Android 16, Magisk 30.7'
  # Magisk 31.x membuat HP mati + dicolok jatuh ke fastboot di ginkgo (legacy system-as-root) -> wajib 30.7.
  MagiskVersion = 'v30.7'
  BandLock      = @()         # Qualcomm: kunci band tidak tersedia
  NetMode       = '4g'
}
