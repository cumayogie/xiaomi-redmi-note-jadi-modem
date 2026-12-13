# Setelan installer - Xiaomi Redmi Note Jadi Modem.
# HP yang sudah diuji (Redmi Note 9 'merlin', Redmi Note 8 'ginkgo'/'willow') otomatis memakai profilnya
# di profiles\<codename>.ps1, yang menimpa nilai di bawah ini. HP lain memakai setelan di file ini.
# Fitur yang tidak didukung HP otomatis dilewati (mis. kunci band hanya untuk chip MediaTek).
$Config = @{
  UseProfile     = $true           # $false = abaikan profiles\, pakai persis setelan di file ini
  ExpectDevice   = ''              # isi codename (mis. 'ginkgo') kalau mau installer menolak HP lain

  # Root
  MagiskVersion  = 'v31.1'         # dipasang otomatis kalau aplikasi Magisk belum ada

  # Pembatas pengisian baterai (ACC): baterai ditahan di antara AccResume..AccPause %.
  # Saklar pengisian dideteksi otomatis oleh ACC. Taruh config\acc-config.txt untuk config persis.
  Acc            = $true
  AccVersion     = 'v2023.10.16'
  AccFile        = 'acc_v2023.10.16_202310160.zip'
  AccPause       = 80
  AccResume      = 60

  # Remote lewat NetBird (login tetap sekali manual di aplikasinya)
  NetBird        = $true
  NetBirdVersion = 'v0.6.5'

  # Hapus aplikasi bawaan yang tidak perlu (config\debloat.txt), bisa dikembalikan
  Debloat        = $true

  # ADB lewat jaringan (USB tethering / NetBird), diblokir dari sisi seluler
  AdbTcpPort     = 5555

  # Password WebUI. Kosong = 'admin' (ganti nanti di WebUI > Sistem). Jangan commit password asli ke GitHub.
  WebPassword    = ''

  # Jaringan seluler untuk SIM data: 4g | 43g | auto | 3g | 2g ('' = tidak diubah)
  NetMode        = '4g'
  # Kunci band LTE (hanya chip MediaTek), mis. @(3) atau @(3, 28). @() = semua band.
  BandLock       = @()

  # Auto power-on saat charger dicolok ketika HP mati: yes | no | ask
  AutoBoot       = 'ask'

  # Untuk skrip PC (pc\Remote-HP.bat, pc\Buka-Modem.cmd)
  PhoneName      = 'Redmi Note'
  Gateway        = '192.168.42.1'  # IP HP di USB tethering (Android 11+: tetap 192.168.42.1; Android 10: 192.168.42.129)
  NetBirdHost    = ''              # IP NetBird HP (isi setelah login NetBird)
}
