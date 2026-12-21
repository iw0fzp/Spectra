"""Satelliti radioamatoriali: previsione dei passaggi, posizione in cielo e correzione Doppler.

- Elementi orbitali (TLE) del gruppo "amateur" di CelesTrak, aggiornati una volta al giorno.
- Frequenze di discesa dal database SatNOGS (trasmettitori attivi), con un piccolo elenco di riserva.
- Propagazione SGP4 (libreria sgp4), coordinate dalla posizione della stazione (la stessa delle radiosonde).
- Durante l'ascolto la frequenza viene corretta di continuo per l'effetto Doppler (fino a ±10 kHz in UHF).
- Ascolto automatico: all'inizio di un passaggio di un preferito Spectra si sintonizza da solo e, alla fine,
  torna a quello che faceva prima (scansione o fermo).
Solo ricezione."""
import json
import logging
import math
import os
import threading
import time
import urllib.request

import numpy as np

log = logging.getLogger("rtlrx.sats")

# fonte principale: l'elenco curato del progetto Ferrite (satelliti vivi, transponder FM e APRS con salita e
# discesa nelle bande radioamatoriali, toni CTCSS), costruito da CelesTrak e SatNOGS DB, licenza CC BY-SA 4.0
FERRITE_URL = "https://data.ferritefw.dev/satellites/sats.json"
FERRITE_CREDIT = ("Dati dei satelliti: progetto Ferrite (ferritefw.dev), da orbite CelesTrak e transponder "
                  "SatNOGS DB, licenza CC BY-SA 4.0")
TLE_URL = "https://celestrak.org/NORAD/elements/gp.php?GROUP=amateur&FORMAT=tle"
TX_URL = "https://db.satnogs.org/api/transmitters/?format=json"
REFRESH_S = 24 * 3600
C = 299_792_458.0

# riserva se SatNOGS non risponde: satelliti FM ascoltabili con la chiavetta
FALLBACK_TX = {
    25544: [{"f": 145_800_000, "mode": "FM", "desc": "ISS voce e SSTV"},
            {"f": 145_825_000, "mode": "APRS", "desc": "ISS APRS (digipeater)"},
            {"f": 437_800_000, "mode": "FM", "desc": "ISS ripetitore (discesa)"}],
    27607: [{"f": 436_795_000, "mode": "FM", "desc": "SO-50 ripetitore FM"}],
    43678: [{"f": 145_900_000, "mode": "FM", "desc": "PO-101 ripetitore FM"}],
}
DEFAULT_FAVS = [25544, 27607, 43678]

# modi SatNOGS -> modi di Spectra (gli altri si mostrano ma si ascoltano in FM)
MODE_MAP = {"FM": "FM", "AFSK": "APRS", "APRS": "APRS", "AM": "AM"}


def _now():
    return time.time()


def _jd(t):
    """Giorno giuliano (intero + frazione) da tempo Unix, vettoriale."""
    jd = np.asarray(t, dtype=np.float64) / 86400.0 + 2440587.5
    i = np.floor(jd)
    return i, jd - i


def _gmst(jd_i, jd_f):
    """Tempo siderale medio di Greenwich in radianti (IAU 1982)."""
    t = ((jd_i - 2451545.0) + jd_f) / 36525.0
    g = 67310.54841 + (876600.0 * 3600.0 + 8640184.812866) * t + 0.093104 * t * t - 6.2e-6 * t ** 3
    return np.mod(np.radians(g / 240.0), 2 * np.pi)


def _observer_ecef(lat, lon, alt_m):
    a, f = 6378.137, 1 / 298.257223563
    e2 = f * (2 - f)
    la, lo = math.radians(lat), math.radians(lon)
    n = a / math.sqrt(1 - e2 * math.sin(la) ** 2)
    h = alt_m / 1000.0
    return np.array([(n + h) * math.cos(la) * math.cos(lo), (n + h) * math.cos(la) * math.sin(lo),
                     (n * (1 - e2) + h) * math.sin(la)])


