"""Backup completo automatico: ogni giorno all'ora scelta salva un file
spectra_backup_AAAAMMGG_HHMM.json.gz nella cartella backup (sulla chiavetta), tenendo gli ultimi N."""
import gzip
import json
import logging
import os
import re
import threading
import time

log = logging.getLogger("rtlrx.backup")
NAME_RX = re.compile(r"^spectra_backup_\d{8}_\d{4}(?:_\d+)?\.json\.gz$")


class Backupper:
    def __init__(self, folder, config, events, build):
        self.dir = folder
        self.cfg = config
        self.ev = events
        self.build = build          # funzione che produce il dizionario di backup
        self.lock = threading.Lock()
        self.last_day = None
        self.busy = False
        os.makedirs(folder, exist_ok=True)
        latest = self.list()[:1]
        if latest:
            self.last_day = time.strftime("%Y%m%d", time.localtime(latest[0]["mtime"]))

    def list(self):
        out = []
        for f in os.listdir(self.dir):
            if NAME_RX.match(f):
                p = os.path.join(self.dir, f)
                st = os.stat(p)
                out.append({"name": f, "size": st.st_size, "mtime": st.st_mtime})
        return sorted(out, key=lambda x: x["mtime"], reverse=True)

    def run_now(self, reason="manuale"):
        with self.lock:
            if self.busy:
                return None
            self.busy = True
        try:
            data = self.build(True)
            data["reason"] = reason
            base = time.strftime("spectra_backup_%Y%m%d_%H%M")
            name, n = base + ".json.gz", 1
            while os.path.exists(os.path.join(self.dir, name)):
                name = f"{base}_{n}.json.gz"
                n += 1
            tmp = os.path.join(self.dir, "." + name + ".tmp")
            with gzip.open(tmp, "wt", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False)
            os.replace(tmp, os.path.join(self.dir, name))
            self.last_day = time.strftime("%Y%m%d")
            self._prune()
            size = os.path.getsize(os.path.join(self.dir, name))
            self.ev.emit({"t": "info", "msg": f"Backup {reason} salvato: {name} ({size / 1048576:.1f} MB)"})
            self.ev.emit({"t": "backup", "name": name})
            return name
        except Exception as e:  # noqa: BLE001
            log.exception("backup fallito")
            self.ev.emit({"t": "error", "msg": f"Backup non riuscito: {e}"})
            return None
        finally:
            self.busy = False

    def _prune(self):
        keep = max(1, int(self.cfg.section("backup").get("keep", 14)))
        for b in self.list()[keep:]:
            try:
                os.remove(os.path.join(self.dir, b["name"]))
            except OSError:
                pass

    def due(self):
        b = self.cfg.section("backup")
        if not b.get("auto", True):
            return False
        now = time.localtime()
        return now.tm_hour >= int(b.get("hour", 3)) and self.last_day != time.strftime("%Y%m%d", now)

    def path_of(self, name):
        if not NAME_RX.match(name or ""):
            raise ValueError("nome di backup non valido")
        p = os.path.join(self.dir, name)
        if not os.path.exists(p):
            raise FileNotFoundError(name)
        return p

    def delete(self, name):
        os.remove(self.path_of(name))

    def delete_all(self):
        n = 0
        for b in self.list():
            try:
                os.remove(os.path.join(self.dir, b["name"]))
                n += 1
            except OSError:
                pass
        return n

    def read(self, name):
        with gzip.open(self.path_of(name), "rt", encoding="utf-8") as f:
            return json.load(f)
