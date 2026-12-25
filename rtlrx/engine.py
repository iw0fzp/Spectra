"""Motore del ricevitore: un thread possiede la chiavetta e alterna
ascolto manuale, scansione dei banchi e ascolto in "hold" sui segnali trovati."""
import bisect
import collections
import itertools
import json
import logging
import os
import queue
import threading
import time

import numpy as np

from . import devices, dsp
from .learn import SPUR_HOLD_WIDTH, ScanLearn, channel_width
from .tones import ToneDecoder
from .acars import AcarsRunner
from .adsb import AdsbRunner
from .dab import CHANNELS as DAB_CHANNELS, DabRunner
from .cw import MorseDecoder, callsign as cw_callsign
from .decoder import Decoder

log = logging.getLogger("rtlrx.engine")

LISTEN_FS = 240_000
# La chiavetta in ascolto lavora a 960 kS/s e Spectra scende a 240 kS/s con un suo filtro. Sotto i 300 kS/s
# il filtro interno dell'RTL2832 lascia passare segnali lontani, che ricompaiono "ripiegati" su altre
# frequenze a passi di 240 kHz
SDR_LISTEN_FS = 960_000
LISTEN_PRE_D = SDR_LISTEN_FS // 240_000
LISTEN_BLOCK = 30_720       # 128 ms
CHAN_FS = LISTEN_FS // 5    # 48 kS/s dopo il filtro di canale
ASYNC_BYTES = 65_536        # lettura continua in ascolto: 32768 campioni (34 ms a 960 kS/s) per blocco
LISTEN_NFFT = 1024
SCAN_BLOCK = 196_608        # 96 ms a 2.048 MS/s: tre volte la pausa di 32,5 ms tra due burst DMR, e il doppio
SCAN_SEGS = 12              # della media di prima (stima del livello più stabile); 12 pezzi da 8 ms
SCAN_SETTLE = 16_384        # campioni scartati dopo ogni cambio di frequenza
SCAN_NFFT = 2048            # 1 kHz per bin
ANALOG = ("FM", "AM", "CW", "APRS")   # APRS: audio FM, i pacchetti li decodifica Dire Wolf
PEAK_MODES = ("AM", "CW")   # la potenza sta nella portante: lo SNR si misura sul bin più forte
CW_BW = 6_000       # in CW la banda è fissa: la nota si cerca fino a 2,4 kHz dalla frequenza impostata
CW_NFFT = 4096      # 59 Hz per bin: circa 6 dB di sensibilità in più rispetto ai 234 Hz degli altri modi
CW_HANG_S = 2.0     # lo squelch resta aperto nelle pause tra i punti, le lettere e le parole
REPLAY_BLOCKS = 5   # modi digitali: ultimi 0,64 s di segnale tenuti da parte per ripassarli al decoder
WIDE_MAX_PPM = 30.0     # ricerca larga: errore massimo credibile di una chiavetta senza TCXO
WIDE_CONFIRM_S = 2.0    # dopo un salto della ricerca larga, tempo concesso al decoder per agganciare
DIGITAL = {"DMR", "DMRDM", "DSTAR", "YSF", "M17", "NXDN48", "NXDN96", "DPMR"}
AUTO_WAIT_S = 6.5   # in AUTO: secondi di segnale senza sincronismo digitale prima di segnare "FM o non riconosciuto"


class Channel:
    __slots__ = ("freq", "bw", "bank", "mute")

    def __init__(self, freq, bw, bank, mute=False):
        self.freq, self.bw, self.bank = freq, bw, bank
        self.mute = mute        # escluso o memorizzato: si misura (per i vicini) ma non si registra né si ascolta


def exact_step(step_khz):
    """Il passo aeronautico "8,33 kHz" è in realtà 25/3 kHz (8,3333...). Scritto come 8,33 i canali
    si sposterebbero di 3,3 Hz a ogni passo: dopo 2000 canali sarebbero fuori di quasi 7 kHz."""
    return 25.0 / 3.0 if 8.3 <= step_khz <= 8.34 else step_khz


def bank_channels(bank):
    out = {}
    bw = bank["bw_khz"] * 1000
    if bank.get("start_mhz") and bank.get("end_mhz"):
        f0 = bank["start_mhz"] * 1e6
        step = exact_step(bank["step_khz"]) * 1000
        n = int(round((bank["end_mhz"] * 1e6 - f0) / step))
        for k in range(n + 1):
            f = int(round(f0 + k * step))
            out[f] = Channel(f, bw, bank)
    for fm in bank.get("freqs", []):
        f = int(round(fm * 1e6))
        out[f] = Channel(f, bw, bank)
    return list(out.values())


def build_windows(channels, fs):
    """Raggruppa i canali in finestre sintonizzabili. Il centro della finestra viene
    spostato di pochi kHz perché il picco DC cada tra due canali e non su uno di essi."""
    usable = fs * 0.375 - 10_000
    dc_guard = 2_500
    chans = sorted(channels, key=lambda c: c.freq)
    windows, i, n = [], 0, len(chans)
    while i < n:
        f0 = chans[i].freq
        best = None
        for shift in range(0, -12_501, -500):
            wc = f0 + usable + shift
            j, near = i, float("inf")
            while j < n and chans[j].freq <= wc + usable:
                near = min(near, abs(chans[j].freq - wc))
                j += 1
            if best is None or near > best[2]:
                best = (wc, j, near)
            if near >= dc_guard:
                break
        wc, j, _ = best
        inside = chans[i:j]
        i = j
        offs = np.array([c.freq - wc for c in inside], dtype=np.float64)
        bws = np.array([c.bw for c in inside], dtype=np.float64)
        windows.append((int(wc), inside, offs, bws))
    return windows


class AutoGain:
    """Guadagno automatico gestito da Spectra (impostazione "auto"), al posto dell'AGC del sintonizzatore.
    Ogni sintonia (finestra della scansione, frequenza d'ascolto) ha il suo guadagno: il più alto che non
    porta la chiavetta a fondo scala. Un segnale forte vicino abbassa il guadagno solo dove serve, mentre il
    resto della banda resta alla massima sensibilità. Scende subito alla prima saturazione, risale di un
    passo solo dopo un periodo tranquillo con il segnale lontano dal fondo scala."""

    CLIP_BAD = 1e-4             # oltre lo 0,01% di campioni a fondo scala la lettura è falsata
    PEAK_HI = 0.85              # picco oltre l'85% della scala: si scende
    PEAK_LO = 0.30              # picco sotto il 30% (circa 10 dB di margine): si può salire

    def __init__(self, gains, gmax):
        self.g = sorted(float(x) for x in gains) or [0.0]
        self.imax = max([i for i, x in enumerate(self.g) if x <= gmax + 0.05] or [0])
        self.idx = {}
        self.calm = {}
        self.cap = {}               # limite temporaneo per sintonia: (indice massimo, scadenza), dopo intermodulazione

    def limit(self, key):
        c = self.cap.get(key)
        if c is None:
            return self.imax
        if time.monotonic() > c[1]:
            del self.cap[key]
            return self.imax
        return min(c[0], self.imax)

    def set_cap(self, key, idx, secs):
        """Il guadagno di questa sintonia non supera idx per secs secondi (intermodulazione trovata sopra)."""
        idx = max(0, min(int(idx), self.imax))
        self.cap[key] = (idx, time.monotonic() + secs)
        if self.idx.get(key, self.imax) > idx:
            self.idx[key] = idx
        self.calm[key] = 0

    def gain(self, key, near=None):
        if key not in self.idx and near is not None and near in self.idx:
            self.idx[key] = self.idx[near]      # parte dal guadagno della finestra che contiene la frequenza
            if near in self.cap and key not in self.cap:
                self.cap[key] = self.cap[near]  # e ne eredita il limite
        if self.idx.get(key, self.imax) > self.limit(key):
            self.idx[key] = self.limit(key)
        return self.g[self.idx.get(key, self.imax)]

    def update(self, key, clip, peak, up_after):
        """Aggiorna dopo una lettura. Restituisce (nuovo guadagno o None, lettura falsata)."""
        i = self.idx.get(key, self.imax)
        bad = clip > self.CLIP_BAD
        j = i
        if bad or peak > self.PEAK_HI:
            j = max(0, i - (3 if clip > 1e-2 else 2 if bad else 1))
            self.calm[key] = 0
        elif peak < self.PEAK_LO and i < self.limit(key):
            self.calm[key] = self.calm.get(key, 0) + 1
            if self.calm[key] >= up_after:
                j, self.calm[key] = i + 1, 0
        else:
            self.calm[key] = 0
        self.idx[key] = j
        # «lettura da rifare» solo se il guadagno è sceso davvero: al guadagno minimo la saturazione resta
        # (segnale troppo forte anche così) e rimisurare non cambierebbe niente
        return (self.g[j] if j != i else None), bad and j != i