def look(sat, t, lat, lon, alt_m):
    """Azimut, elevazione (gradi), distanza (km) e velocità radiale (km/s, + = si allontana)."""
    t = np.atleast_1d(np.asarray(t, dtype=np.float64))
    ji, jf = _jd(t)
    err, r, v = sat.sgp4_array(ji, jf)
    r, v = np.asarray(r), np.asarray(v)
    th = _gmst(ji, jf)
    c, s = np.cos(th), np.sin(th)
    # TEME -> ECEF (rotazione attorno a z, il moto polare si trascura)
    x = c * r[:, 0] + s * r[:, 1]
    y = -s * r[:, 0] + c * r[:, 1]
    z = r[:, 2]
    w = 7.292115e-5
    vx = c * v[:, 0] + s * v[:, 1] + w * y
    vy = -s * v[:, 0] + c * v[:, 1] - w * x
    vz = v[:, 2]
    o = _observer_ecef(lat, lon, alt_m)
    dx, dy, dz = x - o[0], y - o[1], z - o[2]
    la, lo = math.radians(lat), math.radians(lon)
    sl, cl, so, co = math.sin(la), math.cos(la), math.sin(lo), math.cos(lo)
    e = -so * dx + co * dy
    n = -sl * co * dx - sl * so * dy + cl * dz
    u = cl * co * dx + cl * so * dy + sl * dz
    rng = np.sqrt(dx * dx + dy * dy + dz * dz)
    el = np.degrees(np.arcsin(np.clip(u / rng, -1, 1)))
    az = np.mod(np.degrees(np.arctan2(e, n)), 360)
    rr = (dx * vx + dy * vy + dz * vz) / rng
    bad = np.asarray(err) != 0
    el = np.where(bad, -90.0, el)
    return az, el, rng, rr


def ham_band(f):
    return 144_000_000 <= f <= 146_000_000 or 430_000_000 <= f <= 440_000_000


def tx_rank(x):
    """Ordine delle frequenze di un satellite: prima quelle ascoltabili nelle bande radioamatoriali
    (FM, poi APRS), poi le altre ascoltabili (per esempio l'AM in banda aerea), infine le digitali."""
    mode_pref = {"FM": 0, "APRS": 1, "AM": 2}.get(x.get("listen") or "", 9)
    return (not x.get("listen"), not ham_band(x["f"]), mode_pref, x["f"])


