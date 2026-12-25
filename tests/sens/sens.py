#!/usr/bin/env python3
"""Batteria di prove di sensibilità di Spectra.

Genera segnali in condizioni realistiche, li passa nella catena d'ascolto vera di Spectra (la stessa di
_listen_step: riduzione da listen_fs a 240 kS/s, mixer, filtri di canale, discriminatore, AFC, squelch del CW)
e misura quanto si decodifica. I risultati si confrontano con i valori di riferimento salvati: se un numero
peggiora oltre la tolleranza la prova fallisce (codice d'uscita 1).

Catene: rtl (960 kS/s, convertitore a 8 bit, come le RTL-SDR) e airspy (3 MS/s, 12 bit).
Modi:
  dmr  segnale DMR reale (registrazione del discriminatore, int16 a 48 kHz) -> dsd-fme (trame voce con il codice
       colore giusto) e digiham (trame voce consegnate: misura soprattutto l'aggancio), rispetto al campione
       originale. Il campione non è nel repository: indicarlo con --dmr o con
       SPECTRA_DMR_SAMPLE; senza, le prove DMR si saltano.
  fm   FM a banda stretta con un tono di 1 kHz a 1,5 kHz di deviazione: SINAD dell'audio (dB).
  cw   telegrafia a 18 parole al minuto: caratteri decodificati correttamente (%).
  toni CTCSS, DCS, DTMF e selettive (CCIR-1, ZVEI1, EEA) in una chiamata FM: frazione riconosciuta.
«idle_adj12k5»: il canale ascoltato è vuoto e c'è un DMR sul canale accanto (+12,5 kHz). La ricerca larga della
portante non deve spostarsi lì: qui il numero giusto è zero e la prova fallisce se sale.
Condizioni: rumore (CNR, potenza della portante sul rumore in 12,5 kHz), scostamento di frequenza, orologio di
campionamento sbagliato, evanescenza da mezzo mobile, rumore di fase, canale accanto più forte, segnale forte
lontano.

Uso:
  python3 tests/sens/sens.py                    livello rapido, confronto con baseline.json
  python3 tests/sens/sens.py --tier full        tutte le prove
  python3 tests/sens/sens.py --update           riscrive i valori di riferimento (dopo un miglioramento voluto)
  python3 tests/sens/sens.py --only dmr         solo un modo (dmr, fm, cw, toni)
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.abspath(os.path.join(HERE, "..", "..")))
from rtlrx import dsp, engine, tones  # noqa: E402

OFF = 60_000                    # in ascolto il ricevitore è sintonizzato 60 kHz sopra il canale
FREQ = 433_000_000              # frequenza di riferimento per gli scostamenti in ppm
DMR_HZ_PER_UNIT = 1944.0 / 12500.0
CHAINS = {"rtl": (960_000, 8), "airspy": (3_000_000, 12)}
CW_TEXT = "VVV DE IW0XXX TEST "
TOL = {"dmr": 0.05, "fm": 1.5, "cw": 0.10, "toni": 0.10}   # peggioramento tollerato: punti, dB, punti, punti


# --- generazione ------------------------------------------------------------------------------------
def fading_at(t, fd, rng):
    """Evanescenza di Rayleigh (modello di Clarke, somma di 16 sinusoidi) con frequenza Doppler fd, potenza 1:
    restituisce una funzione del tempo, calcolata a 12 kS/s e interpolata (varia di poche centinaia di hertz)."""
    tt = np.arange(int(t * 12_000) + 2) / 12_000.0
    g = np.zeros(len(tt), np.complex128)
    for _ in range(16):
        a = rng.uniform(0, 2 * np.pi)
        g += np.exp(1j * (2 * np.pi * fd * np.cos(a) * tt + rng.uniform(0, 2 * np.pi)))
    g /= np.sqrt(16)
    return lambda t: np.interp(t, tt, g.real) + 1j * np.interp(t, tt, g.imag)


class _FM:
    """Portante FM generata a pezzi senza salti di fase. dev48: deviazione in Hz a 48 kHz; env48: inviluppo
    0/1 a 48 kHz (CW, portante non modulata); fc: centro; sro: errore relativo dell'orologio del trasmettitore."""
    def __init__(self, fs, fc, sro, dev48=None, env48=None, ph0=0.0):
        self.fs, self.fc, self.sro, self.dev, self.env, self.ph = fs, fc, sro, dev48, env48, ph0

    def chunk(self, i0, n):
        t = (i0 + np.arange(n)) / self.fs * (1.0 + self.sro)
        f = np.full(n, self.fc * (1.0 + self.sro))
        g = np.arange(len(self.dev if self.dev is not None else self.env)) / 48_000.0
        if self.dev is not None:
            f += np.interp(t, g, self.dev)
        ph = self.ph + 2 * np.pi * np.cumsum(f) / self.fs
        self.ph = float(ph[-1] % (2 * np.pi))
        x = np.exp(1j * ph)
        return x * np.interp(t, g, self.env) if self.env is not None else x


