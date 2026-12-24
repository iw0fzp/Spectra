"""Ricevitori supportati e loro profili.

Ogni modello ha caratteristiche fisse (driver, campionamenti possibili, convertitore, oscillatore) e un profilo di
configurazione proprio (guadagno, correzione PPM, bias-tee, taratura dell'S-meter...). Cambiando modello si salva
il profilo di quello in uso e si carica quello del nuovo, così ognuno conserva le sue impostazioni.

L'Airspy Mini si usa direttamente con libairspy (pacchetto libairspy0) tramite ctypes: niente moduli da compilare.
"""

import ctypes
import ctypes.util
import logging
import queue
import threading
import time

import numpy as np

log = logging.getLogger("rtlrx.devices")

# --- modelli ---------------------------------------------------------------------------------------------
# scan_fs: campionamento in scansione; listen_fs: in ascolto (poi Spectra scende a 240 kS/s col suo filtro).
# external: i programmi esterni (acarsdec, welle-cli, readsb, radiosonde_auto_rx) parlano solo con le RTL-SDR.
MODELS = {
    "rtl_generic": {
        "label": "RTL-SDR generica (V2)", "driver": "rtl", "tcxo": False, "bias_tee": False,
        "rates": [2_048_000], "listen_fs": 960_000, "bits": 8, "fmin": 24_000_000, "fmax": 1_766_000_000,
        "external": True,
        "note": "Chiavetta con sintonizzatore R820T e quarzo normale: serve la correzione PPM, e la frequenza si "
                "sposta un poco quando si scalda (l'AFC dei modi digitali lo compensa).",
    },
    "rtl_v3": {
        "label": "RTL-SDR Blog V3", "driver": "rtl", "tcxo": True, "bias_tee": True,
        "rates": [2_048_000], "listen_fs": 960_000, "bits": 8, "fmin": 24_000_000, "fmax": 1_766_000_000,
        "external": True,
        "note": "Oscillatore compensato (TCXO, 1 ppm): correzione PPM a 0 e frequenza stabile. Bias-tee da 4,5 V "
                "per alimentare un preamplificatore d'antenna: attivalo solo se ce n'è uno.",
    },
    "airspy_mini": {
        "label": "Airspy Mini", "driver": "airspy", "tcxo": True, "bias_tee": True,
        "rates": [3_000_000, 6_000_000], "listen_fs": 3_000_000, "bits": 12, "fmin": 24_000_000,
        "fmax": 1_750_000_000, "external": False,
        "note": "Convertitore a 12 bit (molto più margine prima della saturazione), oscillatore compensato da "
                "0,5 ppm. A 6 MS/s la scansione copre il doppio di banda per ogni sintonia ma il Raspberry lavora "
                "di più. ACARS, DAB, ADS-B e radiosonde usano programmi che funzionano solo con le RTL-SDR, "
                "quindi con l'Airspy non sono disponibili.",
    },
}
DEFAULT_MODEL = "rtl_generic"

# impostazioni che fanno parte del profilo di un ricevitore (sezione "device" della configurazione)
PROFILE_KEYS = ("gain", "agc_max_db", "ppm", "offset_hz", "level_cal_db", "level_calibrated", "bias_tee",
                "sample_rate")

PROFILE_DEFAULTS = {
    "rtl_generic": {"gain": "auto", "agc_max_db": 40.2, "ppm": 0, "offset_hz": 60000, "level_cal_db": -50.0,
                    "level_calibrated": False, "bias_tee": False, "sample_rate": 2_048_000},
    "rtl_v3": {"gain": "auto", "agc_max_db": 40.2, "ppm": 0, "offset_hz": 60000, "level_cal_db": -50.0,
               "level_calibrated": False, "bias_tee": False, "sample_rate": 2_048_000},
    # Airspy: guadagno in «dB» approssimati sul profilo di linearità (2 dB per passo, 0-42); 34 = passo 17,
    # il valore che i programmi più usati propongono come punto di partenza
    "airspy_mini": {"gain": "auto", "agc_max_db": 34.0, "ppm": 0, "offset_hz": 60000, "level_cal_db": -50.0,
                    "level_calibrated": False, "bias_tee": False, "sample_rate": 3_000_000},
}


def model_of(dev_cfg):
    m = str(dev_cfg.get("type") or DEFAULT_MODEL)
    return m if m in MODELS else DEFAULT_MODEL


def info(dev_cfg):
    """Caratteristiche del modello in uso, con i campionamenti effettivi del profilo."""
    m = model_of(dev_cfg)
    d = dict(MODELS[m], type=m)
    rate = int(dev_cfg.get("sample_rate") or d["rates"][0])
    d["scan_fs"] = rate if rate in d["rates"] else d["rates"][0]
    if d["driver"] == "rtl":
        d["listen_fs"] = 960_000
    return d


