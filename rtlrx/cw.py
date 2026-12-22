"""Decodifica del CW (Morse) per la riga sotto la frequenza.

Riceve il segnale del demodulatore CW già portato a 0 Hz e filtrato stretto (dsp.CWDemod), ne ricava
l'inviluppo a 200 campioni al secondo (5 ms) e misura le durate di punti, linee e pause, con una soglia
e una velocità che si adattano da sole al segnale (da 4 a 60 parole al minuto).
"""

import re

import numpy as np

from . import dsp

FS_E = 200              # inviluppo: un campione ogni 5 ms

MORSE = {
    ".-": "A", "-...": "B", "-.-.": "C", "-..": "D", ".": "E", "..-.": "F", "--.": "G", "....": "H",
    "..": "I", ".---": "J", "-.-": "K", ".-..": "L", "--": "M", "-.": "N", "---": "O", ".--.": "P",
    "--.-": "Q", ".-.": "R", "...": "S", "-": "T", "..-": "U", "...-": "V", ".--": "W", "-..-": "X",
    "-.--": "Y", "--..": "Z",
    "-----": "0", ".----": "1", "..---": "2", "...--": "3", "....-": "4", ".....": "5", "-....": "6",
    "--...": "7", "---..": "8", "----.": "9",
    ".-.-.-": ".", "--..--": ",", "..--..": "?", "-..-.": "/", "-...-": "=", ".-.-.": "+", "-....-": "-",
    "---...": ":", ".----.": "'", "-.--.": "(", "-.--.-": ")", ".-..-.": '"', ".--.-.": "@",
    "...-.-": "<SK>", "-.-.-": "<KA>", ".-...": "<AS>", "...---...": "<SOS>", "........": "<HH>",
}