def make(fs, bits, msg48, carrier_amp=None, cnr=30.0, cfo=0.0, sro=0.0, fd=0.0, pn_hz=0.0, adj=None,
         blocker=None, seed=1):
    """IQ all'ingresso della catena, a pezzi di un secondo: canale a -OFF dal centro, rumore bianco,
    quantizzazione a «bits» bit con il picco intorno al 50% della scala (come il guadagno automatico).
    msg48: deviazione FM in Hz a 48 kHz; per il CW carrier_amp (inviluppo 0/1 a 48 kHz) con portante non
    modulata 400 Hz sopra il canale. Restituisce (numero di campioni, generatore dei pezzi)."""
    rng = np.random.default_rng(seed)
    base = msg48 if carrier_amp is None else carrier_amp
    n = int(len(base) * fs / 48_000)
    cw = carrier_amp is not None
    sig = [(1.0, _FM(fs, -OFF + cfo + (400.0 if cw else 0.0), sro,
                     None if cw else msg48, carrier_amp if cw else None))]
    for df, lv in adj or []:            # canale accanto: stesso tipo di segnale, sfasato nel tempo
        sh = np.roll(base, 48_000 * 3)
        sig.append((10 ** (lv / 20), _FM(fs, -OFF + cfo + df + (400.0 if cw else 0.0), sro,
                                         None if cw else sh, sh if cw else None, ph0=1.0)))
    fade = fading_at(n / fs, fd, rng) if fd > 0 else None
    npow = 10 ** (-cnr / 10) * (fs / 12_500)
    peak = sum(a for a, _ in sig) + (10 ** (blocker[1] / 20) if blocker else 0.0) + 3.3 * np.sqrt(npow)
    scale = 0.5 / peak
    L = 2 ** (bits - 1)
    state = {"pn": 0.0}

    def gen():
        step = fs // 4
        for i0 in range(0, n, step):
            m = min(step, n - i0)
            t = (i0 + np.arange(m)) / fs
            x = sig[0][1].chunk(i0, m)
            if fade is not None:
                x = x * fade(t)
            if pn_hz > 0:               # rumore di fase: passeggiata casuale (larghezza di riga pn_hz)
                ph = state["pn"] + np.cumsum(rng.standard_normal(m) * np.sqrt(2 * np.pi * pn_hz / fs))
                state["pn"] = float(ph[-1])
                x = x * np.exp(1j * ph)
            for a, g in sig[1:]:
                x = x + a * g.chunk(i0, m)
            if blocker:                 # segnale forte lontano (ripetitore vicino), FM con un tono
                df, lv = blocker
                x = x + 10 ** (lv / 20) * np.exp(1j * (2 * np.pi * (-OFF + df) * t + 3 * np.sin(2 * np.pi * 1000 * t)))
            x = x + (rng.standard_normal(m) + 1j * rng.standard_normal(m)) * np.sqrt(npow / 2)
            x *= scale
            yield (np.round(np.clip(x.real, -1, 1) * L) / L + 1j * (np.round(np.clip(x.imag, -1, 1) * L) / L)).astype(np.complex64)
    return n, gen()


# --- catena d'ascolto di Spectra --------------------------------------------------------------------
class _Cfg:
    def section(self, name):
        return {"afc": True, "afc_max_khz": 7.5, "afc_wide": True, "afc_wide_khz": 18.0}


class _Ev:
    def emit(self, m):
        pass


