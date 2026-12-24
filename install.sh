#!/bin/bash
# Installazione su Raspberry Pi 4 (Raspberry Pi OS Bookworm/Bullseye, 64 bit consigliato).
# Uso:  sudo ./install.sh              installa tutto (dsd-fme e acarsdec compresi)
#       sudo ./install.sh --no-dsd     salta dsd-fme (niente modi digitali vocali)
#       sudo ./install.sh --no-acars   salta acarsdec (niente ACARS)
#       sudo ./install.sh --no-dab     salta welle-cli (niente DAB/DAB+)
#       sudo ./install.sh --no-sonde   salta radiosonde_auto_rx (niente radiosonde meteo)
#       sudo ./install.sh --no-digiham salta digiham (secondo decoder DMR, quello di OpenWebRX)
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then echo "Eseguire con sudo"; exit 1; fi
APPDIR="$(cd "$(dirname "$0")" && pwd)"
RUN_USER="${SUDO_USER:-spectra}"
PORT="${PORT:-8080}"
BUILD_DSD=1
# con poca RAM (Pi 4 da 1 GB) si compila con meno processi in parallelo
MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
if [ "$MEM_MB" -lt 2000 ]; then JOBS=2; else JOBS=$(nproc); fi
BUILD_ACARS=1
BUILD_DAB=1
BUILD_SONDE=1
BUILD_DIGIHAM=1
for a in "$@"; do
  [ "$a" = "--no-digiham" ] && BUILD_DIGIHAM=0
  [ "$a" = "--no-sonde" ] && BUILD_SONDE=0
  [ "$a" = "--no-dab" ] && BUILD_DAB=0
  [ "$a" = "--no-dsd" ] && BUILD_DSD=0
  [ "$a" = "--no-acars" ] && BUILD_ACARS=0
done

echo "==> Pacchetti di sistema"
apt-get update
apt-get install -y python3-venv python3-pip python3-numpy rtl-sdr librtlsdr-dev git avahi-daemon lame
apt-get install -y direwolf || echo "ATTENZIONE: direwolf non installato, niente APRS"
# Airspy Mini: libreria ufficiale (Spectra la usa direttamente) e programmi di prova (airspy_info)
apt-get install -y libairspy0 airspy || echo "ATTENZIONE: libairspy non installata, l'Airspy Mini non funzionerà"
# permessi USB dell'Airspy per il gruppo plugdev (l'utente di Spectra ne fa parte)
cat > /etc/udev/rules.d/52-spectra-airspy.rules <<EOF
ATTR{idVendor}=="1d50", ATTR{idProduct}=="60a1", MODE="660", GROUP="plugdev"
EOF
if [ $BUILD_DSD -eq 1 ]; then
  apt-get install -y cmake make build-essential wget libpulse-dev libsndfile1-dev \
    libfftw3-dev liblapack-dev libusb-1.0-0-dev libncurses-dev libcodec2-dev || \
  apt-get install -y cmake make build-essential wget libpulse-dev libsndfile1-dev \
    libfftw3-dev liblapack-dev libusb-1.0-0-dev libncurses5-dev libcodec2-dev
fi

echo "==> Esclusione del driver DVB-T (altrimenti occupa la chiavetta)"
cat > /etc/modprobe.d/blacklist-rtlsdr.conf <<EOF
blacklist dvb_usb_rtl28xxu
blacklist rtl2832
blacklist rtl2830
EOF
modprobe -r dvb_usb_rtl28xxu 2>/dev/null || true

if [ $BUILD_DSD -eq 1 ] && ! command -v dsd-fme >/dev/null; then
  echo "==> Compilazione di mbelib e dsd-fme (alcuni minuti)"
  SRC=/opt/src; mkdir -p $SRC; cd $SRC
  [ -d mbelib ] || git clone https://github.com/lwvmobile/mbelib
  cd mbelib && git checkout ambe_tones && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig
  cd $SRC
  [ -d dsd-fme ] || git clone https://github.com/lwvmobile/dsd-fme
  cd dsd-fme && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig
fi

