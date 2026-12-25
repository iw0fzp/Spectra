"""Chiavetta simulata: rumore + portanti FM intermittenti, per provare l'interfaccia
senza hardware (avvio con --sim)."""
import os
import time

import numpy as np

# (frequenza Hz, ampiezza, periodo s, frazione attiva, tono audio Hz); tono negativo = AM
CARRIERS = [
    (119_250_000, 1.0, 18.0, 0.5, -700.0),
    (145_512_500, 0.8, 20.0, 0.5, 800.0),
    (145_600_000, 0.35, 35.0, 0.3, 1200.0),
    (430_975_000, 1.0, 25.0, 0.4, 600.0),
    (433_500_000, 0.6, 15.0, 0.6, 1000.0),
    (446_031_250, 0.9, 30.0, 0.35, 900.0),
    (144_800_000, 0.8, 1e9, 1.0, "APRS"),     # APRS 1200 baud (audio di prova creato con gen_packets)
    (432_420_000, 0.25, 1e9, 1.0, "CW"),       # beacon in telegrafia, 12 parole al minuto, 600 Hz più in alto
]


def _cw_keying(text="VVV DE XX0XX/B XX0XX/B JN61GV", dot=0.1):
    """Manipolazione del beacon simulato, un valore ogni punto: messaggio, 5 s di portante, 10 s di pausa."""
    code = {"X": "-..-", "V": "...-", "D": "-..", "E": ".", "I": "..", "W": ".--", "0": "-----", "F": "..-.", "Z": "--..",
            "P": ".--.", "/": "-..-.", "B": "-...", "J": ".---", "N": "-.", "6": "-....", "2": "..---", "K": "-.-", "1": ".----", "G": "--."}
    out = []
    for ch in text:
        if ch == " ":
            out += [0] * 4
            continue
        for e in code[ch]:
            out += [1] * (3 if e == "-" else 1) + [0]
        out += [0] * 2
    return np.array(out + [1] * int(5 / dot) + [0] * int(10 / dot), dtype=np.float32), dot


def _aprs_audio():
    """Audio AFSK di prova a 48 kHz (pacchetti di gen_packets di Dire Wolf intervallati da silenzio)."""
    import shutil
    import subprocess
    import tempfile
    if not shutil.which("gen_packets"):
        return None
    with tempfile.TemporaryDirectory() as d:
        txt, wav = os.path.join(d, "p.txt"), os.path.join(d, "p.wav")
        with open(txt, "w") as f:
            f.write("IW0FZP-9>APDR16,WIDE1-1:=4153.40N/01229.50E>Prova Spectra/A=001300\n"
                    "IR0DGR>APRS,WIDE2-1:!4150.20N/01236.40E#Digi di prova\n"
                    "IZ0AAA-7>T2SP0W,WIDE1-1:`(_fn\"Oj/]=\n"
                    "IZ0BBB>APRS::IW0FZP   :Ciao da Spectra{7\n")
        try:
            subprocess.run(["gen_packets", "-r", "48000", "-o", wav, txt], check=True, capture_output=True, timeout=20)
            raw = open(wav, "rb").read()[44:]
        except (OSError, subprocess.SubprocessError):
            return None
    a = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0
    gap = np.zeros(48000 * 4, dtype=np.float32)
    return np.concatenate([a, gap])


# multiplex DAB simulati: (frequenza Hz, ampiezza)
DAB = [(227_360_000, 2.0)]

# Stadio d'ingresso realistico, facoltativo (per le prove dell'intermodulazione): None = come sempre.
# Esempio: {"ref": 38.6, "scale": 0.15, "k": 1.4, "noise": 0.1} -> livello scalato di "scale", guadagno rispetto a
# "ref" dB (rumore e segnali lo seguono), poi una non linearità del terz'ordine y = x (1 - k |x|^2) prima del
# convertitore; "noise" riduce il rumore d'antenna rispetto ai segnali (ripetitori vicini 60-80 dB sopra il fondo).
FRONTEND = None


