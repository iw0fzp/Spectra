"""Radiosonde meteo con radiosonde_auto_rx (github.com/projecthorus/radiosonde_auto_rx).

Spectra libera la chiavetta e avvia auto_rx, che cerca da solo le sonde in tutta la banda 400-406 MHz
(Vaisala RS41/RS92, Graw DFM, Meteomodem M10/M20, iMet, LMS6, Meisei e altre), le decodifica e manda
ogni pacchetto a Spectra via UDP (messaggi PAYLOAD_SUMMARY, solo sul Raspberry: 127.0.0.1).
Spectra tiene l'elenco delle sonde ricevute, con l'ultima posizione e la quota massima.

auto_rx ha anche una propria pagina con la mappa (porta 5000), raggiungibile dal link nella scheda.
L'invio a SondeHub resta spento, salvo scelta esplicita.
"""
import json
import logging
import math
import os
import signal
import socket
import subprocess
import threading
import time

log = logging.getLogger("rtlrx.sonde")

AUTORX_DIR = os.environ.get("SPECTRA_AUTORX", "/opt/radiosonde_auto_rx/auto_rx")
AUTORX_PY = os.environ.get("SPECTRA_AUTORX_PY", "/opt/radiosonde_auto_rx/venv/bin/python")
UDP_PORT = 55673
WEB_PORT = 5000

# valori che Spectra imposta nel file di configurazione di auto_rx; tutto il resto viene dall'esempio
# station.cfg.example della versione installata, così il file resta sempre compatibile
OVERRIDES = {
    "sdr": {"sdr_type": "RTLSDR", "sdr_quantity": "1"},
    "search_params": {"rx_timeout": "180"},
    "location": {"gpsd_enabled": "False"},
    "aprs": {"aprs_enabled": "False", "station_beacon_enabled": "False"},
    "oziplotter": {"payload_summary_enabled": "True", "payload_summary_host": "127.0.0.1"},
    "email": {"email_enabled": "False"},
    "apprise": {"apprise_enabled": "False"},
    "mqtt": {"mqtt_enabled": "False"},
    "rotator": {"rotator_enabled": "False"},
    "logging": {"per_sonde_log": "False", "save_system_log": "False", "enable_debug_logging": "False"},
    "web": {"web_host": "0.0.0.0", "web_control": "False"},
}


def distance_km(lat1, lon1, lat2, lon2):
    r = 6371.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(min(1.0, a)))


