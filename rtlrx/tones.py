"""Toni e segnalazioni delle chiamate FM: CTCSS, DCS, DTMF e chiamate selettive a cinque toni (CCIR, ZVEI, EEA).

Si lavora sull'uscita del discriminatore (in hertz di deviazione), prima del filtro passa-alto dell'audio che
toglie proprio i subtoni. Due rami: 8 kS/s per DTMF e selettive (300-3400 Hz) e 1 kS/s per CTCSS e DCS (sotto i
300 Hz). Ogni riconoscimento chiede conferme ripetute, perché la voce e il rumore non vanno scambiati per toni.
"""

import numpy as np

from . import dsp

# toni CTCSS (EIA/TIA-603), in Hz
CTCSS = (67.0, 69.3, 71.9, 74.4, 77.0, 79.7, 82.5, 85.4, 88.5, 91.5, 94.8, 97.4, 100.0, 103.5, 107.2, 110.9,
         114.8, 118.8, 123.0, 127.3, 131.8, 136.5, 141.3, 146.2, 151.4, 156.7, 159.8, 162.2, 165.5, 167.9, 171.3,
         173.8, 177.3, 179.9, 183.5, 186.2, 189.9, 192.8, 196.6, 199.5, 203.5, 206.5, 210.7, 218.1, 225.7, 229.1,
         233.6, 241.8, 250.3, 254.1)

# codici DCS ufficiali (ottali)
DCS_CODES = tuple(int(c, 8) for c in (
    "023 025 026 031 032 036 043 047 051 053 054 065 071 072 073 074 114 115 116 122 125 131 132 134 143 145 "
    "152 155 156 162 165 172 174 205 212 223 225 226 243 244 245 246 251 252 255 261 263 265 266 271 274 306 "
    "311 315 325 331 332 343 346 351 356 364 365 371 411 412 413 423 431 432 445 446 452 454 455 462 464 465 "
    "466 503 506 516 523 526 532 546 565 606 612 624 627 631 632 654 662 664 703 712 723 731 732 734 743 754"
).split())

DTMF_ROWS = (697.0, 770.0, 852.0, 941.0)
DTMF_COLS = (1209.0, 1336.0, 1477.0, 1633.0)
DTMF_KEYS = ("123A", "456B", "789C", "*0#D")

# selettive a cinque toni: frequenza di ogni cifra (E = ripetizione della cifra precedente) e durata nominale
_CCIR_F = {"1": 1124, "2": 1197, "3": 1275, "4": 1358, "5": 1446, "6": 1540, "7": 1640, "8": 1747, "9": 1860,
           "0": 1981, "A": 2400, "B": 930, "C": 2247, "D": 991, "E": 2110}
_ZVEI_D = {"1": 1060, "2": 1160, "3": 1270, "4": 1400, "5": 1530, "6": 1670, "7": 1830, "8": 2000, "9": 2200,
           "0": 2400}
SELCALL = (
    ("CCIR-1", _CCIR_F, 100),
    ("CCIR-2", _CCIR_F, 70),
    ("ZVEI1", dict(_ZVEI_D, A=2800, B=810, C=970, D=885, E=2600, F=680), 70),
    ("ZVEI2", dict(_ZVEI_D, A=885, B=810, C=740, D=680, E=970, F=2600), 70),
    ("ZVEI3", {"1": 970, "2": 1060, "3": 1160, "4": 1270, "5": 1400, "6": 1530, "7": 1670, "8": 1830, "9": 2000,
               "0": 2200, "A": 885, "E": 2400}, 70),
    ("EEA", dict((k, v) for k, v in _CCIR_F.items() if k.isdigit() or k == "E"), 40),
)


def _golay(data12):
    """Parola Golay (23,12) del DCS: 12 bit di dati in basso, 11 di controllo in alto (polinomio 0xC75)."""
    c = data12 & 0xFFF
    for _ in range(12):
        if c & 1:
            c ^= 0xC75
        c >>= 1
    return (data12 & 0xFFF) | (c << 12)


def dcs_word(code):
    """Parola di 23 bit trasmessa per un codice DCS (ottale): 9 bit del codice, «100», 11 di controllo;
    il primo bit trasmesso è il meno significativo."""
    return _golay(0x800 | code)


_POP = np.array([bin(i).count("1") for i in range(1 << 12)], np.uint8)


def _popcount(x):
    return _POP[x & 0xFFF] + _POP[(x >> 12) & 0xFFF]


