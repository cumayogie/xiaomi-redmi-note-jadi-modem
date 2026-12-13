# Xiaomi Redmi Note Jadi Modem

Jadikan **HP Redmi Note yang sudah root (Magisk)** sebagai **modem USB 24/7** dengan installer otomatis:
dicolok ke PC/router langsung jadi gateway internet dengan IP tetap, punya panel web ala modem, pulih sendiri
kalau internet putus, bisa di-remote lewat NetBird, baterai dijaga, dan menyala sendiri saat dicolok.

## ✅ Sudah diuji

| HP | Chip | ROM | Root | Profil |
|---|---|---|---|---|
| **Redmi Note 9** (`merlin`) | MediaTek Helio G85 | MIUI 13 V13.0.3.0.SJOIDXM, Android 12 | Magisk 31.1 | `profiles\merlin.ps1` |
| **Redmi Note 8** (`ginkgo`) | Qualcomm Snapdragon 665 | Custom ROM Android 16 (AOSP) | Magisk 30.7 | `profiles\ginkgo.ps1` |

Diuji langsung di HP (Desember 2026), dengan dua kartu: Indosat dan XL.

| Fitur | Note 9 | Note 8 |
|---|---|---|
| Tethering otomatis + **IP tetap** HP `192.168.42.1` / PC `192.168.42.2` | ✅ (juga setelah reboot) | ✅ (juga setelah reboot) |
| **WebUI** `http://192.168.42.1/` (sinyal, kecepatan, SMS, log, reboot) | ✅ | ✅ |
| **Pindah SIM data** dari WebUI | ✅ ±30–50 detik (cara MIUI) | ✅ ±20 detik (cara AOSP) |
| SIM standby tetap 4G (tidak turun ke GSM) | ✅ | ✅ (AOSP tidak menurunkan) |
| Pengaman pindah SIM (kembali ke SIM lama kalau gagal) | ✅ | ✅ |
| Mode jaringan (4G saja, dll.) **tetap setelah reboot** | ✅ | ✅ |
| Roaming nyala/mati | ✅ | ✅ |
| Kuota harian/bulanan | ✅ | ✅ (akurat: 10 MB tercatat 10 MB) |
| **Kunci band LTE** + monitor & uji band | ✅ (B3) | ➖ Qualcomm: otomatis disembunyikan |
| **net-watchdog** (internet putus → mode pesawat → reboot) | ✅ | ✅ (sampai mode pesawat) |
| **ACC** (pengisian berhenti 80%, lanjut 60%) | ✅ | ✅ |
| **NetBird** (remote dari mana saja) + ADB jaringan | ✅ | ✅ |
| Debloat MIUI | ✅ | ➖ ROM bukan MIUI |
| **Auto power-on** (HP mati + dicolok → menyala sendiri) | ✅ ±45 detik, lewat fastboot | ✅ ±40 detik |
| Log auto power-on (`/cache/autoboot.log`) | ✅ | ❌ `/cache` tidak ter-mount di mode charger Note 8, jadi log tidak tersimpan dan HP menyala ±30 detik lebih lambat |

HP lain tetap bisa dipakai dengan setelan umum di `config.ps1`. Fitur yang tidak didukung HP itu dilewati
otomatis. Selalu jalankan `install.cmd -DryRun` dulu.

## Install

1. HP sudah **root Magisk** (lihat *Root*). Untuk Redmi Note 8 pakai **Magisk 30.7**.
2. Nyalakan **USB debugging**: Setelan → Tentang ponsel → ketuk *Versi MIUI* (atau *Build number*) 7x →
   Opsi pengembang → USB debugging. Colok kabel data ke PC, lalu izinkan PC ini di HP.
3. Jalankan **`install.cmd`** (klik dua kali).

