"""Impronta dei trasmettitori: chi sta trasmettendo, anche senza identificativo.

Ogni radio ha caratteristiche proprie e misurabili:
- lo scostamento del suo oscillatore dalla frequenza nominale (decine o centinaia di Hz, stabile nel tempo);
- il tono subaudio CTCSS (o nessuno);
- la deviazione della modulazione (il guadagno del microfono);
- il livello con cui arriva (dipende da dove si trova).
Il DMR aggiunge il codice colore e, quando si decodifica, l'ID di chi trasmette.

TxMeter misura queste caratteristiche durante una trasmissione, dall'uscita del discriminatore FM della catena
d'ascolto. TxBook raggruppa le trasmissioni di ogni frequenza in trasmettitori, impara gli ID associati e
corregge da solo la deriva lenta della chiavetta, che sposterebbe tutti gli scostamenti insieme.
"""

import math

import numpy as np

from . import dsp

FS = 48_000                     # frequenza del discriminatore (CHAN_FS)
FS_LO = 1_000                   # banda bassa (CTCSS)

CTCSS = (67.0, 69.3, 71.9, 74.4, 77.0, 79.7, 82.5, 85.4, 88.5, 91.5, 94.8, 97.4, 100.0, 103.5, 107.2, 110.9,
         114.8, 118.8, 123.0, 127.3, 131.8, 136.5, 141.3, 146.2, 151.4, 156.7, 159.8, 162.2, 165.5, 167.9,
         171.3, 173.8, 177.3, 179.9, 183.5, 186.2, 189.9, 192.8, 196.6, 199.5, 203.5, 206.5, 210.7, 218.1,
         225.7, 229.1, 233.6, 241.8, 250.3, 254.1)

MIN_S = 1.5                     # secondi di segnale prima di una misura utilizzabile


