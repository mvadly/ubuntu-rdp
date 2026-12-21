# Ubuntu 22.04 GNOME RDP Offline (xrdp)

Skrip ini menyiapkan RDP (`xrdp` + `xorgxrdp`) pada Ubuntu 22.04 GNOME amd64 tanpa internet di mesin target, dengan cara membawa bundel paket `.deb`.

## Isi

- `scripts/download-debs.sh` — unduh `xrdp`, `xorgxrdp`, dan dependensi ke bundel (jalankan di mesin online).
- `scripts/install-rdp-offline.sh` — instal bundel dan konfigurasi RDP (jalankan di mesin offline).
- `Dockerfile`, `docker-compose.yml`, `tests/` — pengujian otomatis (opsional, butuh Docker).

## Prasyarat

- Mesin online: Ubuntu 22.04 (`jammy`) amd64, akses internet, `apt`.
- Mesin offline/target: Ubuntu 22.04 (`jammy`) amd64, GNOME/GDM3, akses `sudo/root`.
- User target sudah punya password lokal (untuk login RDP).

## 1. Buat bundel di mesin online

```bash
sudo apt update
bash scripts/download-debs.sh
```

Output default: `./xrdp-offline-bundle/` berisi `*.deb`, `packages.txt`, dan `SHA256SUMS`.

Opsi:

```bash
bash scripts/download-debs.sh --output /path/ke/bundle
```

## 2. Salin ke mesin offline

Salin folder proyek/bundel ini ke mesin target (USB, SCP di jaringan lokal, dsb.), minimal:

- `scripts/install-rdp-offline.sh`
- `xrdp-offline-bundle/`

## 3. Instal di mesin offline

Cek dulu tanpa mengubah sistem:

```bash
sudo bash scripts/install-rdp-offline.sh --dry-run
```

Jalankan instalasi:

```bash
sudo bash scripts/install-rdp-offline.sh
```

Opsi penting:

```bash
sudo bash scripts/install-rdp-offline.sh --bundle /path/ke/xrdp-offline-bundle
sudo bash scripts/install-rdp-offline.sh --user namauser
sudo bash scripts/install-rdp-offline.sh --no-firewall
```

## Apa yang dilakukan installer

- Memverifikasi Ubuntu 22.04 amd64 (bisa dilewati dengan `--force`).
- Memverifikasi `SHA256SUMS` bundel.
- Menginstal paket `.deb` yang belum terpasang (`dpkg -i`).
- Backup file konfigurasi lama (`*.bak.YYYYMMDDHHMMSS`).
- Menonaktifkan Wayland di `/etc/gdm3/custom.conf` (`WaylandEnable=false`).
- Menulis `/etc/xrdp/startwm.sh` agar memakai sesi X.
- Menulis `~/.xsession` user target untuk sesi GNOME Ubuntu.
- Menambahkan user `xrdp` ke grup `ssl-cert` (jika ada).
- Mengaktifkan service `xrdp` (dan `xrdp-sesman` bila ada).
- Membuka port `3389/tcp` di `ufw` jika `ufw` aktif (kecuali `--no-firewall`).

## 4. Uji koneksi

Dari klien RDP:

- Host: IP mesin Ubuntu
- Port: `3389`
- User/password: user Linux target

Contoh cek di mesin target:

```bash
systemctl status xrdp --no-pager
ss -ltn | grep ':3389'
ip -br a
```

## Catatan penting

- Jalankan `download-debs.sh` pada mesin yang **sesuai** target (Ubuntu 22.04 amd64). Bundel dari rilis/arsitektur lain bisa gagal dependensi.
- Untuk GNOME, sesi lokal user yang sama sebaiknya logout sebelum login RDP.
- Jika ada error paket, pastikan bundel dibuat dari mesin dengan repositori yang setara.

## Troubleshooting

```bash
sudo tail -n 100 /var/log/xrdp.log
sudo tail -n 100 /var/log/xrdp-sesman.log
tail -n 100 ~/.xsession-errors
```

Periksa juga:

- `/etc/gdm3/custom.conf` berisi `WaylandEnable=false`
- `/etc/xrdp/startwm.sh` memuat `/etc/X11/Xsession`
- `~/.xsession` berisi `exec /usr/bin/gnome-session --session=ubuntu`