def chain_run(iq, fs, mode, bw=12_500, sq_db=8.0, on_demod=None):
    """Blocco per blocco come Engine._listen_step. Restituisce (pcm per dsd-fme, audio a 16 kHz, testo CW)."""
    eng = engine.Engine.__new__(engine.Engine)
    eng.listen_fs = fs
    eng.cfg = _Cfg()
    eng.afc_ppm = None
    eng.ev = _Ev()
    pre = eng._new_pre()
    c = engine.ListenChain(FREQ, mode, bw, OFF)
    B = engine.LISTEN_BLOCK * fs // engine.LISTEN_FS
    pcm, audio = [], []
    cw_open = -1e9
    t = 0.0
    dt = engine.LISTEN_BLOCK / engine.LISTEN_FS
    n, chunks = iq
    buf = np.zeros(0, np.complex64)
    for part in chunks:
        buf = np.concatenate([buf, part])
        while len(buf) >= B:
            x = pre.process(buf[:B])
            buf = buf[B:]
            p = dsp.psd(x, engine.LISTEN_NFFT)
            floor = dsp.noise_floor(p)
            if mode == "CW":
                pc = dsp.psd(x, engine.CW_NFFT)
                snr = float(dsp.channels_snr(pc, engine.LISTEN_FS, [-c.offset], c.bw, dsp.noise_floor(pc), peak=True)[0])
            else:
                snr = float(dsp.channels_snr(p, engine.LISTEN_FS, [-c.offset + c.afc], c.bw, floor)[0])
            y = c.chan.process(c.mixer.process(x))
            if c.ch2 is not None:
                y = c.ch2.process(y)
            d = c.fm.process(y)
            feeds = eng._digital_step(c, x, p, snr, d, y, t, None)   # AFC, ricerca larga, ripasso
            if mode == "CW":
                tone = snr >= sq_db
                if tone:
                    cw_open = t
                is_open = t - cw_open < engine.CW_HANG_S
                c.cw.process(y, tone)
                c.morse.process(c.cw.z, gate=is_open)
            else:
                if on_demod is not None:
                    on_demod(d)
                pcm += [dsp.to_dsd_pcm(dd) for dd in feeds]
                audio.append(c.hp.process(c.aud.process(d)))
            t += dt
    text = c.morse.since(0) if mode == "CW" else ""
    return b"".join(pcm), (np.concatenate(audio) if audio else np.zeros(0)), text


# --- misure -----------------------------------------------------------------------------------------
def sinad(a, fs=16_000, f0=1000.0, skip=0.4):
    a = np.asarray(a[int(skip * fs):], np.float64)
    if len(a) < fs // 2:
        return float("nan")
    a = a - a.mean()
    w = np.hanning(len(a))
    X = np.abs(np.fft.rfft(a * w)) ** 2
    f = np.fft.rfftfreq(len(a), 1 / fs)
    band = (f > 300) & (f < 3400)
    tone = band & (np.abs(f - f0) < 30)
    tot, rest = X[band].sum(), X[band & ~tone].sum()
    return float(10 * np.log10(tot / max(rest, 1e-30)))


