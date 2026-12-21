"""Registrazione audio di ogni chiamata in un file WAV, come SDRTrunk e DSDPlus:
il nome del file riporta data, ora, frequenza, modo, slot, talkgroup e ID."""
import logging
import os
import re
import threading
import time
import wave

log = logging.getLogger("rtlrx.recorder")


def _safe(s):
    return re.sub(r"[^A-Za-z0-9.\-]", "", str(s))[:16]


class Recorder:
    def __init__(self, base_dir, config, free_mb=None):
        self.base = base_dir
        self.cfg = config
        self.free_mb = free_mb      # funzione: spazio libero in MB sul supporto
        self.lock = threading.Lock()
        self.open = {}   # uid -> dict(path, wav, rate, frames, start)
        os.makedirs(base_dir, exist_ok=True)
        self.total = self._scan_total()

    def _scan_total(self):
        t = 0
        for root, _, files in os.walk(self.base):
            for f in files:
                try:
                    t += os.path.getsize(os.path.join(root, f))
                except OSError:
                    pass
        return t

    def enabled(self, fm=False):
        r = self.cfg.section("recording")
        return bool(r.get("enabled")) and (not fm or bool(r.get("fm", True)))

    def start(self, uid, start_ts):
        if self.free_mb is not None and self.free_mb() < 300:
            return              # supporto quasi pieno: niente registrazione
        day = time.strftime("%Y%m%d", time.localtime(start_ts))
        d = os.path.join(self.base, day)
        os.makedirs(d, exist_ok=True)
        with self.lock:
            self.open[uid] = {"dir": d, "tmp": os.path.join(d, f".rec_{_safe(uid)}.wav"),
                              "wav": None, "rate": None, "frames": 0, "start": start_ts}

    def write(self, uid, rate, pcm):
        with self.lock:
            r = self.open.get(uid)
            if r is None:
                return
            if r["wav"] is None:
                w = wave.open(r["tmp"], "wb")
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(int(rate))
                r["wav"], r["rate"] = w, int(rate)
            elif int(rate) != r["rate"]:
                return
            r["wav"].writeframes(pcm)
            r["frames"] += len(pcm) // 2

    def end(self, uid, meta, keep=True):
        """Chiude il file; restituisce il percorso relativo o None se scartato."""
        with self.lock:
            r = self.open.pop(uid, None)
        if r is None:
            return None
        if r["wav"] is not None:
            r["wav"].close()
        dur = r["frames"] / r["rate"] if r["rate"] else 0
        min_s = float(self.cfg.section("recording").get("min_s", 1.0))
        if not keep or dur < min_s:
            if os.path.exists(r["tmp"]):
                os.remove(r["tmp"])
            return None
        parts = [time.strftime("%H%M%S", time.localtime(r["start"])),
                 f"{meta['freq'] / 1e6:.5f}", _safe(meta.get("mode") or "FM")]
        if meta.get("slot") in ("1", "2") and meta.get("mode") not in ("FM", "AM"):
            parts.append(("D" if meta.get("mode") == "DMRDM" else "TS") + meta["slot"])
        if meta.get("tg"):
            parts.append("TG" + _safe(meta["tg"]))
        if meta.get("src"):
            parts.append("ID" + _safe(meta["src"]))
        if meta.get("callsign"):
            parts.append(_safe(meta["callsign"]))
        if meta.get("enc"):
            parts.append("ENC")
        name = "_".join(parts) + ".wav"
        final = os.path.join(r["dir"], name)
        n = 1
        while os.path.exists(final):
            final = os.path.join(r["dir"], name[:-4] + f"_{n}.wav")
            n += 1
        os.replace(r["tmp"], final)
        try:
            self.total += os.path.getsize(final)
        except OSError:
            pass
        self._enforce_quota()
        return os.path.relpath(final, self.base).replace(os.sep, "/")

    def _enforce_quota(self):
        max_b = float(self.cfg.section("recording").get("max_mb", 2000)) * 1024 * 1024
        if self.total <= max_b:
            return
        files = []
        for root, _, fs in os.walk(self.base):
            for f in fs:
                if f.endswith(".wav") and not f.startswith(".rec_"):
                    p = os.path.join(root, f)
                    try:
                        files.append((os.path.getmtime(p), os.path.getsize(p), p))
                    except OSError:
                        pass
        files.sort()
        for _, size, p in files:
            if self.total <= max_b * 0.9:
                break
            try:
                os.remove(p)
                self.total -= size
            except OSError:
                pass
        for root, dirs, fs in os.walk(self.base, topdown=False):
            if root != self.base and not os.listdir(root):
                os.rmdir(root)

    def clear_all(self):
        with self.lock:
            busy = {r["tmp"] for r in self.open.values()}
        for root, _, fs in os.walk(self.base, topdown=False):
            for f in fs:
                p = os.path.join(root, f)
                if p not in busy:
                    try:
                        os.remove(p)
                    except OSError:
                        pass
            if root != self.base and not os.listdir(root):
                os.rmdir(root)
        self.total = self._scan_total()

    def usage(self):
        return {"bytes": self.total, "max_mb": self.cfg.section("recording").get("max_mb", 2000)}