Installer mengenali HP-nya sendiri (Note 9 / Note 8), memakai setelan yang sudah teruji, dan menampilkan
rencananya. Setelah kamu tekan **Enter sekali**, semuanya jalan otomatis:
- Mengunduh yang dibutuhkan: platform-tools, ACC, NetBird.
- Memasang modul, mengatur HP, dan menulis auto power-on ke boot image. Backup boot lama disimpan di `backup\`.
  Di Note 9 boot image ditulis lewat fastboot, jadi HP restart sekali.

Setelah selesai:
1. Login NetBird sekali di HP. Untuk melihat layar HP dari PC, pakai `pc\Remote-HP.bat`.
2. Isi `NetBirdHost` di `config.ps1`.
3. Reboot HP sekali.

Pilihan lain:

| Perintah | Guna |
|---|---|
| `install.cmd -DryRun` | Cek HP dan tampilkan rencana, tanpa mengubah apa pun |
| `install.cmd -Ask` | Bertanya dulu sebelum tiap langkah berisiko |
| `install.cmd -BootImage magisk_patched.img` | HP belum root: tulis boot image Magisk lewat fastboot dulu |
| `install.cmd -AutoBoot no` | Tanpa auto power-on |

Installer aman dijalankan ulang, misalnya untuk memperbaiki atau memperbarui.

## Yang dipasang

| Komponen | Isi |
|---|---|
| **usb-autotether** | Tethering USB menyala sendiri tiap dicolok, dengan IP tetap. Android 11–16 didukung; tiap versi punya format permintaan tethering sendiri. |
| **net-watchdog** | Cek internet tiap 30 detik. Putus 3x → mode pesawat 8 detik. Masih gagal → reboot (maks 1x/jam). |
| **modem-webui** | Panel modem: sinyal & band, kecepatan live, kuota, SMS, mode jaringan, pindah SIM, roaming, kunci & uji band (MediaTek), tethering, watchdog, NetBird, ACC, log, reboot. Password awal `admin` (ganti di WebUI). Port 80 & 5555 diblokir dari sisi seluler. |
| **autoboot-guard** | Tiap boot mengecek auto power-on masih ada di boot image. Kalau hilang (mis. Magisk di-patch ulang), dipasang lagi. Di HP yang partisi boot-nya terkunci (MediaTek), guard hanya memberi peringatan untuk menjalankan installer lagi. |
| **ACC** | Pembatas pengisian baterai. Note 9 memakai config persis dari HP uji (`profiles\merlin\acc-config.txt`). |
| **NetBird** | VPN untuk remote, always-on, bebas optimasi baterai. |
| **Debloat** | `config\debloat.txt` (iklan, telemetri, ekstra MIUI/Google). Bisa dikembalikan. |
| **Skrip PC** | `pc\Remote-HP.bat`: layar HP lewat scrcpy (USB → tethering → NetBird). `pc\Buka-Modem.cmd`: buka WebUI. |

## Root

1. Unlock bootloader dengan **Mi Unlock Tool** (akun Mi, ada masa tunggu).
2. Ambil `boot.img` dari firmware yang **sama persis** dengan yang terpasang, lalu patch di aplikasi Magisk.
3. `install.cmd -BootImage C:\path\magisk_patched.img`: installer menulis boot image lewat fastboot, memasang
   aplikasi Magisk, lalu menunggu kamu menekan **Izinkan** untuk Superuser "Shell" di HP.

## Catatan teknis

- **IP tetap**: Android 11+ memakai subnet tethering acak. Skrip memanggil `ITetheringConnector.startTethering`
  dengan alamat statis. Formatnya berbeda untuk Android 11, 12–15, dan 16.
- **Pindah SIM**: di MIUI lewat `key_preferred_data_slot` + `persist.radio.default.data` +
  `multi_sim_data_call`, lalu proses telepon di-restart. Di AOSP (Android 16) lewat `ISub.setDefaultDataSubId`,
  lalu `svc data enable`.
- **SIM standby**: MIUI menurunkan SIM standby ke 3G/2G saat SIM data pindah. `netmode.sh` mengembalikannya ke
  *otomatis* (LTE diutamakan, 3G/2G cadangan untuk telepon/SMS). Dicek sebelum dan sesudah pindah SIM, lalu
  tiap 10 menit. SIM yang diberi pilihan sendiri di WebUI memakai pilihan itu.
- **Partisi boot MediaTek dikunci saat Android jalan**, jadi menulis dari HP gagal diam-diam. Installer mendeteksinya
  (`phone/autoboot.sh writable`), lalu menulis boot image lewat `fastboot flash boot`.
- **Redmi Note 8 + Magisk 31.x**: HP mati + dicolok jatuh ke fastboot (Magisk 31 mengecek mode charger sebelum
  `skip_initramfs` di legacy system-as-root). Pakai Magisk 30.7.
- Kunci band (MediaTek): `AT+EPBSE` lewat socket `/dev/socket/rild-atci`.
- Mode pesawat minimal 8 detik. File `.sh` harus LF (installer mengurusnya).

## Mengembalikan

- Debloat: `adb shell su -c sh /sdcard/redmi-modem/restore-debloat.sh`
- Auto power-on: `fastboot flash boot backup\boot-<codename>-<tanggal>.img`
- Modul: matikan/hapus di aplikasi Magisk.

## Struktur

```
install.cmd / install.ps1 installer (bisa -DryRun, -Ask, -BootImage, -AutoBoot)
config.ps1                setelan umum
profiles/                 setelan teruji per HP: merlin (Note 9), ginkgo/willow (Note 8)
config/debloat.txt        daftar debloat
modules/                  modul Magisk: usb-autotether, net-watchdog, modem-webui, autoboot-guard
phone/                    dijalankan di HP oleh installer (setup.sh, autoboot.sh)
autoboot/                 file auto power-on yang disisipkan ke boot image
pc/                       Remote-HP (scrcpy), Buka-Modem (WebUI)
```
