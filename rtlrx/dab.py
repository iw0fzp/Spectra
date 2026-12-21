"""Ricezione DAB/DAB+ con welle-cli (github.com/AlbrechtL/welle.io): Spectra libera la chiavetta,
avvia welle-cli sul canale scelto in modalità server web e ne inoltra al browser elenco dei
servizi, testi (DLS), immagini (slideshow) e audio."""
import json
import logging
import shutil
import subprocess
import threading
import time
import urllib.request

log = logging.getLogger("rtlrx.dab")

# canali della Banda III (MHz)
CHANNELS = {
    "5A": 174.928, "5B": 176.640, "5C": 178.352, "5D": 180.064,
    "6A": 181.936, "6B": 183.648, "6C": 185.360, "6D": 187.072,
    "7A": 188.928, "7B": 190.640, "7C": 192.352, "7D": 194.064,
    "8A": 195.936, "8B": 197.648, "8C": 199.360, "8D": 201.072,
    "9A": 202.928, "9B": 204.640, "9C": 206.352, "9D": 208.064,
    "10A": 209.936, "10N": 210.096, "10B": 211.648, "10C": 213.360, "10D": 215.072,
    "11A": 216.928, "11N": 217.088, "11B": 218.640, "11C": 220.352, "11D": 222.064,
    "12A": 223.936, "12N": 224.096, "12B": 225.648, "12C": 227.360, "12D": 229.072,
    "13A": 230.784, "13B": 232.496, "13C": 234.208, "13D": 235.776, "13E": 237.488, "13F": 239.200,
}


def _text(v):
    """Le etichette di welle-cli possono essere stringhe o oggetti {"label": ...}."""
    if isinstance(v, dict):
        v = v.get("label") or v.get("text") or ""
    return str(v or "").strip()


def _sub(s, group, key):
    """Campo annidato (s["dls"]["label"]) o appiattito (s["dls_label"])."""
    g = s.get(group)
    if isinstance(g, dict) and key in g:
        return g.get(key)
    return s.get(f"{group}_{key}")


def summarize(mux):
    """Riduce il mux.json di welle-cli ai campi mostrati da Spectra."""
    ens = mux.get("ensemble") or {}
    services = []
    for s in mux.get("services") or []:
        comps = s.get("components") or []
        c0 = comps[0] if comps else {}
        tm = c0.get("transportmode")
        services.append({
            "sid": str(s.get("sid", "")),
            "label": _text(s.get("label")),
            "type": c0.get("ascty") or ("dati" if tm not in (None, "audio") else ""),
            "pty": s.get("ptystring") or "",
            "dls": _text(_sub(s, "dls", "label")),
            "has_slide": bool(_sub(s, "mot", "time")),
            "samplerate": s.get("samplerate"), "mode": s.get("mode"),
            "audio": bool(s.get("url_mp3")) or tm in (None, "audio"),
        })
    services.sort(key=lambda x: x["label"].lower())
    return {
        "ensemble": _text(ens.get("label")),
        "ensemble_id": ens.get("id"),
        "snr": mux.get("demodulator_snr"),
        "services": services,
    }


class DabRunner:
    def __init__(self, config, events):
        self.cfg = config
        self.ev = events
        self.proc = None
        self.channel = None
        self.started_at = 0.0

    @property
    def port(self):
        return int(self.cfg.section("dab").get("port", 7979))

    def available(self):
        return bool(shutil.which(self.cfg.section("dab")["binary"]))

    def start(self, channel):
        self.stop()
        if channel not in CHANNELS:
            self.ev.emit({"t": "error", "msg": f"Canale DAB sconosciuto: {channel}"})
            return False
        if not self.available():
            self.ev.emit({"t": "error", "msg": "welle-cli non è installato: esegui di nuovo install.sh "
                          "(compila welle.io senza interfaccia grafica)."})
            return False
        d = self.cfg.section("dab")
        args = [shutil.which(d["binary"]), "-c", channel, "-w", str(self.port)] + list(d.get("extra_args", []))
        try:
            self.proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                         stderr=subprocess.PIPE, text=True, bufsize=1)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Avvio di welle-cli fallito: {e}"})
            return False
        self.channel = channel
        self.started_at = time.time()
        self.ev.emit({"t": "dab_log", "line": "$ " + " ".join(args)})
        threading.Thread(target=self._read_err, args=(self.proc,), daemon=True).start()
        return True

    def _read_err(self, proc):
        for line in proc.stderr:
            line = line.strip()
            if line:
                self.ev.emit({"t": "dab_log", "line": line[:200]})

    def stop(self):
        p, self.proc = self.proc, None
        self.channel = None
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(timeout=2)

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def mux(self, timeout=2.0):
        """mux.json di welle-cli, o None se non ancora disponibile."""
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/mux.json", timeout=timeout) as r:
                return json.loads(r.read().decode("utf-8", "replace"))
        except Exception:  # noqa: BLE001
            return None

    def wait_ensemble(self, seconds, cancel=None):
        """Attende che welle-cli agganci il multiplex e ne legga l'elenco dei servizi."""
        t0, stable, last_n, best = time.time(), 0, -1, None
        while time.time() - t0 < seconds:
            if cancel and cancel():
                return None
            if not self.running():
                return None
            m = self.mux(1.5)
            if m:
                s = summarize(m)
                named = [x for x in s["services"] if x["label"]]
                if s["ensemble"] and named:
                    best = s
                    stable = stable + 1 if len(named) == last_n else 0
                    last_n = len(named)
                    if stable >= 3:
                        return best
            time.sleep(1.0)
        return best

    def snapshot(self):
        return {"running": self.running(), "channel": self.channel,
                "freq": CHANNELS.get(self.channel) if self.channel else None}