def switch_profile(dev_cfg, profiles, new_type):
    """Salva il profilo del modello in uso e carica quello del nuovo. Restituisce (device, profili)."""
    old = model_of(dev_cfg)
    profiles = dict(profiles or {})
    profiles[old] = {k: dev_cfg[k] for k in PROFILE_KEYS if k in dev_cfg}
    prof = dict(PROFILE_DEFAULTS[new_type])
    prof.update({k: v for k, v in (profiles.get(new_type) or {}).items() if k in PROFILE_KEYS})
    new = dict(dev_cfg)
    new.update(prof)
    new["type"] = new_type
    return new, profiles


# --- Airspy Mini -----------------------------------------------------------------------------------------
AIRSPY_SAMPLE_FLOAT32_IQ = 0
LIN_STEPS = 22                  # profilo di linearità 0-21
DB_PER_STEP = 2.0               # guadagno approssimato per passo (l'S-meter si tara comunque sul campo)


class _Transfer(ctypes.Structure):
    _fields_ = [("device", ctypes.c_void_p), ("ctx", ctypes.c_void_p), ("samples", ctypes.c_void_p),
                ("sample_count", ctypes.c_int), ("dropped_samples", ctypes.c_uint64),
                ("sample_type", ctypes.c_int)]


_CB = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.POINTER(_Transfer))


def _lib():
    name = ctypes.util.find_library("airspy") or "libairspy.so.0"
    try:
        lib = ctypes.CDLL(name)
    except OSError as e:
        raise RuntimeError("libreria dell'Airspy non installata: da SSH «sudo apt install libairspy0 airspy», "
                           "poi riavvia Spectra (oppure rifai l'installazione con install-spectra.sh)") from e
    vp, u8, u32, i = ctypes.c_void_p, ctypes.c_uint8, ctypes.c_uint32, ctypes.c_int
    for fn, args in (("airspy_init", []), ("airspy_exit", []), ("airspy_open", [ctypes.POINTER(vp)]),
                     ("airspy_close", [vp]), ("airspy_set_sample_type", [vp, i]),
                     ("airspy_set_samplerate", [vp, u32]), ("airspy_set_freq", [vp, u32]),
                     ("airspy_set_linearity_gain", [vp, u8]), ("airspy_set_rf_bias", [vp, u8]),
                     ("airspy_set_lna_agc", [vp, u8]), ("airspy_set_mixer_agc", [vp, u8]),
                     ("airspy_start_rx", [vp, _CB, vp]), ("airspy_stop_rx", [vp]), ("airspy_is_streaming", [vp])):
        f = getattr(lib, fn)
        f.argtypes = args
        f.restype = ctypes.c_int
    lib.airspy_error_name.argtypes = [ctypes.c_int]
    lib.airspy_error_name.restype = ctypes.c_char_p
    return lib