def compass(az):
    return ["N", "NE", "E", "SE", "S", "SO", "O", "NO"][int(((az + 22.5) % 360) // 45)]


class SatTracker:
    def __init__(self, config, events, data_dir, engine):
        self.cfg = config
        self.ev = events
        self.eng = engine
        self.dir = data_dir
        self.ferrite_file = os.path.join(data_dir, "sat_ferrite.json")
        self.source = None      # "ferrite" oppure "celestrak" (riserva)
        self.tle_file = os.path.join(data_dir, "sat_tle.txt")
        self.tx_file = os.path.join(data_dir, "sat_tx.json")
        self.lock = threading.Lock()
        self.sats = {}          # norad -> {"name", "l1", "l2", "rec"}
        self.tx = {}            # norad -> [ {f, mode, desc} ]
        self.tle_time = None
        self.tx_time = None
        self.error = None
        self.updating = False
        self.track = None       # {"norad", "f", "mode", "auto", "prev"}
        self._pass_cache = (0.0, None)
        try:
            import sgp4.api  # noqa: F401
            self.lib = True
        except ImportError:
            self.lib = False
        self._load()

    # --- dati ----------------------------------------------------------------------
    def _parse_tle(self, text):
        from sgp4.api import Satrec
        out = {}
        lines = [ln.rstrip() for ln in text.splitlines() if ln.strip()]
        i = 0
        while i + 2 < len(lines):
            name, l1, l2 = lines[i].strip(), lines[i + 1], lines[i + 2]
            if name.startswith("ISS (ZARYA)"):
                name = "ISS"            # CelesTrak la chiama col nome del primo modulo, Zarja
            if l1.startswith("1 ") and l2.startswith("2 "):
                try:
                    norad = int(l1[2:7])
                    out[norad] = {"name": name, "l1": l1, "l2": l2, "rec": Satrec.twoline2rv(l1, l2)}
                except (ValueError, RuntimeError):
                    pass
                i += 3
            else:
                i += 1
        return out

    @staticmethod
    def _hz(v):
        if isinstance(v, (list, tuple)):
            v = v[0] if v else None
        if v is None:
            return None
        v = float(v)
        return int(round(v * 1e6)) if v < 100_000 else int(v)

    def _parse_ferrite(self, data):
        from sgp4.api import Satrec
        sats, tx = {}, {}
        for x in data.get("satellites", []):
            try:
                nid = int(x["id"])
                tle = x["tle"]
                l1, l2 = (tle if isinstance(tle, (list, tuple)) else str(tle).splitlines())[:2]
                name = x.get("short") or x.get("name") or str(nid)
                sats[nid] = {"name": name, "full": x.get("name", ""), "l1": l1, "l2": l2,
                             "rec": Satrec.twoline2rv(l1, l2), "status": x.get("status", "")}
            except (KeyError, ValueError, TypeError, RuntimeError):
                continue
            lst = []
            for t in x.get("transmitters", []):
                down = self._hz(t.get("down"))
                if not down:
                    continue
                mode = str(t.get("mode") or "FM").upper()
                listen = "APRS" if "APRS" in mode or "AFSK" in mode else ("FM" if "FM" in mode else "")
                same = next((y for y in lst if y["f"] == down and y["listen"] == listen), None)
                desc = str(t.get("desc") or "")[:70]
                if same:        # stessa discesa con più salite (per esempio la voce della ISS): una sola voce
                    if desc and desc not in same["desc"]:
                        same["desc"] = (same["desc"] + " / " + desc)[:110]
                    continue
                lst.append({"f": down, "mode": "APRS" if listen == "APRS" else mode, "desc": desc, "listen": listen,
                            "up": self._hz(t.get("up")), "tone": t.get("tone"), "arm_tone": t.get("arm_tone")})
            if lst:
                tx[nid] = lst
        return sats, tx

    def _load(self):
        if not self.lib:
            return
        try:
            with open(self.ferrite_file, encoding="utf-8") as f:
                self.sats, self.tx = self._parse_ferrite(json.load(f))
            if self.sats:
                self.tle_time = self.tx_time = os.path.getmtime(self.ferrite_file)
                self.source = "ferrite"
                return
        except (OSError, ValueError):
            pass
        try:
            with open(self.tle_file, encoding="utf-8") as f:
                self.sats = self._parse_tle(f.read())
            self.tle_time = os.path.getmtime(self.tle_file)
        except OSError:
            pass
        try:
            with open(self.tx_file, encoding="utf-8") as f:
                self.tx = {int(k): v for k, v in json.load(f).items()}
            self.tx_time = os.path.getmtime(self.tx_file)
        except (OSError, ValueError):
            pass

    @staticmethod
    def _get(url, timeout=30):
        req = urllib.request.Request(url, headers={"User-Agent": "Spectra-IW0FZP/1.0 (ricevitore SDR radioamatoriale)"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.read()

    def update(self, force=False):
        """Scarica TLE e frequenze se più vecchi di un giorno (o se richiesto). Da un thread."""
        if not self.lib or self.updating:
            return
        self.updating = True
        try:
            if force or self.source != "ferrite" or not self.tle_time or _now() - self.tle_time > REFRESH_S:
                try:
                    raw = self._get(FERRITE_URL)
                    sats, tx = self._parse_ferrite(json.loads(raw))
                    if len(sats) < 5:
                        raise ValueError("elenco troppo corto")
                    with open(self.ferrite_file + ".tmp", "wb") as f:
                        f.write(raw)
                    os.replace(self.ferrite_file + ".tmp", self.ferrite_file)
                    with self.lock:
                        self.sats, self.tx, self.source = sats, tx, "ferrite"
                        self.tle_time = self.tx_time = _now()
                    self.error = None
                    self._pass_cache = (0.0, None)
                    return
                except Exception as e:  # noqa: BLE001
                    log.warning("satelliti: elenco di Ferrite non disponibile (%s), uso CelesTrak e SatNOGS", e)
            if self.source == "ferrite" and self.tle_time and _now() - self.tle_time < 7 * REFRESH_S:
                return          # l'elenco di Ferrite già scaricato va ancora bene per qualche giorno
            if force or not self.tle_time or _now() - self.tle_time > REFRESH_S:
                text = self._get(TLE_URL).decode("ascii", "replace")
                sats = self._parse_tle(text)
                if len(sats) < 10:
                    raise ValueError("elenco dei satelliti troppo corto, riprovo più tardi")
                with open(self.tle_file + ".tmp", "w", encoding="utf-8") as f:
                    f.write(text)
                os.replace(self.tle_file + ".tmp", self.tle_file)
                with self.lock:
                    self.sats, self.tle_time, self.source = sats, _now(), "celestrak"
            if force or not self.tx_time or _now() - self.tx_time > 7 * REFRESH_S:
                data = json.loads(self._get(TX_URL, timeout=60))
                tx = {}
                for t in data:
                    if not t.get("alive", True) or t.get("status") not in (None, "active"):
                        continue
                    f = t.get("downlink_low")
                    nid = t.get("norad_cat_id")
                    if not f or not nid or not 24_000_000 <= f <= 1_766_000_000:
                        continue
                    mode = (t.get("mode") or "").upper()
                    tx.setdefault(int(nid), []).append({
                        "f": int(f), "mode": mode, "desc": (t.get("description") or "")[:60],
                        "listen": MODE_MAP.get(mode, ""), "baud": t.get("baud")})
                for v in tx.values():
                    v.sort(key=tx_rank)
                with open(self.tx_file + ".tmp", "w", encoding="utf-8") as f:
                    json.dump({str(k): v for k, v in tx.items()}, f)
                os.replace(self.tx_file + ".tmp", self.tx_file)
                with self.lock:
                    self.tx, self.tx_time = tx, _now()
            self.error = None
            self._pass_cache = (0.0, None)
        except Exception as e:  # noqa: BLE001
            msg = str(getattr(e, "reason", "") or e)
            self.error = ("aggiornamento non riuscito: CelesTrak o SatNOGS non raggiungibili, riprovo più tardi"
                          if "urlopen" in str(e) or "timed out" in msg or "Tunnel" in msg or "Name" in msg
                          else f"aggiornamento non riuscito: {msg}")
            log.warning("satelliti: %s", self.error)
        finally:
            self.updating = False

    def transmitters(self, norad):
        lst = self.tx.get(norad)
        if lst and self.source == "ferrite":
            return lst          # ordine di Ferrite: la prima è la principale
        if not lst:
            lst = [dict(x, listen=MODE_MAP.get(x["mode"], "")) for x in FALLBACK_TX.get(norad, [])]
        return sorted(lst, key=tx_rank)

    # --- impostazioni -----------------------------------------------------------------
    def settings(self):
        s = self.cfg.section("sats")
        return {"favs": [int(x) for x in s.get("favs", DEFAULT_FAVS)], "auto": bool(s.get("auto", False)),
                "min_el": float(s.get("min_el", 10.0)), "freq": {str(k): v for k, v in s.get("freq", {}).items()}}

    def home(self):
        h = self.cfg.section("sonde")
        try:
            lat, lon = float(h.get("lat") or 0), float(h.get("lon") or 0)
        except (TypeError, ValueError):
            return None
        if not lat and not lon:
            return None
        return lat, lon, float(h.get("alt") or 0)

    def chosen_tx(self, norad):
        """Frequenza scelta per un satellite (o la prima ascoltabile)."""
        lst = self.transmitters(norad)
        f = self.settings()["freq"].get(str(norad))
        for x in lst:
            if f and x["f"] == int(f):
                return x
        return lst[0] if lst else None       # già in ordine: la prima è la più adatta

    # --- previsioni -----------------------------------------------------------------------
    def passes(self, norad, hours=48, start=None, min_el=0.0):
        home = self.home()
        sat = self.sats.get(norad)
        if not home or not sat:
            return []
        t0 = start or _now()
        t = t0 + np.arange(0, hours * 3600, 30.0)
        az, el, rng, rr = look(sat["rec"], t, *home)
        up = el > 0
        out = []
        i = 0
        n = len(t)
        while i < n:
            if not up[i]:
                i += 1
                continue
            j = i
            while j < n and up[j]:
                j += 1
            # AOS e LOS interpolati sull'orizzonte
            aos = t[i] if i == 0 else t[i - 1] + 30.0 * (-el[i - 1]) / (el[i] - el[i - 1])
            los = t[j - 1] if j >= n else t[j - 1] + 30.0 * el[j - 1] / (el[j - 1] - el[j])
            # massimo raffinato al secondo
            k = i + int(np.argmax(el[i:j]))
            tf = np.arange(t[k] - 30, t[k] + 31, 1.0)
            azf, elf, _r, _v = look(sat["rec"], tf, *home)
            m = int(np.argmax(elf))
            mx = float(elf[m])
            if mx >= min_el:
                a1, _e1, _r1, _v1 = look(sat["rec"], [aos], *home)
                a2, _e2, _r2, _v2 = look(sat["rec"], [los], *home)
                out.append({"norad": norad, "name": sat["name"], "aos": round(float(aos)), "los": round(float(los)),
                            "tca": round(float(tf[m])), "max_el": round(mx, 1),
                            "az_aos": round(float(a1[0])), "az_los": round(float(a2[0])),
                            "az_tca": round(float(azf[m])), "dur": round(float(los - aos))})
            i = j
        return out

    def upcoming(self, hours=48):
        """Passaggi dei preferiti, in ordine di inizio (in cache per un minuto)."""
        t, cached = self._pass_cache
        st = self.settings()
        key = (tuple(st["favs"]), st["min_el"], self.home())
        if cached is not None and _now() - t < 60 and cached[0] == key:
            return cached[1]
        res = []
        for nid in st["favs"]:
            for p in self.passes(nid, hours, start=_now() - 1800, min_el=st["min_el"]):
                if p["los"] > _now():
                    tx = self.chosen_tx(nid)
                    p["f"] = tx["f"] if tx else None
                    p["mode"] = (tx.get("listen") or "FM") if tx else None
                    p["up"] = tx.get("up") if tx else None
                    p["tone"] = tx.get("tone") if tx else None
                    p["arm_tone"] = tx.get("arm_tone") if tx else None
                    res.append(p)
        res.sort(key=lambda p: p["aos"])
        self._pass_cache = (_now(), (key, res))
        return res

    def now_pos(self, norad, t=None):
        home = self.home()
        sat = self.sats.get(norad)
        if not home or not sat:
            return None
        az, el, rng, rr = look(sat["rec"], [t or _now()], *home)
        return {"az": round(float(az[0]), 1), "el": round(float(el[0]), 1), "range_km": round(float(rng[0])),
                "rr": float(rr[0])}

    def doppler(self, norad, f, t=None):
        p = self.now_pos(norad, t)
        if p is None:
            return None
        return -p["rr"] * 1000.0 / C * f     # Hz: positivo quando il satellite si avvicina

    def path(self, norad, aos, los):
        home = self.home()
        sat = self.sats.get(norad)
        if not home or not sat:
            return []
        t = np.linspace(aos, los, 60)
        az, el, _r, _v = look(sat["rec"], t, *home)
        return [[round(float(a), 1), round(float(e), 1)] for a, e in zip(az, el)]

    # --- ascolto con Doppler ---------------------------------------------------------------
    def start_listen(self, norad, f=None, auto=False):
        tx = None
        if f:
            tx = next((x for x in self.transmitters(norad) if x["f"] == int(f)), None) or {"f": int(f), "listen": "FM"}
        else:
            tx = self.chosen_tx(norad)
        if not tx:
            raise ValueError("nessuna frequenza nota per questo satellite")
        mode = tx.get("listen") or "FM"
        bw = 25_000 if mode == "FM" and tx["f"] > 400e6 else 15_000      # margine per il Doppler residuo
        prev = None
        if auto:
            prev = "scan" if self.eng.state in ("scan", "hold") else "idle"
        self.track = {"norad": norad, "f": int(tx["f"]), "mode": mode, "auto": auto, "prev": prev, "t0": _now(),
                      "name": self.sats.get(norad, {}).get("name", str(norad))}
        self.eng.command("listen", {"freq": int(tx["f"]), "mode": mode, "bw": bw})
        self.ev.emit({"t": "info", "msg": f"Satellite {self.track['name']}: ascolto su "
                                          f"{tx['f'] / 1e6:.3f} MHz con correzione Doppler"})

    def stop_listen(self, resume=True):
        tr, self.track = self.track, None
        if tr:
            self.ev.emit({"t": "sat_track", "stop": True})
        if tr and tr.get("auto") and resume and tr.get("prev") == "scan":
            self.eng.command("scan")
        elif tr:
            self.eng.command("stop")

    def tick(self):
        """Ogni secondo: Doppler durante l'ascolto e ascolto automatico dei passaggi."""
        tr = self.track
        if tr:
            c = self.eng.chain
            if self.eng.state != "listen" or c is None or c.freq != tr["f"]:
                if _now() - tr["t0"] > 6:
                    self.track = None       # l'utente ha cambiato frequenza o fermato: si smette di seguire
                    self.ev.emit({"t": "sat_track", "stop": True})
                return
            hz = self.doppler(tr["norad"], tr["f"], _now() + 0.5)
            if hz is not None:
                self.eng.command("doppler", hz)
                pos = self.now_pos(tr["norad"])
                tr["doppler"], tr["az"], tr["el"] = round(hz), pos["az"], pos["el"]
                self.ev.emit({"t": "sat_track", "name": tr["name"], "norad": tr["norad"], "f": tr["f"],
                              "doppler": round(hz), "az": pos["az"], "el": pos["el"], "auto": tr.get("auto")})
                if tr.get("auto") and pos["el"] < 0:
                    self.ev.emit({"t": "info", "msg": f"Fine del passaggio di {tr['name']}"})
                    self.stop_listen(resume=True)
            return
        st = self.settings()
        if not st["auto"] or self.eng.state not in ("idle", "scan"):
            return
        now = _now()
        for p in self.upcoming():
            if p["aos"] <= now < p["los"] - 20 and p["f"]:
                pos = self.now_pos(p["norad"])
                if pos and pos["el"] >= 0:
                    self.start_listen(p["norad"], p["f"], auto=True)
                    self.ev.emit({"t": "info", "msg": f"Inizio del passaggio di {p['name']} "
                                                      f"(massimo {p['max_el']:.0f}°)".replace(".", ",")})
                break

    def snapshot(self):
        st = self.settings()
        home = self.home()
        favs = set(st["favs"])
        lst = []
        now = _now()
        for nid, s in self.sats.items():
            txs = self.transmitters(nid)
            if not txs and nid not in favs:
                continue
            item = {"norad": nid, "name": s["name"], "fav": nid in favs, "tx": txs,
                    "f": (self.chosen_tx(nid) or {}).get("f")}
            if home and nid in favs:
                pos = self.now_pos(nid, now)
                if pos and pos["el"] > 0:
                    item["now"] = {"az": pos["az"], "el": pos["el"], "range_km": pos["range_km"]}
            lst.append(item)
        lst.sort(key=lambda x: (not x["fav"], x["name"].lower()))
        tr = dict(self.track) if self.track else None
        return {"lib": self.lib, "home": bool(home), "tle_time": self.tle_time, "tx_time": self.tx_time,
                "source": self.source, "credit": FERRITE_CREDIT if self.source == "ferrite" else
                "Orbite CelesTrak, frequenze SatNOGS DB (CC BY-SA 4.0)",
                "error": self.error, "updating": self.updating, "settings": st, "sats": lst,
                "passes": self.upcoming() if home else [], "track": tr, "now": now}
