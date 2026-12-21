"""Database degli ID radioamatoriali DMR (RadioID.net), come i pannelli metadati di
OpenWebRX o i dashboard Pi-Star: dall'ID numerico ricava nominativo, nome e località."""
import csv
import functools
import io
import logging
import os
import sqlite3
import threading
import time
import urllib.request

log = logging.getLogger("rtlrx.radioid")
URL = "https://radioid.net/static/user.csv"


class RadioID:
    def __init__(self, path, events):
        self.path = path
        self.ev = events
        self.lock = threading.Lock()
        self.busy = False
        self.db = None
        self._open()

    def _open(self):
        with self.lock:
            if self.db:
                self.db.close()
                self.db = None
            if os.path.exists(self.path):
                self.db = sqlite3.connect(self.path, check_same_thread=False)
        self.lookup.cache_clear()

    def status(self):
        st = {"busy": self.busy, "count": 0, "updated": None}
        with self.lock:
            if self.db:
                try:
                    st["count"] = self.db.execute("SELECT COUNT(*) FROM users").fetchone()[0]
                    row = self.db.execute("SELECT value FROM meta WHERE key='updated'").fetchone()
                    st["updated"] = float(row[0]) if row else None
                except sqlite3.Error:
                    pass
        return st

    @functools.lru_cache(maxsize=4096)
    def lookup(self, rid):
        try:
            rid = int(rid)
        except (TypeError, ValueError):
            return None
        with self.lock:
            if not self.db:
                return None
            try:
                r = self.db.execute("SELECT callsign, name, city, state, country FROM users WHERE id=?",
                                    (rid,)).fetchone()
            except sqlite3.Error:
                return None
        if not r:
            return None
        loc = ", ".join(x for x in (r[2], r[4]) if x)
        return {"callsign": r[0], "name": r[1], "loc": loc}

    def update_async(self, url=URL):
        if self.busy:
            return False
        self.busy = True
        threading.Thread(target=self._update, args=(url,), daemon=True).start()
        return True

    def _update(self, url):
        tmp = self.path + ".tmp"
        try:
            self.ev.emit({"t": "radioid", "state": "download", "msg": "Scaricamento del database RadioID…"})
            req = urllib.request.Request(url, headers={"User-Agent": "Spectra-SDR/1.0"})
            with urllib.request.urlopen(req, timeout=60) as resp:
                text = io.TextIOWrapper(resp, encoding="utf-8", errors="replace", newline="")
                rd = csv.reader(text)
                header = [h.strip().lower() for h in next(rd)]

                def col(*names, default=None):
                    for n in names:
                        if n in header:
                            return header.index(n)
                    return default
                ci = col("radio_id", "id", "dmrid", default=0)
                cc = col("callsign", default=1)
                cf, cl = col("first_name"), col("last_name")
                cn = col("name")
                cy, cs, co = col("city"), col("state"), col("country")
                if os.path.exists(tmp):
                    os.remove(tmp)
                db = sqlite3.connect(tmp)
                db.execute("CREATE TABLE users (id INTEGER PRIMARY KEY, callsign TEXT, name TEXT, "
                           "city TEXT, state TEXT, country TEXT)")
                db.execute("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)")
                batch, n = [], 0
                g = lambda row, i: row[i].strip() if i is not None and i < len(row) else ""  # noqa: E731
                for row in rd:
                    try:
                        rid = int(g(row, ci))
                    except ValueError:
                        continue
                    name = g(row, cn) if cn is not None else " ".join(
                        x for x in (g(row, cf), g(row, cl)) if x)
                    batch.append((rid, g(row, cc), name, g(row, cy), g(row, cs), g(row, co)))
                    if len(batch) >= 5000:
                        db.executemany("INSERT OR REPLACE INTO users VALUES (?,?,?,?,?,?)", batch)
                        n += len(batch)
                        batch = []
                if batch:
                    db.executemany("INSERT OR REPLACE INTO users VALUES (?,?,?,?,?,?)", batch)
                    n += len(batch)
                db.execute("INSERT INTO meta VALUES ('updated', ?)", (str(time.time()),))
                db.commit()
                db.close()
            if n < 1000:
                raise ValueError(f"solo {n} righe valide: file inatteso")
            with self.lock:
                if self.db:
                    self.db.close()
                    self.db = None
                os.replace(tmp, self.path)
            self._open()
            self.ev.emit({"t": "radioid", "state": "done", "count": n,
                          "msg": f"Database RadioID aggiornato: {n:,} ID".replace(",", ".")})
        except Exception as e:  # noqa: BLE001
            log.warning("aggiornamento RadioID fallito: %s", e)
            self.ev.emit({"t": "radioid", "state": "error",
                          "msg": f"Aggiornamento RadioID non riuscito: {e}"})
            if os.path.exists(tmp):
                try:
                    os.remove(tmp)
                except OSError:
                    pass
        finally:
            self.busy = False

    def maybe_auto_update(self, days, url=URL):
        if not days:
            return
        st = self.status()
        if not st["updated"] or time.time() - st["updated"] > float(days) * 86400:
            self.update_async(url or URL)