class AirspyDevice:
    """Airspy Mini con la stessa interfaccia che Spectra usa per le RTL-SDR (pyrtlsdr).

    L'Airspy fornisce i campioni solo in flusso continuo (I/Q in virgola mobile, fondo scala ±1, a blocchi di
    65536). Il flusso resta sempre attivo e alimenta una coda; read_samples() prende da lì. Dopo ogni cambio di
    frequenza la coda si svuota e si scartano i campioni dei blocchi ancora in viaggio sull'USB, così nessun
    campione della frequenza precedente viene attribuito a quella nuova.
    """

    DISCARD_BLOCKS = 2          # blocchi scartati dopo un cambio di frequenza (in viaggio sull'USB)
    QUEUE_S = 0.6               # al massimo 0,6 s in coda: oltre si perdono i più vecchi

    def __init__(self, sample_rate=3_000_000):
        self.lib = _lib()
        self._chk(self.lib.airspy_init(), "init")
        self.dev = ctypes.c_void_p()
        r = self.lib.airspy_open(ctypes.byref(self.dev))
        if r != 0:
            self.lib.airspy_exit()
            raise RuntimeError(f"Airspy non trovato ({self._err(r)})")
        self._chk(self.lib.airspy_set_sample_type(self.dev, AIRSPY_SAMPLE_FLOAT32_IQ), "tipo di campioni")
        self.valid_gains_db = [round(k * DB_PER_STEP, 1) for k in range(LIN_STEPS)]
        self._fs = None
        self._fc = 100_000_000
        self._ppm = 0
        self._gain = None
        self.lost = 0               # campioni persi perché la coda era piena
        self._lock = threading.Lock()
        self._q = queue.Queue()
        self._qn = 0                # campioni in coda
        self._discard = 0
        self._buf = np.empty(0, np.complex64)
        self._async_cb = None
        self._cb = _CB(self._on_samples)        # riferimento tenuto: ctypes non deve liberarlo
        self.sample_rate = sample_rate
        self._start()

    # --- utilità ---
    def _err(self, r):
        try:
            return self.lib.airspy_error_name(r).decode()
        except Exception:  # noqa: BLE001
            return str(r)

    def _chk(self, r, what):
        if r != 0:
            raise RuntimeError(f"Airspy: {what} non riuscito ({self._err(r)})")

    def _start(self):
        self._chk(self.lib.airspy_start_rx(self.dev, self._cb, None), "avvio del flusso")

    def _stop(self):
        try:
            self.lib.airspy_stop_rx(self.dev)
        except Exception:  # noqa: BLE001
            pass

    # --- flusso ---
    def _on_samples(self, tp):
        t = tp.contents
        n = int(t.sample_count)
        if n <= 0:
            return 0
        a = np.ctypeslib.as_array(ctypes.cast(t.samples, ctypes.POINTER(ctypes.c_float)), shape=(2 * n,))
        x = a.view(np.complex64).copy()
        with self._lock:
            if self._discard > 0:
                k = min(self._discard, len(x))
                self._discard -= k
                x = x[k:]
                if len(x) == 0:
                    return 0
            cb = self._async_cb
            if cb is None:
                lim = int(self.QUEUE_S * (self._fs or 3_000_000))
                while self._qn + len(x) > lim and not self._q.empty():
                    old = self._q.get_nowait()
                    self._qn -= len(old)
                    self.lost += len(old)
                self._q.put(x)
                self._qn += len(x)
        if cb is not None:
            try:
                cb(x, None)
            except Exception:  # noqa: BLE001
                log.exception("lettura continua Airspy")
        return 0

    def _flush(self, discard=True):
        with self._lock:
            self._q = queue.Queue()
            self._qn = 0
            self._buf = np.empty(0, np.complex64)
            if discard:
                self._discard = self.DISCARD_BLOCKS * 65536

    def read_samples(self, n):
        out = self._buf
        deadline = time.monotonic() + 3.0
        while len(out) < n:
            left = deadline - time.monotonic()
            if left <= 0:
                raise RuntimeError("Airspy: nessun dato")
            try:
                x = self._q.get(timeout=left)
            except queue.Empty as e:
                raise RuntimeError("Airspy: nessun dato") from e
            with self._lock:
                self._qn -= len(x)
            out = np.concatenate((out, x)) if len(out) else x
        self._buf = out[n:]
        return out[:n]

    def read_bytes_async(self, callback, num_bytes=0, context=None):
        """Come pyrtlsdr: chiama callback(campioni, contesto) finché non si chiama cancel_read_async().
        Qui i campioni sono già complessi (np.complex64)."""
        self._flush(discard=False)
        ev = threading.Event()
        self._async_ev = ev
        with self._lock:
            self._async_cb = callback
        ev.wait()

    def cancel_read_async(self):
        with self._lock:
            self._async_cb = None
        ev = getattr(self, "_async_ev", None)
        if ev is not None:
            ev.set()

    raw_is_iq = True                # i blocchi della lettura continua sono già I/Q complessi

    # --- parametri ---
    @property
    def sample_rate(self):
        return self._fs

    @sample_rate.setter
    def sample_rate(self, fs):
        fs = int(fs)
        if fs == self._fs:
            return
        streaming = self._fs is not None
        if streaming:
            self._stop()
        self._chk(self.lib.airspy_set_samplerate(self.dev, fs), f"campionamento {fs / 1e6:g} MS/s")
        self._fs = fs
        self._flush()
        if streaming:
            self._start()

    def _tune(self):
        f = int(round(self._fc / (1.0 + self._ppm * 1e-6)))
        self._chk(self.lib.airspy_set_freq(self.dev, f), f"sintonia {self._fc / 1e6:.4f} MHz")
        self._flush()

    @property
    def center_freq(self):
        return self._fc

    @center_freq.setter
    def center_freq(self, f):
        self._fc = int(f)
        self._tune()

    @property
    def freq_correction(self):
        return self._ppm

    @freq_correction.setter
    def freq_correction(self, ppm):
        self._ppm = int(ppm)
        self._tune()

    @property
    def gain(self):
        return self._gain

    @gain.setter
    def gain(self, db):
        """Guadagno in dB approssimati: si applica il passo più vicino del profilo di linearità
        (LNA, mixer e VGA insieme, come raccomanda Airspy), con gli AGC interni spenti."""
        step = int(max(0, min(LIN_STEPS - 1, round(float(db) / DB_PER_STEP))))
        self._chk(self.lib.airspy_set_linearity_gain(self.dev, step), "guadagno")
        self._gain = step * DB_PER_STEP

    def set_bias_tee(self, on):
        self._chk(self.lib.airspy_set_rf_bias(self.dev, 1 if on else 0), "bias-tee")

    def close(self):
        self.cancel_read_async()
        self._stop()
        try:
            self.lib.airspy_close(self.dev)
            self.lib.airspy_exit()
        except Exception:  # noqa: BLE001
            pass


def gain_label(model, db):
    """Come mostrare il guadagno: in dB per le RTL-SDR, come passo di linearità per l'Airspy."""
    if db is None:
        return "-"
    if MODELS[model]["driver"] == "airspy":
        return f"linearità {int(round(db / DB_PER_STEP))} (≈{db:g} dB)"
    return f"{db:g} dB"