if [ $BUILD_DIGIHAM -eq 1 ] && ! command -v dmr_decoder >/dev/null; then
  echo "==> Compilazione di digiham, csdr e codecserver (decoder DMR di OpenWebRX, 20-30 minuti)"
  # se qualcosa va storto si avvisa e si prosegue: resta dsd-fme
  (
    set -e
    apt-get install -y cmake make build-essential pkg-config git libfftw3-dev libsamplerate0-dev \
      protobuf-compiler libprotobuf-dev libudev-dev libicu-dev
    SRC=/opt/src; mkdir -p $SRC; cd $SRC
    if [ ! -f /usr/local/include/mbelib.h ]; then
      [ -d mbelib ] || git clone https://github.com/lwvmobile/mbelib
      (cd mbelib && git checkout ambe_tones && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig) || exit 1
    fi
    for r in csdr codecserver digiham; do
      [ -d $r ] || git clone --depth 1 https://github.com/jketterl/$r || exit 1
      if [ $r = digiham ]; then
        # le intestazioni ICU 76 di Trixie richiedono il C++17 (digiham chiede il C++11)
        sed -i 's/set(CMAKE_CXX_STANDARD 1[14])/set(CMAKE_CXX_STANDARD 17)/' digiham/CMakeLists.txt
        rm -rf digiham/build
      fi
      (cd $r && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig) || exit 1
    done
    # modulo software per la voce AMBE (usa mbelib, la stessa libreria di dsd-fme)
    [ -d codecserver-softmbe ] || git clone --depth 1 https://github.com/knatterfunker/codecserver-softmbe
    (cd codecserver-softmbe && mkdir -p build && cd build && \
      cmake -DCMAKE_CXX_FLAGS=-I/usr/local/include/codecserver -DCMAKE_INSTALL_LIBDIR=lib .. && make -j"$JOBS") || exit 1
    MODDIR=$(dirname "$(find /usr/local/lib /usr/lib -name libambe3k.so 2>/dev/null | head -n1)")
    { [ -n "$MODDIR" ] && [ "$MODDIR" != "." ]; } || MODDIR=/usr/local/lib/codecserver
    mkdir -p "$MODDIR"
    install -m644 "$(find $SRC/codecserver-softmbe/build -name libsoftmbe.so | head -n1)" "$MODDIR/"
    ldconfig
  ) || echo "ATTENZIONE: digiham non installato (vedi i messaggi sopra); per il DMR resta dsd-fme."
fi
if command -v codecserver >/dev/null && command -v dmr_decoder >/dev/null; then
  mkdir -p /usr/local/etc/codecserver
  cat > /usr/local/etc/codecserver/codecserver.conf <<CSCONF
# configurazione scritta da Spectra: voce AMBE in software per digiham
[server:unixdomainsockets]
socket=/tmp/codecserver.sock

[device:softmbe]
driver=softmbe
CSCONF
  cat > /etc/systemd/system/spectra-codecserver.service <<CSUNIT
[Unit]
Description=codecserver per digiham (voce DMR in Spectra)
After=local-fs.target

[Service]
User=$RUN_USER
ExecStartPre=/bin/rm -f /tmp/codecserver.sock
ExecStart=$(command -v codecserver) -c /usr/local/etc/codecserver/codecserver.conf
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
CSUNIT
  systemctl daemon-reload
  systemctl enable spectra-codecserver.service
  systemctl restart spectra-codecserver.service || true
fi

if [ $BUILD_ACARS -eq 1 ] && ! command -v acarsdec >/dev/null; then
  echo "==> Compilazione di acarsdec (decoder ACARS)"
  apt-get install -y cmake make build-essential pkg-config libcjson-dev libsndfile1-dev
  apt-get install -y libacars-dev 2>/dev/null || echo "libacars non disponibile: acarsdec funzionerà senza decodifica ARINC-622"
  SRC=/opt/src; mkdir -p $SRC; cd $SRC
  [ -d acarsdec ] || git clone https://github.com/f00b4r0/acarsdec
  cd acarsdec && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig
fi

if ! command -v readsb >/dev/null; then
  echo "==> Compilazione di readsb (ADS-B 1090 MHz, pochi minuti)"
  (
    apt-get install -y build-essential git pkg-config librtlsdr-dev libusb-1.0-0-dev libncurses-dev zlib1g-dev libzstd-dev
    SRC=/opt/src; mkdir -p $SRC; cd $SRC
    [ -d readsb ] || git clone --depth 1 https://github.com/wiedehopf/readsb
    cd readsb && make -j"$JOBS" RTLSDR=yes && install -m755 readsb /usr/local/bin/readsb
  ) || echo "ATTENZIONE: readsb non compilato, ADS-B non disponibile."
fi

