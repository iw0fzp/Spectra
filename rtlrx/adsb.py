"""ADS-B a 1090 MHz con readsb (github.com/wiedehopf/readsb): Spectra libera la chiavetta, avvia readsb
senza porte di rete e ne legge ogni secondo aircraft.json (scritto in memoria, non sulla scheda SD).
Solo ricezione."""
import json
import logging
import math
import os
import shutil
import subprocess
import threading
import time

log = logging.getLogger("rtlrx.adsb")

JSON_DIR = "/dev/shm/spectra-adsb" if os.path.isdir("/dev/shm") else "/tmp/spectra-adsb"
EMERGENCY = {"7500": "dirottamento", "7600": "radio guasta", "7700": "emergenza"}


def dist_km(lat1, lon1, lat2, lon2):
    r = math.radians
    a = math.sin(r(lat2 - lat1) / 2) ** 2 + math.cos(r(lat1)) * math.cos(r(lat2)) * math.sin(r(lon2 - lon1) / 2) ** 2
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(a)))


def bearing(lat1, lon1, lat2, lon2):
    r = math.radians
    y = math.sin(r(lon2 - lon1)) * math.cos(r(lat2))
    x = math.cos(r(lat1)) * math.sin(r(lat2)) - math.sin(r(lat1)) * math.cos(r(lat2)) * math.cos(r(lon2 - lon1))
    return (math.degrees(math.atan2(y, x)) + 360) % 360


def binary():
    return shutil.which("readsb") or shutil.which("dump1090-fa") or shutil.which("dump1090")