class ListenChain:
    def use_am(self):
        """Catena AM (anche quando l'AM è fissato a mano su un canale in AUTO): un secondo filtro di
        canale stretto e ripido a 48 kHz (il primo, a 240 kHz, lascia passare troppo dei canali a
        8,33 kHz accanto), banda audio della fonia aeronautica 300-2800 Hz e controllo del volume."""
        cut = float(np.clip(self.bw * 0.42, 2800.0, 4500.0))
        self.am_ch = dsp.DecimatingFIR(dsp.lowpass(cut, 48_000, 255), 1, np.complex64)
        self.aud = dsp.DecimatingFIR(dsp.lowpass(2800, 48_000, 101), 3, np.float32)
        self.am_dc = None
        self.am_rms = None

    def __init__(self, freq, mode, bw, offset):
        if mode == "CW":
            bw = CW_BW
        self.freq, self.mode, self.bw, self.offset = freq, mode, bw, offset
        self.cw = dsp.CWDemod(CHAN_FS, 0.4 * bw) if mode == "CW" else None
        self.morse = MorseDecoder(CHAN_FS // 3) if mode == "CW" else None     # testo del CW
        self.cw_open = 0.0          # CW: ultimo istante con la nota sopra lo squelch
        self.lvl = None             # livello del canale in dBFS (S-meter)
        self.tried_legacy = False   # AUTO: già fatta la seconda prova con -fa
        self.tried_ft = False       # AUTO: già fatta la prova con -ft partendo da -fa
        self.mixer, self.chan, self.ch2, self.fm = self.front(offset)
        # toni delle chiamate FM (CTCSS, DCS, DTMF, selettive): sul discriminatore, prima del passa-alto
        self.tones = ToneDecoder(CHAN_FS) if mode in ("FM", "AUTO") else None
        self.aud = dsp.DecimatingFIR(dsp.audio_taps(48_000), 3, np.float32)
        self.hp = dsp.DecimatingFIR(dsp.highpass(300, 16_000, 129), 1, np.float32)
        self.am_dc = None
        self.am_gain = None
        if mode == "AM":
            self.use_am()
        self.open_time = 0.0
        self.eff_mode = mode        # modo effettivo del decoder (può venire dalla memoria)
        # stima del rumore del canale per lo squelch automatico (in dB rispetto al fondo)
        self.noise_mu = 0.0
        self.noise_var = 1.0
        self.sq = None
        self.fm_call = None
        self.afc = 0.0              # correzione AFC in Hz (+ = il segnale arriva più in alto)
        self.afc_n = 0              # blocchi usati per la stima
        self.afc_center = 0.0       # centro dell'intervallo concesso all'AFC (ppm stimati o ricerca larga)
        # modi digitali: blocchi recenti per ripassare al decoder l'inizio della trasmissione dopo l'aggancio
        self.raw = collections.deque(maxlen=REPLAY_BLOCKS) if mode not in ANALOG else None
        self.reset_wide()

    def reset_wide(self):
        """Stato della ricerca larga della portante e dell'aggancio (a ogni nuova frequenza)."""
        self.blk = 0
        self.onset = None           # inizio della trasmissione: blocco, AFC di partenza, già ripassata
        self.last_afc_t = None
        self.wpsd = None
        self.wide = {"cand": None, "n": 0, "pending": None, "tried": []}
        self.wide_jumped = False
        if self.raw is not None:
            self.raw.clear()

    def front(self, shift):
        """Primo tratto della catena: traslazione, filtri di canale e discriminatore."""
        bw, mode = self.bw, self.mode
        mixer = dsp.Mixer(shift, LISTEN_FS)
        chan = dsp.DecimatingFIR(dsp.lowpass(max(bw * 0.5, 3000), LISTEN_FS, 81), 5, np.complex64)
        # secondo filtro di canale, stretto e ripido, a 48 kHz (canali fino a 16 kHz, non AM). Il primo, a
        # 240 kHz con 81 coefficienti, lascia entrare il canale accanto: con un DMR vicino 10 dB più forte i
        # simboli sbagliati erano il 3,8%, con 20 dB il 19% (dsd-fme perde il sincronismo); con questo 0,1%
        ch2 = None
        if mode not in PEAK_MODES and bw <= 16_000:
            ch2 = dsp.DecimatingFIR(dsp.lowpass(float(np.clip(bw * 0.42, 2600.0, 7000.0)), 48_000, 127),
                                    1, np.complex64)
        return mixer, chan, ch2, dsp.FMDemod()

    def set_afc(self, hz):
        self.afc = hz
        self.mixer.set_shift(self.offset - hz)


class Engine(threading.Thread):
    def __init__(self, config, store, events, sim=False, recorder=None, radioid=None):
        super().__init__(daemon=True, name="engine")
        self.cfg = config
        self.store = store
        self.ev = events
        self.sim = sim
        self.recorder = recorder
        self.radioid = radioid
        self._fm_uid = itertools.count(1)
        self._aliases = {}
        self._load_aliases()
        self.cmds = queue.Queue()
        self.sdr = None
        self.decoder = Decoder(config, events)
        self.acars = AcarsRunner(config, store, events)
        self.adsb = AdsbRunner(config, events)
        self.dab = DabRunner(config, events)
        self.sonde = None           # SondeRunner, impostato da app.py (ha bisogno della cartella dati)
        self.aprs = None            # AprsDecoder (Dire Wolf), impostato da app.py
        self.prio_next = 0.0        # prossimo controllo delle memorie prioritarie
        self._verified = {}
        self.dig_ok = {}            # frequenza -> ultima conferma con sincronismo digitale         # frequenza -> (istante, vera?) della verifica a sintonia spostata
        if recorder is not None:
            self.decoder.audio_sink = recorder.write
        self.state = "idle"
        self.chain = None
        self.hold = None
        self.plan = None
        self.plan_dirty = True
        self.win = 0
        self.sweep = {}
        self.last_sweep_msg = None
        self.mscan = None
        self.sweep_bank = {}
        self.sweep_count = 0
        self.temp_skip = {}
        self.status = {"t": "status", "state": "idle"}
        self._last_status = 0.0
        self._last_spec = 0.0
        self._last_sweep = 0.0
        self._cur_fs = None
        self._learn = None          # fondo per canale e spurie (caricati alla prima scansione)
        self._learn_saved = time.time()
        self._imd = {}              # prova dell'intermodulazione per finestra: prossima scadenza
        self._imd_raised = {}       # finestre il cui guadagno è appena salito: indice di prima
        self.imd_events = []        # intermodulazioni trovate (le ultime)
        self.model_info = None
        self._refresh_model()       # ricevitore scelto e campionamenti
        self.status["receiver"] = self.model_info["label"]
        self.iq_dir = None          # cartella delle registrazioni IQ (impostata dal server)
        self.free_mb = None
        self.want_scan = False      # la scansione deve essere attiva (anche dopo errori)
        self.afc_ppm = None         # errore residuo della chiavetta stimato dall'AFC (ppm)
        self._async_thr = None      # lettura continua (asincrona) durante l'ascolto
        self._aq = None
        self._abuf = np.empty(0, np.complex64)
        self.async_drops = 0
        self.clip_listen = 0.0      # frazione di campioni a fondo scala in ascolto (media breve)
        self.agc = None             # guadagno automatico di Spectra (AutoGain) se il guadagno è "auto"
        self._cur_gain = None       # guadagno applicato alla chiavetta (dB)
        self.clip_win = {}          # ... per ogni finestra della scansione (ultima misura)
        self._next_retry = 0.0
        self._retry_quiet = False

    # --- interfaccia verso il server ---------------------------------------
    def command(self, name, arg=None):
        self.cmds.put((name, arg))

    def _error(self, msg):
        log.warning(msg)
        self.ev.emit({"t": "error", "msg": msg})

    # --- dispositivo ---------------------------------------------------------
    def _open(self, quiet=False):
        if self.sdr is not None:
            return True
        dev = self.cfg.section("device")
        self._refresh_model()
        mi = self.model_info
        try:
            if self.sim:
                from .sim import SimSDR
                self.sdr = SimSDR(model=mi["type"])
            elif mi["driver"] == "airspy":
                self.sdr = devices.AirspyDevice(sample_rate=self.scan_fs)
            else:
                from rtlsdr import RtlSdr
                self.sdr = RtlSdr(device_index=int(dev["index"]))
            self._cur_fs = None
            self._applied_ppm = 0
            self._applied_bias = None
            self._apply_device()
            return True
        except Exception as e:  # noqa: BLE001
            if self.sdr is not None:
                try:
                    self.sdr.close()
                except Exception:  # noqa: BLE001
                    pass
            self.sdr = None
            if not quiet:
                self._error(f"Impossibile aprire il ricevitore ({mi['label']}): {e}")
            return False

    def _refresh_model(self):
        """Modello di ricevitore scelto nelle impostazioni e campionamenti che ne derivano."""
        dev = self.cfg.section("device")
        mi = devices.info(dev)
        if mi["driver"] == "rtl":
            mi["scan_fs"] = int(self.cfg.section("scan").get("sample_rate", 2_048_000))
        changed = getattr(self, "model_info", None) is None or any(
            self.model_info.get(k) != mi.get(k) for k in ("type", "scan_fs", "listen_fs"))
        self.model_info = mi
        if changed:
            self._set_rates()
        return changed

    def _close(self):
        self._async_stop()
        if self.sdr is not None:
            try:
                self.sdr.close()
            except Exception:  # noqa: BLE001
                pass
        self.sdr = None

    def _apply_device(self):
        d = self.cfg.section("device")
        g = d.get("gain", "auto")
        self.clip_win = {}
        self.clip_listen = 0.0
        self._lvl_cal = float(d.get("level_cal_db", -50.0))
        self._lvl_ok = bool(d.get("level_calibrated", False))
        self._cur_gain = None
        if str(g).lower() == "auto":
            gains = getattr(self.sdr, "valid_gains_db", None) or [0.0, 9.0, 19.7, 29.7, 38.6, 49.6]
            self.agc = AutoGain(gains, float(d.get("agc_max_db", 40.2)))
            self._set_gain(self.agc.g[self.agc.imax])
        else:
            self.agc = None
            self._set_gain(float(g))
        ppm = int(d.get("ppm", 0) or 0)
        if ppm != getattr(self, "_applied_ppm", 0):
            try:
                self.sdr.freq_correction = ppm
            except Exception:  # noqa: BLE001
                pass  # librtlsdr rifiuta il valore se è già impostato
            self._applied_ppm = ppm
            self.afc_ppm = None     # la stima dell'AFC valeva per la correzione precedente
        if self.model_info.get("bias_tee"):
            bias = bool(d.get("bias_tee", False))
            if bias != self._applied_bias and hasattr(self.sdr, "set_bias_tee"):
                try:
                    self.sdr.set_bias_tee(bias)
                    self._applied_bias = bias
                except Exception as e:  # noqa: BLE001
                    self._error(f"Bias-tee non comandabile: {e}")

    def _set_gain(self, g):
        """Guadagno fisso della chiavetta (l'AGC del sintonizzatore non si usa più)."""
        if self._cur_gain is not None and abs(self._cur_gain - g) < 0.05:
            return
        try:
            self.sdr.gain = float(g)
            self._cur_gain = float(g)
        except Exception as e:  # noqa: BLE001
            self._error(f"Guadagno non applicabile: {e}")

    @property
    def _gain_db(self):
        return self._cur_gain

    @staticmethod
    def _levels(x):
        """Saturazione (frazione di campioni con I o Q a fondo scala) e picco del segnale (0-1)."""
        k = x[:: max(1, len(x) // 32768)]
        a = np.maximum(np.abs(k.real), np.abs(k.imag))
        clip = float(np.mean(a > 0.98))
        n = len(a)
        peak = float(np.partition(a, n - 1 - n // 2000)[n - 1 - n // 2000]) if n else 0.0     # 99,95° percentile
        return clip, peak

    def _set_fs(self, fs):
        if self._cur_fs != fs:
            self._async_stop()
            self.sdr.sample_rate = fs
            self._cur_fs = fs

    # --- lettura continua per l'ascolto ---------------------------------------
    # Con la lettura "sincrona" (read_samples) la chiavetta perde i campioni che arrivano mentre il
    # programma elabora il blocco precedente: in FM non si sente quasi, ma i modi digitali perdono il
    # passo dei simboli e le supertrame vocali DMR (360 ms) si spezzano: voce incomprensibile.
    # In ascolto si usa quindi la lettura asincrona di librtlsdr (come rtl_fm): un thread riceve i
    # blocchi senza interruzioni e li accoda; l'elaborazione li prende dalla coda.
    def _async_start(self):
        if self._async_thr is not None or self.sdr is None:
            return
        q = queue.Queue(maxsize=96)                 # circa 3 s di margine
        self._aq = q
        self._abuf = np.empty(0, np.complex64)
        sdr = self.sdr

        iq = bool(getattr(sdr, "raw_is_iq", False))     # Airspy: blocchi già complessi

        def cb(buf, _ctx):
            try:
                q.put_nowait(buf if iq else bytes(buf))
            except queue.Full:
                self.async_drops += 1

        def run():
            try:
                sdr.read_bytes_async(cb, ASYNC_BYTES)
            except Exception as e:  # noqa: BLE001
                log.warning("lettura continua terminata: %s", e)
            q.put(None)                             # sblocca chi aspetta

        self._async_thr = threading.Thread(target=run, daemon=True, name="rtl-async")
        self._async_thr.start()

    def _async_stop(self):
        t = self._async_thr
        if t is None:
            return
        try:
            self.sdr.cancel_read_async()
        except Exception:  # noqa: BLE001
            pass
        t.join(timeout=3.0)
        self._async_thr = None
        self._aq = None
        self._abuf = np.empty(0, np.complex64)

    def _async_flush(self):
        """Dopo un cambio di frequenza: scarta i campioni ancora in coda."""
        q = self._aq
        if q is None:
            return
        try:
            while True:
                if q.get_nowait() is None:
                    q.put(None)
                    break
        except queue.Empty:
            pass
        self._abuf = np.empty(0, np.complex64)

    def _read_cont(self, n):
        self._async_start()
        while len(self._abuf) < n:
            try:
                b = self._aq.get(timeout=3.0) if self._aq is not None else None
            except queue.Empty:
                b = None
            if b is None:
                self._async_stop()
                self._error("Errore di lettura dalla chiavetta: nessun dato")
                self._go_idle()
                self._close()
                return None
            if isinstance(b, np.ndarray):
                x = b
            else:
                u = np.frombuffer(b, dtype=np.uint8).astype(np.float32)
                x = (((u[0::2] - 127.5) + 1j * (u[1::2] - 127.5)) * (1.0 / 127.5)).astype(np.complex64)
            self._abuf = np.concatenate((self._abuf, x)) if len(self._abuf) else x
        out, self._abuf = self._abuf[:n], self._abuf[n:]
        return out

    def _note_clip(self, x, win=None):
        """Saturazione della chiavetta: campioni con I o Q a fondo scala (l'ADC è a 8 bit).
        In ascolto media breve; in scansione l'ultima misura di ogni finestra (conta la peggiore)."""
        if x is None or len(x) == 0:
            return
        f, peak = self._levels(x)
        if win is None:
            self.clip_listen = 0.6 * self.clip_listen + 0.4 * f
        else:
            self.clip_win[win] = f
        bad = False
        if self.agc is not None:
            key = win if win is not None else ("L", self.chain.freq if self.chain is not None else 0)
            i_old = self.agc.idx.get(key, self.agc.imax)
            g, bad = self.agc.update(key, f, peak, up_after=3 if win is not None else 40)
            if win is not None and self.agc.idx.get(key, self.agc.imax) > i_old:
                self._imd_raised[win] = i_old       # alla prossima lettura si verifica il gradino
            if g is not None:
                self._set_gain(g)
                if win is None:
                    self.clip_listen = 0.0      # nuova misura con il nuovo guadagno
        return bad

    # --- scanner che impara ------------------------------------------------------------------
    @property
    def learn(self):
        if self._learn is None:
            st = None
            path = getattr(self, "learn_path", None)
            if path and os.path.exists(path):
                try:
                    with open(path) as f:
                        st = json.load(f)
                    if st.get("model") != self.model_info["type"]:
                        st = {"spurs": st.get("spurs", {})}     # altro ricevitore: il fondo si reimpara
                except (OSError, ValueError):
                    st = None
            self._learn = ScanLearn(st)
        return self._learn

    def learn_save(self, force=False):
        path = getattr(self, "learn_path", None)
        if not path or self._learn is None or not self._learn.dirty:
            return
        if not force and time.time() - self._learn_saved < 300:     # al più ogni 5 minuti (scheda SD)
            return
        try:
            st = self._learn.state()
            st["model"] = self.model_info["type"]
            tmp = path + ".tmp"
            with open(tmp, "w") as f:
                json.dump(st, f)
            os.replace(tmp, path)
            self._learn.dirty = False
            self._learn_saved = time.time()
        except OSError:
            log.exception("salvataggio dello scanner che impara")

    # --- intermodulazione (prova del gradino di guadagno) ----------------------------------
    IMD_EVERY = 120.0           # s tra due prove della stessa finestra
    IMD_STRONG_DB = 30.0        # serve un segnale almeno 30 dB sopra il fondo per produrre copie visibili
    IMD_STEP_DB = 6.0           # gradino di guadagno della prova
    IMD_CAP_S = 900.0           # dopo un'intermodulazione il guadagno resta limitato per 15 minuti

    def _imd_on(self):
        return self.agc is not None and bool(self.cfg.section("scan").get("imd_check", True))

    def _imd_psd(self, gain, nblock, nfft, settle):
        """Spettro medio a un guadagno dato, sulla sintonia attuale (lettura diretta, campioni grezzi)."""
        self._set_gain(gain)
        if self._read(settle) is None:
            return None
        x = self._read(nblock)
        if x is None:
            return None
        return dsp.patch_dc(dsp.psd_segments(x, nfft, SCAN_SEGS).mean(axis=0))

    def _imd_lower(self, i):
        """Indice del guadagno circa IMD_STEP_DB più basso (almeno un passo)."""
        g = self.agc.g
        cands = [k for k in range(i) if g[k] <= g[i] - self.IMD_STEP_DB + 0.3]
        return cands[-1] if cands else max(0, i - 1)

    def _imd_test(self, key, i, i_lo, p_hi, nblock, nfft, settle):
        """Prova con conferma: spettro al guadagno basso, confronto con quello alto appena letto, poi una terza
        lettura al guadagno alto e secondo confronto. Le copie devono comparire in entrambi: un trasmettitore che
        si accende o si spegne tra una lettura e l'altra non le riproduce. Restituisce il verdetto o None."""
        g = self.agc.g
        dg = g[i] - g[i_lo]
        if dg < 2.0:
            return None
        p_lo = self._imd_psd(g[i_lo], nblock, nfft, settle)
        if p_lo is None:
            return None
        r1 = dsp.imd_compare(p_lo, p_hi, dg)
        if not r1["overload"] or r1["scene"]:
            self._set_gain(g[i])
            return None
        p_hi2 = self._imd_psd(g[i], nblock, nfft, settle)
        if p_hi2 is None:
            return None
        r2 = dsp.imd_compare(p_lo, p_hi2, dg)
        if not r2["overload"] or r2["scene"]:
            return None
        same = any(abs(a - b) <= 6 for a in r1["bins"] for b in r2["bins"])
        compressed = r1["slope"] < 0.6 and r2["slope"] < 0.6
        if not (same or compressed):
            return None
        r2["dg"] = dg
        return r2

    def _imd_verdict(self, key, center, fs, nfft, i, i_lo, r):
        g = self.agc.g
        self.agc.set_cap(key, i_lo, self.IMD_CAP_S)
        self._set_gain(g[i_lo])
        freqs = [round((center + (b - nfft // 2) * fs / nfft) / 1e6, 4) for b in r["bins"]]
        ev = {"ts": time.time(), "center": center, "from": g[i], "to": g[i_lo], "freqs": freqs[:6],
              "compressed": r["slope"] < 0.6}
        self.imd_events.append(ev)
        del self.imd_events[:-20]
        where = ", ".join(f"{f:.4f}" for f in freqs[:4]) if freqs else "nella banda"
        log.info("intermodulazione intorno a %.3f MHz (copie a %s): guadagno da %g a %g dB",
                 center / 1e6, where, g[i], g[i_lo])
        self.ev.emit({"t": "info", "msg": f"Intermodulazione evitata intorno a {center / 1e6:.3f} MHz "
                                          f"(copie false a {where} MHz): guadagno da {g[i]:g} a {g[i_lo]:g} dB"})

    def _imd_scan(self, wc, p, floor, now):
        """Prova del gradino in scansione: quando il guadagno di una finestra è appena salito e, ogni
        IMD_EVERY secondi, nelle finestre con segnali forti. True se l'intermodulazione è confermata."""
        if not self._imd_on():
            return False
        i = self.agc.idx.get(wc, self.agc.imax)
        raised = self._imd_raised.pop(wc, None)
        st = self._imd.get(wc, 0.0)         # finestra mai provata: alla prima visita, prima di cercare segnali
        if raised is None and now < st:
            return False
        # le prove successive sparse nel tempo, così non capitano tutte nello stesso giro
        nxt = now + self.IMD_EVERY * float(np.random.uniform(0.8, 1.2))
        if i == 0 or float(p.max()) < floor * 10 ** (self.IMD_STRONG_DB / 10):
            self._imd[wc] = nxt
            return False
        self._imd[wc] = nxt
        i_lo = raised if raised is not None and raised < i else self._imd_lower(i)
        r = self._imd_test(wc, i, i_lo, p, self.scan_block, self.scan_nfft, self.scan_settle)
        if r is None:
            return False
        self._imd_verdict(wc, wc, self.scan_fs, self.scan_nfft, i, i_lo, r)
        # si riprova alla prossima visita, prima di cercare segnali: se le copie restano si scende ancora, e lo
        # scanner non cerca mai segnali in una lettura dove il confronto non è risultato pulito
        self._imd[wc] = 0.0
        return True

    def _imd_listen_start(self, freq, center):
        """All'avvio dell'ascolto: prova sui campioni grezzi (circa 1 MHz di banda con le RTL-SDR), che
        comprendono anche i segnali forti fuori dal canale. Se c'è intermodulazione il guadagno scende (fino a
        tre volte); il guadagno provato diventa il tetto dell'ascolto, così il guadagno automatico non risale
        oltre quello che è stato verificato."""
        if not self._imd_on():
            return
        key = ("L", freq)
        nfft = self.listen_fs // 1000
        nblock, settle = nfft * 96, nfft * 8
        for _ in range(3):
            i = self.agc.idx.get(key, self.agc.imax)
            if i == 0:
                return
            p = self._imd_psd(self.agc.g[i], nblock, nfft, settle)
            if p is None:
                return
            if float(p.max()) < dsp.noise_floor(p) * 10 ** (self.IMD_STRONG_DB / 10):
                return                          # niente di abbastanza forte da produrre copie
            i_lo = self._imd_lower(i)
            r = self._imd_test(key, i, i_lo, p, nblock, nfft, settle)
            if r is None:
                self.agc.set_cap(key, i, self.IMD_CAP_S)
                return
            self._imd_verdict(key, center, self.listen_fs, nfft, i, i_lo, r)

    def _clip_now(self):
        if self.state in ("scan", "paused") or (self.state == "memscan" and not self.chain):
            return max(self.clip_win.values(), default=0.0)
        return self.clip_listen

    def _new_pre(self):
        """Filtro e riduzione da listen_fs a 240 kS/s. Con le RTL-SDR (960 kS/s) è lo stesso di sempre;
        con l'Airspy (3 MS/s) due stadi: 3 MS/s -> 600 kS/s, poi 600 kS/s -> 240 kS/s (fattore 2/5)."""
        fs = self.listen_fs
        if fs % LISTEN_FS == 0:
            return dsp.PolyDecimator(dsp.lowpass(100_000, fs, 127), fs // LISTEN_FS)
        if fs == 3_000_000:
            return dsp.Cascade(dsp.FastDecimator(dsp.lowpass(200_000, fs, 31), 5),
                               dsp.RationalResampler(dsp.lowpass(100_000, 1_200_000, 64), 2, 5))
        raise ValueError(f"campionamento d'ascolto non gestito: {fs}")

    def _nin(self, n):
        """Campioni da leggere alla chiavetta per averne n a 240 kS/s."""
        return -(-n * self.listen_fs // LISTEN_FS)

    def _set_rates(self):
        """Campionamenti e blocchi della scansione secondo il ricevitore: un bin da 1 kHz, blocchi da 96 ms
        e assestamento di 8 ms come sempre (alle RTL-SDR: 2048, 196608 e 16384 campioni)."""
        mi = self.model_info
        self.scan_fs = int(mi["scan_fs"])
        self.listen_fs = int(mi["listen_fs"])
        self.scan_nfft = self.scan_fs // 1000
        self.scan_block = self.scan_nfft * 96
        self.scan_settle = self.scan_nfft * 8
        self._pre = None

    def _read_listen(self, n):
        """n campioni a 240 kS/s, letti a 960 kS/s e filtrati da Spectra (niente segnali ripiegati)."""
        x = self._read_cont(self._nin(n))
        if x is None:
            return None
        self._note_clip(x)
        if getattr(self, "_pre", None) is None:
            self._pre = self._new_pre()
        return self._pre.process(x)

    def _read(self, n):
        self._async_stop()                          # lettura sincrona: scansione, calibrazione
        try:
            return np.asarray(self.sdr.read_samples(n), dtype=np.complex64)
        except Exception as e:  # noqa: BLE001
            self._error(f"Errore di lettura dalla chiavetta: {e}")
            self._go_idle()
            self._close()
            return None

    # --- ciclo principale ---------------------------------------------------
    def run(self):
        if self.cfg.section("acars").get("autostart"):
            log.info("ACARS automatico all'avvio attivo")
            self.command("acars_start")
        elif self.cfg.section("general").get("autoscan"):
            log.info("scansione automatica all'avvio attiva")
            self.want_scan = True
        while True:
            try:
                self._handle_commands()
                if self.state == "dab":
                    # S-meter del DAB: l'SNR lo misura welle-cli (la chiavetta è sua), letto ogni 2 s
                    now = time.time()
                    if now - getattr(self, "_dab_snr_t", 0.0) >= 2.0:
                        self._dab_snr_t = now
                        m = self.dab.mux(timeout=0.5)
                        v = m.get("demodulator_snr") if m else None
                        self._dab_snr = float(v) if isinstance(v, (int, float)) else None
                    snr = getattr(self, "_dab_snr", None)
                    self._emit_status(snr=snr, open_=snr is not None and snr >= 5.0)
                    time.sleep(0.3)
                elif self.state == "adsb":
                    self.adsb.watchdog()
                    self._emit_status()
                    time.sleep(0.3)
                elif self.state == "acars":
                    self.acars.watchdog()
                    self._emit_status()
                    time.sleep(0.2)
                elif self.state == "sonde":
                    self.sonde.watchdog()
                    self._emit_status()
                    time.sleep(0.3)
                elif self.state == "paused":
                    self._emit_status()
                    time.sleep(0.1)
                elif self.state == "idle":
                    if self.want_scan and time.time() >= self._next_retry:
                        self._try_resume_scan()
                    time.sleep(0.1)
                elif self.state in ("listen", "hold"):
                    self._listen_step()
                elif self.state == "memscan":
                    self._listen_step()
                    self._memscan_step()
                elif self.state == "scan":
                    self._scan_step()
            except Exception as e:  # noqa: BLE001
                log.exception("errore nel motore")
                self._error(f"Errore interno: {e}")
                try:
                    self._go_idle()
                except Exception:  # noqa: BLE001
                    log.exception("errore nel ritorno a riposo")
                    self.chain = None
                    self.hold = None
                    self.state = "idle"
                time.sleep(0.5)

    def _try_resume_scan(self):
        """Avvia o riprende la scansione; se la chiavetta manca riprova ogni 10 s."""
        self._next_retry = time.time() + 10.0
        if self._open(quiet=self._retry_quiet):
            self._retry_quiet = False
            self._stop_listen()
            self.plan_dirty = True
            self.state = "scan"
            self.ev.emit({"t": "info", "msg": "Scansione avviata automaticamente."})
        else:
            if not self._retry_quiet:
                self._error("Chiavetta non disponibile: nuovo tentativo ogni 10 secondi.")
            self._retry_quiet = True
        self._emit_status(force=True)

    def _handle_commands(self):
        while True:
            try:
                name, arg = self.cmds.get_nowait()
            except queue.Empty:
                return
            if name in ("listen", "scan") and self.state == "acars":
                self._stop_acars()
            if name in ("listen", "scan", "acars_start", "dab_start", "dab_scan", "sonde_start", "calibrate",
                        "iq_record", "memscan", "dupcheck", "gainfind") and self.state == "adsb":
                self._stop_adsb()
            if name in ("listen", "scan", "acars_start", "dab_start", "dab_scan", "calibrate", "iq_record",
                        "dupcheck", "gainfind") and self.state == "sonde":
                self._stop_sonde()
            if name in ("listen", "scan", "acars_start") and self.state == "dab":
                self._stop_dab()
            if name == "calibrate":
                self._calibrate(arg)
            elif name == "dupcheck":
                self._dupcheck(arg)
            elif name == "gainfind":
                self._gain_find(arg)
            elif name == "iq_record":
                self._iq_record(arg)
            elif name in ("dab_start", "dab_scan", "sonde_start", "adsb_start", "acars_start") \
                    and not self.model_info.get("external"):
                what = {"dab_start": "DAB", "dab_scan": "DAB", "sonde_start": "Radiosonde", "adsb_start": "ADS-B",
                        "acars_start": "ACARS"}[name]
                self._error(f"{what}: usa un programma esterno che funziona solo con le RTL-SDR, non con "
                            f"{self.model_info['label']}.")
            elif name == "dab_start":
                self._start_dab(arg)
            elif name == "dab_stop":
                if self.state == "dab":
                    self._stop_dab()
            elif name == "dab_scan":
                self._dab_scan()
            elif name == "sonde_start":
                self._start_sonde()
            elif name == "sonde_stop":
                if self.state == "sonde":
                    self._stop_sonde()
            elif name == "adsb_start":
                self._start_adsb()
            elif name == "adsb_stop":
                if self.state == "adsb":
                    self._stop_adsb()
            elif name == "acars_start":
                self._start_acars()
            elif name == "acars_stop":
                if self.state == "acars":
                    self._stop_acars()
            elif name == "listen":
                self.want_scan = False
                if self._open():
                    if self.hold:
                        self._end_hold(resume=False)
                    self._setup_listen(arg["freq"], arg["mode"], arg["bw"])
                    self.state = "listen"
            elif name == "tune":
                self._fine_tune(int(arg))
            elif name == "scan":
                self.want_scan = True
                self._retry_quiet = False
                self._try_resume_scan()
            elif name == "stop":
                self.want_scan = False
                self._go_idle()
            elif name == "memscan":
                self._start_memscan()
            elif name == "skip":
                if self.state == "hold":
                    self.hold["skip"] = True
                elif self.state == "memscan":
                    self.mscan["skip"] = True
            elif name == "pause":
                # Pausa: sul segnale resta in ascolto senza limiti di tempo; in scansione si ferma dov'è.
                # Riprendi: continua dallo stesso punto (lo Stop invece azzera e chiude tutto).
                now = time.time()
                if self.state == "memscan":
                    self.mscan["paused"] = not self.mscan.get("paused")
                    self.mscan["last_open"] = now
                elif self.state == "hold":
                    h = self.hold
                    h["paused"] = not h.get("paused")
                    if not h["paused"]:
                        h["start"] = h["last"] = now
                elif self.state == "scan":
                    self.state = "paused"
                elif self.state == "paused":
                    self.state = "scan"
                self._emit_status(force=True)
            elif name == "reload":
                self._load_aliases()
                self.plan_dirty = True
                old_type = self.model_info["type"]
                if self._refresh_model() and self.sdr is not None:
                    # altro ricevitore o altro campionamento: si chiude e si riapre con il profilo nuovo
                    was_scan = self.state in ("scan", "paused") or self.want_scan
                    self._go_idle()
                    self._close()
                    if self.model_info["type"] != old_type:
                        self.ev.emit({"t": "info", "msg": f"Ricevitore: {self.model_info['label']}"})
                        if self._learn is not None:
                            self._learn.base.clear()        # il fondo dei canali dipende dal ricevitore
                            self._learn.dirty = True
                    if was_scan:
                        self.want_scan = True
                elif self.sdr is not None:
                    self._apply_device()
            elif name == "doppler":
                if self.chain is not None and self.state == "listen":
                    self.chain.sat = True
                    self.chain.set_afc(float(arg))
            elif name == "replan":
                self.plan_dirty = True
            elif name == "tempskip_clear":
                self.temp_skip.clear()
            self._emit_status(force=True)

    # --- calibrazione PPM su una portante di frequenza nota ---------------
    def _suspend(self):
        """Sospende ascolto, scansione o ACARS; restituisce la funzione che li fa ripartire."""
        prev = self.state
        prev_listen = (self.chain.freq, self.chain.mode, self.chain.bw) if self.chain else None
        was_acars = prev == "acars"
        was_dab = self.dab.channel if prev == "dab" else None
        if was_acars:
            self._stop_acars()
        if was_dab:
            self._stop_dab()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        resume_scan = self.want_scan or prev in ("scan", "hold", "paused")
        self.want_scan = False

        def finish():
            self.state = "idle"
            if was_acars:
                self._start_acars()
            elif was_dab:
                self._start_dab(was_dab)
            elif prev_listen and prev == "listen" and self._open():
                self._setup_listen(*prev_listen)
                self.state = "listen"
            elif resume_scan:
                self.want_scan = True
                self._next_retry = 0.0
            self._emit_status(force=True)
        return finish

    def _cancel_requested(self, names):
        try:
            name, _ = self.cmds.get_nowait()
            return name in names
        except queue.Empty:
            return False

    # --- registrazione IQ (segnale grezzo, formato SigMF cu8) ----------------
    def _iq_record(self, a):
        finish = self._suspend()
        if not self._open():
            self.ev.emit({"t": "iq", "phase": "error", "msg": "Chiavetta non disponibile."})
            finish()
            return
        if not hasattr(self.sdr, "read_bytes"):
            self.ev.emit({"t": "iq", "phase": "error",
                          "msg": f"La registrazione IQ per ora funziona solo con le RTL-SDR, non con {self.model_info['label']}."})
            finish()
            return
        f, rate, secs = int(a["freq"]), int(a["rate"]), float(a["seconds"])
        need_mb = rate * 2 * secs / 1048576
        if self.free_mb is not None and self.free_mb() < need_mb + 500:
            self.ev.emit({"t": "iq", "phase": "error",
                          "msg": f"Spazio insufficiente: servono {need_mb:.0f} MB più 500 di margine."})
            finish()
            return
        off = 60000 if rate <= 300000 else 200000      # il picco DC resta lontano dal segnale
        center = f + off
        self._async_stop()
        self._set_fs(rate)
        self.sdr.center_freq = center
        chunk = max(16384, (rate // 2) // 512 * 512)     # circa 0,25 s, multiplo di 512 byte
        bytes(self.sdr.read_bytes(chunk))               # scarta i primi campioni
        d = self.cfg.section("device")
        stamp = time.strftime("%Y%m%d_%H%M%S")
        name = f"iq_{stamp}_{f / 1e6:.5f}MHz_{rate // 1000}k"
        os.makedirs(self.iq_dir, exist_ok=True)
        data_path = os.path.join(self.iq_dir, name + ".sigmf-data")
        total, target, t0, last_ev = 0, int(rate * 2 * secs), time.time(), 0.0
        self.state = "iq"
        self._emit_status(force=True)
        cancelled = failed = False
        try:
            with open(data_path, "wb") as fh:
                while total < target:
                    if self._cancel_requested(("iq_cancel", "stop", "scan", "listen", "acars_start")):
                        cancelled = True
                        break
                    buf = bytes(self.sdr.read_bytes(min(chunk, target - total + 511) // 512 * 512 or 512))
                    fh.write(buf)
                    total += len(buf)
                    if time.time() - last_ev > 0.5:
                        last_ev = time.time()
                        self.ev.emit({"t": "iq", "phase": "rec", "elapsed": round(time.time() - t0, 1),
                                      "seconds": secs, "mb": round(total / 1048576, 1)})
        except Exception as e:  # noqa: BLE001
            failed = True
            self.ev.emit({"t": "iq", "phase": "error", "msg": f"Registrazione interrotta: {e}"})
        n_samples = total // 2
        meta = {
            "global": {"core:datatype": "cu8", "core:sample_rate": rate, "core:version": "1.0.0",
                       "core:hw": "RTL-SDR", "core:recorder": "Spectra",
                       "core:description": f"Segnale a {f / 1e6:.5f} MHz, centro registrazione spostato di "
                                           f"{off / 1000:.0f} kHz",
                       "spectra:signal_frequency": f, "spectra:offset_hz": off,
                       "spectra:ppm": int(d.get("ppm", 0) or 0), "spectra:gain": d.get("gain", "auto")},
            "captures": [{"core:sample_start": 0, "core:frequency": center,
                          "core:datetime": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t0))}],
            "annotations": [{"core:sample_start": 0, "core:sample_count": n_samples,
                             "core:freq_lower_edge": f - 12500, "core:freq_upper_edge": f + 12500,
                             "core:label": a.get("label") or "segnale"}],
        }
        if total > 0:
            with open(os.path.join(self.iq_dir, name + ".sigmf-meta"), "w", encoding="utf-8") as fm:
                json.dump(meta, fm, indent=1)
        if not failed:
            self.ev.emit({"t": "iq", "phase": "done", "name": name, "cancelled": cancelled,
                          "seconds": round(n_samples / rate, 1), "mb": round(total / 1048576, 1)})
        finish()

    def _calibrate(self, a):
        finish = self._suspend()
        if not self._open():
            self.ev.emit({"t": "calib", "phase": "error", "msg": "Chiavetta non disponibile."})
            finish()
            return
        f, bw = int(a["freq"]), float(a.get("bw", 12500))
        timeout = float(a.get("timeout", 60))
        off = 60000
        self._set_fs(self.listen_fs)
        self.sdr.center_freq = f + off
        self._read(self._nin(16384))
        self.state = "calib"
        self._emit_status(force=True)
        n = 61440                                   # 0,256 s, risoluzione 3,9 Hz
        win = np.hanning(n)
        freqs = np.fft.fftshift(np.fft.fftfreq(n, 1.0 / LISTEN_FS))
        sel = np.abs(freqs + off) <= bw / 2
        vals, snrs, t0 = [], [], time.time()
        cancelled = False
        while time.time() - t0 < timeout and len(vals) < 16:
            try:
                name, _ = self.cmds.get_nowait()
                if name in ("calib_cancel", "stop", "scan", "listen", "acars_start"):
                    cancelled = True
                    break
            except queue.Empty:
                pass
            x = self._read(self._nin(n + 64))
            if x is None:
                break
            x = self._new_pre().process(x)[64:]          # senza il transitorio iniziale del filtro
            pc = dsp.psd(x, 1024)
            snr = float(dsp.channels_snr(pc, LISTEN_FS, [-off], bw, dsp.noise_floor(pc))[0])
            if snr >= 12.0:
                X = np.fft.fftshift(np.fft.fft(x * win))
                p = X.real ** 2 + X.imag ** 2
                w = np.clip(p[sel] - 4.0 * np.median(p), 0, None)
                if w.sum() > 0:
                    vals.append(float((freqs[sel] * w).sum() / w.sum() + off))
                    snrs.append(snr)
            self.ev.emit({"t": "calib", "phase": "measure", "elapsed": round(time.time() - t0, 1),
                          "snr": round(snr, 1), "n": len(vals), "need": 16,
                          "last": round(vals[-1], 1) if vals else None})
        cur = int(self.cfg.section("device").get("ppm", 0) or 0)
        if cancelled:
            self.ev.emit({"t": "calib", "phase": "error", "msg": "Calibrazione annullata."})
        elif len(vals) >= 6:
            off_hz = float(np.median(vals))
            spread = float(np.percentile(vals, 75) - np.percentile(vals, 25))
            resid = -off_hz / f * 1e6
            exact = cur + resid
            self.ev.emit({"t": "calib", "phase": "done", "freq": f, "offset_hz": round(off_hz, 1),
                          "spread_hz": round(spread, 1), "resid_ppm": round(resid, 2), "current": cur,
                          "exact": round(exact, 2), "proposed": int(round(exact)),
                          "snr": round(float(np.median(snrs)), 1), "samples": len(vals)})
        else:
            self.ev.emit({"t": "calib", "phase": "error",
                          "msg": f"Portante non abbastanza forte o stabile ({len(vals)} misure valide su 6 "
                                 "necessarie). Scegli un segnale più forte o allunga la durata."})
        finish()

    # --- ricerca del guadagno giusto ----------------------------------------------
    # Con un segnale forte vicino (es. un ripetitore a pochi metri) la chiavetta, con l'ADC a 8 bit, va in
    # saturazione e crea copie false su altre frequenze (intermodulazione). Si cerca il guadagno più alto che
    # lascia margine: nessun campione a fondo scala e il picco del segnale sotto l'80% della scala, sulle
    # sintonie dove arrivano i segnali più forti (finestre della scansione e frequenza d'ascolto).
    def _gain_probe(self, center, fs=None, reads=3):
        fs = fs or self.scan_fs
        self._set_fs(fs)
        self.sdr.center_freq = int(center)
        if self._read(self.scan_settle) is None:
            return None
        xs = []
        for _ in range(reads):
            x = self._read(self.scan_block)
            if x is None:
                return None
            xs.append(x)
        x = np.concatenate(xs)
        a = np.maximum(np.abs(x.real), np.abs(x.imag))
        return float(np.mean(a > 0.98)), float(np.percentile(a, 99.99))

    def _gain_find(self, a):
        listen_f = self.chain.freq if self.chain is not None else None
        finish = self._suspend()
        ev = lambda **k: self.ev.emit(dict(k, t="gainfind"))     # noqa: E731
        if not self._open():
            ev(phase="error", msg="Chiavetta non disponibile.")
            finish()
            return
        self.state = "calib"
        self._emit_status(force=True)
        g_conf = self.cfg.section("device").get("gain", "auto")
        gains = sorted(set(float(g) for g in (getattr(self.sdr, "valid_gains_db", None) or
                                                 [0.0, 9.0, 19.7, 29.7, 38.6, 49.6])))
        cancel = ("gainfind_cancel", "stop", "scan", "listen", "acars_start")
        try:
            # sintonie da provare: la frequenza d'ascolto e le finestre della scansione
            centers = []
            if listen_f:
                centers.append(listen_f + int(self.cfg.section("device").get("offset_hz", 60000)))
            if self.plan_dirty or self.plan is None:
                self._build_plan()
            wins = [w[0] for w in (self.plan or [])]
            # con il guadagno più alto in prova si trovano le finestre con i segnali più forti
            self._set_gain(gains[-1])
            scored = []
            for i, wc in enumerate(wins):
                if self._cancel_requested(cancel):
                    ev(phase="error", msg="Ricerca annullata.")
                    return
                m = self._gain_probe(wc, reads=1)
                if m is None:
                    ev(phase="error", msg="Errore di lettura dalla chiavetta.")
                    return
                scored.append((m[0], m[1], wc))     # prima la saturazione, poi il picco
                ev(phase="measure", step="finestre", n=i + 1, need=len(wins))
            scored.sort(reverse=True)
            centers += [wc for _cl, _pk, wc in scored[:4]]
            if not centers:
                ev(phase="error", msg="Nessuna frequenza da provare: attiva un banco o ascolta una frequenza.")
                return
            table, best = [], None
            for gi, g in enumerate(reversed(gains)):
                if self._cancel_requested(cancel):
                    ev(phase="error", msg="Ricerca annullata.")
                    return
                self._set_gain(g)
                worst_clip, worst_pk = 0.0, 0.0
                for c in centers:
                    m = self._gain_probe(c)
                    if m is None:
                        ev(phase="error", msg="Errore di lettura dalla chiavetta.")
                        return
                    worst_clip, worst_pk = max(worst_clip, m[0]), max(worst_pk, m[1])
                table.append({"gain": g, "clip_pct": round(100 * worst_clip, 3), "peak": round(worst_pk, 2)})
                ev(phase="measure", step="guadagni", n=gi + 1, need=len(gains), gain=g)
                if worst_clip == 0.0 and worst_pk <= 0.8:
                    best = g
                    break
            res = {"table": table, "centers": [round(c / 1e6, 4) for c in centers], "current": g_conf}
            if best is None:
                res.update(best=gains[0], msg="Anche con il guadagno più basso la chiavetta resta vicina alla "
                           "saturazione: il segnale è troppo forte. Serve un attenuatore (10-20 dB) sull'antenna "
                           "oppure un'antenna meno esposta verso il trasmettitore.")
            else:
                res.update(best=best, msg=f"Guadagno consigliato: {best} dB (il più alto senza saturazione, con "
                           "margine). Premi Applica per usarlo.")
            ev(phase="done", **res)
        finally:
            self._restore_gain()
            finish()

    # --- verifica di un segnale doppio --------------------------------------------
    # Una trasmissione sentita su due frequenze può essere: (a) un difetto della chiavetta che dipende
    # da dove è sintonizzata (immagine, ripiegamento): cambiando la sintonia la copia cambia livello o
    # sparisce; (b) intermodulazione per sovraccarico: la copia resta alla stessa frequenza ma cala molto
    # più del segnale vero quando si abbassa il guadagno (di circa 3 dB per ogni dB); (c) un segnale vero in
    # aria, per esempio un altro ripetitore della stessa rete con lo stesso traffico: livello stabile a ogni
    # sintonia e stesso calo del segnale principale col guadagno. La misura usa il segnale grezzo della
    # chiavetta (2 MS/s, come la scansione), senza nessuna elaborazione di Spectra.
    def _dup_level(self, f, delta, bw):
        """Livello (dBFS) e SNR del canale f con la chiavetta sintonizzata a f + delta; saturazione."""
        fs = self.scan_fs
        self._set_fs(fs)
        self.sdr.center_freq = int(f + delta)
        if self._read(self.scan_settle) is None:
            return None
        x = self._read(self.scan_block)
        if x is None:
            return None
        clip = float(np.mean((np.abs(x.real) > 0.98) | (np.abs(x.imag) > 0.98)))
        p = dsp.patch_dc(dsp.psd_segments(x, self.scan_nfft, SCAN_SEGS).mean(axis=0))
        floor = dsp.noise_floor(p)
        snr = float(dsp.channels_snr(p, fs, [-delta], bw, floor)[0])
        lvl = float(dsp.channel_dbfs(p, fs, -delta, bw))
        return lvl, snr, clip

    def _dup_listen_level(self, f, bw):
        """Livello e SNR del canale f esattamente come in ascolto: 960 kS/s, sintonia a f + 60 kHz,
        filtro e decimazione di Spectra a 240 kS/s."""
        off = int(self.cfg.section("device").get("offset_hz", 60000))
        self._set_fs(self.listen_fs)
        self.sdr.center_freq = int(f + off)
        if self._read(16384) is None:
            return None
        x = self._read(self._nin(LISTEN_BLOCK + 64))
        if x is None:
            return None
        y = self._new_pre().process(x)[64:]
        p = dsp.psd(y, LISTEN_NFFT)
        floor = dsp.noise_floor(p)
        snr = float(dsp.channels_snr(p, LISTEN_FS, [-off], bw, floor)[0])
        lvl = float(dsp.channel_dbfs(p, LISTEN_FS, -off, bw))
        return lvl, snr, 0.0

    def _dupcheck(self, a):
        finish = self._suspend()
        ev = lambda **k: self.ev.emit(dict(k, t="dupcheck"))     # noqa: E731
        if not self._open():
            ev(phase="error", msg="Chiavetta non disponibile.")
            finish()
            return
        f1, f2, bw = int(a["f1"]), int(a["f2"]), float(a.get("bw", 12500))
        timeout = float(a.get("timeout", 120))
        self.state = "calib"
        self._emit_status(force=True)
        deltas = (300_000, -420_000, 610_000)
        dev = self.cfg.section("device")
        g = dev.get("gain", "auto")
        g_base = float(g) if str(g).lower() != "auto" else self._cur_gain
        manual = g_base is not None
        rel = {d: [] for d in deltas + ("L",)}  # livello copia - livello principale, per sintonia
        s2v = {d: [] for d in deltas + ("L",)}
        clips, t0, cycles = [], time.time(), 0
        cancel = ("dupcheck_cancel", "stop", "scan", "listen", "acars_start")
        try:
            while time.time() - t0 < timeout and cycles < 6:
                if self._cancel_requested(cancel):
                    ev(phase="error", msg="Verifica annullata.")
                    return
                row = []
                for d in deltas + ("L",):
                    if d == "L":
                        m1, m2 = self._dup_listen_level(f1, bw), self._dup_listen_level(f2, bw)
                    else:
                        m1, m2 = self._dup_level(f1, d, bw), self._dup_level(f2, d, bw)
                    if m1 is None or m2 is None:
                        ev(phase="error", msg="Errore di lettura dalla chiavetta.")
                        return
                    row.append((d, m1, m2))
                # conta solo un giro con il segnale principale presente a ogni sintonia (trasmissione in corso)
                if all(m1[1] >= 10.0 for _d, m1, _m2 in row):
                    cycles += 1
                    for d, m1, m2 in row:
                        rel[d].append(m2[0] - m1[0])
                        s2v[d].append(m2[1])
                        clips += [m1[2], m2[2]]
                ev(phase="measure", step="sintonia", n=cycles, need=6, elapsed=round(time.time() - t0, 1),
                   snr1=round(max(m1[1] for _d, m1, _m2 in row), 1))
            if cycles < 3:
                ev(phase="error", msg=f"Il segnale principale non c'era abbastanza a lungo ({cycles} misure "
                                      "valide su 3). Avvia la verifica mentre la frequenza principale trasmette.")
                return
            res = {"f1": f1, "f2": f2, "cycles": cycles, "clip_pct": round(100 * float(np.mean(clips)), 2),
                   "per_tuning": [{"delta_khz": d // 1000, "rel_db": round(float(np.median(rel[d])), 1),
                                   "snr2": round(float(np.median(s2v[d])), 1)} for d in deltas],
                   "listen": {"rel_db": round(float(np.median(rel["L"])), 1),
                              "snr2": round(float(np.median(s2v["L"])), 1)}}
            snr2 = [x["snr2"] for x in res["per_tuning"]]
            rels = [x["rel_db"] for x in res["per_tuning"]]
            snr_l = res["listen"]["snr2"]
            # prova del guadagno: solo con guadagno fisso (con l'automatico il livello non è confrontabile)
            gain_test = None
            if manual and max(snr2) >= 6.0:
                g0 = float(g_base)
                g1 = max(0.0, g0 - 10.0)
                d = deltas[0]
                drops = {g0: [], g1: []}
                n_ok = 0
                while time.time() - t0 < timeout + 60 and n_ok < 4:
                    if self._cancel_requested(cancel):
                        ev(phase="error", msg="Verifica annullata.")
                        return
                    vals = {}
                    for gg in (g0, g1):
                        self._set_gain(gg)
                        m1, m2 = self._dup_level(f1, d, bw), self._dup_level(f2, d, bw)
                        if m1 is None or m2 is None:
                            break
                        vals[gg] = (m1, m2)
                    self._set_gain(g0)
                    if len(vals) == 2 and vals[g0][0][1] >= 10.0 and vals[g1][0][1] >= 6.0:
                        n_ok += 1
                        for gg in (g0, g1):
                            drops[gg].append((vals[gg][0][0], vals[gg][1][0], vals[gg][0][1], vals[gg][1][1]))
                    ev(phase="measure", step="guadagno", n=n_ok, need=4, elapsed=round(time.time() - t0, 1))
                if n_ok >= 2:
                    a0 = np.median(np.array(drops[g0]), axis=0)
                    a1 = np.median(np.array(drops[g1]), axis=0)
                    gain_test = {"g_hi": g0, "g_lo": g1, "drop_main": round(float(a0[0] - a1[0]), 1),
                                 "drop_copy": round(float(a0[1] - a1[1]), 1),
                                 "snr_main_lo": round(float(a1[2]), 1), "snr_copy_lo": round(float(a1[3]), 1)}
            res["gain_test"] = gain_test
            # verdetto
            if max(snr2) < 6.0 and snr_l >= 6.0:
                v = ("ascolto", "La copia c'è solo con la chiavetta impostata come in ascolto (960 kS/s, sintonia 60 kHz "
                     "sopra la frequenza), non alle altre sintonie: è un difetto legato a quella sintonia. "
                     "Segnalamelo con questo risultato: si corregge cambiando sintonia o filtro in ascolto.")
            elif max(snr2) < 6.0:
                v = ("nessuna_copia", "La copia non c'è (meno di 6 dB sul rumore a ogni sintonia, anche con la "
                     "chiavetta impostata come in ascolto): in questo momento la frequenza non riceve la trasmissione "
                     "principale. Se la senti lo stesso in ascolto, ripeti la prova mentre la senti.")
            elif max(snr2) - min(snr2) >= 8.0 or max(rels) - min(rels) >= 8.0:
                v = ("chiavetta_sintonia", "La copia cambia molto (o sparisce) spostando la sintonia della "
                     "chiavetta: è un difetto della RTL-SDR (immagine o ripiegamento), non un segnale vero. "
                     "Spectra lo può evitare scegliendo una sintonia in cui la copia non c'è.")
            elif gain_test and (gain_test["drop_copy"] - gain_test["drop_main"] >= 4.0
                                or (gain_test["snr_copy_lo"] < 4.0 and gain_test["snr_main_lo"] >= 10.0)):
                v = ("intermodulazione", f"Con 10 dB di guadagno in meno il segnale vero cala di "
                     f"{gain_test['drop_main']} dB, la copia di {gain_test['drop_copy']} dB: è "
                     "intermodulazione, la chiavetta è sovraccaricata da segnali forti. Rimedio: abbassare il "
                     "guadagno (e, se serve, un filtro o un'antenna meno esposta).")
            elif gain_test:
                v = ("segnale_vero", "La copia ha lo stesso livello a ogni sintonia e cala come il segnale "
                     "principale quando si abbassa il guadagno: è un segnale vero in aria su quella frequenza, "
                     "per esempio un altro ripetitore della stessa rete che porta lo stesso traffico.")
            else:
                v = ("probabile_vero", "La copia ha lo stesso livello a ogni sintonia, quindi non è un difetto "
                     "della sintonia della chiavetta. Per distinguere un segnale vero dall'intermodulazione serve "
                     "una prova a due guadagni, che non è riuscita (il segnale principale non c'era abbastanza a lungo).")
            res["verdict"], res["msg"] = v
            if res["clip_pct"] >= 0.5:
                res["msg"] += f" Attenzione: il {res['clip_pct']}% dei campioni è a fondo scala (chiavetta saturata)."
            ev(phase="done", **res)
        finally:
            self._restore_gain()
            finish()

    # --- DAB/DAB+ -----------------------------------------------------------------
    def _start_dab(self, channel):
        self._dab_snr = None
        if self.state == "acars":
            self._stop_acars()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.want_scan = False
        self._close()
        self.state = "dab"
        if not self.dab.start(channel):
            self.state = "idle"
        self._emit_status(force=True)

    def _stop_dab(self):
        self.dab.stop()
        self.state = "idle"
        time.sleep(0.5)

    def _dab_scan(self):
        """Ricerca dei multiplex: misura veloce della potenza su ogni canale della Banda III,
        poi welle-cli sui canali con segnale per leggere nome dell'ensemble e servizi."""
        finish = self._suspend()
        if self.state == "dab":
            self._stop_dab()
        if not self._open():
            self.ev.emit({"t": "dab_scan", "phase": "error", "msg": "Chiavetta non disponibile."})
            finish()
            return
        self.state = "dabscan"
        self._emit_status(force=True)
        names = [c for c in DAB_CHANNELS if not c.endswith("N")]
        self._set_fs(self.scan_fs)
        levels = {}
        for i, ch in enumerate(names):
            if self._cancel_requested(("dab_cancel", "stop", "scan", "listen", "acars_start")):
                self.ev.emit({"t": "dab_scan", "phase": "error", "msg": "Ricerca annullata."})
                finish()
                return
            self.sdr.center_freq = int(DAB_CHANNELS[ch] * 1e6)
            if self._read(self.scan_settle) is None:
                finish()
                return
            x = self._read(self.scan_block)
            if x is None:
                finish()
                return
            p = dsp.patch_dc(dsp.psd(x, self.scan_nfft))
            k = self.scan_nfft // 2
            half = int(700_000 / (self.scan_fs / self.scan_nfft))
            levels[ch] = float(10 * np.log10(np.mean(p[k - half:k + half])))
            self.ev.emit({"t": "dab_scan", "phase": "power", "channel": ch, "i": i + 1, "n": len(names)})
        floor = float(np.percentile(list(levels.values()), 25))
        cand = [c for c in names if levels[c] - floor >= 5.0]
        # tra due canali adiacenti con segnale, il più forte (canali sovrapposti)
        cand = sorted(cand, key=lambda c: -levels[c])
        self._close()
        found = []
        for j, ch in enumerate(cand):
            if self._cancel_requested(("dab_cancel", "stop", "scan", "listen", "acars_start")):
                break
            self.ev.emit({"t": "dab_scan", "phase": "decode", "channel": ch, "i": j + 1, "n": len(cand),
                          "level": round(levels[ch] - floor, 1)})
            if not self.dab.start(ch):
                break
            res = self.dab.wait_ensemble(25)
            self.dab.stop()
            time.sleep(0.8)
            if res and res["ensemble"]:
                found.append({"channel": ch, "freq": DAB_CHANNELS[ch], "label": res["ensemble"],
                              "level": round(levels[ch] - floor, 1),
                              "services": [{"sid": s["sid"], "label": s["label"], "type": s["type"],
                                            "pty": s["pty"]} for s in res["services"] if s["label"]]})
        found.sort(key=lambda e: DAB_CHANNELS[e["channel"]])
        self.cfg.update("dab", {"ensembles": found})
        self.ev.emit({"t": "dab_scan", "phase": "done", "ensembles": found,
                      "candidates": len(cand), "decoder": self.dab.available()})
        finish()

    def _start_acars(self):
        """L'ACARS usa la chiavetta in esclusiva: si fermano ascolto e scansione."""
        if self.state == "sonde":
            self._stop_sonde()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.want_scan = False
        self._close()
        self.state = "acars"
        if not self.acars.start():
            self.state = "idle"

    def _start_adsb(self):
        """L'ADS-B (readsb) usa la chiavetta in esclusiva, come ACARS, DAB e radiosonde."""
        if self.state == "sonde":
            self._stop_sonde()
        if self.state == "acars":
            self._stop_acars()
        if self.state == "dab":
            self._stop_dab()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.want_scan = False
        self.mscan = None
        self._close()
        self.state = "adsb"
        if not self.adsb.start():
            self.state = "idle"
        self._emit_status(force=True)

    def _stop_adsb(self):
        self.adsb.stop()
        self.state = "idle"
        time.sleep(0.5)   # lascia il tempo al driver USB di liberare la chiavetta

    def _stop_acars(self):
        self.acars.stop()
        self.state = "idle"
        time.sleep(0.5)   # lascia il tempo al driver USB di liberare la chiavetta

    def _start_sonde(self):
        """Le radiosonde (auto_rx) usano la chiavetta in esclusiva, come ACARS e DAB."""
        if self.sonde is None:
            return
        if self.state == "acars":
            self._stop_acars()
        if self.state == "dab":
            self._stop_dab()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.want_scan = False
        self._close()
        self.state = "sonde"
        if not self.sonde.start():
            self.state = "idle"
        self._emit_status(force=True)

    def _stop_sonde(self):
        if self.sonde is not None:
            self.sonde.stop()
        self.state = "idle"
        time.sleep(0.5)   # lascia il tempo al driver USB di liberare la chiavetta

    def _go_idle(self):
        if self.state == "adsb":
            self._stop_adsb()
        if self.state == "sonde":
            self._stop_sonde()
        if self.state == "acars":
            self._stop_acars()
        if self.state == "dab":
            self._stop_dab()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.state = "idle"
        self._emit_status(force=True)

    # --- ascolto ------------------------------------------------------------
    def _setup_listen(self, freq, mode, bw):
        off = int(self.cfg.section("device").get("offset_hz", 60000))
        self._set_fs(self.listen_fs)
        if self.agc is not None:
            near = None
            for w in (self.plan or []):
                if w[1] and w[1][0].freq <= freq <= w[1][-1].freq:
                    near = w[0]
                    break
            self._set_gain(self.agc.gain(("L", freq), near=near))
        self.sdr.center_freq = freq + off
        self._async_flush()
        if self.agc is not None:
            self._imd_listen_start(freq, freq + off)
            self._set_gain(self.agc.gain(("L", freq)))
        self._pre = self._new_pre()
        self.chain = ListenChain(freq, mode, bw, off)
        self._afc_start(self.chain, freq)       # parte già dall'errore stimato: aggancio immediato
        if mode not in ANALOG:
            # dsd-fme ripartito da zero a ogni frequenza: niente audio vecchio di un'altra frequenza nei
            # suoi buffer. L'audio dei primi istanti lo conserva il decoder e glielo passa appena collegato
            self.decoder.stop()
            self.decoder.start(self.chain.eff_mode)
        else:
            self.decoder.stop()
        if self.aprs is not None:
            if mode == "APRS":
                self.aprs.start(freq)
            else:
                self.aprs.stop()
        self._read_listen(8192)                     # scarta l'assestamento del sintetizzatore

    def _stop_listen(self, keep_decoder=False):
        self._async_stop()
        c = self.chain
        if keep_decoder:
            self.decoder.detach()
        else:
            self.decoder.stop()
        if self.aprs is not None and self.aprs.running:
            self.aprs.stop()
        if c is not None:
            self._process_calls(time.time())
            if c.fm_call:
                self._finish_call(c.fm_call, c.freq, fm=True)
                c.fm_call = None
        self.chain = None

    # --- identificazione: alias e database RadioID ------------------------
    def _load_aliases(self):
        self._aliases = {(a["kind"], int(a["number"])): a for a in self.cfg.section("aliases")}

    def _identify(self, call):
        out = {"tg_name": None, "who": None, "callsign": call.get("callsign"), "ignore": False}
        try:
            tg = int(call["tg"]) if call.get("tg") else None
            src = int(call["src"]) if call.get("src") else None
        except ValueError:
            tg = src = None
        if tg is not None:
            a = self._aliases.get(("tg", tg))
            if a:
                out["tg_name"] = a["name"] or None
                out["ignore"] = out["ignore"] or a["ignore"]
        if src is not None:
            a = self._aliases.get(("id", src))
            if a:
                out["who"] = a["name"] or None
                out["ignore"] = out["ignore"] or a["ignore"]
            elif self.radioid is not None and call.get("mode") in ("DMR", "DMRDM", None) and src >= 100000:
                r = self.radioid.lookup(src)
                if r:
                    out["callsign"] = out["callsign"] or r["callsign"]
                    who = " ".join(x for x in (r["callsign"], r["name"]) if x)
                    out["who"] = who + (f" ({r['loc']})" if r["loc"] else "")
        if not out["who"] and out["callsign"]:
            out["who"] = out["callsign"]
        return out

    # --- chiamate -----------------------------------------------------------
    def _process_calls(self, now):
        c = self.chain
        for kind, call in self.decoder.drain(now):
            if kind == "start":
                if self.recorder is not None and self.recorder.enabled():
                    self.recorder.start(call["uid"], call["start"])
            elif c is not None:
                self._finish_call(call, c.freq)

    def _finish_call(self, call, freq, fm=False, discard=False):
        now = time.time()
        dur = call["last"] - call["start"]
        ident = self._identify(call)
        mode = call.get("mode") or ("FM" if fm else None)
        keep = not discard and dur >= 0.3 and not ident["ignore"]
        audio = None
        if self.recorder is not None:
            meta = {"freq": freq, "mode": mode, "slot": call.get("slot"), "tg": call.get("tg"),
                    "src": call.get("src"), "callsign": ident["callsign"], "enc": call.get("enc")}
            audio = self.recorder.end(call["uid"], meta, keep=keep)
        if not keep:
            return
        if self.hold and self.hold.get("pending"):
            self._confirm_hold(now)
        sid = self.hold["sid"] if self.hold else None
        if sid is None and self.state == "memscan" and self.mscan:
            sid = self.mscan.get("sid")
        if sid is None and self.state == "listen":
            sid = self._listen_session(call, freq, mode)
        row = {"session_id": sid, "freq": freq,
               "start_ts": call["start"], "end_ts": call["last"], "mode": mode,
               "slot": call.get("slot") if call.get("slot") in ("1", "2") else None,
               "tg": call.get("tg"), "src": call.get("src"),
               "callsign": ident["callsign"] or (cw_callsign(call["cw_text"]) if call.get("cw_text") else None),
               "who": call.get("cw_text") or ident["who"], "tg_name": ident["tg_name"], "enc": int(bool(call.get("enc"))),
               "audio": audio, "tones": call.get("tones")}
        row["id"] = self.store.add_call(row)
        row["duration"] = round(dur, 1)
        self.ev.emit(dict(row, t="call"))

    def _listen_session(self, call, freq, mode):
        """Ascolto manuale: le chiamate vanno nel registro sotto una sessione «Ascolto», come le soste
        dello scanner (senza sessione la riga non comparirebbe)."""
        c = self.chain
        snr = float(getattr(c, "last_snr", 0.0) or 0.0) if c is not None else 0.0
        gap = float(self.cfg.section("scan").get("session_gap_s", 8.0) or 8.0)
        try:
            sid, new = self.store.log_hit(freq, "Ascolto", snr, call["start"], gap)
            self.store.touch(freq, snr, call["last"])     # la sessione dura quanto la chiamata
            kw = {"listened": True} if new else {}
            if mode and mode not in ("FM", "AUTO", "AUTO2"):
                kw["mode"] = mode
            elif new and mode == "FM":
                kw["mode"] = "FM"
            info = dict(self.decoder.info) if self.decoder.running else {}
            if info:
                kw["info"] = info
            if kw:
                self.store.set_info(sid, **kw)
            return sid
        except Exception:  # noqa: BLE001
            log.exception("sessione di ascolto non registrata")
            return None

    def _active_calls(self, now):
        out = []
        calls = self.decoder.active_calls()
        if self.chain is not None and self.chain.fm_call:
            calls.append(self.chain.fm_call)
        for call in calls:
            ident = self._identify(call)
            out.append({"slot": call.get("slot"), "mode": call.get("mode"), "tg": call.get("tg"),
                        "src": call.get("src"), "tg_name": ident["tg_name"], "who": ident["who"],
                        "enc": bool(call.get("enc")), "ignore": ident["ignore"],
                        "dur": round(now - call["start"], 1), "cc": call.get("cc"), "ran": call.get("ran"),
                        "tones": call.get("tones")})
        return sorted(out, key=lambda x: x["slot"] or "")

    def _afc_on(self, c):
        if getattr(c, "sat", False):
            return False        # satellite: la correzione la fa il Doppler calcolato
        return c.mode not in ANALOG and bool(self.cfg.section("listen").get("afc", True))

    def _afc_update(self, c, d, y=None):
        """AFC dei modi digitali. Nei segnali a 2/4 livelli (DMR, D-STAR, NXDN, YSF, dPMR, M17) i simboli
        sono equilibrati, quindi la media della frequenza istantanea è lo scostamento della portante.
        La si riporta a zero con un anello lento, che segue anche la deriva della chiavetta che si scalda."""
        # media pesata sulla potenza: le pause dei segnali a divisione di tempo (DMR in diretta, 30 ms
        # sì e 30 no) e il rumore tra un simbolo e l'altro non spostano più la stima
        w = np.abs(y[-len(d):]) ** 2 if y is not None and len(y) >= len(d) else None
        if w is not None and float(w.sum()) > 0:
            err = float(np.sum(w * d) / np.sum(w)) * CHAN_FS / (2.0 * np.pi)
        else:
            err = float(np.mean(d)) * CHAN_FS / (2.0 * np.pi)
        # mai oltre un terzo del canale attorno al centro (0, l'errore già stimato della chiavetta o la
        # portante trovata dalla ricerca larga): così non si aggancia al canale accanto più forte
        lim = self._afc_lim(c)
        k = 0.5 if c.afc_n < 8 else 0.15          # aggancio rapido, poi inseguimento dolce
        c.set_afc(max(c.afc_center - lim, min(c.afc_center + lim, c.afc + k * err)))
        c.afc_n += 1
        if c.afc_n >= 16 and abs(err) < 300 and not c.wide_jumped:
            # dopo un salto della ricerca larga no: se per caso fosse il canale accanto, l'errore sbagliato
            # finirebbe su tutte le frequenze
            ppm = c.afc * 1e6 / c.freq
            self.afc_ppm = ppm if self.afc_ppm is None else 0.9 * self.afc_ppm + 0.1 * ppm
        return err

    def _afc_lim(self, c):
        return min(float(self.cfg.section("listen").get("afc_max_khz", 7.5)) * 1000, 0.35 * c.bw)

    def _wide_on(self, c):
        """Ricerca larga solo finché l'errore della chiavetta non è noto: quando lo è, ogni sintonia parte già
        dal punto giusto e basta l'AFC normale."""
        lc = self.cfg.section("listen")
        return (c.raw is not None and c.bw >= 12_500 and self._afc_on(c) and bool(lc.get("afc_wide", True))
                and self.afc_ppm is None)

    def _wide_span(self, freq):
        """Fin dove cercare: il limite impostato, ma non oltre l'errore credibile di una chiavetta a quella
        frequenza (30 ppm: 13 kHz a 433 MHz, 4,5 kHz a 150 MHz, dove basta l'AFC normale)."""
        return min(float(self.cfg.section("listen").get("afc_wide_khz", 18.0)) * 1000, WIDE_MAX_PPM * 1e-6 * freq)

    def _afc_start(self, c, freq):
        """AFC alla sintonia: parte dall'errore della chiavetta stimato sulle frequenze precedenti."""
        c.afc_center = 0.0
        afc = 0.0
        if self._afc_on(c) and self.afc_ppm is not None:
            span = max(self._afc_lim(c), self._wide_span(freq))
            afc = max(-span, min(span, self.afc_ppm * freq * 1e-6))
            c.afc_center = afc
        c.set_afc(afc)

    def _digital_step(self, c, x, p, snr, d, y, now, synced):
        """Modi digitali, a ogni blocco: AFC, ricerca larga della portante e ripasso dell'inizio della
        trasmissione. Restituisce l'uscita del discriminatore da dare al decoder (di solito il blocco
        appena demodulato; dopo un aggancio, l'inizio della trasmissione rifatto alla frequenza giusta).
        synced: il decoder ha agganciato di recente (None se non c'è un decoder da interrogare)."""
        if c.raw is None or not self._afc_on(c):
            return [d]
        c.raw.append(x)
        c.blk += 1
        replay = False
        if self._wide_on(c) and self._wide_step(c, p, now, synced):
            replay = True
        elif snr >= 10.0:
            if c.last_afc_t is None or now - c.last_afc_t > 0.5:
                c.onset = {"blk": c.blk, "afc": c.afc, "done": False}     # inizia una trasmissione
            c.last_afc_t = now
            err = self._afc_update(c, d, y)
            o = c.onset
            # agganciato per la prima volta, dopo una correzione grande: i primi blocchi il decoder li ha
            # avuti fuori frequenza (e lì c'è l'intestazione con ID e talkgroup)
            if not o["done"] and abs(err) < 300 and abs(c.afc - o["afc"]) >= 800:
                o["done"] = replay = True
        if not replay:
            return [d]
        return self._replay(c)

    def _replay(self, c):
        """Rifà gli ultimi blocchi dall'inizio della trasmissione con la correzione attuale e prende per buona
        la catena rifatta (i suoi filtri sono già allineati al blocco in corso)."""
        n = len(c.raw)
        if c.onset is not None:
            n = max(1, min(n, c.blk - c.onset["blk"] + 1))
        mixer, chan, ch2, fm = c.front(c.offset - c.afc)
        out = []
        for xb in list(c.raw)[-n:]:
            yb = chan.process(mixer.process(xb))
            if ch2 is not None:
                yb = ch2.process(yb)
            out.append(fm.process(yb))
        c.mixer, c.chan, c.ch2, c.fm = mixer, chan, ch2, fm
        return out

    def _wide_step(self, c, p, now, synced):
        """Ricerca larga della portante (modi digitali a 12,5 kHz): se il canale è vuoto ma entro ±18 kHz
        c'è un segnale, la chiavetta è fuori di parecchi ppm. Ci si sposta lì, ma solo se il segnale c'è in
        due blocchi di fila, non cade dove starebbe il canale accanto (±12,5 kHz) e, potendolo chiedere, se
        il decoder aggancia entro due secondi; altrimenti si torna indietro e quella posizione si scarta.
        Da qui non si impara l'errore della chiavetta (lo fa solo l'AFC normale su un segnale centrato)."""
        w = c.wide
        c.wpsd = p if c.wpsd is None else 0.5 * c.wpsd + 0.5 * p
        pend = w["pending"]
        if pend is not None:
            if synced:
                w["pending"] = None
                f = pend["f"]
                log.info("portante a %+.1f kHz dal nominale: decodifica agganciata", f / 1e3)
                self.ev.emit({"t": "info", "msg": f"Portante {f / 1e3:+.1f} kHz fuori centro su {c.freq / 1e6:.5f} MHz: "
                                                  f"ricentrata (errore della chiavetta circa {f * 1e6 / c.freq:+.0f} ppm; "
                                                  f"conviene correggere il PPM in Impostazioni)"})
            elif synced is not None and now - pend["t"] > WIDE_CONFIRM_S:
                c.afc_center = pend["center"]
                c.afc_n = pend["n"]
                c.set_afc(pend["afc"])
                c.wide_jumped = False
                w["tried"].append(pend["f"])
                w["pending"] = None
                log.info("portante a %+.1f kHz: nessun aggancio, torno indietro", pend["f"] / 1e3)
            return False
        if synced:
            w["cand"] = None
            return False
        span = self._wide_span(c.freq)
        if span <= self._afc_lim(c):
            return False
        cands = dsp.carrier_search(c.wpsd, LISTEN_FS, -c.offset, span, c.bw, dsp.noise_floor(c.wpsd), min_db=10.0)
        if not cands:
            w["cand"] = None
            return False
        f = min(cands, key=lambda t: abs(t[0] - c.afc))[0]
        lim = self._afc_lim(c)
        # l'AFC normale è fermo al suo limite e la portante sta oltre: anche questo è un caso da salto
        pinned = abs(c.afc - c.afc_center) >= lim - 100 and abs(f - c.afc_center) > lim and abs(f - c.afc) > 300
        if ((abs(f - c.afc) <= 0.3 * c.bw and not pinned) or abs(abs(f) - 12_500) < 2_500
                or any(abs(f - t) < 0.3 * c.bw for t in w["tried"])):
            w["cand"] = None
            return False
        if w["cand"] is not None and abs(w["cand"] - f) < 1_000:
            w["n"] += 1
        else:
            w["cand"], w["n"] = f, 1
        if w["n"] < 2:
            return False
        w["pending"] = {"t": now, "f": f, "afc": c.afc, "center": c.afc_center, "n": c.afc_n}
        w["cand"] = None
        c.afc_center = f
        c.afc_n = 0
        c.wide_jumped = True
        c.set_afc(f)
        c.onset = {"blk": c.blk - len(c.raw) + 1, "afc": f, "done": False}
        return True

    def _listen_step(self):
        c = self.chain
        x = self._read_listen(LISTEN_BLOCK)
        if x is None or c is None:
            return
        now = time.time()
        dt = LISTEN_BLOCK / LISTEN_FS
        p = dsp.psd(x, LISTEN_NFFT)
        floor = dsp.noise_floor(p)
        if c.mode == "CW":
            pc = dsp.psd(x, CW_NFFT)
            snr = float(dsp.channels_snr(pc, LISTEN_FS, [-c.offset], c.bw, dsp.noise_floor(pc), peak=True)[0])
        else:
            snr = float(dsp.channels_snr(p, LISTEN_FS, [-c.offset + c.afc], c.bw, floor, peak=c.mode == "AM")[0])
        lvl = dsp.channel_dbfs(p, LISTEN_FS, -c.offset + c.afc, c.bw)
        c.lvl = lvl if c.lvl is None else 0.7 * c.lvl + 0.3 * lvl     # S-meter un po' smorzato

        y = c.chan.process(c.mixer.process(x))
        if c.ch2 is not None:
            y = c.ch2.process(y)
        d = c.fm.process(y)
        synced = self.decoder.recent_sync(1.0) if self.decoder.running else None
        for dd in self._digital_step(c, x, p, snr, d, y, now, synced):
            if self.decoder.running:
                self.decoder.feed(dsp.to_dsd_pcm(dd))
        if c.mode == "APRS" and self.aprs is not None and self.aprs.running:
            self.aprs.feed(dsp.to_dsd_pcm(d))      # sempre, anche a squelch chiuso: Dire Wolf ha il suo DCD

        scfg = self.cfg.section("scan")
        lcfg = self.cfg.section("listen")
        if self.state == "memscan" and self.mscan:
            m = self.mscan["cur"]        # scansione memorie: squelch salvato nella memoria
            lcfg.update(squelch_db=float(m.get("squelch_db", 8)), auto_squelch=bool(m.get("auto_squelch")))
        thr = scfg["threshold_db"] if self.state == "hold" else lcfg["squelch_db"]
        if lcfg.get("auto_squelch"):
            # squelch automatico: impara il rumore del canale mentre è chiuso e si tiene
            # "margine" dB sopra la sua media più due deviazioni standard
            margin = float(lcfg.get("auto_margin_db", 5.0))
            sq = min(25.0, max(3.0, c.noise_mu + margin + 2.0 * c.noise_var ** 0.5))
            if snr < sq:
                a = 0.05
                dev = snr - c.noise_mu      # (non usare "d": è il segnale demodulato)
                c.noise_mu += a * dev
                c.noise_var = max(0.05, (1 - a) * (c.noise_var + a * dev * dev))
            c.sq = round(sq, 1)
        else:
            sq = thr
            c.sq = None
        is_open = tone = snr >= sq
        if c.mode == "CW":
            if tone:
                c.cw_open = now
            is_open = now - c.cw_open < CW_HANG_S
        c.is_open = is_open
        if c.mode != "CW" or tone:
            c.last_snr = snr            # in CW resta quello dell'ultima nota, non della pausa
        c.last_detected = None
        c.open_time = c.open_time + dt if is_open else max(0.0, c.open_time - dt)
        digital = self.decoder.recent_sync(1.5)

        # ripieghi del decoder (come fanno OpenWebRX e DSDPlus quando il modo non è quello atteso)
        if c.mode not in ANALOG:
            if (not self.decoder.running and self.decoder.failed_mode == "AUTO"
                    and c.eff_mode == "AUTO" and not c.tried_legacy and self.decoder.available()):
                # versione di dsd-fme senza -ft: si usa direttamente -fa
                self._error("dsd-fme non accetta -ft: in AUTO uso -fa (DMR riconosciuto peggio, conviene aggiornare dsd-fme).")
                c.tried_legacy = True
                self.decoder.start("AUTO2")
            elif (not self.decoder.running and self.decoder.failed_mode == c.eff_mode
                    and c.eff_mode != "AUTO" and self.decoder.available()):
                self._error(f"dsd-fme non accetta le opzioni per {c.eff_mode}: passo al rilevamento automatico.")
                c.eff_mode = "AUTO"
                self.decoder.start("AUTO")
            elif (c.mode == "AUTO" and c.eff_mode == "AUTO" and self.decoder.running
                  and self.decoder.mode == "AUTO" and not c.tried_legacy
                  and c.open_time > 3.0 and not self.decoder.recent_sync(3.0)):
                # -ft (DMR, YSF, P25) non ha agganciato niente: seconda prova con -fa (D-STAR, NXDN...)
                c.tried_legacy = True
                self.ev.emit({"t": "decoder", "line": "# nessun sincronismo DMR/YSF/P25: provo D-STAR/NXDN"})
                self.decoder.start("AUTO2")
            elif (c.mode == "AUTO" and c.eff_mode == "AUTO" and self.decoder.running
                  and self.decoder.mode == "AUTO2" and c.tried_legacy and not c.tried_ft
                  and c.open_time > 3.0 and not self.decoder.recent_sync(3.0)):
                # era rimasto in -fa dalla frequenza precedente e qui non aggancia: prova -ft (DMR, YSF, P25)
                c.tried_ft = True
                self.ev.emit({"t": "decoder", "line": "# nessun sincronismo D-STAR/NXDN: provo DMR/YSF/P25"})
                self.decoder.start("AUTO")
            elif c.eff_mode != c.mode and c.open_time > 3.0 and not self.decoder.recent_sync(3.0):
                self.ev.emit({"t": "decoder", "line": f"# nessun sincronismo {c.eff_mode}: provo AUTO"})
                self.store.forget_mode(c.freq)
                c.eff_mode = "AUTO"
                self.decoder.start("AUTO")

        if c.mode == "AM":
            # demodulazione d'inviluppo con controllo automatico del guadagno
            env = np.abs(c.am_ch.process(y)).astype(np.float32)
            m = float(env.mean()) + 1e-9
            c.am_dc = m if c.am_dc is None else 0.8 * c.am_dc + 0.2 * m
            audio = c.hp.process(c.aud.process(env / c.am_dc - 1.0))
            # volume costante anche con modulazione scarsa (gli aerei modulano spesso al 30%):
            # sale in fretta, scende piano, guadagno tra 1x e 4x rispetto a prima
            r = float(np.sqrt(np.mean(audio * audio))) + 1e-6
            if c.am_rms is None:
                c.am_rms = r
            else:
                c.am_rms = 0.5 * c.am_rms + 0.5 * r if r > c.am_rms else 0.9 * c.am_rms + 0.1 * r
            gain = float(np.clip(11000.0 / c.am_rms, 18000.0, 72000.0))
        elif c.mode == "CW":
            audio = c.cw.process(y, tone)
            c.morse.process(c.cw.z, gate=is_open)
            gain = 14000.0
        else:
            audio = c.hp.process(c.aud.process(d))
            gain = 60000.0
        analog = c.mode in ANALOG or (c.mode == "AUTO" and not digital)
        if is_open and analog:
            a = audio * (gain * float(lcfg.get("audio_gain", 1.0)))
            if c.mode == "AM":
                a = 30000.0 * np.tanh(a / 30000.0)      # limitatore morbido: niente distorsione sui picchi
            pcm = np.clip(a, -32767, 32767).astype("<i2").tobytes()
            self.ev.audio(16000, pcm)
            if c.fm_call is None:
                c.fm_call = {"uid": f"f{next(self._fm_uid)}", "slot": "0", "start": now, "last": now,
                             "mode": c.mode if c.mode in ("AM", "CW", "APRS") else "FM", "enc": False}
                if c.morse is not None:
                    c.fm_call["cw_mark"] = c.morse.total
                if c.tones is not None:
                    c.tones.reset()
                if self.recorder is not None and self.recorder.enabled(fm=True):
                    self.recorder.start(c.fm_call["uid"], now)
            c.fm_call["last"] = now
            if c.tones is not None and c.fm_call["mode"] == "FM" and lcfg.get("tones", True):
                c.tones.process(d)
                c.fm_call["tones"] = c.tones.text() or None
            if self.recorder is not None:
                self.recorder.write(c.fm_call["uid"], 16000, pcm)
        if c.fm_call and c.morse is not None:
            txt = c.morse.since(c.fm_call.get("cw_mark", 0))
            if txt:
                c.fm_call["cw_text"] = txt[-200:]
        if c.fm_call and (digital or now - c.fm_call["last"] > 1.5):
            if c.tones is not None and c.fm_call.get("mode") == "FM" and lcfg.get("tones", True):
                c.tones.finish()            # chiude una selettiva arrivata proprio in fondo
                c.fm_call["tones"] = c.tones.text() or None
            self._finish_call(c.fm_call, c.freq, fm=True, discard=digital)
            c.fm_call = None

        # chiamate digitali: chiusura, registro, alias da ignorare
        self._process_calls(now)
        active = self._active_calls(now)
        for a in active:
            if a["ignore"] and a["slot"] in ("0", "1", "2") and a["mode"] not in ANALOG:
                self.decoder.muted_slots.add(a["slot"])
        if self.state == "hold" and active and all(a["ignore"] for a in active):
            self.hold["skip"] = True

        if digital:
            detected = self.decoder.detected
        elif c.mode in ANALOG:
            detected = c.mode
        elif c.open_time > AUTO_WAIT_S and c.mode == "AUTO":
            # nessun sincronismo digitale: probabilmente FM, ma non e' una certezza
            detected = "FM?" if is_open else None
        else:
            detected = None

        if self.state == "hold":
            h = self.hold
            if h is not None and now - h["start"] > 2.0 and snr >= thr - 3.0:
                # per riconoscere una portante fissa non modulata: larghezza e livello durante la sosta
                w = channel_width(p, LISTEN_FS, -c.offset, c.bw)
                h["w_max"] = max(h.get("w_max", 0.0), w)
                h["lv_min"] = min(h.get("lv_min", snr), snr)
                h["lv_max"] = max(h.get("lv_max", snr), snr)
                h["lv_n"] = h.get("lv_n", 0) + 1
            self._hold_step(now, snr, thr, detected)
        c.last_detected = detected

        # in CW, a squelch aperto, l'S-meter non cade a ogni pausa tra punti e linee
        self._emit_status(snr=c.last_snr if c.mode == "CW" and is_open else snr, open_=is_open, detected=detected)
        if now - self._last_spec > 0.25:
            self._last_spec = now
            self.ev.emit({"t": "spectrum", "center": c.freq + c.offset, "span": LISTEN_FS,
                          "freq": c.freq, "bw": c.bw, "db": dsp.spectrum_db(p).tolist(),
                          "floor": round(10 * np.log10(floor), 1)})

    # --- scansione ----------------------------------------------------------
    def _build_plan(self):
        cfg = self.cfg.all()
        lock = set(cfg["lockout"])
        # frequenze memorizzate da saltare (le prioritarie restano controllate a parte)
        mems = sorted(int(round(m["freq_mhz"] * 1e6)) for m in cfg.get("memories", [])) \
            if cfg["scan"].get("skip_memories") else []

        def memorized(f):
            i = bisect.bisect_left(mems, f - 500)
            return i < len(mems) and mems[i] <= f + 500

        chans, seen = [], set()
        for b in cfg["banks"]:
            if b.get("enabled"):
                for c in bank_channels(b):
                    if c.freq not in seen:
                        seen.add(c.freq)
                        # le frequenze escluse e quelle memorizzate saltate restano nella misura: se lì c'è
                        # una portante forte, i canali a 12,5 kHz sopra e sotto vengono riconosciuti come suo
                        # "trabocco". Togliendole del tutto, lo scanner si fermava proprio accanto a loro
                        c.mute = c.freq in lock or bool(mems and memorized(c.freq))
                        chans.append(c)
        # un canale "di guardia" (solo misurato) oltre ciascun estremo dei banchi: una portante forte appena
        # fuori dal banco non fa più fermare lo scanner sul primo o sull'ultimo canale. Si aggiungono dopo
        # tutti i banchi, così non prendono mai il posto di un canale vero di un altro banco
        for b in cfg["banks"]:
            if b.get("enabled") and b.get("start_mhz") and b.get("end_mhz"):
                step = exact_step(b["step_khz"]) * 1000
                for f in (int(round(b["start_mhz"] * 1e6 - step)), int(round(b["end_mhz"] * 1e6 + step))):
                    if f not in seen:
                        seen.add(f)
                        chans.append(Channel(f, b["bw_khz"] * 1000, b, mute=True))
        chans.sort(key=lambda c: c.freq)
        fs = self.scan_fs
        self.plan = build_windows(chans, fs)
        self.plan_fs = fs
        self.win = 0
        # tutti i canali dei banchi, già al loro posto nel grafico anche prima di essere misurati
        self.sweep = {c.freq: 0.0 for c in chans if not c.mute}
        self.sweep_bank = {c.freq: c.bank["name"] for c in chans if not c.mute}
        self.plan_dirty = False
        self.ev.emit({"t": "plan", "channels": len(chans), "windows": len(self.plan)})

    def _scan_step(self):
        if self.plan_dirty or self.plan is None:
            self._build_plan()
        if not self.plan:
            self._error("Nessun canale da scansionare: attiva almeno un banco.")
            self._go_idle()
            return
        fs = self.plan_fs
        if self._prio_due(time.time()):
            hit = self._prio_probe(fs)
            if hit:
                self._start_prio_hold(*hit)
                return
        self._set_fs(fs)
        if self.win >= len(self.plan):
            self.win = 0
        wc, chans, offs, bws = self.plan[self.win]
        if self.agc is not None:
            self._set_gain(self.agc.gain(wc))
        self.sdr.center_freq = wc
        if self._read(self.scan_settle) is None:
            return
        x = self._read(self.scan_block)
        if x is None:
            return
        if self._note_clip(x, wc) and self.agc is not None:
            # chiavetta saturata: la lettura contiene copie false (intermodulazione). Non si cerca niente
            # qui; il guadagno è già stato abbassato e la finestra si rimisura subito
            return
        now = time.time()
        segs = dsp.psd_segments(x, self.scan_nfft, SCAN_SEGS)
        p = dsp.patch_dc(segs.mean(axis=0))
        floor = dsp.noise_floor(p)
        if self._imd_scan(wc, p, floor, now):
            # intermodulazione confermata: questa lettura contiene copie false. Il guadagno è già stato
            # abbassato; la finestra si rimisura al prossimo giro
            return
        peak = [ch.bank.get("mode") in PEAK_MODES for ch in chans]
        snrs = dsp.channels_snr(p, fs, offs, bws, floor, peak=peak)
        # segnali a burst (DMR in diretta, dPMR a pacchetti): la media sui 48 ms li attenua fino a 10 dB.
        # Si guarda anche il pezzo da 8 ms più forte, con 2 dB di margine contro i picchi di rumore
        burst = np.max([dsp.channels_snr(dsp.patch_dc(sg), fs, offs, bws, floor, peak=peak) for sg in segs], axis=0)
        snrs = np.maximum(snrs, burst - 2.0)
        scfg = self.cfg.section("scan")
        thr = float(scfg["threshold_db"])
        if now - self._last_spec > 0.25:
            # spettro della porzione di banda che lo scanner sta esaminando (grafico classico)
            self._last_spec = now
            self.ev.emit({"t": "spectrum", "center": wc, "span": fs, "freq": None, "bw": None,
                          "thr": thr, "db": dsp.spectrum_db(p).tolist(),
                          "floor": round(10 * np.log10(floor), 1)})
        best = None
        cands = []
        learn = self.learn if scfg.get("learn_threshold", True) or scfg.get("auto_spurs", True) else None
        if learn is not None and scfg.get("learn_threshold", True):
            eff = np.array([learn.threshold(ch.freq, thr) for ch in chans])     # soglia imparata per canale
        else:
            eff = np.full(len(chans), thr)
        above = snrs >= eff
        spur_on = learn is not None and bool(scfg.get("auto_spurs", True))
        for k, (ch, snr) in enumerate(zip(chans, snrs)):
            snr = float(snr)
            if ch.mute:
                continue            # misurato solo per i vicini
            self.sweep[ch.freq] = snr
            self.sweep_bank[ch.freq] = ch.bank["name"]
            if spur_on and learn.is_spur(ch.freq):
                res = learn.spur_seen(ch.freq, snr, channel_width(p, fs, offs[k], bws[k]), thr, self.sweep_count)
                if res is None:
                    continue        # portante fissa non modulata: esclusa, ma ancora misurata
                if res == "modulata":
                    self.ev.emit({"t": "info", "msg": f"{ch.freq / 1e6:.4f} MHz: la portante fissa si è modulata, "
                                                      "la frequenza torna normale"})
            if not above[k]:
                if learn is not None and scfg.get("learn_threshold", True):
                    learn.observe(ch.freq, snr, thr)
                continue
            # canali adiacenti: un vicino più forte "trabocca" nel canale e lì vale solo il più forte,
            # salvo che il più debole sia chiaramente un segnale a sé: sopra soglia anche nella metà
            # lontana dal vicino e separato da lui da una "valle" di almeno 6 dB
            masked = False
            # vicini cercati per frequenza (non per posizione nell'elenco): con banchi sovrapposti a griglie
            # diverse (PMR446 a 6,25 kHz dalla griglia UHF, banchi a 5 o 6,25 kHz) lo stesso segnale cade su
            # più canali vicini e va contato una volta sola
            for j in self._near(chans, k):
                if snrs[j] <= snr:
                    continue
                df = abs(chans[j].freq - ch.freq)
                span = max(ch.bw, chans[j].bw)
                if df < 0.75 * span or snrs[j] - snr >= 25.0:
                    masked = True       # più vicino di un canale: è lo stesso segnale; o il vicino è enorme
                    break
                side = -1 if chans[j].freq > ch.freq else 1
                far = dsp.half_snr(p, fs, offs[k], bws[k], floor, side)
                near = dsp.half_snr(p, fs, offs[k], bws[k], floor, -side)
                valley = dsp.valley_snr(p, fs, offs[k], offs[j], floor)
                # un segnale vero e separato: sopra soglia anche lontano dal vicino, piatto sul suo canale
                # e con una "valle" tra i due
                if not (far >= thr and far >= near - 4.0 and snr - valley >= 6.0):
                    masked = True
                    break
            if masked:
                continue
            cands.append((k, ch, snr))

        # verifica: i candidati si rimisurano con la chiavetta sintonizzata altrove (centro spostato di
        # circa un terzo della banda). Un segnale vero resta dov'è; immagini (la "copia speculare" di un
        # segnale forte), spurie del quarzo e prodotti d'intermodulazione si spostano o spariscono.
        # Così non si registrano portanti inesistenti né si ascolta la stessa cosa su due frequenze.
        if cands:
            real = self._verify(wc, fs, offs, bws, chans, cands, thr, now)
            for k, ch, snr in cands:
                if not real.get(k):
                    self.sweep[ch.freq] = min(self.sweep.get(ch.freq, snr), thr - 1.0)
                    continue
                if spur_on and learn.candidate(ch.freq, snr, channel_width(p, fs, offs[k], bws[k]),
                                               self.sweep_count, now):
                    self.ev.emit({"t": "info", "msg": f"{ch.freq / 1e6:.4f} MHz: portante fissa non modulata "
                                                      "(spuria), esclusa da sola dalla scansione"})
                    log.info("spuria esclusa: %.4f MHz", ch.freq / 1e6)
                    continue
                skipped = self.temp_skip.get(ch.freq, 0) > now
                if self._needs_confirm(ch.bank) and now - self.dig_ok.get(ch.freq, 0) > 600:
                    # digitale da confermare: nel registro solo dopo il sincronismo del decoder
                    if ch.bank.get("listen") and not skipped and (best is None or snr > best[0]):
                        best = (snr, ch, None)
                    continue
                sid, new = self.store.log_hit(ch.freq, ch.bank["name"], snr, now, scfg["session_gap_s"])
                if new:
                    self.ev.emit({"t": "hit", "id": sid, "freq": ch.freq, "bank": ch.bank["name"],
                                  "snr": round(snr, 1), "ts": now})
                if ch.bank.get("listen") and not skipped and (best is None or snr > best[0]):
                    best = (snr, ch, sid)

        self.win += 1
        if self.win >= len(self.plan):
            self.win = 0
            self.sweep_count += 1
            self.learn_save()
        # panoramica: anche a passata non finita (ogni ~1,5 s), così il grafico compare subito
        if self.sweep and now - self._last_sweep > 1.5:
            self._last_sweep = now
            self._emit_sweep(thr)
        self._emit_status(scan_freq=wc)
        if best:
            self._start_hold(*best)

    @staticmethod
    def _near(chans, k):
        """Indici dei canali entro la larghezza di canale (la maggiore dei due) da chans[k]."""
        f, out = chans[k].freq, []
        for step in (-1, 1):
            j = k + step
            while 0 <= j < len(chans) and abs(chans[j].freq - f) <= max(chans[k].bw, chans[j].bw):
                out.append(j)
                j += step
        return out

    def _measure(self, fs, offs, bws, peak):
        """Una lettura di scansione: SNR dei canali (media sui 48 ms e pezzo da 8 ms più forte)."""
        if self._read(self.scan_settle) is None:
            return None
        x = self._read(self.scan_block)
        if x is None:
            return None
        segs = dsp.psd_segments(x, self.scan_nfft, SCAN_SEGS)
        p = dsp.patch_dc(segs.mean(axis=0))
        floor = dsp.noise_floor(p)
        snrs = dsp.channels_snr(p, fs, offs, bws, floor, peak=peak)
        burst = np.max([dsp.channels_snr(dsp.patch_dc(sg), fs, offs, bws, floor, peak=peak) for sg in segs], axis=0)
        return np.maximum(snrs, burst - 2.0)

    def _verify(self, wc, fs, offs, bws, chans, cands, thr, now):
        """Conferma dei candidati con una seconda lettura a sintonia spostata. Esito in cache per 5 s."""
        cache = self._verified
        for f in [f for f, (t, _ok) in cache.items() if now - t > 5.0]:
            del cache[f]
        res, todo = {}, []
        for k, ch, _snr in cands:
            if ch.freq in cache:
                res[k] = cache[ch.freq][1]
            else:
                todo.append(k)
        usable = fs * 0.375 - 10_000
        for sign in (1, -1):
            group = [k for k in todo if (offs[k] > 0) == (sign > 0) and k not in res]
            if not group:
                continue
            for frac in (0.30, 0.22):
                delta = sign * fs * frac
                o2 = [offs[k] - delta for k in group]
                if all(abs(o) <= usable and abs(o) >= 2 * bws[k] for o, k in zip(o2, group)):
                    break
            self.sdr.center_freq = int(wc + delta)
            snr2 = self._measure(fs, o2, [bws[k] for k in group],
                                 [chans[k].bank.get("mode") in PEAK_MODES for k in group])
            for i, k in enumerate(group):
                ok = snr2 is not None and float(snr2[i]) >= thr - 3.0
                res[k] = ok
                cache[chans[k].freq] = (now, ok)
        return res

    # --- hold: ascolto automatico su un segnale trovato -------------------
    # --- scansione delle memorie -------------------------------------------
    def _memscan_list(self):
        """Memorie da scorrere, in ordine alfabetico, senza quelle escluse dalla scansione."""
        return sorted((m for m in self.cfg.section("memories") if m.get("scan", True)),
                      key=lambda m: (str(m.get("name", "")).casefold(), float(m.get("freq_mhz", 0))))

    def _start_memscan(self):
        mems = self._memscan_list()
        if not mems:
            self._error("Nessuna memoria da scansionare: sono tutte escluse o non ce ne sono.")
            return
        if not self._open():
            return
        self.want_scan = False
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.mscan = {"list": mems, "i": -1, "cur": None, "paused": False, "skip": False}
        self.state = "memscan"
        self._memscan_next(time.time())

    def _memscan_next(self, now):
        ms = self.mscan
        # l'elenco si rilegge a ogni passo: una memoria esclusa o aggiunta conta subito
        cur_id = ms["cur"]["id"] if ms.get("cur") else None
        fresh = self._memscan_list()
        if fresh:
            ids = [m["id"] for m in fresh]
            if cur_id in ids:
                ms["i"] = ids.index(cur_id)
            elif cur_id is not None:
                # la memoria corrente è stata esclusa: riparte dalla prima che la segue in ordine
                key = (str(ms["cur"].get("name", "")).casefold(), float(ms["cur"].get("freq_mhz", 0)))
                after = [i for i, m in enumerate(fresh)
                         if (str(m.get("name", "")).casefold(), float(m.get("freq_mhz", 0))) > key]
                ms["i"] = (after[0] if after else 0) - 1
            ms["list"] = fresh
        ms["i"] = (ms["i"] + 1) % len(ms["list"])
        m = ms["cur"] = ms["list"][ms["i"]]
        ms.update(t0=now, sig_start=None, last_open=None, sid=None, touch=0.0, skip=False, mode=None)
        self._setup_listen(int(round(float(m["freq_mhz"]) * 1e6)), m.get("mode", "FM"),
                           float(m.get("bw_khz", 12.5)) * 1000)

    def _memscan_step(self):
        ms, c = self.mscan, self.chain
        if not ms or c is None:
            return
        now = time.time()
        cfg = self.cfg.section("memscan")
        dwell, resume = float(cfg.get("dwell_s", 30) or 0), float(cfg.get("resume_s", 3) or 0)
        if getattr(c, "is_open", False):
            if ms["sig_start"] is None:
                ms["sig_start"] = now
            ms["last_open"] = now
            if now - ms["touch"] > 1.0:     # nel registro, come le soste dello scanner
                ms["touch"] = now
                sid, _ = self.store.log_hit(c.freq, "Memorie", c.last_snr, now, 8.0)
                if sid != ms["sid"]:
                    ms["sid"] = sid
                    self.store.set_info(sid, listened=True)
            det = getattr(c, "last_detected", None)
            if det and det != ms["mode"] and ms["sid"]:
                ms["mode"] = det
                self.store.set_info(ms["sid"], mode=det)
        if ms["skip"]:
            self._memscan_next(now)
        elif ms["paused"]:
            return
        elif ms["sig_start"] is None:
            # niente segnale: breve ascolto (più lungo nei modi digitali) e si passa oltre
            # (in CW di più: tra una parola e l'altra la portante manca anche per un secondo)
            if now - ms["t0"] > (1.5 if c.mode == "CW" else 0.5 if c.mode in ANALOG else 0.8):
                self._memscan_next(now)
        elif now - ms["last_open"] > resume or (dwell > 0 and now - ms["sig_start"] > dwell):
            self._memscan_next(now)

    def _emit_sweep(self, thr):
        items = sorted(self.sweep.items())
        # tratti del grafico per banco: [nome, primo indice, numero di canali]; se due banchi si
        # sovrappongono (es. Air Mil fino a 400 e UHF da 380) il primo finisce dove inizia il secondo
        first = {}
        for i, (f, _) in enumerate(items):
            first.setdefault(self.sweep_bank.get(f, ""), i)
        starts = sorted((i, name) for name, i in first.items())
        banks = [[name, i, (starts[k + 1][0] if k + 1 < len(starts) else len(items)) - i]
                 for k, (i, name) in enumerate(starts)]
        msg = {"t": "sweep", "freqs": [f for f, _ in items], "banks": banks,
               "snr": [round(v, 1) for _, v in items], "thr": thr,
               "count": max(1, self.sweep_count + (1 if self.win else 0))}
        self.last_sweep_msg = msg       # inviata anche ai browser che si collegano dopo
        self.ev.emit(msg)

    def _needs_confirm(self, bank):
        """Banchi digitali (DMR, NXDN, D-STAR...): un segnale vale solo se il decoder ne trova il
        sincronismo. In AUTO solo con l'opzione «solo digitali confermati»."""
        m = bank.get("mode")
        if m in ANALOG or bank.get("prio"):
            return False
        if m == "AUTO":
            return bool(self.cfg.section("scan").get("digital_only", False))
        return True

    def _confirm_hold(self, now):
        h = self.hold
        if not h or not h.get("pending"):
            return
        ch = h["ch"]
        sid, new = self.store.log_hit(ch.freq, ch.bank["name"], h["snr"], h["start"],
                                      self.cfg.section("scan")["session_gap_s"])
        h["sid"], h["pending"] = sid, False
        self.dig_ok[ch.freq] = now
        self.store.set_info(sid, listened=True)
        if new:
            self.ev.emit({"t": "hit", "id": sid, "freq": ch.freq, "bank": ch.bank["name"],
                          "snr": round(h["snr"], 1), "ts": h["start"]})

    def _start_hold(self, snr, ch, sid):
        now = time.time()
        self.hold = {"ch": ch, "sid": sid, "start": now, "last": now, "skip": False, "snr": snr,
                     "info_ver": -1, "mode": None, "touch": 0.0, "reason": None,
                     "pending": sid is None and self._needs_confirm(ch.bank)}
        self._setup_listen(ch.freq, ch.bank["mode"], ch.bw)
        self.state = "hold"
        if sid is not None:
            self.store.set_info(sid, listened=True)
        self.ev.emit({"t": "hold", "freq": ch.freq, "bank": ch.bank["name"], "snr": round(snr, 1)})

    def _hold_step(self, now, snr, thr, detected):
        h = self.hold
        ch = h["ch"]
        scfg = self.cfg.section("scan")
        if h.get("pending"):
            if self.decoder.recent_sync(1.5) or self.decoder.calls:
                self._confirm_hold(now)             # sincronismo trovato: segnale digitale vero
            elif now - h["start"] > max(8.0, float(scfg.get("confirm_s", 8.0))):
                # nessun sincronismo: immagine, trabocco, spuria o segnale non decodificabile.
                # Non entra nel registro e non si riprova per qualche minuto
                self.temp_skip[ch.freq] = now + float(scfg.get("ghost_skip_s", 180.0))
                self._end_hold()
                return
            else:
                return
        # segnale presente: sopra soglia oppure il decoder sta ancora agganciando un digitale
        # (nelle evanescenze il livello scende ma la chiamata continua: non si salta via a metà)
        if snr >= thr - 3.0 or self.decoder.recent_sync(1.0) or self.decoder.calls:
            h["last"] = now
            if now - h["touch"] > 1.0:
                h["touch"] = now
                self.store.touch(ch.freq, snr, now)
        if detected and detected != h["mode"]:
            h["mode"] = detected
            self.store.set_info(h["sid"], mode=detected)
        if self.decoder.running and self.decoder.info_ver != h["info_ver"]:
            h["info_ver"] = self.decoder.info_ver
            info = dict(self.decoder.info)
            if info:
                self.store.set_info(h["sid"], info=info)
        if (not ch.bank.get("prio") and not h.get("paused") and self._prio_due(now)
                and (scfg.get("priority_in_hold") or now - h["last"] >= 0.8)):
            # a squelch chiuso (tra un passaggio e l'altro) il controllo non si sente
            hit = self._prio_probe(self.scan_fs, exclude=ch.freq)
            if hit:
                self._end_hold()
                self._start_prio_hold(*hit)
                return
            self._listen_retune()
        if h["skip"]:
            self.temp_skip[ch.freq] = now + float(scfg["skip_s"])
            self._end_hold()
        elif h.get("paused"):
            h["last"] = now                 # in pausa: resta su questa frequenza finché non si riprende
        elif now - h["start"] > float(scfg["max_hold_s"]):
            self._hold_spur_check(h, ch, now)
            self.temp_skip[ch.freq] = now + float(scfg["skip_s"])
            self._end_hold()
        elif now - h["last"] > float(scfg["hang_s"]):
            self._end_hold()

    def _hold_spur_check(self, h, ch, now):
        """Sosta arrivata al tempo massimo: se per tutto il tempo il segnale è rimasto una portante stretta
        (al più 2 kHz) e di livello costante (entro 3 dB), è una portante fissa non modulata e si esclude. Qui
        la misura è continua (decine di misure al secondo per un minuto), quindi basta una sosta."""
        scfg = self.cfg.section("scan")
        if not scfg.get("auto_spurs", True) or ch.bank.get("prio"):
            return
        if now - h["last"] > 2.0 or h.get("lv_n", 0) < 100 or self.decoder.calls:
            return                                  # non presente per tutto il tempo, o è un digitale vero
        if h.get("w_max", 1e9) <= SPUR_HOLD_WIDTH and h["lv_max"] - h["lv_min"] <= 3.0:
            self.learn.spurs[ch.freq] = {"level": round((h["lv_max"] + h["lv_min"]) / 2, 1),
                                         "width": round(h["w_max"]), "since": now, "last": now, "miss": 0}
            self.learn.dirty = True
            self.learn_save(force=True)
            log.info("spuria esclusa durante la sosta: %.4f MHz", ch.freq / 1e6)
            self.ev.emit({"t": "info", "msg": f"{ch.freq / 1e6:.4f} MHz: portante fissa non modulata (spuria), "
                                              "esclusa da sola dalla scansione"})

    # --- memorie prioritarie ---------------------------------------------------
    def _prio_channels(self):
        out = []
        for m in self.cfg.section("memories"):
            if m.get("priority"):
                bank = {"name": "⚑ " + m["name"], "mode": m["mode"], "listen": True, "prio": True,
                        "sq": None if m.get("auto_squelch") else float(m.get("squelch_db", 8.0))}
                out.append(Channel(int(round(m["freq_mhz"] * 1e6)), float(m["bw_khz"]) * 1000, bank))
        return out

    def _prio_due(self, now):
        scfg = self.cfg.section("scan")
        if not scfg.get("priority", True) or now < self.prio_next:
            return False
        self.prio_next = now + max(0.5, float(scfg.get("priority_s", 2.0)))
        return any(m.get("priority") for m in self.cfg.section("memories"))

    def _prio_probe(self, fs, exclude=None):
        """Controlla velocemente le memorie prioritarie. Restituisce (snr, canale) della più forte
        attiva, oppure None. Le frequenze vicine si misurano con una sola sintonia."""
        chans = [c for c in self._prio_channels() if c.freq != exclude
                 and self.temp_skip.get(c.freq, 0) <= time.time()]
        if not chans:
            return None
        self._set_fs(fs)
        thr = float(self.cfg.section("scan")["threshold_db"])
        best = None
        for wc, wch, offs, bws in build_windows(chans, fs):
            if self.agc is not None:
                self._set_gain(self.agc.gain(("P", wc)))
            self.sdr.center_freq = wc
            if self._read(self.scan_settle) is None:
                return None
            x = self._read(self.scan_block)
            if x is None:
                return None
            if self.agc is not None:
                g, bad = self.agc.update(("P", wc), *self._levels(x), up_after=3)
                if bad:
                    continue            # saturata: si riprova al prossimo controllo col guadagno più basso
            p = dsp.patch_dc(dsp.psd(x, self.scan_nfft))
            floor = dsp.noise_floor(p)
            snrs = dsp.channels_snr(p, fs, offs, bws, floor, peak=[c.bank["mode"] in PEAK_MODES for c in wch])
            for c, snr in zip(wch, snrs):
                snr = float(snr)
                lim = c.bank["sq"] if c.bank["sq"] is not None else thr
                if snr >= max(lim, 3.0) and (best is None or snr > best[0]):
                    best = (snr, c)
        return best

    TUNE_EDGE = 100_000         # il filtro d'ingresso dell'ascolto lascia passare ±100 kHz dal centro

    def tune_range(self):
        """Frequenze raggiungibili con la sintonia fine senza muovere la chiavetta (None se non in ascolto)."""
        c = self.chain
        if c is None or self.state != "listen":
            return None
        center = c.freq + c.offset
        half = self.TUNE_EDGE - c.bw / 2
        return int(center - half), int(center + half)

    def _fine_tune(self, freq):
        """Cursore di sintonia: dentro la banda già ricevuta cambia frequenza spostando solo il mixer digitale
        (nessuna risintonia della chiavetta, nessun buco nell'audio). Fuori banda risintonizza la chiavetta."""
        c = self.chain
        if c is None or self.state != "listen" or freq == c.freq:
            return
        now = time.time()
        if c.fm_call:                       # la trasmissione in corso resta sulla frequenza dov'era
            self._finish_call(c.fm_call, c.freq, fm=True)
            c.fm_call = None
        self._process_calls(now)
        center = c.freq + c.offset
        rng = self.tune_range()
        # RTL-SDR: al centro della banda c'è il picco della componente continua (il motivo dell'offset di
        # sintonia); un canale che ci cadrebbe sopra si ascolta risintonizzando la chiavetta
        dc_hit = self.model_info["driver"] == "rtl" and abs(center - freq) < c.bw / 2 + 5_000
        if rng and rng[0] <= freq <= rng[1] and not dc_hit:
            c.offset = center - freq
        elif rng and rng[0] <= freq <= rng[1]:
            # sul picco centrale: si sposta la chiavetta il minimo indispensabile, dalla parte dov'era, così lo
            # spettro sullo schermo scorre di una decina di kHz e non di 60 (il cursore resta sotto il dito)
            guard = int(c.bw / 2 + 7_500)
            new_center = freq + (guard if center >= freq else -guard)
            c.offset = new_center - freq
            self.sdr.center_freq = new_center
            self._async_flush()
        else:
            c.offset = int(self.cfg.section("device").get("offset_hz", 60000))
            if self.agc is not None:
                self._set_gain(self.agc.gain(("L", freq), near=("L", c.freq)))
            self.sdr.center_freq = freq + c.offset
            self._async_flush()
        if self.agc is not None and ("L", freq) not in self.agc.idx and ("L", c.freq) in self.agc.idx:
            self.agc.idx[("L", freq)] = self.agc.idx[("L", c.freq)]
        c.freq = freq
        c.afc_n = 0
        c.reset_wide()
        self._afc_start(c, freq)            # rifà anche lo spostamento del mixer con il nuovo offset
        c.open_time = 0.0
        self._emit_status(force=True)

    def _listen_retune(self):
        """Dopo un controllo delle prioritarie torna alla frequenza che si stava ascoltando."""
        c = self.chain
        if c is None or self.sdr is None:
            return
        self._set_fs(self.listen_fs)
        if self.agc is not None:
            self._set_gain(self.agc.gain(("L", c.freq)))
        self.sdr.center_freq = c.freq + c.offset
        self._async_flush()

    def _restore_gain(self):
        """Dopo le prove che cambiano il guadagno (ricerca, verifica): torna a quello delle impostazioni."""
        self._cur_gain = None
        if self.agc is not None:
            key = ("L", self.chain.freq) if self.chain is not None else None
            self._set_gain(self.agc.gain(key) if key else self.agc.g[self.agc.imax])
        else:
            self._set_gain(float(self.cfg.section("device").get("gain", 30)))

    def _start_prio_hold(self, snr, ch):
        now = time.time()
        sid, _new = self.store.log_hit(ch.freq, ch.bank["name"], snr, now,
                                       self.cfg.section("scan")["session_gap_s"])
        self.ev.emit({"t": "info", "msg": f"Priorità: {ch.bank['name'][2:]} ({ch.freq / 1e6:.4f} MHz) attiva"})
        self._start_hold(snr, ch, sid)

    def _end_hold(self, resume=True):
        self._stop_listen()
        self.hold = None
        if resume:
            self.state = "scan"
            self.ev.emit({"t": "resume"})
        # pulizia dei salti scaduti
        now = time.time()
        self.temp_skip = {f: t for f, t in self.temp_skip.items() if t > now}

    # --- stato verso l'interfaccia ---------------------------------------
    def _emit_status(self, force=False, snr=None, open_=None, detected=None, scan_freq=None):
        now = time.time()
        if not force and now - self._last_status < 0.2:
            return
        self._last_status = now
        recent = [e for e in self.imd_events if time.time() - e["ts"] < 120]
        s = {"t": "status", "state": self.state, "sweeps": self.sweep_count, "receiver": self.model_info["label"],
             "imd": recent[-1] if recent else None,
             "device": self.sdr is not None, "sim": self.sim,
             "autoscan": bool(self.cfg.section("general").get("autoscan")),
             "waiting": self.want_scan and self.state == "idle"}
        if self.chain is not None:
            s.update(freq=self.chain.freq, mode=self.chain.mode, bw=self.chain.bw)
        if snr is not None:
            s.update(snr=round(snr, 1), open=bool(open_), detected=detected)
            if self.chain is not None and self.chain.lvl is not None:
                s["dbfs"] = round(self.chain.lvl, 1)
                if getattr(self, "_gain_db", None) is not None:
                    dbm = self.chain.lvl - self._gain_db + self._lvl_cal
                    s.update(dbm=round(dbm), s_unit=dsp.s_unit(dbm), dbm_cal=self._lvl_ok)
        if self.chain is not None:
            s["sq_auto"] = self.chain.sq
            if self._afc_on(self.chain):
                s["afc_hz"] = round(self.chain.afc)
        if self.afc_ppm is not None:
            s["afc_ppm"] = round(self.afc_ppm, 1)
            s["ppm"] = getattr(self, "_applied_ppm", 0)
        if scan_freq is not None:
            s["scan_freq"] = scan_freq
        if self.state == "memscan" and self.mscan and self.mscan.get("cur"):
            ms = self.mscan
            s["memscan"] = {"name": ms["cur"].get("name", ""), "i": ms["i"] + 1, "n": len(ms["list"]),
                            "paused": bool(ms.get("paused"))}
            s["bank"] = "Memorie"
        if self.hold:
            s.update(bank=self.hold["ch"].bank["name"], hold_s=round(now - self.hold["start"], 1),
                     paused=bool(self.hold.get("paused")), confirming=bool(self.hold.get("pending")))
        if self.decoder.running:
            s["decoder"] = self.decoder.snapshot()
        if self.chain is not None:
            s["eff_mode"] = self.chain.eff_mode
            if self.chain.morse is not None:
                s["cw"] = dict(self.chain.morse.snapshot(),
                               tone_hz=None if self.chain.cw.f is None else round(self.chain.cw.f))
            s["calls"] = self._active_calls(now)
        s["skipped"] = sorted(f for f, t in self.temp_skip.items() if t > now)
        if self.state in ("listen", "hold", "scan", "memscan", "paused"):
            s["clip_pct"] = round(100.0 * self._clip_now(), 2)
            lbl = devices.gain_label(self.model_info["type"], self._cur_gain)
            s["gain"] = (f"auto {lbl}" if self.agc is not None and self._cur_gain is not None
                         else lbl if self._cur_gain is not None else self.cfg.section("device").get("gain", "auto"))
            if self.agc is not None:
                # col guadagno automatico la saturazione conta solo se c'è anche al guadagno più basso
                s["agc_floor"] = self._cur_gain is not None and self._cur_gain <= self.agc.g[0] + 0.05
        if self.sim and self.sdr is not None:
            s["sim_lost_s"] = round(getattr(self.sdr, "lost_s", 0.0), 2)
        if self.async_drops:
            s["async_drops"] = self.async_drops
        if self.state == "acars":
            s["acars"] = self.acars.snapshot()
        if self.state == "adsb":
            s["adsb"] = self.adsb.status()
        if self.state == "sonde" and self.sonde is not None:
            s["sonde"] = {"running": self.sonde.running(), "count": len(self.sonde.sondes)}
        if self.state == "dab":
            s["dab"] = self.dab.snapshot()
        self.status = s
        self.ev.emit(s)