class MorseDecoder:
    def __init__(self, fs=16_000):
        fs = int(fs)
        d1 = fs // 1000
        self.s1 = dsp.DecimatingFIR(dsp.lowpass(300, fs, 127), d1, np.complex64)          # -> 1 kS/s
        self.s2 = dsp.DecimatingFIR(dsp.lowpass(90, 1000, 63), 1000 // FS_E, np.complex64)  # -> 200 S/s
        self.sm = dsp.DecimatingFIR(dsp.lowpass(30, FS_E, 15), 1, np.float32)
        self.N = None               # livello del rumore (dB)
        self.M = None               # livello del segno (dB)
        self.pend = 0               # campioni in attesa di conferma di un cambio di stato
        self.key = False
        self.run = 0                # campioni nello stato attuale
        self.dit = 12.0             # durata del punto in campioni (60 ms = 20 parole al minuto)
        self.split = 24.0           # confine tra punto e linea
        self.marks = []             # durate degli ultimi segni, per imparare la velocità
        self.sym = ""
        self.text = ""
        self.total = 0              # caratteri scritti dall'inizio (anche quelli già tolti da text)
        self.word_done = True
        self.active = False         # c'è un segnale CW riconoscibile
        self.gate = True
        self.contrast = 0.0
        self.on_sig = False
        self.hist = np.zeros(0, np.float32)

    def _learn(self):
        """Velocità dalle durate degli ultimi segni: si cerca il confine che separa meglio i due gruppi
        (punti e linee, in scala logaritmica). Con segni tutti uguali resta la stima precedente."""
        m = np.log(np.asarray(self.marks, dtype=np.float64))
        if len(m) >= 4 and m.max() - m.min() > np.log(1.8):
            v = np.sort(m)
            best, cut = -1.0, None
            for i in range(1, len(v)):
                a, b = v[:i], v[i:]
                score = len(a) * len(b) * (b.mean() - a.mean()) ** 2
                if score > best:
                    best, cut = score, (a, b)
            a, b = cut
            dot, dash = float(np.exp(a.mean())), float(np.exp(b.mean()))
            if dash / dot > 1.8:
                self.dit = float(np.clip(0.5 * (dot + dash / 3.0), 4.0, 60.0))
                self.split = float(np.sqrt(dot * dash))
                return
        elif len(m) >= 4:
            # tutti simili: o tutti punti o tutte linee; li confronta con la stima attuale
            d = float(np.exp(m.mean()))
            self.dit = float(np.clip(d if d < self.split else d / 3.0, 4.0, 60.0))
        self.split = 2.0 * self.dit

    def _emit_char(self):
        if self.sym:
            ch = MORSE.get(self.sym, "·")               # sequenza sconosciuta: un puntino
            self.text += ch
            self.total += len(ch)
            self.sym = ""
            self.word_done = False

    def _keying(self, env):
        """Tasto giù / tasto su dall'inviluppo, in dB. Due livelli: quello del segno (si aggiorna solo
        a tasto giù e segue l'evanescenza, fino a 12 dB al secondo) e quello del rumore (solo a tasto
        su). La soglia sta a metà, con isteresi; un cambio vale solo se dura almeno un quarto di punto,
        così un picco di rumore o un buco breve non spezzano una linea né creano una E."""
        e = 20.0 * np.log10(np.maximum(np.asarray(env, dtype=np.float64), 1e-9))
        dt = 1.0 / FS_E
        for v in e:
            if self.N is None:
                if len(self.hist) < 2 * FS_E:
                    continue                    # i primi 2 s servono a conoscere il rumore
                self.N = 20.0 * np.log10(max(float(np.percentile(self.hist, 20)), 1e-9))
                self.M = self.N + 15.0
            if self.key:
                self.M = v if v > self.M else self.M - 12.0 * dt      # segue l'evanescenza
            else:
                # scende subito, sale piano (più in fretta se è molto sotto: es. dopo un cambio di guadagno)
                self.N = v if v < self.N else self.N + min(v - self.N, max(1.5 * dt, 0.01 * (v - self.N)))
                if v > self.M:
                    self.M = v
                else:
                    self.M -= 2.0 * dt
            self.M = max(self.M, self.N + 15.0)     # mai meno di 15 dB sopra il rumore: la soglia
            # resta 7,5 dB sopra il rumore anche dopo una lunga pausa, dove arrivano i suoi picchi
            # soglia a metà ampiezza del segno (6 dB sotto), mai più in basso di metà strada dal rumore:
            # più in basso le code dell'inviluppo allungherebbero i segni e mangerebbero le pause
            thr = max(self.M - 6.0, 0.5 * (self.M + self.N)) + (-1.0 if self.key else 1.0)
            self.active = self.gate
            want = bool(v > thr) and self.active
            # antirimbalzo: il nuovo stato deve durare almeno un quarto di punto (minimo 2 campioni)
            if want != self.key:
                self.pend += 1
                if self.pend < max(2, int(0.25 * self.dit)):
                    want = self.key
            else:
                self.pend = 0
            if want == self.key:
                self.run += 1
                if not self.key:
                    if self.sym and self.run > 2.5 * self.dit:
                        self._emit_char()
                    if not self.word_done and self.run > 6.0 * self.dit:
                        self.text += " "
                        self.total += 1
                        self.word_done = True
                continue
            # cambio di stato (le durate contano anche i campioni dell'antirimbalzo)
            dur = self.run
            self.run = self.pend
            self.pend = 0
            if self.key:                                # fine di un segno
                if dur > max(7.0 * self.dit, 1.25 * FS_E):
                    self._emit_char()                   # portante lunga (es. il tono fisso dei beacon): non è Morse
                    self.key = want
                    continue
                self.marks.append(dur)
                if len(self.marks) > 40:
                    del self.marks[0]
                self._learn()
                self.sym += "." if dur < self.split else "-"
                if len(self.sym) > 9:
                    self.sym = ""                       # troppo lungo: non è Morse
            self.key = want
        if len(self.text) > 400:
            self.text = self.text[-300:]

    def process(self, z, gate=True):
        """z: segnale complesso con la portante a 0 Hz (uscita stretta di dsp.CWDemod).
        gate: c'è una nota (lo squelch del CW è aperto). Senza nota non si decodifica: il rumore da solo,
        con i suoi picchi casuali, verrebbe letto come una fila di E e di T."""
        if z is None or len(z) == 0:
            return
        env = self.sm.process(np.abs(self.s2.process(self.s1.process(z.astype(np.complex64)))).astype(np.float32))
        # contrasto degli ultimi 2 s tra i livelli alti e quelli bassi (95° e 10° percentile): nel rumore
        # resta sotto 2,5, con una manipolazione vera (anche a 8 dB di rapporto segnale/rumore) è molto più alto
        self.hist = np.concatenate((self.hist, env))[-2 * FS_E:]
        if len(self.hist) >= 2 * FS_E:
            lo = float(np.percentile(self.hist, 10)) + 1e-12
            self.contrast = float(np.percentile(self.hist, 95)) / lo
            # isteresi: si accende sopra 3,5, si spegne sotto 2,8 (il rumore da solo resta sotto 2,5)
            self.on_sig = self.contrast >= (2.8 if self.on_sig else 3.5)
        self.gate = bool(gate)
        if not self.gate and self.sym:
            self._emit_char()
        self._keying(env)

    def since(self, mark):
        """Testo scritto dopo il contatore mark (per il registro: il testo di una trasmissione)."""
        n = self.total - mark
        return self.text[-n:].strip() if n > 0 else ""

    def clear(self):
        self.text, self.sym, self.word_done = "", "", True

    def snapshot(self):
        return {"text": self.text[-160:], "total": self.total, "wpm": round(1200.0 / (self.dit * 1000.0 / FS_E)),
                "active": bool(self.active), "key": bool(self.key)}


_CALL = re.compile(r"\b(?:[A-Z0-9]{1,2}/)?[A-Z]{1,2}[0-9]{1,2}[A-Z]{1,4}(?:/[A-Z0-9]{1,3})?\b")


def callsign(text):
    """Nominativo nel testo: quello dopo DE, altrimenti il primo che compare (es. XX0XX/B)."""
    m = re.search(r"\bDE\s+(" + _CALL.pattern[2:-2] + r")", text)
    if m:
        return m.group(1)
    m = _CALL.search(text)
    return m.group(0) if m else None
