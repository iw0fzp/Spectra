"""Registro delle attività (SQLite): ogni segnale rilevato apre o prolunga una sessione."""
import csv
import io
import json
import sqlite3
import threading
import time

SCHEMA = """
CREATE TABLE IF NOT EXISTS sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    freq INTEGER NOT NULL,
    bank TEXT,
    start_ts REAL NOT NULL,
    end_ts REAL NOT NULL,
    max_snr REAL,
    hits INTEGER DEFAULT 1,
    mode TEXT,
    info TEXT,
    listened INTEGER DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_sessions_start ON sessions(start_ts);
CREATE INDEX IF NOT EXISTS idx_sessions_freq ON sessions(freq);
CREATE TABLE IF NOT EXISTS calls (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id INTEGER,
    freq INTEGER NOT NULL,
    start_ts REAL NOT NULL,
    end_ts REAL NOT NULL,
    mode TEXT,
    slot TEXT,
    tg TEXT,
    src TEXT,
    callsign TEXT,
    who TEXT,
    tg_name TEXT,
    enc INTEGER DEFAULT 0,
    audio TEXT,
    tx TEXT
);
CREATE INDEX IF NOT EXISTS idx_calls_start ON calls(start_ts);
CREATE INDEX IF NOT EXISTS idx_calls_session ON calls(session_id);
CREATE TABLE IF NOT EXISTS learned_modes (
    freq INTEGER PRIMARY KEY,
    mode TEXT NOT NULL,
    hits INTEGER DEFAULT 1,
    ts REAL
);
"""
ACARS_SCHEMA = """
CREATE TABLE IF NOT EXISTS acars (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts REAL NOT NULL, freq INTEGER, channel INTEGER, level REAL, error INTEGER,
    mode TEXT, label TEXT, block_id TEXT, ack TEXT, tail TEXT, flight TEXT,
    msgno TEXT, sublabel TEXT, text TEXT, raw TEXT
);
CREATE INDEX IF NOT EXISTS idx_acars_ts ON acars(ts);
CREATE INDEX IF NOT EXISTS idx_acars_tail ON acars(tail);
"""
ACARS_COLS = ("ts", "freq", "channel", "level", "error", "mode", "label", "block_id", "ack",
              "tail", "flight", "msgno", "sublabel", "text", "raw")
CALL_COLS = ("session_id", "freq", "start_ts", "end_ts", "mode", "slot", "tg", "src",
             "callsign", "who", "tg_name", "enc", "audio", "tx")