class _DCSTable:
    def __init__(self):
        words, names = [], []
        for code in DCS_CODES:
            w = dcs_word(code)
            words += [w, (~w) & 0x7FFFFF]
            names += [f"{code:03o}N", f"{code:03o}I"]
        self.words = np.array(words, np.int64)
        self.names = names


_DCS = _DCSTable()


class _Hist:
    """Vista per indice assoluto sugli ultimi blocchi DTMF."""
    def __init__(self, lst, base):
        self.lst, self.base = lst, base

    def __getitem__(self, i):
        return self.lst[i - self.base]


class ToneDecoder:
    FS = 48_000
    CT_WIN = 1.0           # secondi analizzati per CTCSS e DCS
    CT_HOP = 0.5

    def __init__(self, fs=48_000):
        if fs != self.FS:
            raise ValueError("ToneDecoder lavora a 48 kS/s")
        self.d8 = dsp.DecimatingFIR(dsp.lowpass(3400, 48_000, 95), 6, np.float32)
        # 300 Hz con fianco ripido: resta tutta la banda della voce (serve a riconoscerla) e i subtoni spariscono
        self.hp8 = dsp.DecimatingFIR(dsp.highpass(320, 8_000, 255), 1, np.float32)
        self.d1 = dsp.DecimatingFIR(dsp.lowpass(300, 8_000, 255), 8, np.float32)
        self.reset()

    def reset(self):
        """Nuova chiamata: si dimentica tutto (i filtri tengono solo pochi millisecondi di storia)."""
        self.sub = np.zeros(0, np.float32)        # 1 kS/s
        self.sub_new = 0
        self.au = np.zeros(0, np.float32)         # 8 kS/s, passa-alto
        self.t8 = 0                               # campioni a 8 kS/s già analizzati (per i tempi)
        self.ct_last, self.ct_votes, self.ct_n = None, {}, 0
        self.dcs_last, self.dcs_votes = None, {}
        self.dtmf, self.dtmf_hist, self.dtmf_runinfo, self.dtmf_base = "", [], None, 0
        self.sel_runs, self.sel_cur, self.selcalls = [], None, []
        self.sel_bad = 0
        self._dtmf_off = self._sel_off = 0

    # --- ingresso -------------------------------------------------------------------------------------
    def process(self, d):
        """d: uscita del discriminatore a 48 kS/s (radianti per campione), solo a squelch aperto."""
        hz = np.asarray(d, np.float32) * np.float32(self.FS / (2 * np.pi))
        a8 = self.d8.process(hz)
        self.sub = np.concatenate([self.sub, self.d1.process(a8)])[-int(1.5 * 1000):]
        self.sub_new += len(a8) // 8
        if self.sub_new >= self.CT_HOP * 1000 and len(self.sub) >= self.CT_WIN * 1000:
            self.sub_new = 0
            x = self.sub[-int(self.CT_WIN * 1000):]
            self._ctcss(x)
            self._dcs(x)
        self.au = np.concatenate([self.au, self.hp8.process(a8)])
        self._dtmf_frames()
        self._sel_frames()

    # --- CTCSS ------------------------------------------------------------------------------------------
    def _ctcss(self, x):
        x = x - x.mean()
        n = 8192
        X = np.abs(np.fft.rfft(x * np.hanning(len(x)), n)) ** 2
        f = np.fft.rfftfreq(n, 1e-3)
        band = (f >= 60) & (f <= 260)
        idx = np.flatnonzero(band)
        k = idx[np.argmax(X[idx])]
        a, b, c = np.log(X[k - 1:k + 2] + 1e-30)
        fk = f[k] + 0.5 * (a - c) / (a - 2 * b + c) * (f[1] - f[0])
        near = np.abs(f - fk) < 5
        noise = float(np.median(X[band & ~near])) + 1e-30
        tone = None
        self.ct_n += 1
        # un subtono è una riga sola che porta quasi tutta l'energia sotto i 260 Hz (il picco di una sinusoide
        # pura con questa finestra vale circa -11 dB del totale): la voce residua e le righe del DCS restano
        # sotto -16 dB anche quando spiccano molto sul fondo
        if 10 * np.log10(X[k] / noise) >= 20 and X[k] >= 0.035 * X[band].sum():
            i = int(np.argmin([abs(fk - t) for t in CTCSS]))
            gap = min(abs(CTCSS[i] - CTCSS[j]) for j in (i - 1, i + 1) if 0 <= j < len(CTCSS))
            if abs(fk - CTCSS[i]) <= min(0.6, gap / 3):
                tone = CTCSS[i]
        if tone is not None and tone == self.ct_last:
            self.ct_votes[tone] = self.ct_votes.get(tone, 0) + 1
        self.ct_last = tone

    # --- DCS --------------------------------------------------------------------------------------------
    def _dcs(self, x):
        lo, hi = np.percentile(x, (10, 90))
        if hi - lo < 50:            # meno di ±25 Hz: niente dati sotto la voce
            return
        y = x - 0.5 * (lo + hi)
        cs = np.concatenate([[0.0], np.cumsum(y)])
        spb = 1000.0 / 134.4
        nb = int((len(y) - spb) / spb) - 1
        best = None
        for ph in np.arange(0.0, spb, spb / 8):
            s0 = ph + np.arange(nb) * spb + 0.2 * spb
            s1 = s0 + 0.6 * spb
            v = np.interp(s1, np.arange(len(cs)), cs) - np.interp(s0, np.arange(len(cs)), cs)
            bits = (v > 0).astype(np.int64)
            if len(bits) < 23 * 3:
                return
            win = np.lib.stride_tricks.sliding_window_view(bits, 23) @ (1 << np.arange(23, dtype=np.int64))
            dist = _popcount(win[:, None] ^ _DCS.words[None, :])
            hit = dist <= 1
            for j in np.flatnonzero(hit.any(axis=0)):
                pos = np.flatnonzero(hit[:, j])
                # stesso codice a distanza di 23 bit esatti: la parola si ripete, il rumore no
                m = max(int(np.sum((pos - p) % 23 == 0)) for p in pos)
                # a parità di conferme il nome «normale»: 023N e 047I sono lo stesso segnale
                key = (m, _DCS.names[j].endswith("N"))
                if m >= 3 and (best is None or key > best[0]):
                    best = (key, _DCS.names[j])
        code = best[1] if best else None
        if code is not None and code == self.dcs_last:
            self.dcs_votes[code] = self.dcs_votes.get(code, 0) + 1
        self.dcs_last = code

    # --- DTMF -------------------------------------------------------------------------------------------
    _N = 205
    _HOP = 102
    _fr = np.array(DTMF_ROWS + DTMF_COLS)
    # tre frequenze per tono (nominale e ±1,5%): un tono fuori di poco non perde energia tra un filtro e l'altro
    _fq = (_fr[None, :] * np.array([0.985, 1.0, 1.015])[:, None]).ravel()
    _basis = np.exp(-2j * np.pi * _fq[:, None] * np.arange(205)[None, :] / 8000.0)

    def _dtmf_frames(self):
        N, H = self._N, self._HOP
        while len(self.au) - self._dtmf_pos() >= N:
            p = self._dtmf_pos()
            blk = self.au[p:p + N].astype(np.float64)
            self._dtmf_off = p + H
            e = float(np.dot(blk, blk))
            key = None
            if e > N * 50.0 ** 2:      # almeno 50 Hz di deviazione efficace
                p3 = (np.abs(self._basis @ blk) ** 2 * (2.0 / N) / e).reshape(3, 8)
                best = np.argmax(p3, axis=0)            # quale delle tre frequenze di ogni tono
                pw = p3.max(axis=0)
                r, c = int(np.argmax(pw[:4])), int(np.argmax(pw[4:]))
                pr, pc = pw[r], pw[4 + c]
                others_r = np.delete(pw[:4], r).max()
                others_c = np.delete(pw[4:], c).max()
                if (pr + pc >= 0.65 and 0.12 <= pr / pc <= 6.3 and pr >= 6 * others_r and pc >= 6 * others_c
                        and self._dtmf_exact(blk, r, best[r]) and self._dtmf_exact(blk, 4 + c, best[4 + c])):
                    key = DTMF_KEYS[r][c]
            self._dtmf_key(key, e)
        self._trim()

    def _dtmf_exact(self, blk, i, j):
        """Il tono è proprio quello (entro il 2%, il DTMF ammette l'1,5%)? Lo dice lo sfasamento tra le due
        metà del blocco, misurato sul filtro più vicino: una formante della voce o un'armonica capitata vicino
        di solito è più lontana."""
        b = self._basis[j * 8 + i]
        h = len(blk) // 2
        g1 = np.dot(b[:h], blk[:h])
        g2 = np.dot(b[h:2 * h], blk[h:2 * h])
        f = self._fq[j * 8 + i] + np.angle(g2 * np.conj(g1)) / (2 * np.pi * h) * 8000.0
        return abs(f - self._fr[i]) <= 0.02 * self._fr[i]

    def _dtmf_pos(self):
        return getattr(self, "_dtmf_off", 0)

    def _dtmf_key(self, key, e=0.0):
        """Una cifra vale se si vede in almeno due blocchi di fila (38 ms) ed è isolata: prima e dopo, a un
        blocco di distanza, c'è silenzio, un'altra cifra o l'inizio della chiamata. Una formante della voce che
        per un attimo somiglia a una coppia DTMF ha invece voce attorno."""
        h = self.dtmf_hist
        h.append((key, e))
        if len(h) > 12:             # bastano gli ultimi blocchi: gli indici restano quelli della chiamata
            del h[0]
            self.dtmf_base += 1
        n = self.dtmf_base + len(h) - 1
        h = _Hist(h, self.dtmf_base)
        run = self.dtmf_runinfo
        if run is not None and run["end"] is None and key != run["key"]:
            run["end"] = n                              # primo blocco dopo la cifra
        if run is not None and run["end"] is not None and n >= run["end"] + 2:
            # entro due blocchi (25 ms) dalla fine: un blocco di silenzio o la cifra seguente
            after = [h[i] for i in range(run["end"], run["end"] + 3)]
            quiet_after = any(k not in (None, run["key"]) or ee < 0.4 * run["e"] for k, ee in after)
            if run["quiet_before"] and quiet_after and len(self.dtmf) < 40:
                self.dtmf += run["key"]
            self.dtmf_runinfo = run = None
        if key is not None and (run is None) and n >= 1 and h[n - 1][0] == key:
            i0 = n - 1                                  # due blocchi uguali: inizia una cifra
            if i0 >= 2 and h[i0 - 1][0] == key:
                return                                  # è il seguito di una cifra già considerata
            ek = 0.5 * (h[i0][1] + h[n][1])
            before = [h[i] for i in range(max(self.dtmf_base, i0 - 3), i0)]
            qb = len(before) < 3 or any(k not in (None, key) or ee < 0.4 * ek for k, ee in before)
            self.dtmf_runinfo = {"key": key, "e": ek, "quiet_before": qb, "end": None}

    # --- selettive --------------------------------------------------------------------------------------
    _W = 160            # 20 ms
    _SH = 40            # 5 ms
    _NF = 1024

    def _sel_frames(self):
        W, S = self._W, self._SH
        p0 = getattr(self, "_sel_off", 0)
        n = (len(self.au) - p0 - W) // S + 1
        if n <= 0:
            return
        fr = np.lib.stride_tricks.sliding_window_view(self.au[p0:p0 + (n - 1) * S + W], W)[::S]
        self._sel_off = p0 + n * S
        X = np.abs(np.fft.rfft(fr * np.hanning(W), self._NF, axis=1)) ** 2
        f = np.fft.rfftfreq(self._NF, 1 / 8000.0)
        band = (f >= 600) & (f <= 3000)
        wide = (f >= 300) & (f <= 3400)
        idx = np.flatnonzero(band)
        lvl = np.sqrt(np.mean(fr * fr, axis=1))
        for i in range(n):
            k = idx[np.argmax(X[i, idx])]
            tot = X[i, wide].sum() + 1e-30
            pk = X[i, max(0, k - 13):k + 14].sum()       # lobo principale della finestra di 20 ms: ±100 Hz
            freq = None
            if lvl[i] > 50.0 and pk / tot >= 0.8:
                a, b, c = np.log(X[i, k - 1:k + 2] + 1e-30)
                freq = f[k] + 0.5 * (a - c) / (a - 2 * b + c) * (f[1] - f[0])
            self._sel_step(freq)
        self._trim()

    def _sel_step(self, freq):
        t = self.t8
        self.t8 += self._SH
        cur = self.sel_cur
        if freq is not None and cur is not None and abs(freq - cur["f"]) <= 0.015 * cur["f"]:
            cur["n"] += 1
            cur["f"] += (freq - cur["f"]) / cur["n"]
            self.sel_bad = 0
            return
        if cur is not None:
            self._sel_close(cur)
            self.sel_cur = None
        if freq is not None:
            self.sel_cur = {"f": freq, "n": 1, "t": t}
            self.sel_bad = 0
        else:
            self.sel_bad += 1
            if self.sel_bad * self._SH > 0.030 * 8000:
                self._sel_flush()

    def _sel_close(self, run):
        # durata: le finestre a cavallo di due toni vicini sembrano ancora pure, la metà della finestra compensa
        dur = ((run["n"] - 1) * self._SH + self._W / 2) / 8.0      # ms
        if dur < 25:
            return              # passaggio tra due toni (o un fischio): non chiude la sequenza
        if dur <= 150:
            if self.sel_runs:
                last = self.sel_runs[-1]
                gap = (run["t"] - last["end"]) / 8.0
                if gap <= 25 and abs(run["f"] - last["f"]) <= 0.015 * last["f"]:
                    # stesso tono spezzato da un buco (evanescenza, scatto del rumore): nelle selettive due
                    # toni uguali di fila non ci sono mai (si usa la ripetizione), quindi è uno solo
                    end = run["t"] + (run["n"] - 1) * self._SH + self._W // 2
                    last["f"] = (last["f"] * last["n"] + run["f"] * run["n"]) / (last["n"] + run["n"])
                    last["n"] += run["n"]
                    last["dur"] = (end - last["t"]) / 8.0
                    last["end"] = end
                    if last["dur"] > 150:
                        self._sel_flush()
                    return
                if gap > 30:
                    self._sel_flush()
            run["dur"] = dur
            run["end"] = run["t"] + (run["n"] - 1) * self._SH + self._W // 2
            self.sel_runs.append(run)
        else:
            self._sel_flush()

    def _sel_flush(self):
        runs, self.sel_runs = self.sel_runs, []
        # almeno cinque toni (il formato di gran lunga più usato): una sequenza a cui un'evanescenza ha
        # mangiato il primo o l'ultimo tono non diventa un numero sbagliato
        if len(runs) < 5:
            return
        durs = np.array([r["dur"] for r in runs[1:]])       # il primo tono può essere più lungo
        med = float(np.median(durs))
        if np.any(np.abs(durs - med) > 0.3 * med + 8):
            return
        best = None
        for name, table, nominal in SELCALL:
            if not (0.6 * nominal <= med <= 1.4 * nominal):
                continue
            digits, err = [], 0.0
            for r in runs:
                d, ft = min(table.items(), key=lambda kv: abs(kv[1] - r["f"]))
                e = abs(ft - r["f"]) / ft
                if e > 0.02:
                    break
                digits.append(d)
                err += e
            else:
                # a parità di frequenze vince la tabella che legge tutto come cifre (E è la ripetizione)
                letters = sum(1 for i, d in enumerate(digits) if not d.isdigit() and (d != "E" or i == 0))
                score = letters + (err / len(runs)) + abs(med - nominal) / nominal * 0.01
                if best is None or score < best[0]:
                    best = (score, name, digits)
        if best is None:
            return
        out = []
        for d in best[2]:
            out.append(out[-1] if d == "E" and out else d)
        name = best[1]
        if name == "ZVEI1" and "E" not in best[2] and all(d.isdigit() for d in best[2]):
            name = "ZVEI"           # senza il tono di ripetizione ZVEI1 e ZVEI2 non si distinguono
        txt = f"{name} {''.join(out)}"
        if txt not in self.selcalls and len(self.selcalls) < 6:
            self.selcalls.append(txt)

    def _trim(self):
        """Tiene nel buffer a 8 kS/s solo ciò che serve ancora a DTMF e selettive."""
        keep = min(self._dtmf_pos(), getattr(self, "_sel_off", 0))
        if keep > 4096:
            self.au = self.au[keep:]
            self._dtmf_off = self._dtmf_pos() - keep
            self._sel_off = getattr(self, "_sel_off", 0) - keep

    # --- risultati --------------------------------------------------------------------------------------
    def finish(self):
        """Chiude le selettive in corso (fine della chiamata)."""
        if self.sel_cur is not None:
            self._sel_close(self.sel_cur)
            self.sel_cur = None
        self._sel_flush()

    def result(self):
        out = {}
        if self.dcs_votes:
            out["dcs"] = max(self.dcs_votes, key=self.dcs_votes.get)
        elif self.ct_votes:
            # il subtono c'è per tutta la trasmissione: deve confermarlo almeno metà delle analisi, e almeno
            # tre di fila (un secondo e mezzo); un suono musicale che passa dal microfono dura meno
            t = max(self.ct_votes, key=self.ct_votes.get)
            if self.ct_votes[t] >= max(2, 0.5 * (self.ct_n - 1)):
                out["ctcss"] = f"{t:.1f}"
        if self.dtmf:
            out["dtmf"] = self.dtmf
        if self.selcalls:
            out["selcall"] = list(self.selcalls)
        return out

    def text(self):
        r = self.result()
        p = []
        if "ctcss" in r:
            p.append(f"CTCSS {r['ctcss']}")
        if "dcs" in r:
            p.append(f"DCS {r['dcs']}")
        for s in r.get("selcall", []):
            p.append(s)
        if "dtmf" in r:
            p.append(f"DTMF {r['dtmf']}")
        return " · ".join(p)