if [ $BUILD_DAB -eq 1 ] && ! command -v welle-cli >/dev/null; then
  echo "==> Compilazione di welle-cli (DAB/DAB+, senza interfaccia grafica: diversi minuti)"
  apt-get install -y cmake make build-essential pkg-config libfftw3-dev libfaad-dev libmpg123-dev \
    libmp3lame-dev librtlsdr-dev libusb-1.0-0-dev libairspy-dev libasound2-dev xxd
  SRC=/opt/src; mkdir -p $SRC; cd $SRC
  [ -d welle.io ] || git clone https://github.com/AlbrechtL/welle.io
  # cartella di compilazione sempre pulita: una configurazione fallita in precedenza resterebbe in cache
  cd welle.io && rm -rf build && mkdir build && cd build
  cmake .. -DRTLSDR=1 -DBUILD_WELLE_IO=OFF -DBUILD_WELLE_CLI=ON && make -j"$JOBS" && make install && ldconfig
fi

AUTORX=/opt/radiosonde_auto_rx
if [ $BUILD_SONDE -eq 1 ] && [ ! -x "$AUTORX/auto_rx/rs41mod" ]; then
  echo "==> radiosonde_auto_rx (radiosonde meteo 400-406 MHz)"
  # se qualcosa va storto si avvisa e si prosegue: il resto di Spectra non ne dipende
  (
    set -e
    apt-get install -y build-essential git python3-venv python3-numpy
    [ -d "$AUTORX/.git" ] || git clone --depth 1 https://github.com/projecthorus/radiosonde_auto_rx "$AUTORX"
    # i decoder in C (rs41mod, dfm09mod, m10m20mod...) richiedono solo gcc e la libreria matematica
    cd "$AUTORX/auto_rx" && ./build.sh
    python3 -m venv --system-site-packages "$AUTORX/venv"
    "$AUTORX/venv/bin/pip" install -r "$AUTORX/auto_rx/requirements.txt"
    chown -R "$RUN_USER:$RUN_USER" "$AUTORX"
  ) || echo "ATTENZIONE: radiosonde_auto_rx non installato (vedi i messaggi sopra); il resto di Spectra funziona."
fi

echo "==> Ambiente Python"
cd "$APPDIR"
sudo -u "$RUN_USER" python3 -m venv --system-site-packages venv
sudo -u "$RUN_USER" ./venv/bin/pip install -r requirements.txt
sudo -u "$RUN_USER" mkdir -p data
usermod -aG plugdev "$RUN_USER" || true

echo "==> Chiavetta dati (etichetta SPECTRA, montata su /mnt/spectra)"
mkdir -p /mnt/spectra
if ! grep -q "LABEL=SPECTRA" /etc/fstab; then
  echo "LABEL=SPECTRA /mnt/spectra ext4 noatime,nofail,commit=30,x-systemd.device-timeout=5s 0 2" >> /etc/fstab
fi
# montaggio anche quando la chiavetta viene inserita a sistema acceso
cat > /etc/udev/rules.d/99-spectra-usb.rules <<EOF
ACTION=="add", SUBSYSTEM=="block", ENV{ID_FS_LABEL}=="SPECTRA", ENV{SYSTEMD_WANTS}+="mnt-spectra.mount"
EOF
udevadm control --reload-rules || true
systemctl daemon-reload
if blkid -L SPECTRA >/dev/null 2>&1; then
  systemctl start mnt-spectra.mount || true
  if mountpoint -q /mnt/spectra && ! chown "$RUN_USER:$RUN_USER" /mnt/spectra 2>/dev/null; then
    echo "ATTENZIONE: la chiavetta dati non risponde (errore di lettura/scrittura). Spectra userà la scheda SD."
    echo "            Scollegala e ricollegala, oppure controlla l'alimentatore (vedi 'dmesg | tail')."
  fi
fi
chmod +x "$APPDIR/prepara-chiavetta.sh"