class TxMeter:
    """Misure di una trasmissione. feed() a ogni blocco con il segnale presente."""

    def __init__(self, analog=True):
        self.analog = analog
        self.lo = dsp.DecimatingFIR(dsp.lowpass(280, FS, 255), FS // FS_LO, np.float32)
        self.vb = dsp.DecimatingFIR(dsp.lowpass(3000, FS, 63), 4, np.float32)      # voce, a 12 kS/s
        self.n = 0
        self.sum = 0.0                  # somma pesata dello scostamento (Hz)
        self.wsum = 0.0
        self.lowbuf = []                # banda bassa a 1 kS/s per il CTCSS (gli ultimi 8 s)
        self.voice_pk = []              # picchi della voce per blocco
        self.levels = []

    @property
    def seconds(self):
        return self.n / FS

    def feed(self, d, level_db=None, afc_hz=0.0, y=None):
        """d: discriminatore (radianti/campione a 48 kS/s) di un blocco con segnale.
        afc_hz: correzione AFC in vigore (modi digitali: il mixer ha già tolto quella parte dello scostamento).
        y: campioni complessi del canale; se dati, la media è pesata sulla potenza come nell'AFC, così le pause
        dei segnali a divisione di tempo (DMR in diretta) non spostano la stima."""
        if d is None or len(d) == 0:
            return
        d = np.asarray(d, dtype=np.float32)
        self.n += len(d)
        hz = FS / (2 * math.pi)
        if y is not None and len(y) >= len(d):
            w = np.abs(y[-len(d):]).astype(np.float64) ** 2
            ws = float(w.sum())
            if ws > 0:
                m = float(np.dot(w, d)) / ws
                self.sum += (m * hz + afc_hz) * len(d)
                self.wsum += len(d)
        else:
            self.sum += float(d.sum(dtype=np.float64)) * hz + afc_hz * len(d)
            self.wsum += len(d)
        lo = self.lo.process(d)
        if self.analog and len(lo):
            self.lowbuf.append(lo)
            while len(self.lowbuf) > 1 and sum(len(x) for x in self.lowbuf) - len(self.lowbuf[0]) >= 8 * FS_LO:
                self.lowbuf.pop(0)
        if self.analog:
            v = self.vb.process(d)
            if len(v):
                v = v - float(v.mean())
                # picco della voce nel blocco (99° percentile), in Hz di deviazione
                self.voice_pk.append(float(np.percentile(np.abs(v), 99)) * FS / (2 * math.pi))
        if level_db is not None and math.isfinite(level_db):
            self.levels.append(float(level_db))

    def offset_hz(self):
        return self.sum / self.wsum if self.wsum else None

    def ctcss(self):
        """Tono CTCSS (Hz) o None. DFT a frequenza esatta su tutta la banda bassa raccolta."""
        if not self.lowbuf:
            return None
        x = np.concatenate(self.lowbuf).astype(np.float64)
        if len(x) < FS_LO:                      # almeno 1 s: tra due toni vicini ci sono 2,4 Hz
            return None
        x = x - x.mean()
        w = np.hanning(len(x))
        t = np.arange(len(x)) / FS_LO
        xw = x * w
        p = np.array([abs(np.dot(xw, np.exp(-2j * math.pi * f * t))) ** 2 for f in CTCSS])
        k = int(np.argmax(p))
        # riferimento di rumore: la banda tra 60 e 260 Hz lontano dai toni misurati, in passi di 0,7 Hz
        grid = np.arange(60.0, 262.0, 0.7)
        far = grid[np.min(np.abs(grid[:, None] - np.array(CTCSS)[None, :]), axis=1) > 1.6]
        pn = np.array([abs(np.dot(xw, np.exp(-2j * math.pi * f * t))) ** 2 for f in far[::3]])
        noise = float(np.median(pn)) + 1e-30
        # deve stare 15 dB sopra il rumore e 6 dB sopra il tono vicino (i toni distano 2,4-4 Hz)
        nb = [p[j] for j in (k - 1, k + 1) if 0 <= j < len(p)]
        if p[k] > 30.0 * noise and (not nb or p[k] > 4.0 * max(nb)):
            return CTCSS[k]
        return None

    def deviation_khz(self):
        if len(self.voice_pk) < 3:
            return None
        return float(np.percentile(self.voice_pk, 80)) / 1000.0

    def level(self):
        return float(np.median(self.levels)) if self.levels else None

    def result(self):
        if self.seconds < MIN_S:
            return None
        r = {"off_hz": round(self.offset_hz(), 1), "secs": round(self.seconds, 1)}
        if self.analog:
            r["ctcss"] = self.ctcss()
            # assenza del tono «certa» solo con abbastanza segnale: 2,5 s con modulazione presente
            r["ctcss_sure"] = r["ctcss"] is not None or (self.seconds >= 2.5 and len(self.voice_pk) >= 10)
            dv = self.deviation_khz()
            if dv is not None:
                r["dev_khz"] = round(dv, 2)
        lv = self.level()
        if lv is not None:
            r["lvl"] = round(lv, 1)
        return r


class TxBook:
    """Trasmettitori riconosciuti, per frequenza. Stato serializzabile (dict) per salvarlo."""

    SIG_F = 8.0         # Hz: variazione della radio tra una trasmissione e l'altra (la misura si aggiunge in _sig_f)
    SIG_L = 9.0         # dB: il livello cambia con la propagazione e se la stazione si sposta
    SIG_D = 0.5         # kHz: la deviazione dipende anche da chi parla e da quanto forte
    MATCH = 3.2         # distanza massima per riconoscere un trasmettitore noto

    def __init__(self, state=None):
        st = state or {}
        self.tx = st.get("tx", [])          # [{id, freq, off, ctcss, dev, lvl, n, first, last, ids{}, cc, name}]
        self.next_id = st.get("next_id", 1)
        self.drift_ppm = st.get("drift_ppm", 0.0)   # deriva comune della chiavetta stimata dai riconoscimenti sicuri

    def state(self):
        return {"tx": self.tx, "next_id": self.next_id, "drift_ppm": self.drift_ppm}

    # --- confronto -----------------------------------------------------------------
    def _dist(self, t, m):
        pen = 0.0
        if self._analog(m) and t.get("ctcss") != m.get("ctcss"):
            if (t.get("ctcss") is not None and m.get("ctcss") is not None) or \
                    (m.get("ctcss_sure") and t.get("ctcss_sure", True)):
                return math.inf             # toni diversi, o tono certo da una parte e assenza certa dall'altra
            pen = 2.0                       # tono sentito solo da una parte (può sfuggire con segnale debole)
        if m.get("cc") is not None and t.get("cc") is not None and m["cc"] != t["cc"]:
            return math.inf
        src = m.get("src")
        if src and t.get("ids"):
            top = max(t["ids"], key=t["ids"].get)
            if top != src and t["ids"][top] >= 2:
                return math.inf             # questo trasmettitore ha già un altro ID, visto più volte
        d2 = ((m["off_hz"] - t["off"]) / self._sig_f(m)) ** 2 + pen ** 2
        if m.get("dev_khz") is not None and t.get("dev") is not None:
            d2 += ((m["dev_khz"] - t["dev"]) / self.SIG_D) ** 2
        if m.get("lvl") is not None and t.get("lvl") is not None:
            d2 += ((m["lvl"] - t["lvl"]) / self.SIG_L) ** 2
        return math.sqrt(d2)

    def _sig_f(self, m):
        """Incertezza dello scostamento: la radio varia di qualche Hz tra una volta e l'altra; la misura è
        precisa a circa 4 Hz in FM, mentre nel digitale dipende dai simboli trasmessi e migliora con la durata
        (circa 12 Hz con 1,5 s di segnale, pochi Hz dopo 10 s)."""
        secs = max(float(m.get("secs") or MIN_S), MIN_S)
        meas = 4.0 if self._analog(m) else 13.0 * math.sqrt(MIN_S / secs)
        return math.sqrt(self.SIG_F ** 2 + meas ** 2)

    @staticmethod
    def _analog(m):
        return m.get("cc") is None and "dev_khz" in m

    def _corrected(self, freq, m):
        m = dict(m)
        m["off_hz"] = m["off_hz"] - self.drift_ppm * freq / 1e6
        return m

    def candidates(self, freq, m, tol_hz=6000):
        """Confronto sulla frequenza assoluta della portante: vale anche se si sintonizza un po' a lato."""
        mm = self._corrected(freq, m)
        out = []
        for t in self.tx:
            if abs(t["freq"] - freq) <= tol_hz:
                rel = dict(mm, off_hz=mm["off_hz"] + freq - t["freq"])
                out.append((self._dist(t, rel), t))
        out.sort(key=lambda x: x[0])
        return out, mm

    def guess(self, freq, m):
        """Riconoscimento senza imparare (in diretta). (trasmettitore o None, distanza, sicurezza 0-1)."""
        c, _mm = self.candidates(freq, m)
        if not c or c[0][0] > self.MATCH:
            return None, (c[0][0] if c else None), 0.0
        best = c[0][0]
        second = c[1][0] if len(c) > 1 else math.inf
        conf = max(0.0, min(1.0, 1.0 - best / self.MATCH)) * (1.0 if second > 2 * best + 1 else 0.6)
        return c[0][1], best, round(conf, 2)

    def learn(self, freq, m, now):
        """Fine trasmissione: assegna al trasmettitore noto più vicino o ne crea uno nuovo."""
        c, mm = self.candidates(freq, m)
        if c and c[0][0] <= self.MATCH:
            t, dist = c[0][1], c[0][0]
            k = 1.0 / min(t["n"] + 1, 8)        # media mobile: le ultime ~8 trasmissioni contano di più
            resid = mm["off_hz"] + freq - t["freq"] - t["off"]
            t["off"] += k * resid
            for key, mk in (("dev", "dev_khz"), ("lvl", "lvl")):
                if mm.get(mk) is not None:
                    t[key] = mm[mk] if t.get(key) is None else t[key] + k * (mm[mk] - t[key])
            t["n"] += 1
            t["last"] = now
            if mm.get("ctcss_sure") and not t.get("ctcss_sure"):
                t["ctcss_sure"] = True
                t["ctcss"] = mm.get("ctcss")
            # riconoscimento sicuro (tono o ID che confermano, trasmettitore già visto più volte): il residuo
            # dello scostamento misura la deriva comune della chiavetta
            if t["n"] >= 3 and dist < 1.5:
                self.drift_ppm += 0.15 * (resid / (freq / 1e6))
        else:
            t = {"id": self.next_id, "freq": int(freq), "off": mm["off_hz"], "ctcss": mm.get("ctcss"),
                 "ctcss_sure": bool(mm.get("ctcss_sure")),
                 "dev": mm.get("dev_khz"), "lvl": mm.get("lvl"), "cc": mm.get("cc"), "n": 1,
                 "first": now, "last": now, "ids": {}, "name": ""}
            self.next_id += 1
            self.tx.append(t)
            dist = None
        if mm.get("src"):
            t["ids"][str(mm["src"])] = t["ids"].get(str(mm["src"]), 0) + 1
        return t, dist

    def likely_id(self, t):
        """ID più visto per questo trasmettitore (per proporlo quando l'ID non si decodifica)."""
        if not t or not t.get("ids"):
            return None
        top = max(t["ids"], key=t["ids"].get)
        tot = sum(t["ids"].values())
        return top if t["ids"][top] >= 2 and t["ids"][top] / tot >= 0.8 else None

    def label(self, t):
        return t.get("name") or f"TX {t['id']}"