class SondeRunner:
    def __init__(self, config, events, data_dir):
        self.cfg = config
        self.ev = events
        self.dir = os.path.join(data_dir, "radiosonde")
        os.makedirs(self.dir, exist_ok=True)
        self.proc = None
        self.started_at = 0.0
        self.sondes = {}            # numero di serie -> dati
        self.lock = threading.Lock()
        self.last_lines = []
        self._restart_at = 0.0
        self._load()
        threading.Thread(target=self._udp_loop, daemon=True, name="sonde-udp").start()

    # --- archivio delle sonde ricevute (ultime 48 ore) -------------------------
    def _path(self):
        return os.path.join(self.dir, "sonde.json")

    def _load(self):
        try:
            with open(self._path(), encoding="utf-8") as f:
                data = json.load(f)
            cut = time.time() - 48 * 3600
            self.sondes = {k: v for k, v in data.items() if v.get("last", 0) >= cut}
        except (OSError, ValueError):
            self.sondes = {}

    def _save(self):
        try:
            tmp = self._path() + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self.sondes, f)
            os.replace(tmp, self._path())
        except OSError as e:
            log.warning("radiosonde: archivio non salvato: %s", e)

    def clear(self):
        with self.lock:
            self.sondes = {}
            self._save()

    # --- auto_rx ---------------------------------------------------------------
    def available(self):
        return os.path.exists(os.path.join(AUTORX_DIR, "auto_rx.py")) and os.path.exists(AUTORX_PY) \
            and os.path.exists(os.path.join(AUTORX_DIR, "rs41mod"))

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def _write_cfg(self):
        import configparser
        sc = self.cfg.section("sonde")
        d = self.cfg.section("device")
        g = d.get("gain", "auto")
        cp = configparser.RawConfigParser()
        cp.optionxform = str                      # chiavi come nell'originale
        cp.read(os.path.join(AUTORX_DIR, "station.cfg.example"), encoding="utf-8")
        values = {k: dict(v) for k, v in OVERRIDES.items()}
        values.setdefault("sdr_1", {}).update(device_idx=str(int(d.get("index", 0) or 0)),
                                             ppm=str(int(d.get("ppm", 0) or 0)),
                                             gain="-1" if str(g).lower() == "auto" else str(float(g)), bias="False")
        values["search_params"].update(min_freq=str(float(sc.get("min_mhz", 400.05))),
                                       max_freq=str(float(sc.get("max_mhz", 406.0))))
        values["location"].update(station_lat=str(float(sc.get("lat", 0) or 0)),
                                  station_lon=str(float(sc.get("lon", 0) or 0)),
                                  station_alt=str(float(sc.get("alt", 0) or 0)))
        values.setdefault("habitat", {}).update(
            uploader_callsign=(sc.get("callsign") or "").strip() or "SPECTRA",
            upload_listener_position="True" if sc.get("share_position") else "False")
        values.setdefault("sondehub", {})["sondehub_enabled"] = "True" if sc.get("sondehub") else "False"
        values["oziplotter"]["payload_summary_port"] = str(UDP_PORT)
        values["web"]["web_port"] = str(WEB_PORT)
        # con la password "none" auto_rx lascerebbe a chiunque i comandi dalla sua pagina: una password a caso
        # li disattiva, e la mappa resta solo da guardare
        import secrets
        values["web"]["web_password"] = secrets.token_hex(12)
        for sec, kv in values.items():
            if not cp.has_section(sec):
                cp.add_section(sec)
            for k, v in kv.items():
                cp.set(sec, k, v)
        path = os.path.join(self.dir, "station.cfg")
        with open(path, "w", encoding="utf-8") as f:
            f.write("# scritto da Spectra a ogni avvio della ricerca: le modifiche si fanno dalla pagina di Spectra\n")
            cp.write(f)
        os.makedirs(os.path.join(self.dir, "log"), exist_ok=True)
        return path

    def start(self):
        if self.running():
            return True
        if not self.available():
            self.ev.emit({"t": "error", "msg": "radiosonde_auto_rx non è installato: completa da SSH con "
                          "bash ~/install-spectra.sh (installa il decoder delle radiosonde)."})
            return False
        cfgp = self._write_cfg()
        args = [AUTORX_PY, "auto_rx.py", "-c", cfgp, "-l", os.path.join(self.dir, "log")]
        try:
            # nuovo gruppo di processi: auto_rx avvia rtl_power e rtl_fm, che vanno fermati con lui
            self.proc = subprocess.Popen(args, cwd=AUTORX_DIR, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                         stderr=subprocess.STDOUT, text=True, bufsize=1, start_new_session=True)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Radiosonde: avvio non riuscito ({e})"})
            self.proc = None
            return False
        self.started_at = time.time()
        threading.Thread(target=self._read, args=(self.proc,), daemon=True, name="sonde-out").start()
        log.info("radiosonde: auto_rx avviato (%s-%s MHz)", self.cfg.section("sonde").get("min_mhz"),
                 self.cfg.section("sonde").get("max_mhz"))
        return True

    def stop(self):
        p = self.proc
        self.proc = None
        if p is None:
            return
        try:
            os.killpg(p.pid, signal.SIGINT)         # auto_rx si chiude in modo ordinato con Ctrl+C
            p.wait(timeout=8)
        except (OSError, subprocess.TimeoutExpired):
            try:
                os.killpg(p.pid, signal.SIGKILL)
                p.wait(timeout=3)
            except (OSError, subprocess.TimeoutExpired):
                pass
        with self.lock:
            self._save()

    def watchdog(self):
        """Se auto_rx si ferma da solo, riparte dopo 10 s."""
        if self.proc is not None and self.proc.poll() is not None:
            code = self.proc.returncode
            self.proc = None
            self.ev.emit({"t": "error", "msg": f"Radiosonde: auto_rx si è fermato (codice {code}), riparto tra 10 s"})
            self._restart_at = time.time() + 10
        if self.proc is None and self._restart_at and time.time() >= self._restart_at:
            self._restart_at = 0.0
            self.start()

    def _read(self, proc):
        for line in proc.stdout:
            line = line.rstrip()
            if not line:
                continue
            self.last_lines = (self.last_lines + [line])[-40:]
            if "ERROR" in line or "Scanning" in line or "Detected" in line or "Decoder" in line:
                self.ev.emit({"t": "sonde_log", "line": line[-200:]})

    # --- telemetria da auto_rx ---------------------------------------------------
    def _udp_loop(self):
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            sock.bind(("127.0.0.1", UDP_PORT))
        except OSError as e:
            log.warning("radiosonde: porta UDP %s non disponibile: %s", UDP_PORT, e)
            return
        while True:
            try:
                data, _ = sock.recvfrom(65536)
                self.handle(json.loads(data.decode("utf-8", "replace")))
            except (ValueError, OSError):
                continue
            except Exception:  # noqa: BLE001
                log.exception("radiosonde: pacchetto scartato")

    def handle(self, m):
        if m.get("type") != "PAYLOAD_SUMMARY" or not m.get("callsign"):
            return
        now = time.time()
        sid = str(m["callsign"])[:24]

        def num(k):
            v = m.get(k)
            if not isinstance(v, (int, float)) or isinstance(v, bool):
                return None
            if k in ("speed", "heading") and v < 0:      # -1 = non disponibile
                return None
            return round(float(v), 5 if k in ("latitude", "longitude") else 1)
        lat, lon, alt = num("latitude"), num("longitude"), num("altitude")
        freq = m.get("freq")
        try:
            freq = round(float(str(freq).split()[0]), 3)
        except (TypeError, ValueError):
            freq = None
        s = self.cfg.section("sonde")
        with self.lock:
            o = self.sondes.get(sid)
            new = o is None
            if new:
                o = self.sondes[sid] = {"id": sid, "first": now, "max_alt": alt or 0, "track": []}
            o.update(last=now, model=str(m.get("model") or o.get("model") or "")[:16], freq=freq or o.get("freq"),
                     lat=lat, lon=lon, alt=alt, vel_v=num("vel_v"), speed=num("speed"),
                     temp=num("temp"), humidity=num("humidity"), pressure=num("pressure"),
                     sats=m.get("sats"), batt=num("batt"), snr=num("snr"), frame=m.get("frame"),
                     time=str(m.get("time") or "")[:8])
            if alt is not None and alt > (o.get("max_alt") or 0):
                o["max_alt"] = alt
            if lat is not None and lon is not None:
                tr = o["track"]
                if not tr or now - tr[-1][3] >= 30:          # un punto ogni 30 s
                    tr.append([lat, lon, alt, round(now)])
                    del tr[:-400]
                hl, ho = float(s.get("lat", 0) or 0), float(s.get("lon", 0) or 0)
                o["dist_km"] = round(distance_km(hl, ho, lat, lon), 1) if (hl or ho) else None
            if new or now - getattr(self, "_saved_at", 0) > 60:
                self._save()
                self._saved_at = now
            snap = self._public(o)
        if new:
            self.ev.emit({"t": "info", "msg": f"Radiosonda {snap['model']} {sid} su {snap.get('freq') or '?'} MHz"})
        self.ev.emit({"t": "sonde", "sonde": snap})

    @staticmethod
    def _public(o):
        return {k: v for k, v in o.items() if k != "track"}

    def snapshot(self):
        with self.lock:
            lst = sorted((self._public(o) for o in self.sondes.values()), key=lambda x: -x.get("last", 0))
        return {"running": self.running(), "available": self.available(), "since": self.started_at,
                "sondes": lst, "web_port": WEB_PORT, "log": self.last_lines[-8:]}

    def track(self, sid):
        with self.lock:
            o = self.sondes.get(sid)
            return list(o["track"]) if o else []
