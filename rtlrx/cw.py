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
        self.hi = None
        self.lo = None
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
        for v in env:
            v = float(v)
            # livelli: il "pieno" sale subito e scende piano, il "vuoto" il contrario
            if self.hi is None:
                self.hi = self.lo = v
            if v > self.hi:
                self.hi = v
            else:
                self.hi = 0.998 * self.hi + 0.002 * v
            if v < self.lo:
                self.lo = 0.9 * self.lo + 0.1 * v
            else:
                self.lo = 0.999 * self.lo + 0.001 * v
            self.active = self.hi > 3.0 * self.lo + 1e-9    # oltre ~10 dB tra tasto giù e tasto su
            mid = self.lo + 0.5 * (self.hi - self.lo)
            on = v > mid * (0.9 if self.key else 1.1)       # isteresi
            if not self.active:
                on = False
            if on == self.key:
                self.run += 1
                if not self.key:
                    if self.sym and self.run > 2.5 * self.dit:
                        self._emit_char()
                    if not self.word_done and self.run > 6.0 * self.dit:
                        self.text += " "
                        self.total += 1
                        self.word_done = True
                continue
            # cambio di stato
            dur = self.run
            self.run = 1
            if self.key:                                # fine di un segno
                if dur < max(2, 0.3 * self.dit):
                    self.key = on                       # disturbo: si ignora
                    continue
                if dur > max(7.0 * self.dit, 1.25 * FS_E):
                    self._emit_char()           # portante lunga (es. il tono fisso dei beacon): non è Morse
                    self.key = on
                    continue
                self.marks.append(dur)
                if len(self.marks) > 40:
                    del self.marks[0]
                self._learn()
                if dur < self.split:
                    self.sym += "."
                else:
                    self.sym += "-"
                if len(self.sym) > 9:
                    self.sym = ""                       # troppo lungo: non è Morse
            self.key = on
        if len(self.text) > 400:
            self.text = self.text[-300:]

    def process(self, z):
        """z: segnale complesso con la portante a 0 Hz (uscita stretta di dsp.CWDemod)."""
        if z is None or len(z) == 0:
            return
        env = np.abs(self.s2.process(self.s1.process(z.astype(np.complex64)))).astype(np.float32)
        self._keying(self.sm.process(env))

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