class SimSDR:
    # passi di guadagno del sintonizzatore R820T (come le chiavette vere)
    valid_gains_db = [0.0, 0.9, 1.4, 2.7, 3.7, 7.7, 8.7, 12.5, 14.4, 15.7, 16.6, 19.7, 20.7, 22.9, 25.4, 28.0,
                      29.7, 32.8, 33.8, 36.4, 37.2, 38.6, 40.2, 42.1, 43.4, 43.9, 44.5, 48.0, 49.6]

    def __init__(self, model="rtl_generic"):
        self.model = model
        self.airspy = model == "airspy_mini"
        if self.airspy:
            # come devices.AirspyDevice: guadagno a passi di linearità (2 dB l'uno), I/Q già complessi a 12 bit
            self.valid_gains_db = [round(k * 2.0, 1) for k in range(22)]
            self.raw_is_iq = True
        self.sample_rate = 3_000_000 if self.airspy else 2_048_000
        self.center_freq = 145_000_000
        self.gain = "auto"
        self.freq_correction = 0
        # errore del quarzo simulato (ppm), per provare la calibrazione
        self.ppm_error = float(os.environ.get("SPECTRA_SIM_PPM", "0"))
        self._t = 0.0
        self._wall = None
        self.lost_s = 0.0           # campioni persi tra due letture sincrone (come la chiavetta vera)
        self._async = False
        self._rng = np.random.default_rng()
        self._aprs = None

    def read_samples(self, n):
        if self.airspy:
            return self._airspy_iq(n)
        # come la chiavetta: stessa scala e stessa quantizzazione a 8 bit della lettura continua
        u = np.frombuffer(self.read_bytes(2 * n), dtype=np.uint8).astype(np.float32)
        return (((u[0::2] - 127.5) + 1j * (u[1::2] - 127.5)) / 127.5).astype(np.complex64)

    def read_samples_raw(self, n):
        fs = float(self.sample_rate)
        # ritmo reale
        now = time.monotonic()
        if self._wall is None:
            self._wall = now
        elif not self._async and now > self._wall + 0.002:
            # lettura sincrona: ciò che arriva mentre il programma elabora va perso
            gap = now - self._wall
            self._t += gap
            self.lost_s += gap
            self._wall = now
        self._wall += n / fs
        if self._wall > now:
            time.sleep(self._wall - now)
        else:
            self._wall = now
        t = self._t + np.arange(n) / fs
        # densità di rumore costante al variare del sample rate, come in una chiavetta reale
        sigma = 0.7071 * np.sqrt(fs / 2_048_000) * (FRONTEND.get("noise", 1.0) if FRONTEND else 1.0)
        x = (self._rng.standard_normal(n) + 1j * self._rng.standard_normal(n)) * sigma
        wall = time.time()
        for f, amp, period, duty, tone in CARRIERS:
            df = f - self.center_freq + f * (float(self.freq_correction) - self.ppm_error) * 1e-6
            if abs(df) > fs * 0.45:
                continue
            if (wall % period) / period > duty:
                continue
            if tone == "APRS":
                if self._aprs is None:
                    self._aprs = _aprs_audio()
                    self._aprs_ph = 0.0
                if self._aprs is None or len(self._aprs) == 0:
                    continue
                L = len(self._aprs)
                idx = (np.floor(t * 48000).astype(np.int64)) % L
                inst = 2 * np.pi * (df + 3000.0 * self._aprs[idx] / max(1e-6, float(np.abs(self._aprs).max()))) / fs
                ph = self._aprs_ph + np.cumsum(inst)
                self._aprs_ph = float(ph[-1] % (2 * np.pi))
                x += amp * np.exp(1j * ph)
                continue
            if tone == "CW":
                key, dot = _cw_keying()
                x += amp * key[(t / dot).astype(np.int64) % len(key)] * np.exp(2j * np.pi * (df + 600.0) * t)
                continue
            if tone < 0:   # AM al 70%
                x += amp * (1 + 0.7 * np.sin(2 * np.pi * -tone * t)) * np.exp(2j * np.pi * df * t)
                continue
            beta = 2500.0 / tone
            ph = 2 * np.pi * df * t + beta * np.sin(2 * np.pi * tone * t)
            x += amp * np.exp(1j * ph)
        for f, amp in DAB:
            df = f - self.center_freq
            if abs(df) > fs * 0.5 + 768000:
                continue
            X = np.fft.fft(self._rng.standard_normal(n) + 1j * self._rng.standard_normal(n))
            fr = np.fft.fftfreq(n, 1.0 / fs)
            X[np.abs(fr - df) > 768000] = 0
            x += amp * np.sqrt(fs / 1536000.0) * 0.7071 * np.fft.ifft(X)
        self._t += n / fs
        return x.astype(np.complex64)

    def _airspy_iq(self, n):
        """Campioni come li dà l'Airspy: guadagno applicato, fondo scala ±1, quantizzati a 12 bit."""
        g = self.gain if isinstance(self.gain, (int, float)) else 34.0
        # rumore circa 30 dB sotto il fondo scala al passo 17, come un Airspy con antenna
        x = self.read_samples_raw(n) * (10 ** ((float(g) - 34.0) / 20.0) / 25.0)
        q = lambda v: np.round(np.clip(v, -1.0, 2047 / 2048) * 2048) / 2048
        return (q(x.real) + 1j * q(x.imag)).astype(np.complex64)

    def read_bytes(self, nbytes):
        """Come librtlsdr: campioni I/Q interleaved a 8 bit senza segno (cu8)."""
        x = self.read_samples_raw(nbytes // 2) / 3.0
        if FRONTEND:
            g = self.gain if isinstance(self.gain, (int, float)) else FRONTEND["ref"]
            x = x * (FRONTEND.get("scale", 1.0) * 10 ** ((float(g) - FRONTEND["ref"]) / 20.0))
            x = x * (1.0 - FRONTEND["k"] * (x.real ** 2 + x.imag ** 2))
        iq = np.empty(len(x) * 2, dtype=np.float32)
        iq[0::2], iq[1::2] = x.real, x.imag
        return np.clip(iq * 127.5 + 127.5, 0, 255).astype(np.uint8).tobytes()

    def read_bytes_async(self, callback, num_bytes=1024, context=None):
        self._async = True
        self._cancel = False
        self._wall = None
        try:
            while not self._cancel:
                if self.airspy:
                    callback(self._airspy_iq(65536), context)
                else:
                    callback(self.read_bytes(num_bytes), context)
        finally:
            self._async = False
            self._wall = None

    def set_bias_tee(self, on):
        self.bias_tee = bool(on)

    def cancel_read_async(self):
        self._cancel = True

    def close(self):
        self._cancel = True
