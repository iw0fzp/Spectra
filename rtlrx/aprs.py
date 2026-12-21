"""APRS a 1200 baud: l'audio FM (discriminatore a 48 kHz) va a Dire Wolf, che decodifica
l'AFSK; qui si leggono i pacchetti che stampa, si interpretano (posizioni, Mic-E, oggetti,
messaggi, stato, meteo) e si tiene l'elenco delle stazioni sentite. Solo ricezione:
Dire Wolf non ha uscita audio, quindi non può trasmettere."""
import json
import logging
import math
import os
import queue
import re
import shutil
import subprocess
import threading
import time

log = logging.getLogger("rtlrx.aprs")

KEEP_S = 48 * 3600
MAX_PACKETS = 500

DW_CONF = """# creato da Spectra: solo ricezione, nessuna porta di rete
ACHANNELS 1
ADEVICE null null
CHANNEL 0
MYCALL N0CALL
MODEM 1200
AGWPORT 0
KISSPORT 0
"""

PKT_RX = re.compile(r"^\[\d+[^\]]*\]\s+([A-Z0-9-]{1,9})>([^:]+):(.*)$", re.I)
LEVEL_RX = re.compile(r"audio level = (\d+)")
HEX_RX = re.compile(r"<0x([0-9a-fA-F]{2})>")

TYPES = {"!": "posizione", "=": "posizione", "/": "posizione", "@": "posizione",
         "`": "Mic-E", "'": "Mic-E", "\x1c": "Mic-E", "\x1d": "Mic-E",
         ";": "oggetto", ")": "item", ":": "messaggio", ">": "stato", "_": "meteo",
         "T": "telemetria", "<": "capacità", "?": "richiesta", "$": "GPS grezzo", "}": "terze parti"}


def _b91(s):
    v = 0
    for ch in s:
        v = v * 91 + (ord(ch) - 33)
    return v


def _uncompressed(s):
    """'4153.40N/01229.50E>' -> (lat, lon, simbolo, resto) oppure None."""
    m = re.match(r"(\d{2})([\d ]{2}\.[\d ]{2})([NS])(.)(\d{3})([\d ]{2}\.[\d ]{2})([EW])(.)", s)
    if not m:
        return None
    try:
        lat = int(m.group(1)) + float(m.group(2).replace(" ", "0")) / 60
        lon = int(m.group(5)) + float(m.group(6).replace(" ", "0")) / 60
    except ValueError:
        return None
    if m.group(3) == "S":
        lat = -lat
    if m.group(7) == "W":
        lon = -lon
    return lat, lon, m.group(4) + m.group(8), s[m.end():]


def _compressed(s):
    if len(s) < 13 or not (s[0] in "/\\" or "A" <= s[0] <= "Z" or "a" <= s[0] <= "j"):
        return None
    if any(not 33 <= ord(c) <= 124 for c in s[1:9]):
        return None
    lat = 90 - _b91(s[1:5]) / 380926.0
    lon = -180 + _b91(s[5:9]) / 190463.0
    return lat, lon, s[0] + s[9], s[13:]


def _position(s):
    return _uncompressed(s) or _compressed(s)


def _mic_e(dest, info):
    """Mic-E: latitudine nel campo destinatario, longitudine nei primi byte dell'info."""
    d = dest.split("-")[0]
    if len(d) < 6 or len(info) < 9:
        return None
    digs, north, off, west = [], False, 0, False
    for i, ch in enumerate(d[:6]):
        if "0" <= ch <= "9":
            n = ord(ch) - 48
        elif "A" <= ch <= "J":
            n = ord(ch) - 65
        elif "P" <= ch <= "Y":
            n = ord(ch) - 80
        elif ch in "KLZ":
            n = 0
        else:
            return None
        digs.append(n)
        cust = "P" <= ch <= "Z"
        if i == 3:
            north = cust
        elif i == 4:
            off = 100 if cust else 0
        elif i == 5:
            west = cust
    lat = digs[0] * 10 + digs[1] + (digs[2] * 10 + digs[3] + (digs[4] * 10 + digs[5]) / 100) / 60
    if not north:
        lat = -lat
    b = [ord(c) - 28 for c in info[1:4]]
    deg = b[0] + off
    if 180 <= deg <= 189:
        deg -= 80
    elif 190 <= deg <= 199:
        deg -= 190
    mins = b[1] - 60 if b[1] >= 60 else b[1]
    lon = deg + (mins + b[2] / 100) / 60
    if west:
        lon = -lon
    sp = (ord(info[4]) - 28) * 10 + (ord(info[5]) - 28) // 10
    if sp >= 800:
        sp -= 800
    sym = info[8] + info[7] if len(info) > 8 else ""
    comment = info[9:]
    # il commento Mic-E può iniziare con l'altitudine ("xxx}") o con i caratteri del modello
    m = re.match(r"(.{3})\}", comment)
    alt = None
    if m and all(33 <= ord(c) <= 123 for c in m.group(1)):
        alt = _b91(m.group(1)) - 10000
        comment = comment[4:]
    comment = comment.lstrip(">]`'")
    if comment[-2:] in ("_\"", "_%", "_)", "_(", "_#", "_$", "_ ") or comment.endswith("="):
        comment = comment[:-2] if not comment.endswith("=") else comment[:-1]
    return {"lat": lat, "lon": lon, "sym": sym, "comment": comment.strip(),
            "speed_kmh": round(sp * 1.852) if sp else None, "alt_m": alt}