echo "==> Hotspot Wi-Fi automatico (rete Spectra quando il Wi-Fi di casa non c'è)"
install -m 755 "$APPDIR/system/spectra-net" /usr/local/sbin/spectra-net
install -m 755 "$APPDIR/system/spectra-wifi-auto" /usr/local/sbin/spectra-wifi-auto
echo "$RUN_USER ALL=(root) NOPASSWD: /usr/local/sbin/spectra-net" > /etc/sudoers.d/spectra
chmod 440 /etc/sudoers.d/spectra
visudo -cf /etc/sudoers.d/spectra >/dev/null || rm -f /etc/sudoers.d/spectra
HS_NOTE=""
if command -v nmcli >/dev/null && nmcli -t -f DEVICE device | grep -qx wlan0; then
  if ! nmcli -t -f NAME connection show | grep -qx spectra-hotspot; then
    HS_PW=""
    if [ -r /dev/tty ]; then
      read -r -t 120 -p "Password della rete Wi-Fi Spectra (almeno 8 caratteri; Invio per una casuale): " HS_PW < /dev/tty || true
      echo
    fi
    [ ${#HS_PW} -ge 8 ] || HS_PW="spectra-$(python3 -c 'import secrets; print(secrets.token_hex(4))')"
    nmcli connection add type wifi ifname wlan0 con-name spectra-hotspot autoconnect no ssid Spectra \
      802-11-wireless.mode ap 802-11-wireless.band bg 802-11-wireless.channel 6 \
      ipv4.method shared ipv4.addresses 10.42.0.1/24 ipv6.method disabled \
      wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$HS_PW" >/dev/null
    HS_NOTE="Rete Wi-Fi Spectra creata, password: $HS_PW"
  fi
  # apertura automatica sul telefono: ogni nome risolve verso il Raspberry (solo per chi è collegato all'hotspot)
  mkdir -p /etc/NetworkManager/dnsmasq-shared.d
  echo "address=/#/10.42.0.1" > /etc/NetworkManager/dnsmasq-shared.d/spectra.conf
  cat > /etc/systemd/system/spectra-wifi-auto.service <<EOF
[Unit]
Description=Spectra: hotspot Wi-Fi se manca la rete di casa
After=NetworkManager.service
Wants=NetworkManager.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/spectra-wifi-auto
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable spectra-wifi-auto.service
else
  HS_NOTE="Wi-Fi non trovato: hotspot non configurato."
fi

echo "==> Servizio systemd"
# rimuove il servizio della versione precedente, se presente
if [ -f /etc/systemd/system/rtlscanner.service ]; then
  systemctl disable --now rtlscanner.service 2>/dev/null || true
  rm -f /etc/systemd/system/rtlscanner.service
fi
cat > /etc/systemd/system/spectra.service <<EOF
[Unit]
Description=Spectra, ricevitore e scanner RTL-SDR
After=network-online.target mnt-spectra.mount
Wants=network-online.target

[Service]
User=$RUN_USER
Group=plugdev
WorkingDirectory=$APPDIR
ExecStart=$APPDIR/venv/bin/python -m rtlrx --host 0.0.0.0 --port $PORT --port80
AmbientCapabilities=CAP_NET_BIND_SERVICE
Restart=on-failure
RestartSec=5
Nice=-5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable spectra.service
systemctl restart spectra.service   # riavvio: "enable --now" non ricarica un servizio già attivo dopo un aggiornamento

IP=$(hostname -I | awk '{print $1}')
systemctl enable --now avahi-daemon >/dev/null 2>&1 || true
echo
echo "Spectra installato. Apri http://$(hostname).local:$PORT  (oppure http://$IP:$PORT)"
echo "Se la chiavetta era già collegata, scollegala e ricollegala (o riavvia) per applicare l'esclusione del driver DVB-T."
command -v dsd-fme >/dev/null && echo "dsd-fme: $(command -v dsd-fme)" || echo "dsd-fme non installato: disponibili solo FM, AM e rilevamento."
command -v dmr_decoder >/dev/null && echo "digiham: $(command -v dmr_decoder) (codecserver: $(systemctl is-active spectra-codecserver 2>/dev/null || true))" || echo "digiham non installato: per il DMR solo dsd-fme."
command -v acarsdec >/dev/null && echo "acarsdec: $(command -v acarsdec)" || echo "acarsdec non installato: ACARS non disponibile."
command -v readsb >/dev/null && echo "readsb: $(command -v readsb)" || echo "readsb non installato: ADS-B non disponibile."
command -v welle-cli >/dev/null && echo "welle-cli: $(command -v welle-cli)" || echo "welle-cli non installato: DAB non disponibile."
[ -x /opt/radiosonde_auto_rx/auto_rx/rs41mod ] && echo "radiosonde_auto_rx: /opt/radiosonde_auto_rx" || echo "radiosonde_auto_rx non installato: radiosonde non disponibili."
[ -n "$HS_NOTE" ] && echo "$HS_NOTE"
echo "In giro, senza il Wi-Fi di casa: collega il telefono alla rete Spectra e apri http://10.42.0.1"
if mountpoint -q /mnt/spectra; then
  echo "Chiavetta dati: montata su /mnt/spectra."
else
  echo "Chiavetta dati non trovata: inseriscila e lancia  sudo ./prepara-chiavetta.sh  (la formatta)."
fi