class AdsbRunner:
    def __init__(self, config, events):
        self.cfg = config
        self.ev = events
        self.proc = None
        self.active = False
        self.started_at = 0.0
        self.aircraft = []
        self.messages = 0
        self.lock = threading.Lock()
        self.seen = {}          # hex -> riepilogo delle ultime 24 ore
        self.max_km = 0.0
        self._restart_at = 0.0
        self._stop_ev = threading.Event()

    def available(self):
        return binary() is not None

    def command(self):
        d = self.cfg.section("device")
        home = self.cfg.section("sonde")
        exe = binary()
        args = [exe, "--device-type", "rtlsdr", "--device", str(int(d.get("index", 0))),
                "--write-json", JSON_DIR, "--write-json-every", "1", "--quiet"]
        if os.path.basename(exe).startswith("dump1090"):
            args = [exe, "--device-index", str(int(d.get("index", 0))), "--write-json", JSON_DIR,
                    "--write-json-every", "1", "--quiet"]
        # guadagno: quello automatico di readsb, pensato apposta per i 1090 MHz
        if int(d.get("ppm", 0) or 0):
            args += ["--ppm", str(int(d["ppm"]))]
        try:
            lat, lon = float(home.get("lat") or 0), float(home.get("lon") or 0)
        except (TypeError, ValueError):
            lat = lon = 0.0
        if lat or lon:
            args += ["--lat", f"{lat:.4f}", "--lon", f"{lon:.4f}"]
        return args

    def start(self):
        if self.proc and self.proc.poll() is None:
            return True
        if not self.available():
            self.ev.emit({"t": "error", "msg": "readsb non è installato: per l'ADS-B completa l'installazione da SSH."})
            return False
        os.makedirs(JSON_DIR, exist_ok=True)
        try:
            os.remove(os.path.join(JSON_DIR, "aircraft.json"))
        except OSError:
            pass
        args = self.command()
        try:
            self.proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                         stderr=subprocess.PIPE, text=True, start_new_session=True)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Avvio di readsb fallito: {e}"})
            return False
        self.active = True
        self.started_at = time.time()
        self._stop_ev.clear()
        self.ev.emit({"t": "adsb_log", "line": "$ " + " ".join(args)})
        threading.Thread(target=self._read_err, args=(self.proc,), daemon=True).start()
        threading.Thread(target=self._poll, daemon=True, name="adsb").start()
        return True

    def stop(self):
        self.active = False
        self._stop_ev.set()
        p, self.proc = self.proc, None
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(timeout=2)
        with self.lock:
            self.aircraft = []

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def watchdog(self):
        if self.active and not self.running():
            now = time.time()
            if self._restart_at == 0.0:
                self._restart_at = now + 10.0
                self.ev.emit({"t": "error", "msg": "readsb si è chiuso: nuovo tentativo tra 10 secondi."})
            elif now >= self._restart_at:
                self._restart_at = 0.0
                self.proc = None
                self.start()

    def _read_err(self, proc):
        for line in proc.stderr:
            line = line.strip()
            if line:
                self.ev.emit({"t": "adsb_log", "line": line[:200]})

    def _poll(self):
        path = os.path.join(JSON_DIR, "aircraft.json")
        while not self._stop_ev.wait(1.0):
            try:
                with open(path, encoding="utf-8") as f:
                    data = json.load(f)
            except (OSError, ValueError):
                continue
            self._update(data)

    def _update(self, data):
        home = self.cfg.section("sonde")
        try:
            hl, ho = float(home.get("lat") or 0), float(home.get("lon") or 0)
        except (TypeError, ValueError):
            hl = ho = 0.0
        now = time.time()
        out = []
        for a in data.get("aircraft", []):
            if a.get("seen", 99) > 60:
                continue
            alt = a.get("alt_baro")
            ground = alt == "ground"
            item = {
                "hex": str(a.get("hex", "")).upper().lstrip("~"),
                "flight": (a.get("flight") or "").strip(),
                "alt_m": None if ground or alt is None else round(float(alt) * 0.3048),
                "ground": ground,
                "speed_kmh": round(float(a["gs"]) * 1.852) if a.get("gs") is not None else None,
                "track": round(float(a["track"])) if a.get("track") is not None else None,
                "vrate": round(float(a.get("baro_rate") or a.get("geom_rate") or 0) * 0.00508, 1)
                if (a.get("baro_rate") is not None or a.get("geom_rate") is not None) else None,
                "squawk": a.get("squawk"),
                "category": a.get("category"),
                "rssi": a.get("rssi"),
                "seen": round(float(a.get("seen", 0)), 1),
                "messages": a.get("messages"),
            }
            if a.get("lat") is not None and a.get("lon") is not None and a.get("seen_pos", 99) < 60:
                item["lat"], item["lon"] = round(float(a["lat"]), 4), round(float(a["lon"]), 4)
                if hl or ho:
                    dk = dist_km(hl, ho, item["lat"], item["lon"])
                    item["dist_km"] = round(dk, 1)
                    item["bearing"] = round(bearing(hl, ho, item["lat"], item["lon"]))
                    self.max_km = max(self.max_km, dk)
            em = EMERGENCY.get(str(item["squawk"] or ""))
            if em or (a.get("emergency") not in (None, "none")):
                item["emergency"] = em or str(a.get("emergency"))
            out.append(item)
            s = self.seen.setdefault(item["hex"], {"hex": item["hex"], "first": now, "flight": ""})
            s["last"] = now
            if item["flight"]:
                s["flight"] = item["flight"]
            if item.get("dist_km") is not None:
                s["max_km"] = max(s.get("max_km", 0), item["dist_km"])
        out.sort(key=lambda x: (x.get("dist_km") is None, x.get("dist_km") or 0))
        if len(self.seen) > 3000 or int(now) % 300 == 0:
            self.seen = {k: v for k, v in self.seen.items() if now - v["last"] < 86400}
        with self.lock:
            self.aircraft = out
            self.messages = data.get("messages", self.messages)

    def snapshot(self):
        with self.lock:
            ac = list(self.aircraft)
        return {"running": self.running(), "available": self.available(), "aircraft": ac,
                "count": len(ac), "with_pos": sum(1 for a in ac if "lat" in a),
                "messages": self.messages, "seen_24h": len(self.seen), "max_km": round(self.max_km, 1),
                "since": self.started_at if self.running() else None}

    def status(self):
        with self.lock:
            return {"running": self.running(), "count": len(self.aircraft),
                    "with_pos": sum(1 for a in self.aircraft if "lat" in a)}