class Store:
    def __init__(self, path):
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.execute("PRAGMA journal_mode=WAL")
        # meno scritture sulla scheda SD: con WAL, synchronous=NORMAL non forza la scrittura fisica a
        # ogni commit (solo ai checkpoint) e resta sicuro contro la corruzione del database; al massimo,
        # se manca la corrente, si perdono gli ultimi secondi di registro.
        self.db.execute("PRAGMA synchronous=NORMAL")
        self.db.execute("PRAGMA temp_store=MEMORY")
        self.db.execute("PRAGMA wal_autocheckpoint=4000")   # checkpoint ogni ~16 MB invece di ~4 MB
        self.db.executescript(SCHEMA)
        self.db.executescript(ACARS_SCHEMA)
        cols = {r[1] for r in self.db.execute("PRAGMA table_info(calls)")}
        if "tx" not in cols:                    # registri delle versioni precedenti
            self.db.execute("ALTER TABLE calls ADD COLUMN tx TEXT")
        self.db.commit()
        self.lock = threading.Lock()
        self.open = {}          # freq -> dati della sessione aperta
        self._last_commit = time.time()
        self._dirty = False
        # gli aggiornamenti continui (sessione che si allunga, SNR) si raccolgono e si scrivono ogni 20 s
        threading.Thread(target=self._flusher, daemon=True, name="store-flush").start()

    COMMIT_EVERY = 20.0

    def _flusher(self):
        while True:
            time.sleep(5.0)
            with self.lock:
                if self._dirty and time.time() - self._last_commit >= self.COMMIT_EVERY:
                    self._commit()

    def _commit(self):
        try:
            self.db.commit()
        except sqlite3.Error:
            return
        self._last_commit = time.time()
        self._dirty = False

    def drop_learned_digital(self):
        """Toglie i modi "imparati" (funzione eliminata nella v5.0) e le vecchie portanti TETRA
        riconosciute (riconoscimento eliminato nella v5.6)."""
        with self.lock:
            n = self.db.execute("DELETE FROM learned_modes").rowcount
            self._maybe_commit(force=True)
        return n

    def drop_fixed_analog(self):
        """Toglie gli FM/AM fissati a mano (funzione delle v2.9-3.0, eliminata): impedivano
        il riconoscimento dei modi digitali su quelle frequenze."""
        with self.lock:
            n = self.db.execute("DELETE FROM learned_modes WHERE mode IN ('FM', 'AM')").rowcount
            self._maybe_commit(force=True)
        return n

    def _maybe_commit(self, force=False):
        """force: eventi (nuovo segnale, fine chiamata, azioni dalla pagina) scritti subito;
        il resto lo scrive il thread _flusher al massimo ogni 20 secondi."""
        self._dirty = True
        if force:
            self._commit()

    def log_hit(self, freq, bank, snr, now, gap):
        """Restituisce (id_sessione, nuova)."""
        snr = round(float(snr), 1)
        with self.lock:
            o = self.open.get(freq)
            if o and now - o["last"] <= gap:
                o["last"] = now
                o["hits"] += 1
                o["max"] = max(o["max"], snr)
                self.db.execute("UPDATE sessions SET end_ts=?, max_snr=?, hits=? WHERE id=?",
                                (now, o["max"], o["hits"], o["sid"]))
                self._maybe_commit()
                return o["sid"], False
            cur = self.db.execute(
                "INSERT INTO sessions(freq, bank, start_ts, end_ts, max_snr, hits) VALUES (?,?,?,?,?,1)",
                (freq, bank, now, now, snr))
            sid = cur.lastrowid
            self.open[freq] = {"sid": sid, "last": now, "hits": 1, "max": snr}
            self._maybe_commit(force=True)
            return sid, True

    def touch(self, freq, snr, now):
        """Prolunga la sessione aperta durante l'ascolto."""
        with self.lock:
            o = self.open.get(freq)
            if not o:
                return
            o["last"] = now
            o["max"] = max(o["max"], round(float(snr), 1))
            self.db.execute("UPDATE sessions SET end_ts=?, max_snr=? WHERE id=?",
                            (now, o["max"], o["sid"]))
            self._maybe_commit()

    def tag_recent(self, freq, mode, since):
        """Assegna il modo alle sessioni recenti di una frequenza ancora senza modo."""
        with self.lock:
            self.db.execute("UPDATE sessions SET mode=? WHERE freq=? AND mode IS NULL AND start_ts>=?",
                            (mode, int(freq), float(since)))
            self._maybe_commit(force=True)

    def set_info(self, sid, mode=None, info=None, listened=None):
        with self.lock:
            if mode is not None:
                self.db.execute("UPDATE sessions SET mode=? WHERE id=?", (mode, sid))
            if info is not None:
                self.db.execute("UPDATE sessions SET info=? WHERE id=?",
                                (json.dumps(info, ensure_ascii=False), sid))
            if listened is not None:
                self.db.execute("UPDATE sessions SET listened=? WHERE id=?", (int(listened), sid))
            self._maybe_commit(force=True)

    def _where(self, bank=None, freq=None, since=None, min_snr=None, q=None):
        w, a = [], []
        if q:
            # ricerca libera: frequenza, talkgroup, ID, nominativo o nome (anche nelle chiamate della sessione)
            like = f"%{q}%"
            w.append("(printf('%.5f', freq / 1e6) LIKE ? OR info LIKE ? OR mode LIKE ? OR id IN ("
                     "SELECT session_id FROM calls WHERE tg LIKE ? OR src LIKE ? OR callsign LIKE ?"
                     " OR who LIKE ? OR tg_name LIKE ?))")
            a += [like] * 8
        if bank:
            w.append("bank=?"); a.append(bank)
        if freq:
            w.append("freq=?"); a.append(int(freq))
        if since:
            w.append("start_ts>=?"); a.append(float(since))
        if min_snr is not None:
            w.append("max_snr>=?"); a.append(float(min_snr))
        return (" WHERE " + " AND ".join(w)) if w else "", a

    @staticmethod
    def _row(r):
        d = dict(r)
        d["info"] = json.loads(d["info"]) if d.get("info") else {}
        d["duration"] = round(d["end_ts"] - d["start_ts"], 1)
        return d

    def sessions(self, limit=200, offset=0, **flt):
        where, args = self._where(**flt)
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(
                f"SELECT * FROM sessions{where} ORDER BY start_ts DESC LIMIT ? OFFSET ?",
                args + [int(limit), int(offset)]).fetchall()
            total = self.db.execute(f"SELECT COUNT(*) FROM sessions{where}", args).fetchone()[0]
            items = [self._row(r) for r in rows]
            # riassunto delle chiamate digitali di ogni sessione (talkgroup, chi), per l'elenco unico
            ids = [d["id"] for d in items]
            calls = {}
            if ids:
                for c in self.db.execute(
                        f"SELECT session_id, tg, tg_name, src, callsign, who, slot, enc, tx FROM calls"
                        f" WHERE session_id IN ({','.join('?' * len(ids))}) ORDER BY start_ts", ids):
                    calls.setdefault(c["session_id"], []).append(dict(c))
            for d in items:
                seen, out = set(), []
                for c in calls.get(d["id"], []):
                    if not (c["tg"] or c["src"] or c["callsign"] or c["who"] or c["tx"]):
                        continue            # chiamate FM/AM senza trasmettitore riconosciuto: niente da mostrare
                    key = (c["tg"], c["src"], c["callsign"], c["tx"])
                    if key not in seen:
                        seen.add(key)
                        out.append({k: v for k, v in c.items() if k != "session_id" and v not in (None, "", 0)})
                d["calls"] = out[:6]
        return {"total": total, "items": items}

    def grouped(self, limit=300, **flt):
        """Registro raggruppato per frequenza: una riga per frequenza con il numero di passaggi, il primo
        e l'ultimo, la durata totale, l'SNR massimo e chi/talkgroup sentiti, più i dati dell'ultimo passaggio."""
        where, args = self._where(**flt)
        with self.lock:
            self._maybe_commit(force=True)
            agg = self.db.execute(
                f"""SELECT freq, COUNT(*) AS n, MIN(start_ts) AS first_ts, MAX(start_ts) AS last_ts,
                           MAX(end_ts) AS last_end, ROUND(SUM(end_ts-start_ts),1) AS total_s,
                           MAX(max_snr) AS max_snr, MAX(listened) AS listened, MAX(id) AS last_id
                    FROM sessions{where} GROUP BY freq ORDER BY last_ts DESC LIMIT ?""",
                args + [int(limit)]).fetchall()
            total = self.db.execute(f"SELECT COUNT(DISTINCT freq), COUNT(*) FROM sessions{where}", args).fetchone()
            items = [dict(r) for r in agg]
            if items:
                ids = [d["last_id"] for d in items]
                last = {r["id"]: self._row(r) for r in self.db.execute(
                    f"SELECT * FROM sessions WHERE id IN ({','.join('?' * len(ids))})", ids)}
                freqs = [d["freq"] for d in items]
                calls = {}
                for c in self.db.execute(
                        f"""SELECT s.freq AS freq, c.tg, c.tg_name, c.src, c.callsign, c.who, c.slot, c.enc, c.tx
                            FROM calls c JOIN sessions s ON s.id = c.session_id
                            WHERE c.session_id IN (SELECT id FROM sessions{where})
                              AND s.freq IN ({','.join('?' * len(freqs))})
                            ORDER BY c.start_ts DESC""", args + freqs):
                    if not (c["tg"] or c["src"] or c["callsign"] or c["who"] or c["tx"]):
                        continue
                    lst = calls.setdefault(c["freq"], [])
                    key = (c["tg"], c["src"], c["callsign"], c["tx"])
                    if len(lst) < 6 and key not in [(x.get("tg"), x.get("src"), x.get("callsign"), x.get("tx")) for x in lst]:
                        lst.append({k: v for k, v in dict(c).items() if k != "freq" and v not in (None, "", 0)})
                for d in items:
                    ls = last.get(d["last_id"], {})
                    d.update(bank=ls.get("bank", ""), mode=ls.get("mode", ""), info=ls.get("info", {}),
                             last_duration=ls.get("duration", 0), last_snr=ls.get("max_snr"),
                             calls=calls.get(d["freq"], []))
        return {"freqs": total[0], "total": total[1], "items": items}

    def activity(self, since=None):
        where, args = self._where(since=since)
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(
                f"""SELECT freq, MAX(bank) AS bank, COUNT(*) AS sessions,
                           ROUND(SUM(end_ts-start_ts),1) AS total_s, MAX(max_snr) AS max_snr,
                           MAX(end_ts) AS last_ts, GROUP_CONCAT(DISTINCT mode) AS modes
                    FROM sessions{where} GROUP BY freq ORDER BY sessions DESC LIMIT 100""",
                args).fetchall()
        return [dict(r) for r in rows]

    def csv(self, **flt):
        data = self.sessions(limit=100000, **flt)["items"]
        buf = io.StringIO()
        w = csv.writer(buf, delimiter=";")
        w.writerow(["inizio", "fine", "durata_s", "freq_mhz", "banco", "snr_max_db",
                    "rilevazioni", "modo", "info", "ascoltato"])
        for d in data:
            w.writerow([
                time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(d["start_ts"])),
                time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(d["end_ts"])),
                d["duration"], f"{d['freq'] / 1e6:.5f}", d["bank"] or "", d["max_snr"],
                d["hits"], d["mode"] or "",
                " ".join(f"{k}={v}" for k, v in d["info"].items() if k != "line"),
                "sì" if d["listened"] else "",
            ])
        return buf.getvalue()

    # --- chiamate (registro eventi) --------------------------------------
    def add_call(self, row):
        vals = tuple(row.get(k) for k in CALL_COLS)
        with self.lock:
            cur = self.db.execute(
                f"INSERT INTO calls({', '.join(CALL_COLS)}) VALUES ({', '.join('?' * len(CALL_COLS))})", vals)
            self._maybe_commit(force=True)
            return cur.lastrowid

    def calls(self, limit=300, offset=0, bank=None, freq=None, since=None, min_snr=None, q=None, tx=None):
        w, a = [], []
        if tx:
            w.append("c.tx=?"); a.append(str(tx))
        if freq:
            w.append("c.freq=?"); a.append(int(freq))
        if since:
            w.append("c.start_ts>=?"); a.append(float(since))
        if bank:
            w.append("s.bank=?"); a.append(bank)
        if q:
            w.append("(c.tg=? OR c.src=? OR c.callsign LIKE ? OR c.who LIKE ? OR c.tg_name LIKE ?)")
            a += [q, q, f"%{q}%", f"%{q}%", f"%{q}%"]
        where = (" WHERE " + " AND ".join(w)) if w else ""
        sql = f"FROM calls c LEFT JOIN sessions s ON s.id=c.session_id{where}"
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(f"SELECT c.*, s.bank AS bank {sql} ORDER BY c.start_ts DESC LIMIT ? OFFSET ?",
                                   a + [int(limit), int(offset)]).fetchall()
            total = self.db.execute(f"SELECT COUNT(*) {sql}", a).fetchone()[0]
        items = []
        for r in rows:
            d = dict(r)
            d["duration"] = round(d["end_ts"] - d["start_ts"], 1)
            items.append(d)
        return {"total": total, "items": items}

    def calls_csv(self, labels=None, **flt):
        data = self.calls(limit=200000, **flt)["items"]
        labels = labels or {}
        buf = io.StringIO()
        w = csv.writer(buf, delimiter=";")
        w.writerow(["inizio", "durata_s", "freq_mhz", "modo", "slot", "talkgroup", "nome_tg",
                    "id", "nominativo", "chi", "cifrata", "audio", "trasmettitore"])
        for d in data:
            w.writerow([time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(d["start_ts"])), d["duration"],
                        f"{d['freq'] / 1e6:.5f}", d["mode"] or "", d["slot"] or "", d["tg"] or "",
                        d["tg_name"] or "", d["src"] or "", d["callsign"] or "", d["who"] or "",
                        "sì" if d["enc"] else "", d["audio"] or "",
                        labels.get(d.get("tx") or "", f"TX {d['tx']}" if d.get("tx") else "")])
        return buf.getvalue()

    # --- ACARS ------------------------------------------------------------------
    def add_acars(self, m):
        with self.lock:
            cur = self.db.execute(
                f"INSERT INTO acars({', '.join(ACARS_COLS)}) VALUES ({', '.join('?' * len(ACARS_COLS))})",
                tuple(m.get(k) for k in ACARS_COLS))
            self._maybe_commit()
            return cur.lastrowid

    def _acars_where(self, since=None, q=None, label=None, freq=None, tail=None):
        w, a = [], []
        if since:
            w.append("ts>=?"); a.append(float(since))
        if label:
            w.append("label=?"); a.append(label)
        if freq:
            w.append("freq=?"); a.append(int(freq))
        if tail:
            w.append("tail=?"); a.append(tail)
        if q:
            w.append("(tail LIKE ? OR flight LIKE ? OR text LIKE ?)"); a += [f"%{q}%"] * 3
        return (" WHERE " + " AND ".join(w)) if w else "", a

    def acars(self, limit=300, offset=0, **flt):
        where, a = self._acars_where(**flt)
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(
                f"SELECT {', '.join(('id',) + ACARS_COLS[:-1])} FROM acars{where} ORDER BY ts DESC LIMIT ? OFFSET ?",
                a + [int(limit), int(offset)]).fetchall()
            total = self.db.execute(f"SELECT COUNT(*) FROM acars{where}", a).fetchone()[0]
        return {"total": total, "items": [dict(r) for r in rows]}

    def acars_aircraft(self, since=None):
        where, a = self._acars_where(since=since)
        cond = (where + " AND " if where else " WHERE ") + "tail IS NOT NULL AND tail<>''"
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(
                f"""SELECT tail, COUNT(*) AS msgs, MIN(ts) AS first_ts, MAX(ts) AS last_ts,
                           GROUP_CONCAT(DISTINCT flight) AS flights, MAX(level) AS max_level
                    FROM acars{cond} GROUP BY tail ORDER BY last_ts DESC LIMIT 200""", a).fetchall()
        return [dict(r) for r in rows]

    def acars_csv(self, **flt):
        data = self.acars(limit=500000, **flt)["items"]
        buf = io.StringIO()
        w = csv.writer(buf, delimiter=";")
        w.writerow(["data_ora", "freq_mhz", "livello_db", "modo", "label", "blocco", "ack",
                    "marche", "volo", "msg_n", "testo"])
        for d in data:
            w.writerow([time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(d["ts"])),
                        f"{d['freq'] / 1e6:.3f}" if d["freq"] else "", d["level"] if d["level"] is not None else "",
                        d["mode"] or "", d["label"] or "", d["block_id"] or "", d["ack"] or "",
                        d["tail"] or "", d["flight"] or "", d["msgno"] or "",
                        (d["text"] or "").replace("\r", " ").replace("\n", " | ")])
        return buf.getvalue()

    def clear_acars(self):
        with self.lock:
            self.db.execute("DELETE FROM acars")
            self._maybe_commit(force=True)

    # --- memoria del modo per frequenza (come DSDPlus impara le frequenze) --
    def learn_mode(self, freq, mode, now):
        with self.lock:
            row = self.db.execute("SELECT mode, hits FROM learned_modes WHERE freq=?", (freq,)).fetchone()
            if row and row[0] == mode:
                self.db.execute("UPDATE learned_modes SET hits=hits+1, ts=? WHERE freq=?", (now, freq))
            else:
                self.db.execute("INSERT OR REPLACE INTO learned_modes(freq, mode, hits, ts) VALUES (?,?,1,?)",
                                (freq, mode, now))
            self._maybe_commit()

    def learned_mode(self, freq):
        with self.lock:
            row = self.db.execute("SELECT mode FROM learned_modes WHERE freq=?", (freq,)).fetchone()
        return row[0] if row else None

    def forget_mode(self, freq):
        with self.lock:
            self.db.execute("DELETE FROM learned_modes WHERE freq=?", (freq,))
            self._maybe_commit(force=True)

    def learned_list(self):
        with self.lock:
            return [dict(r) for r in self.db.execute(
                "SELECT freq, mode, hits, ts FROM learned_modes ORDER BY freq").fetchall()]

    COLS = ("freq", "bank", "start_ts", "end_ts", "max_snr", "hits", "mode", "info", "listened")

    def export_rows(self):
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute("SELECT * FROM sessions ORDER BY start_ts").fetchall()
        out = []
        for r in rows:
            d = {k: r[k] for k in self.COLS}
            d["id"] = r["id"]
            d["info"] = json.loads(d["info"]) if d["info"] else {}
            out.append(d)
        return out

    def export_extra(self):
        with self.lock:
            calls = [dict(r) for r in self.db.execute("SELECT * FROM calls ORDER BY start_ts").fetchall()]
            acars = [dict(r) for r in self.db.execute(
                f"SELECT {', '.join(ACARS_COLS)} FROM acars ORDER BY ts").fetchall()]
        return {"calls": calls, "learned_modes": self.learned_list(), "acars": acars}

    def import_rows(self, rows):
        """Sostituisce il registro con le sessioni del backup."""
        data = []
        for d in rows:
            freq = int(d["freq"]); st = float(d["start_ts"]); en = float(d.get("end_ts", st))
            info = d.get("info") or {}
            data.append((freq, str(d.get("bank") or "")[:40], st, en,
                         float(d["max_snr"]) if d.get("max_snr") is not None else None,
                         int(d.get("hits") or 1), (str(d["mode"])[:12] if d.get("mode") else None),
                         json.dumps(info, ensure_ascii=False) if info else None,
                         int(bool(d.get("listened")))))
        old_ids = [d.get("id") for d in rows]
        idmap = {}
        with self.lock:
            self.db.execute("DELETE FROM sessions")
            self.db.execute("DELETE FROM calls")
            for oid, row in zip(old_ids, data):
                cur = self.db.execute(
                    "INSERT INTO sessions(freq, bank, start_ts, end_ts, max_snr, hits, mode, info, listened)"
                    " VALUES (?,?,?,?,?,?,?,?,?)", row)
                if oid is not None:
                    idmap[oid] = cur.lastrowid
            self.open.clear()
            self._maybe_commit(force=True)
        return len(data), idmap

    def import_extra(self, extra, idmap):
        n = 0
        with self.lock:
            for c in extra.get("calls") or []:
                c = dict(c)
                c["session_id"] = idmap.get(c.get("session_id"))
                c["freq"] = int(c["freq"]); c["start_ts"] = float(c["start_ts"])
                c["end_ts"] = float(c.get("end_ts", c["start_ts"]))
                self.db.execute(
                    f"INSERT INTO calls({', '.join(CALL_COLS)}) VALUES ({', '.join('?' * len(CALL_COLS))})",
                    tuple(c.get(k) for k in CALL_COLS))
                n += 1
            if extra.get("acars") is not None:
                self.db.execute("DELETE FROM acars")
                for m in extra["acars"]:
                    self.db.execute(
                        f"INSERT INTO acars({', '.join(ACARS_COLS)}) VALUES ({', '.join('?' * len(ACARS_COLS))})",
                        tuple(m.get(k) for k in ACARS_COLS))
            for m in extra.get("learned_modes") or []:
                self.db.execute("INSERT OR REPLACE INTO learned_modes(freq, mode, hits, ts) VALUES (?,?,?,?)",
                                (int(m["freq"]), str(m["mode"])[:12], int(m.get("hits", 1)), m.get("ts")))
            self._maybe_commit(force=True)
        return n

    def prune(self, keep_days):
        """Cancella sessioni, chiamate e messaggi ACARS più vecchi di keep_days giorni
        (le sessioni ancora aperte restano). Restituisce quante righe ha tolto per tabella."""
        cutoff = time.time() - float(keep_days) * 86400
        with self.lock:
            open_ids = [o["sid"] for o in self.open.values()]
            q = "DELETE FROM sessions WHERE end_ts < ?"
            if open_ids:
                q += f" AND id NOT IN ({','.join('?' * len(open_ids))})"
            n_s = self.db.execute(q, (cutoff, *open_ids)).rowcount
            n_c = self.db.execute("DELETE FROM calls WHERE end_ts < ?", (cutoff,)).rowcount
            n_a = self.db.execute("DELETE FROM acars WHERE ts < ?", (cutoff,)).rowcount
            self._maybe_commit(force=True)
            if n_s + n_c + n_a:
                self.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        return {"sessions": n_s, "calls": n_c, "acars": n_a}

    def clear(self):
        with self.lock:
            self.db.execute("DELETE FROM sessions")
            self.db.execute("DELETE FROM calls")
            self.open.clear()
            self._maybe_commit(force=True)
