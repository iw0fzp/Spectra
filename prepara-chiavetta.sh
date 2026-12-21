#!/bin/bash
# Prepara una chiavetta USB per i dati di Spectra.
# ATTENZIONE: la chiavetta viene CANCELLATA e formattata ext4 con etichetta SPECTRA.
# Uso: sudo ./prepara-chiavetta.sh
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Eseguire con sudo"; exit 1; }
RUN_USER="${SUDO_USER:-spectra}"

echo "Dischi USB collegati:"
lsblk -d -o NAME,SIZE,MODEL,TRAN | awk 'NR==1 || $NF=="usb"'
echo
read -rp "Nome del disco da usare (per esempio sda): " DEV
DEV="${DEV#/dev/}"
[[ "$DEV" =~ ^sd[a-z]$ ]] || { echo "Nome non valido: $DEV"; exit 1; }
[ -b "/dev/$DEV" ] || { echo "/dev/$DEV non esiste"; exit 1; }
[ "$(lsblk -dno TRAN "/dev/$DEV")" = "usb" ] || { echo "/dev/$DEV non è un disco USB: mi fermo."; exit 1; }
ROOTSRC=$(findmnt -no SOURCE /)
ROOTDEV=$(lsblk -no PKNAME "$ROOTSRC" 2>/dev/null || true)
[ "$ROOTDEV" != "$DEV" ] || { echo "/dev/$DEV contiene il sistema: mi fermo."; exit 1; }

echo
echo "ATTENZIONE: tutto il contenuto di /dev/$DEV ($(lsblk -dno SIZE,MODEL "/dev/$DEV" | xargs)) verrà cancellato."
read -rp "Scrivi CANCELLA per confermare: " OK
[ "$OK" = "CANCELLA" ] || { echo "Annullato."; exit 1; }

systemctl stop spectra.service 2>/dev/null || true
umount /mnt/spectra 2>/dev/null || true
for p in /dev/${DEV}?*; do [ -b "$p" ] && umount "$p" 2>/dev/null || true; done
wipefs -a "/dev/$DEV"
echo 'type=83' | sfdisk -q "/dev/$DEV"
udevadm settle
sleep 1
mkfs.ext4 -F -q -L SPECTRA -m 0 "/dev/${DEV}1"
udevadm settle
mkdir -p /mnt/spectra
systemctl daemon-reload
systemctl start mnt-spectra.mount 2>/dev/null || mount "/dev/${DEV}1" /mnt/spectra
chown -R "$RUN_USER:$RUN_USER" /mnt/spectra
echo
echo "Chiavetta pronta e montata su /mnt/spectra."
systemctl start spectra.service 2>/dev/null && echo "Spectra riavviato: registro, audio e backup ora vanno sulla chiavetta." || true