def parse(src, rest, info):
    """Interpreta un pacchetto APRS. rest = 'DEST,DIGI1,DIGI2*'."""
    parts = rest.split(",")
    dest, path = parts[0], parts[1:]
    p = {"src": src, "dest": dest, "path": ",".join(path), "info": info, "t": time.time()}
    if not info:
        p["type"] = "vuoto"
        return p
    dt = info[0]
    p["type"] = TYPES.get(dt, "altro")
    body = info[1:]
    pos = None
    try:
        if dt in "!=":
            pos = _position(body)
        elif dt in "/@":
            pos = _position(body[7:])
        elif dt in "`'\x1c\x1d":
            m = _mic_e(dest, info)
            if m:
                p.update(m)
        elif dt == ";" and len(body) >= 17:
            p["object"] = body[:9].strip()
            p["killed"] = body[9] == "_"
            pos = _position(body[17:])
        elif dt == ")":
            m = re.match(r"([^!_]{3,9})([!_])(.*)", body)
            if m:
                p["object"] = m.group(1).strip()
                pos = _position(m.group(3))
        elif dt == ":" and len(body) >= 10 and body[9] == ":":
            p["msg_to"] = body[:9].strip()
            text = body[10:]
            m = re.search(r"\{(\w{1,5})\}?$", text)
            if m:
                p["msg_id"] = m.group(1)
                text = text[:m.start()]
            p["text"] = text
            if p["msg_to"].startswith(("BLN", "NWS")):
                p["type"] = "bollettino"
            elif re.match(r"(ack|rej)\w+$", text):
                p["type"] = "conferma"
        elif dt == ">":
            p["comment"] = body
        elif dt == "_":
            p["comment"] = body
        elif dt == "}":
            m = re.match(r"([A-Za-z0-9-]{1,9})>([^:]+):(.*)$", body, re.S)
            if m:
                inner = parse(m.group(1).upper(), m.group(2), m.group(3))
                inner["via_3rd"] = src
                return inner
        else:
            p["comment"] = body
    except (IndexError, ValueError):
        pass
    if pos:
        lat, lon, sym, more = pos
        p.update(lat=lat, lon=lon, sym=sym)
        if sym and sym[1] == "_":
            p["type"] = "meteo"
        m = re.search(r"/A=(-?\d{6})", more)
        if m:
            p["alt_m"] = round(int(m.group(1)) * 0.3048)
            more = more[:m.start()] + more[m.end():]
        cs = re.match(r"(\d{3})/(\d{3})", more)
        if cs and p["type"] != "meteo":
            sp = int(cs.group(2))
            p["speed_kmh"] = round(sp * 1.852) if sp else None
            more = more[7:]
        p["comment"] = more.strip()
    if "lat" in p and not (-90 <= p["lat"] <= 90 and -180 <= p["lon"] <= 180):
        p.pop("lat", None)
        p.pop("lon", None)
    if "lat" in p:
        p["lat"] = round(p["lat"], 5)
        p["lon"] = round(p["lon"], 5)
    return p


def dist_km(lat1, lon1, lat2, lon2):
    r = math.radians
    a = math.sin(r(lat2 - lat1) / 2) ** 2 + math.cos(r(lat1)) * math.cos(r(lat2)) * math.sin(r(lon2 - lon1) / 2) ** 2
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(a)))


