"""Scanner che impara: fondo di ogni canale e portanti fisse (spurie).

Soglia per canale
    Ogni canale impara il proprio fondo (la mediana del suo SNR quando non c'è un segnale) e quanto oscilla
    (deviazione mediana assoluta). Si impara solo dalle misure sotto la soglia: una portante sempre presente
    sopra soglia non diventa mai "fondo" e continua a essere rilevata. Un canale con il fondo più alto (disturbo
    locale, bordo della finestra) richiede un segnale più alto; uno più quieto della media della finestra (ai
    bordi il filtro attenua il rumore) diventa un po' più sensibile, fino a 3 dB.

Spurie
    Una portante stretta (al più 3 kHz a -6 dB), di livello costante (entro ±1,5 dB), vista in almeno 30 passate
    consecutive e per almeno 2 minuti senza mai allargarsi è una portante fissa non modulata: armonica del quarzo,
    alimentatore, computer. Viene esclusa: niente Registro, niente sosta. Resta misurata: se si allarga (qualcuno
    parla sulla frequenza) o sparisce per 20 passate, torna normale.
"""

import math
import time

import numpy as np

SPUR_MAX_WIDTH = 3000.0     # Hz a -6 dB, in scansione (1 kHz per bin: una portante pura ne occupa 3)
SPUR_HOLD_WIDTH = 2000.0    # Hz a -6 dB durante la sosta (234 Hz per bin: portante 0,5 kHz, con tono CTCSS 1,4)
SPUR_PASSES = 30
SPUR_SECONDS = 120.0
SPUR_LEVEL_DB = 1.5         # oscillazione massima del livello
SPUR_MISS = 20              # passate senza la portante: torna normale


def channel_width(p, fs, offset, bw):
    """Estensione (Hz) del segnale nel canale: dal primo all'ultimo bin sopra un quarto (-6 dB) del più forte,
    entro ±metà banda. L'estensione e non il conteggio dei bin: un segnale FM modulato da un tono è fatto di
    righe separate (a 900 Hz l'una dall'altra con un tono di 900 Hz) e con una risoluzione fine i bin occupati
    sono pochi anche se il segnale si estende per 5 kHz."""
    n = len(p)
    kc = n / 2.0 + offset / fs * n
    half = max(1.0, 0.5 * bw / fs * n)
    lo, hi = int(max(0, math.floor(kc - half))), int(min(n, math.ceil(kc + half) + 1))
    seg = p[lo:hi]
    if len(seg) == 0:
        return 0.0
    idx = np.flatnonzero(seg >= seg.max() * 0.25)
    return float(idx[-1] - idx[0] + 1) * fs / n


class ScanLearn:
    def __init__(self, state=None):
        st = state or {}
        self.base = {int(k): v for k, v in st.get("base", {}).items()}       # freq -> [mediana, dev, n]
        self.spurs = {int(k): v for k, v in st.get("spurs", {}).items()}     # freq -> dati della spuria
        self.run = {}               # freq -> corsa in corso verso «spuria»
        self.dirty = False

    def state(self):
        return {"base": {str(k): v for k, v in self.base.items()},
                "spurs": {str(k): v for k, v in self.spurs.items()}}

    # --- soglia per canale ---
    def threshold(self, freq, thr):
        b = self.base.get(freq)
        if b is None or b[2] < 8:                # poche misure: soglia normale
            return thr
        m, d = b[0], b[1]
        sigma = 1.4826 * d
        return max(thr + min(max(m, -3.0), thr - 2.0), m + 4.0 * sigma)

    def observe(self, freq, snr, thr):
        """Misura senza segnale (sotto la soglia del canale): aggiorna fondo e oscillazione."""
        if not math.isfinite(snr):
            return
        b = self.base.get(freq)
        if b is None:
            self.base[freq] = [min(snr, thr - 2.0), 1.0, 1]
            return
        if snr >= self.threshold(freq, thr):
            return
        m, d, n = b
        step = max(0.05, 1.0 / (1.0 + 0.3 * n))  # veloce all'inizio, poi lenta
        m += step if snr > m else -step if snr < m else 0.0
        r = abs(snr - m)
        rel = max(0.02, 0.5 / (1.0 + 0.3 * n))
        d *= (1.0 + rel) if r > d else (1.0 - rel)
        b[0], b[1], b[2] = min(max(m, -6.0), thr - 2.0), max(d, 0.1), min(n + 1, 100000)
        self.dirty = True

    # --- spurie ---
    def is_spur(self, freq):
        return freq in self.spurs

    def spur_seen(self, freq, snr, width, thr, sweep):
        """La spuria esclusa è stata misurata in questa passata. Restituisce «modulata» se si è allargata
        (torna normale), «sparita» dopo SPUR_MISS passate assenti, altrimenti None."""
        s = self.spurs[freq]
        if snr < thr:
            s["miss"] = s.get("miss", 0) + 1
            if s["miss"] >= SPUR_MISS:
                del self.spurs[freq]
                self.dirty = True
                return "sparita"
            return None
        s["miss"] = 0
        if width > SPUR_MAX_WIDTH:
            del self.spurs[freq]
            self.run.pop(freq, None)
            self.dirty = True
            return "modulata"
        s["last"] = time.time()
        return None

    def candidate(self, freq, snr, width, sweep, now):
        """Segnale vero (verificato) misurato in questa passata: avanza la corsa verso «spuria». True se lo
        diventa adesso."""
        r = self.run.get(freq)
        narrow = width <= SPUR_MAX_WIDTH
        if not narrow or (r is not None and (sweep - r["pass"] > 1
                                             or abs(snr - r["mean"]) > SPUR_LEVEL_DB)):
            self.run.pop(freq, None)
            r = None
            if not narrow:
                return False
        if r is None:
            self.run[freq] = {"n": 1, "t0": now, "mean": snr, "pass": sweep}
            return False
        if r["pass"] == sweep:
            return False                         # già contata in questa passata
        r["n"] += 1
        r["pass"] = sweep
        r["mean"] += (snr - r["mean"]) / r["n"]
        if r["n"] >= SPUR_PASSES and now - r["t0"] >= SPUR_SECONDS:
            self.spurs[freq] = {"level": round(r["mean"], 1), "width": round(width), "since": now, "last": now,
                                "miss": 0}
            del self.run[freq]
            self.dirty = True
            return True
        return False

    def forget(self, freq=None):
        if freq is None:
            self.spurs.clear()
        else:
            self.spurs.pop(int(freq), None)
        self.run.clear()
        self.dirty = True