def cw_accuracy(decoded, reps):
    """Caratteri giusti: il testo atteso è CW_TEXT ripetuto senza la prima ripetizione (il decoder intanto impara
    la velocità). Distanza di modifica con l'inizio e la fine del decodificato liberi: conta solo quanto del testo
    atteso manca o è sbagliato."""
    exp = (CW_TEXT * reps)[len(CW_TEXT):].strip()
    got = " ".join(decoded.split())
    prev = [0] * (len(got) + 1)                 # riga 0: qualsiasi prefisso del decodificato si salta gratis
    for i, ca in enumerate(exp, 1):
        cur = [i]
        for j, cb in enumerate(got, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return max(0.0, 1.0 - min(prev) / len(exp))


def cw_envelope(wpm=18, reps=4, fs=48_000):
    code = {"V": "...-", "D": ".-..".replace(".-..", "-.."), "E": ".", "I": "..", "W": ".--", "0": "-----",
            "X": "-..-", "T": "-", "S": "..."}
    dot = 1.2 / wpm
    seq = []
    for ch in (CW_TEXT * reps):
        if ch == " ":
            seq.append((0, 4))               # 7 punti tra le parole (3 già messi a fine carattere)
            continue
        for s in code[ch]:
            seq += [(1, 1 if s == "." else 3), (0, 1)]
        seq.append((0, 2))
    seq = [(0, 10)] + seq + [(0, 10)]
    env = np.concatenate([np.full(int(u * dot * fs), float(on)) for on, u in seq])
    k = np.ones(int(0.004 * fs)) / int(0.004 * fs)   # fronti di 4 ms (niente clic)
    return np.convolve(env, k, "same")


_dmr = {}


def dmr_sample(path, secs=8.0):
    if path not in _dmr:
        a = np.fromfile(path, "<i2")[:int(secs * 48_000)]
        _dmr[path] = a
    return _dmr[path]


def dsdfme(pcm):
    """Trame voce (VC1-VC6) decodificate da dsd-fme con il codice colore giusto, quello più frequente: sotto
    rumore molte trame agganciano lo stesso ma con il codice colore sbagliato, segno di bit errati."""
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f:
        p = f.name
    w = wave.open(p, "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(48_000); w.writeframes(pcm); w.close()
    try:
        r = subprocess.run(["dsd-fme", "-i", p, "-fs", "-o", "null"], capture_output=True, text=True, timeout=300)
    finally:
        os.unlink(p)
    cc = {}
    for line in (r.stdout + r.stderr).splitlines():
        m = re.search(r"Color Code=(\d+) \| VC[1-6]", line)
        if m:
            cc[m.group(1)] = cc.get(m.group(1), 0) + 1
    return max(cc.values()) if cc else 0


def digiham(pcm):
    x = np.frombuffer(pcm, "<i2").astype(np.float32) / 32768.0
    with tempfile.NamedTemporaryFile(suffix=".txt", delete=False) as f:
        meta = f.name
    try:
        r = subprocess.run(f"rrc_filter | gfsk_demodulator -s 10 | dmr_decoder -f {meta}", shell=True,
                           input=x.tobytes(), capture_output=True, timeout=300)
    finally:
        os.unlink(meta)
    return len(r.stdout)


# --- prove ------------------------------------------------------------------------------------------
def scenarios(tier):
    """(nome, condizioni). Le condizioni sono argomenti di make()."""
    ppm2, ppm20 = FREQ * 2e-6, FREQ * 20e-6
    quick = {
        "dmr": [("cnr20", dict(cnr=20)), ("cnr12", dict(cnr=12)), ("cnr10", dict(cnr=10)), ("cnr8", dict(cnr=8)),
                ("cnr6", dict(cnr=6)), ("cfo2ppm", dict(cnr=15, cfo=ppm2)), ("cfo20ppm", dict(cnr=20, cfo=ppm20)),
                ("sro50ppm", dict(cnr=15, sro=50e-6)), ("fading", dict(cnr=20, fd=40)),
                ("phasenoise", dict(cnr=20, pn_hz=30)), ("adj20", dict(cnr=20, adj=[(12_500, 20)])),
                ("blocker50", dict(cnr=15, blocker=(300_000, 50)))],
        "fm": [("cnr20", dict(cnr=20)), ("cnr12", dict(cnr=12)), ("cnr8", dict(cnr=8)), ("cnr5", dict(cnr=5)),
               ("cfo2ppm", dict(cnr=12, cfo=ppm2)), ("fading", dict(cnr=20, fd=40)),
               ("adj20", dict(cnr=15, adj=[(12_500, 20)]))],
        "cw": [("cnr0", dict(cnr=0)), ("cnr-8", dict(cnr=-8)), ("cnr-10", dict(cnr=-10)), ("cnr-12", dict(cnr=-12)),
               ("cfo2ppm", dict(cnr=-5, cfo=ppm2)), ("qsb", dict(cnr=0, fd=0.5))],
        "toni": [("cnr20", dict(cnr=20)), ("cnr10", dict(cnr=10)), ("cnr7", dict(cnr=7))],
    }
    if tier == "quick":
        return {"rtl": quick, "airspy": {"dmr": [("cnr8", dict(cnr=8)), ("cnr6", dict(cnr=6))], "fm": [("cnr8", dict(cnr=8))],
                                         "cw": [("cnr-10", dict(cnr=-10))], "toni": [("cnr10", dict(cnr=10))]}}
    full = {m: list(v) for m, v in quick.items()}
    full["dmr"] += [("cnr4", dict(cnr=4)), ("cfo-15ppm", dict(cnr=20, cfo=-FREQ * 15e-6)),
                    ("idle_adj12k5", dict(cnr=20, cfo=12_500)), ("cfo5khz", dict(cnr=20, cfo=5000)),
                    ("adj10", dict(cnr=20, adj=[(12_500, 10)])), ("fading100", dict(cnr=20, fd=100)),
                    ("blocker40", dict(cnr=15, blocker=(300_000, 40)))]
    full["fm"] += [("cnr3", dict(cnr=3)), ("cfo20ppm", dict(cnr=15, cfo=ppm20)), ("sro50ppm", dict(cnr=12, sro=50e-6)), ("phasenoise", dict(cnr=15, pn_hz=30)),
                   ("blocker50", dict(cnr=12, blocker=(300_000, 50)))]
    full["toni"] += [("cnr5", dict(cnr=5)), ("cfo2ppm", dict(cnr=12, cfo=ppm2)), ("fading", dict(cnr=15, fd=40)),
                     ("adj20", dict(cnr=12, adj=[(12_500, 20)]))]
    full["cw"] += [("cnr-14", dict(cnr=-14)), ("cfo20ppm", dict(cnr=-5, cfo=ppm20)),
                   ("phasenoise", dict(cnr=-5, pn_hz=10)), ("adj20", dict(cnr=-5, adj=[(1_000, 20)]))]
    return {"rtl": full, "airspy": full}


def run_point(chain, mode, cond, dmr_path):
    fs, bits = CHAINS[chain]
    if mode == "dmr":
        a = dmr_sample(dmr_path)
        dev = (a.astype(np.float64) - np.median(a)) * DMR_HZ_PER_UNIT
        ref = REF.setdefault(dmr_path, (dsdfme(a.tobytes()), digiham(a.tobytes())))
        n1 = n2 = 0
        for seed in (1, 2, 3):            # tre realizzazioni del rumore: il campione è corto, una sola balla troppo
            pcm, _, _ = chain_run(make(fs, bits, dev, seed=seed, **cond), fs, "DMR")
            n1 += dsdfme(pcm)
            n2 += digiham(pcm)
        return {"dsd-fme": round(n1 / 3 / max(ref[0], 1), 3), "digiham": round(n2 / 3 / max(ref[1], 1), 3)}
    if mode == "fm":
        n = 48_000 * 4
        dev = 1500.0 * np.sin(2 * np.pi * 1000.0 * np.arange(n) / 48_000)
        iq = make(fs, bits, dev, **cond)
        _, audio, _ = chain_run(iq, fs, "FM")
        return {"sinad": round(sinad(audio), 1)}
    if mode == "toni":
        return {"riconosciuti": tone_score(fs, bits, cond)}
    env = cw_envelope(reps=4)
    iq = make(fs, bits, None, carrier_amp=env, **cond)
    _, _, text = chain_run(iq, fs, "CW")
    return {"chars": round(cw_accuracy(text, 4), 3), "text": text[-60:]}


def _tone_signal():
    """Una trasmissione con tutto: CTCSS, poi DCS, poi DTMF e tre selettive, separati da pause di portante."""
    fs = 48_000
    t = lambda sec: np.arange(int(sec * fs)) / fs
    parts = []
    parts.append(("ctcss", 350.0 * np.sin(2 * np.pi * 123.0 * t(4.0))))
    w = tones.dcs_word(0o244)
    bits = np.array([(w >> i) & 1 for i in range(23)]) * 2 - 1.0
    tt = t(4.0) * 134.4
    parts.append(("dcs", np.convolve(bits[tt.astype(int) % 23], dsp.lowpass(250, fs, 401), "same") * 450.0))
    dt = []
    for k in "0123456789*#":
        r = next(i for i, row in enumerate(tones.DTMF_KEYS) if k in row)
        c = tones.DTMF_KEYS[r].index(k)
        dt += [750.0 * (np.sin(2 * np.pi * tones.DTMF_ROWS[r] * t(0.06)) + np.sin(2 * np.pi * tones.DTMF_COLS[c] * t(0.06))),
               np.zeros(int(0.06 * fs))]
    parts.append(("dtmf", np.concatenate(dt)))
    for std, digits in (("CCIR-1", "12345"), ("ZVEI1", "12234"), ("EEA", "24680")):
        name, table, ms = next(x for x in tones.SELCALL if x[0] == std)
        seq, prev = [], None
        for d in digits:
            seq.append("E" if d == prev else d)
            prev = None if d == prev else d
        f = np.concatenate([np.full(int(ms / 1000 * fs), float(table[d])) for d in seq])
        parts.append((f"sel:{std} {digits}", 2000.0 * np.sin(2 * np.pi * np.cumsum(f) / fs)))
    return parts


def tone_score(fs, bits, cond):
    """Ogni parte è una chiamata a sé (il decoder si azzera tra una chiamata e l'altra, come nel motore)."""
    score = []
    for kind, dev in _tone_signal():
        pad = np.zeros(int(0.3 * 48_000))
        td = tones.ToneDecoder()
        chain_run(make(fs, bits, np.concatenate([pad, dev, pad]), **cond), fs, "FM", on_demod=td.process)
        td.finish()
        r = td.result()
        if kind == "ctcss":
            score.append(float(r.get("ctcss") == "123.0"))
        elif kind == "dcs":
            score.append(float(r.get("dcs") == "244N"))
        elif kind == "dtmf":
            got, exp = r.get("dtmf", ""), "0123456789*#"
            score.append(sum(a == b for a, b in zip(got, exp)) / len(exp) if len(got) <= len(exp) + 2 else 0.0)
        else:
            score.append(float(kind[4:] in r.get("selcall", [])))
    return round(float(np.mean(score)), 3)


REF = {}


def compare(res, base):
    """Elenco dei peggioramenti oltre la tolleranza rispetto ai valori di riferimento."""
    bad = []
    for key, r in res.items():
        b = base.get(key)
        if not b:
            continue
        mode = key.split("/")[1]
        for metric, v in r.items():
            if metric == "text" or metric not in b or not isinstance(v, (int, float)) or v != v:
                continue
            worse = v - b[metric] if key.split("/")[2].startswith("idle") else b[metric] - v
            if worse > TOL[mode]:
                bad.append(f"{key} {metric}: {v} (riferimento {b[metric]}, tolleranza {TOL[mode]})")
    return bad


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tier", choices=("quick", "full"), default="quick")
    ap.add_argument("--update", action="store_true", help="riscrive i valori di riferimento")
    ap.add_argument("--only", choices=("dmr", "fm", "cw", "toni"))
    ap.add_argument("--chain", choices=tuple(CHAINS))
    ap.add_argument("--dmr", default=os.environ.get("SPECTRA_DMR_SAMPLE", ""), help="campione DMR (int16, 48 kHz)")
    ap.add_argument("--baseline", default=os.path.join(HERE, "baseline.json"))
    ap.add_argument("--out", help="salva i risultati in JSON")
    a = ap.parse_args()
    have_dmr = bool(a.dmr) and os.path.exists(a.dmr) and shutil.which("dsd-fme")
    if not have_dmr and a.only in (None, "dmr"):
        print("# prove DMR saltate: serve un campione (--dmr o SPECTRA_DMR_SAMPLE) e dsd-fme installato")
    have_digiham = bool(shutil.which("dmr_decoder"))
    base = {}
    if os.path.exists(a.baseline):
        with open(a.baseline) as f:
            base = json.load(f).get("results", {})
    res = {}
    t0 = time.time()
    for chain, modes in scenarios(a.tier).items():
        if a.chain and chain != a.chain:
            continue
        for mode, pts in modes.items():
            if (a.only and mode != a.only) or (mode == "dmr" and not have_dmr):
                continue
            for name, cond in pts:
                key = f"{chain}/{mode}/{name}"
                t = time.time()
                r = run_point(chain, mode, cond, a.dmr)
                if mode == "dmr" and not have_digiham:
                    r.pop("digiham", None)
                res[key] = r
                b = base.get(key, {})
                shown = "  ".join(f"{m} {v}" + (f" (rif. {b[m]})" if m in b else "")
                                  for m, v in r.items() if m != "text")
                print(f"{key:28s} {shown}   [{time.time() - t:.0f} s]", flush=True)
    bad = compare(res, base)
    print(f"# {len(res)} prove in {time.time() - t0:.0f} s")
    if a.out:
        with open(a.out, "w") as f:
            json.dump({"results": res}, f, indent=1)
    if a.update:
        merged = dict(base)
        merged.update({k: {m: v for m, v in r.items() if m != "text"} for k, r in res.items()})
        with open(a.baseline, "w") as f:
            json.dump({"note": "valori di riferimento di tests/sens/sens.py: rifarli solo dopo un miglioramento "
                               "voluto e verificato", "results": merged}, f, indent=1, sort_keys=True)
            f.write("\n")
        print(f"# valori di riferimento aggiornati in {a.baseline}")
        return 0
    if bad:
        print("# PEGGIORAMENTI:")
        for b in bad:
            print("#  ", b)
        return 1
    print("# nessun peggioramento" if base else "# nessun valore di riferimento: usa --update per crearli")
    return 0


if __name__ == "__main__":
    sys.exit(main())
