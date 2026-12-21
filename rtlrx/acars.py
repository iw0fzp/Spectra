"""Decodifica ACARS con acarsdec (github.com/f00b4r0/acarsdec): Spectra libera la chiavetta,
avvia acarsdec sulle frequenze scelte e raccoglie i messaggi JSON nel proprio registro."""
import json
import logging
import shutil
import subprocess
import threading
import time

log = logging.getLogger("rtlrx.acars")


def normalize(d):
    """Riduce un messaggio JSON di acarsdec ai campi registrati da Spectra."""
    def s(k, n=40):
        v = d.get(k)
        return str(v).strip()[:n] if v not in (None, "") else None
    freq = d.get("freq")
    try:
        freq_hz = int(round(float(freq) * 1e6)) if freq is not None else None
    except (TypeError, ValueError):
        freq_hz = None
    ts = d.get("timestamp")
    try:
        ts = float(ts)
    except (TypeError, ValueError):
        ts = time.time()
    tail = s("tail", 12)
    if tail:
        tail = tail.lstrip(".")
    return {
        "ts": ts, "freq": freq_hz, "channel": d.get("channel"),
        "level": round(float(d["level"]), 1) if isinstance(d.get("level"), (int, float)) else None,
        "error": d.get("error"), "mode": s("mode", 4), "label": s("label", 4),
        "block_id": s("block_id", 4), "ack": s("ack", 4), "tail": tail, "flight": s("flight", 12),
        "msgno": s("msgno", 8), "sublabel": s("sublabel", 8),
        "text": (str(d.get("text")) if d.get("text") else None),
        "raw": json.dumps(d, ensure_ascii=False)[:8000],
    }


class AcarsRunner:
    def __init__(self, config, store, events):
        self.cfg = config
        self.store = store
        self.ev = events
        self.proc = None
        self.active = False
        self.started_at = 0.0
        self.count = 0
        self.per_freq = {}
        self.last_msg = None
        self._restart_at = 0.0

    def available(self):
        return bool(shutil.which(self.cfg.section("acars")["binary"]))

    def command(self):
        a = self.cfg.section("acars")
        d = self.cfg.section("device")
        args = [shutil.which(a["binary"]) or a["binary"], "--output", "json:file"]
        if a.get("downlink_only"):
            args.append("-A")
        g = d.get("gain", "auto")
        if str(g).lower() != "auto":
            args += ["-g", str(g)]
        if int(d.get("ppm", 0) or 0):
            args += ["-p", str(int(d["ppm"]))]
        args += list(a.get("extra_args", []))
        args += ["--rtlsdr", str(int(d.get("index", 0)))]
        args += [f"{float(f):.3f}" for f in a["freqs"]]
        return args

    def start(self):
        if self.proc and self.proc.poll() is None:
            return True
        if not self.available():
            self.ev.emit({"t": "error", "msg": "acarsdec non è installato: esegui di nuovo install.sh "
                          "oppure installalo a mano (github.com/f00b4r0/acarsdec)."})
            return False
        args = self.command()
        try:
            self.proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                         stderr=subprocess.PIPE, bufsize=1, text=True)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Avvio di acarsdec fallito: {e}"})
            return False
        self.active = True
        self.started_at = time.time()
        self.ev.emit({"t": "acars_log", "line": "$ " + " ".join(args)})
        threading.Thread(target=self._read, args=(self.proc,), daemon=True).start()
        threading.Thread(target=self._read_err, args=(self.proc,), daemon=True).start()
        return True

    def stop(self):
        self.active = False
        p, self.proc = self.proc, None
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(timeout=2)

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def watchdog(self):
        """Riavvia acarsdec se si è chiuso da solo (funzionamento senza sorveglianza)."""
        if self.active and not self.running():
            now = time.time()
            if self._restart_at == 0.0:
                self._restart_at = now + 10.0
                self.ev.emit({"t": "error", "msg": "acarsdec si è chiuso: nuovo tentativo tra 10 secondi."})
            elif now >= self._restart_at:
                self._restart_at = 0.0
                self.proc = None
                self.start()

    def _read(self, proc):
        for line in proc.stdout:
            line = line.strip()
            if not line.startswith("{"):
                if line:
                    self.ev.emit({"t": "acars_log", "line": line[:200]})
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            m = normalize(d)
            m["id"] = self.store.add_acars(m)
            self.count += 1
            if m["freq"]:
                self.per_freq[m["freq"]] = self.per_freq.get(m["freq"], 0) + 1
            self.last_msg = m["ts"]
            ev = dict(m, t="acars")
            ev.pop("raw", None)
            self.ev.emit(ev)

    def _read_err(self, proc):
        for line in proc.stderr:
            line = line.strip()
            if line:
                self.ev.emit({"t": "acars_log", "line": line[:200]})

    def snapshot(self):
        return {"running": self.running(), "count": self.count,
                "per_freq": {str(k): v for k, v in self.per_freq.items()},
                "last": self.last_msg, "since": self.started_at if self.active else None,
                "freqs": self.cfg.section("acars")["freqs"]}