class AprsDecoder:
    def __init__(self, config, events, data_dir):
        self.cfg = config
        self.ev = events
        self.dir = data_dir
        self.proc = None
        self.q = None
        self.level = None
        self.lock = threading.Lock()
        self.stations = {}
        self.packets = []
        self.count = 0
        self.freq = None
        self.file = os.path.join(data_dir, "aprs.json")
        self._load()

    # --- archivio -----------------------------------------------------------
    def _load(self):
        try:
            with open(self.file, encoding="utf-8") as f:
                d = json.load(f)
            lim = time.time() - KEEP_S
            self.stations = {k: v for k, v in d.get("stations", {}).items() if v.get("t", 0) > lim}
            self.packets = [p for p in d.get("packets", []) if p.get("t", 0) > lim][-MAX_PACKETS:]
        except (OSError, ValueError):
            pass
        self._dirty = False
        self._saved = time.time()

    def _save(self, force=False):
        if not self._dirty or (not force and time.time() - self._saved < 60):
            return
        try:
            tmp = self.file + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump({"stations": self.stations, "packets": self.packets}, f, ensure_ascii=False)
            os.replace(tmp, self.file)
            self._dirty = False
            self._saved = time.time()
        except OSError as e:
            log.warning("salvataggio APRS non riuscito: %s", e)

    # --- Dire Wolf ------------------------------------------------------------
    @staticmethod
    def available():
        return shutil.which("direwolf") is not None

    @property
    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def start(self, freq=None):
        self.freq = freq
        if self.running:
            return True
        if not self.available():
            self.ev.emit({"t": "error", "msg": "Dire Wolf non è installato: per l'APRS completa l'installazione da SSH."})
            return False
        conf = os.path.join(self.dir, "direwolf.conf")
        try:
            with open(conf, "w") as f:
                f.write(DW_CONF)
            self.proc = subprocess.Popen(
                ["direwolf", "-c", conf, "-r", "48000", "-t", "0", "-q", "d", "-"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                cwd=self.dir, start_new_session=True)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Dire Wolf non si avvia: {e}"})
            self.proc = None
            return False
        self.q = queue.Queue(maxsize=50)
        proc, q = self.proc, self.q
        threading.Thread(target=self._writer, args=(proc, q), daemon=True, name="aprs-in").start()
        threading.Thread(target=self._reader, args=(proc,), daemon=True, name="aprs-out").start()
        self.ev.emit({"t": "aprs_state", "running": True})
        return True

    def stop(self):
        proc, self.proc = self.proc, None
        if self.q is not None:
            try:
                self.q.put_nowait(None)
            except queue.Full:
                pass
            self.q = None
        if proc is not None:
            try:
                proc.terminate()
                proc.wait(timeout=2)
            except (OSError, subprocess.TimeoutExpired):
                try:
                    proc.kill()
                except OSError:
                    pass
            self.ev.emit({"t": "aprs_state", "running": False})
        with self.lock:
            self._save(force=True)

    def feed(self, pcm):
        q = self.q
        if q is None:
            return
        try:
            q.put_nowait(pcm)
        except queue.Full:
            pass        # Dire Wolf in ritardo: meglio perdere un blocco che bloccare la radio

    @staticmethod
    def _writer(proc, q):
        while True:
            b = q.get()
            if b is None or proc.poll() is not None:
                break
            try:
                proc.stdin.write(b)
                proc.stdin.flush()
            except (OSError, ValueError):
                break
        try:
            proc.stdin.close()
        except OSError:
            pass

    def _reader(self, proc):
        for raw in proc.stdout:
            line = raw.decode("latin-1", "replace").rstrip("\r\n")
            m = LEVEL_RX.search(line)
            if m:
                self.level = int(m.group(1))
                continue
            m = PKT_RX.match(line)
            if not m:
                continue
            info = HEX_RX.sub(lambda h: chr(int(h.group(1), 16)), m.group(3)).rstrip("\r\n")
            try:
                self.handle(parse(m.group(1).upper(), m.group(2), info))
            except Exception:  # noqa: BLE001
                log.exception("pacchetto APRS non interpretato: %s", line)

    # --- pacchetti -------------------------------------------------------------
    def handle(self, p):
        p["freq"] = self.freq
        p["level"] = self.level
        home = self.cfg.section("sonde")
        if "lat" in p and (home.get("lat") or home.get("lon")):
            p["dist_km"] = round(dist_km(float(home["lat"]), float(home["lon"]), p["lat"], p["lon"]), 1)
        key = p.get("object") or p["src"]
        with self.lock:
            self.count += 1
            st = self.stations.get(key, {"n": 0, "first": p["t"]})
            st["n"] = st.get("n", 0) + 1
            st.update({k: v for k, v in p.items() if v not in (None, "") and k != "info"})
            st["key"] = key
            st["last_info"] = p["info"]
            if p.get("object"):
                st["by"] = p["src"]
            self.stations[key] = st
            self.packets.append(p)
            del self.packets[:-MAX_PACKETS]
            self._dirty = True
            self._save()
        self.ev.emit({"t": "aprs", "pkt": p, "station": st})

    def snapshot(self):
        lim = time.time() - KEEP_S
        with self.lock:
            st = sorted((s for s in self.stations.values() if s.get("t", 0) > lim), key=lambda s: -s["t"])
            return {"stations": st, "packets": self.packets[-200:], "running": self.running,
                    "available": self.available(), "count": self.count}

    def clear(self):
        with self.lock:
            self.stations, self.packets, self.count = {}, [], 0
            self._dirty = True
            self._save(force=True)
