"""Elaborazione del segnale: filtri, mixer, demodulatore FM, stima di potenza."""
import numpy as np


def lowpass(cutoff_hz, fs, ntaps):
    """FIR passa-basso a finestra (sinc * Hamming), guadagno unitario in continua."""
    n = np.arange(ntaps) - (ntaps - 1) / 2.0
    h = np.sinc(2.0 * cutoff_hz / fs * n) * np.hamming(ntaps)
    return (h / np.sum(h)).astype(np.float32)


def highpass(cutoff_hz, fs, ntaps):
    """FIR passa-alto per inversione spettrale (ntaps dispari)."""
    h = -lowpass(cutoff_hz, fs, ntaps)
    h[(ntaps - 1) // 2] += 1.0
    return h.astype(np.float32)


def audio_taps(fs=48000, tau=530e-6):
    """Passa-basso 3.4 kHz + de-enfasi NFM, normalizzato a 1 kHz."""
    lp = lowpass(3400, fs, 63)
    a = 1.0 - np.exp(-1.0 / (fs * tau))
    k = int(np.ceil(np.log(0.01) / np.log(1.0 - a)))
    de = a * (1.0 - a) ** np.arange(k)
    h = np.convolve(lp, de)
    n = np.arange(len(h))
    g = abs(np.sum(h * np.exp(-2j * np.pi * 1000.0 * n / fs)))
    return (h / g).astype(np.float32)


class DecimatingFIR:
    """FIR con stato e decimazione, accetta blocchi di lunghezza qualsiasi."""

    def __init__(self, taps, decim, dtype):
        self.taps = taps
        self.D = int(decim)
        self.state = np.zeros(len(taps) - 1, dtype=dtype)
        self.phase = 0

    def process(self, x):
        buf = np.concatenate((self.state, x))
        y = np.convolve(buf, self.taps, mode="valid")
        out = y[self.phase::self.D]
        self.phase = (self.phase - len(y)) % self.D
        self.state = buf[-(len(self.taps) - 1):]
        return out


class PolyDecimator:
    """Filtro passa-basso e decimazione polifase con stato: costa come un FIR alla frequenza d'uscita.
    I blocchi d'ingresso devono essere multipli del fattore di decimazione."""

    def __init__(self, taps, decim):
        D = int(decim)
        L = -(-len(taps) // D) * D
        h = np.zeros(L, np.float32)
        h[:len(taps)] = taps
        self.D, self.L = D, L
        self.phases = [h[p::D].copy() for p in range(D)]
        self.state = np.zeros(L - D, np.complex64)

    def process(self, x):
        D = self.D
        buf = np.concatenate((self.state, x))
        y = None
        for p, hp in enumerate(self.phases):
            z = np.convolve(buf[D - 1 - p::D], hp, mode="valid")
            y = z if y is None else y + z
        self.state = buf[len(buf) - (self.L - D):]
        return y[: len(x) // D].astype(np.complex64)


class FastDecimator:
    """FIR con decimazione per numeri interi, con stato: y[k] = somma h[t] * x[D*k - t].
    Calcolato come somma di prodotti su viste a passo D (nessuna copia, nessuna convoluzione complessa):
    con pochi coefficienti è molto più veloce di PolyDecimator. Accetta blocchi di lunghezza qualsiasi."""

    def __init__(self, taps, decim):
        self.h = np.asarray(taps, np.float32)
        self.D = int(decim)
        self.state = np.zeros(len(self.h) - 1, np.complex64)
        self.skip = 0                       # campioni da saltare all'inizio del prossimo blocco

    def process(self, x):
        T, D = len(self.h), self.D
        buf = np.concatenate((self.state, np.asarray(x, np.complex64)))
        first = T - 1 + self.skip           # in buf: indice del campione d'ingresso della prima uscita
        n = 0 if first >= len(buf) else (len(buf) - 1 - first) // D + 1
        y = np.zeros(n, np.complex64)
        if n:
            tmp = np.empty(n, np.complex64)
            for t in range(T):
                a = first - t
                np.multiply(buf[a:a + D * (n - 1) + 1:D], self.h[t], out=tmp)
                y += tmp
        nxt = first + D * n                 # indice in buf della prossima uscita
        self.skip = nxt - len(buf)
        self.state = buf[len(buf) - (T - 1):] if T > 1 else np.zeros(0, np.complex64)
        return y


class RationalResampler:
    """Ricampionamento razionale L/M con stato (polifase): uscita = ingresso * L / M, filtro alla frequenza
    intermedia ingresso * L. Le uscite di indice q*L + r usano tutte la stessa fase del filtro e campioni
    d'ingresso a passo M: ognuna delle L serie è un decimatore per M, calcolato come FastDecimator."""

    def __init__(self, taps, up, down):
        self.L, self.M = int(up), int(down)
        L = self.L
        K = -(-len(taps) // L)
        h = np.zeros(K * L, np.float32)
        h[:len(taps)] = np.asarray(taps, np.float32) * L       # guadagno L: compensa gli zeri inseriti
        self.ph = [h[p::L].copy() for p in range(L)]           # fase p: h[p + L*j] su x[i - j]
        self.K = K
        self.state = np.zeros(K - 1, np.complex64)
        self.t = 0          # posizione della prossima uscita, in unità di ingresso*L, dall'inizio del blocco

    def process(self, x):
        L, M, K = self.L, self.M, self.K
        x = np.asarray(x, np.complex64)
        buf = np.concatenate((self.state, x))
        n_in = len(x)
        n_out = max(0, -(-(n_in * L - self.t) // M))
        y = np.empty(n_out, np.complex64)
        for r in range(min(L, n_out)):
            tt = self.t + M * r
            p, i0 = tt % L, tt // L                 # fase e campione d'ingresso della prima uscita della serie
            nr = len(range(r, n_out, L))
            step = M                                # tra due uscite della serie: M*L in unità L, cioè M campioni
            hp = self.ph[p]
            acc = np.zeros(nr, np.complex64)
            tmp = np.empty(nr, np.complex64)
            for j in range(K):
                a = i0 + K - 1 - j                  # x[i0 - j] in buf
                np.multiply(buf[a:a + step * (nr - 1) + 1:step], hp[j], out=tmp)
                acc += tmp
            y[r::L] = acc
        if n_out:
            self.t = self.t + M * n_out - n_in * L
        else:
            self.t -= n_in * L
        self.state = buf[len(buf) - (K - 1):] if K > 1 else np.zeros(0, np.complex64)
        return y


class Cascade:
    """Più stadi uno dopo l'altro (decimatori, ricampionatori)."""

    def __init__(self, *stages):
        self.stages = stages

    def process(self, x):
        for s in self.stages:
            x = s.process(x)
        return x


class Mixer:
    """Traslazione in frequenza con fase continua tra i blocchi."""

    def __init__(self, shift_hz, fs):
        self.fs = fs
        self.w = 2.0 * np.pi * shift_hz / fs
        self.ph = 0.0

    def set_shift(self, shift_hz):
        """Cambia la traslazione senza salti di fase (serve all'AFC)."""
        self.w = 2.0 * np.pi * shift_hz / self.fs

    def process(self, x):
        ph = self.ph + self.w * np.arange(len(x))
        self.ph = (self.ph + self.w * len(x)) % (2.0 * np.pi)
        return x * np.exp(1j * ph).astype(np.complex64)


class FMDemod:
    """Discriminatore di fase (radianti per campione)."""

    def __init__(self):
        self.last = np.complex64(1.0)

    def process(self, x):
        xx = np.concatenate(([self.last], x))
        self.last = x[-1]
        return np.angle(xx[1:] * np.conj(xx[:-1])).astype(np.float32)


class CWDemod:
    """Telegrafia: cerca la portante attorno alla frequenza impostata, la porta su una nota fissa di
    700 Hz e la passa in un filtro stretto (400 Hz). Ingresso complesso a 48 kHz, uscita audio a 16 kHz.
    Trovata la nota resta su quella e ne segue solo la deriva lenta; dopo RELOCK_S di silenzio ricomincia."""
    PITCH = 700.0
    RELOCK_S = 5.0

    def __init__(self, fs, search_hz):
        self.fs, self.search = fs, float(search_hz)
        self.mixer = Mixer(0.0, fs)
        self.dec = DecimatingFIR(lowpass(3000, fs, 63), 3, np.complex64)
        self.narrow = DecimatingFIR(lowpass(200, fs / 3, 255), 1, np.complex64)
        self.bfo = Mixer(self.PITCH, fs / 3)
        self.f = None               # scostamento della nota dalla frequenza impostata (Hz)
        self.fine = False
        self.quiet = 0.0
        self.level = None

    def _steady(self, y):
        """Vero se la nota c'è in tutto il blocco (potenza simile in ogni ottavo)."""
        z = y * np.exp(-2j * np.pi * self.f / self.fs * np.arange(len(y)))
        n = len(z) // 8
        a = np.abs(z[:8 * n].reshape(8, n).mean(axis=1))
        return bool(a.min() > 0.6 * a.max())

    def _peak(self, y, center, width):
        w = np.hanning(len(y)).astype(np.float32)
        X = np.abs(np.fft.fft(y * w))
        fr = np.fft.fftfreq(len(y), 1.0 / self.fs)
        X[np.abs(fr - center) > width] = 0.0
        # a parità di forza vince la nota più vicina alla frequenza impostata (3 dB per kHz)
        return float(fr[np.argmax(X * 10.0 ** (-3.0 * np.abs(fr) / 1000.0 / 20.0))])

    def _coarse(self, y, n=1024):
        """Primo aggancio: spettri di pezzi da 21 ms, tenendo per ogni frequenza il più forte. Un punto
        o una linea che cade sul bordo del blocco (dove la finestra lunga lo cancellerebbe) si vede lo stesso."""
        k = len(y) // n
        if k < 2:
            return self._peak(y, 0.0, self.search)
        w = np.hanning(n).astype(np.float32)
        X = np.abs(np.fft.fft(y[:k * n].reshape(k, n) * w, axis=1)).max(axis=0)
        fr = np.fft.fftfreq(n, 1.0 / self.fs)
        X[np.abs(fr) > self.search] = 0.0
        return float(fr[np.argmax(X * 10.0 ** (-3.0 * np.abs(fr) / 1000.0 / 20.0))])

    def process(self, y, tone):
        if tone:
            self.quiet = 0.0
            if self.f is None:
                self.f = self._coarse(y)
                self.fine = False
            elif self._steady(y):
                # misura buona solo a nota ferma per tutto il blocco: i fronti dei punti la sposterebbero
                k = 0.1 if self.fine else 1.0
                self.f += k * (self._peak(y, self.f, 100.0) - self.f)
                self.fine = True
            self.mixer.set_shift(-self.f)
        else:
            self.quiet += len(y) / self.fs
            if self.quiet > self.RELOCK_S:
                self.f = self.level = None
        z = self.narrow.process(self.dec.process(self.mixer.process(y)))
        self.z = z                  # portante a 0 Hz, filtro stretto: lo legge il decoder Morse
        if tone:
            # il volume segue la nota, non il rumore delle pause: sale subito, scende piano
            pk = float(np.percentile(np.abs(z), 90)) + 1e-9
            self.level = pk if self.level is None or pk > self.level else 0.95 * self.level + 0.05 * pk
        a = self.bfo.process(z).real / (self.level or float(np.abs(z).max()) + 1e-9)
        return np.clip(a, -1.5, 1.5).astype(np.float32)


_windows = {}


def psd(x, nfft):
    """Densità spettrale media (Welch senza sovrapposizione), lineare, centrata."""
    nseg = len(x) // nfft
    if nseg < 1:
        raise ValueError("blocco troppo corto")
    w = _windows.get(nfft)
    if w is None:
        w = np.hanning(nfft).astype(np.float32)
        _windows[nfft] = w
    seg = x[: nseg * nfft].reshape(nseg, nfft) * w
    X = np.fft.fftshift(np.fft.fft(seg, axis=1), axes=1)
    return np.mean(X.real ** 2 + X.imag ** 2, axis=0)


def psd_segments(x, nfft, nseg):
    """Densità spettrale di nseg pezzi consecutivi del blocco (ognuno mediato al suo interno):
    serve a vedere i segnali a burst che la media su tutto il blocco attenua."""
    per = len(x) // nfft // nseg
    if per < 1:
        raise ValueError("blocco troppo corto")
    w = _windows.get(nfft)
    if w is None:
        w = np.hanning(nfft).astype(np.float32)
        _windows[nfft] = w
    seg = x[: nseg * per * nfft].reshape(nseg * per, nfft) * w
    X = np.fft.fftshift(np.fft.fft(seg, axis=1), axes=1)
    P = (X.real ** 2 + X.imag ** 2).reshape(nseg, per, nfft)
    return P.mean(axis=1)


def noise_floor(p, keep=0.8):
    """Rumore di fondo = mediana dei bin centrali (esclude i bordi del filtro)."""
    n = len(p)
    m = int(n * (1 - keep) / 2)
    return float(np.median(p[m:n - m])) + 1e-20


def channels_snr(p, fs, offsets_hz, bw_hz, floor, peak=None):
    """SNR (dB) di più canali: potenza media nell'80% della banda / rumore di fondo.
    Per i canali con peak=True (AM) si usa il bin più forte: nell'AM la potenza sta quasi tutta
    nella portante, e la media sul canale la diluirebbe nel rumore (8-14 dB di sensibilità persa)."""
    nfft = len(p)
    cs = np.concatenate(([0.0], np.cumsum(p)))
    offsets = np.asarray(offsets_hz, dtype=np.float64)
    bw = np.broadcast_to(np.asarray(bw_hz, dtype=np.float64), offsets.shape)
    kc = nfft / 2.0 + offsets / fs * nfft
    half = np.maximum(1.0, 0.4 * bw / fs * nfft)
    lo = np.clip(np.round(kc - half).astype(int), 0, nfft - 1)
    hi = np.clip(np.round(kc + half).astype(int) + 1, lo + 1, nfft)
    mean = (cs[hi] - cs[lo]) / (hi - lo)
    if peak is not None and np.any(peak):
        pk = np.asarray(peak, dtype=bool)
        pk = np.broadcast_to(pk, mean.shape) if pk.ndim == 0 else pk
        mean = mean.copy()
        for w in np.unique((hi - lo)[pk]):
            sel = pk & ((hi - lo) == w)
            if w <= 1:
                mean[sel] = p[lo[sel]]
                continue
            mx = np.lib.stride_tricks.sliding_window_view(p, int(w)).max(axis=1)
            mean[sel] = mx[np.minimum(lo[sel], len(mx) - 1)]
    return 10.0 * np.log10(mean / floor + 1e-20)


def half_snr(p, fs, offset_hz, bw_hz, floor, side):
    """SNR (dB) della sola metà del canale dal lato indicato (side < 0: metà bassa, > 0: metà alta).
    Serve a distinguere un segnale vero dal "trabocco" di un vicino forte: il trabocco cala in fretta
    allontanandosi dal vicino, quindi nella metà lontana resta solo rumore."""
    nfft = len(p)
    kc = nfft / 2.0 + offset_hz / fs * nfft
    w = max(1.0, 0.4 * bw_hz / fs * nfft)
    lo, hi = (kc - w, kc) if side < 0 else (kc, kc + w)
    lo = int(np.clip(round(lo), 0, nfft - 1))
    hi = int(np.clip(round(hi) + 1, lo + 1, nfft))
    return float(10.0 * np.log10(np.mean(p[lo:hi]) / floor + 1e-20))


def valley_snr(p, fs, off_a, off_b, floor):
    """SNR (dB) più basso nel tratto centrale tra due canali. Due segnali distinti lasciano una "valle"
    fra loro; un segnale solo, che trabocca nel canale accanto, scende invece senza risalire."""
    nfft = len(p)
    ka = nfft / 2.0 + off_a / fs * nfft
    kb = nfft / 2.0 + off_b / fs * nfft
    lo, hi = sorted((ka, kb))
    third = (hi - lo) / 3.0
    a, b = int(round(lo + third)), int(round(hi - third)) + 1
    a = int(np.clip(a, 0, nfft - 1))
    b = int(np.clip(max(b, a + 1), a + 1, nfft))
    return float(10.0 * np.log10(np.min(p[a:b]) / floor + 1e-20))


def carrier_search(p, fs, base_hz, span_hz, bw_hz, floor, min_db=8.0):
    """Segnali nella PSD centrata p entro ±span_hz da base_hz (posizione nominale del canale).
    Restituisce [(scostamento in Hz dal nominale, SNR in dB)], dal più vicino al nominale: la potenza
    mediata su una finestra larga quanto il segnale, poi il baricentro della potenza sopra il fondo."""
    nfft = len(p)
    hz = fs / nfft
    k0 = nfft / 2.0 + base_hz / hz
    lo = int(max(0, np.floor(k0 - (span_hz + 0.5 * bw_hz) / hz)))
    hi = int(min(nfft, np.ceil(k0 + (span_hz + 0.5 * bw_hz) / hz) + 1))
    if hi - lo < 8:
        return []
    seg = np.asarray(p[lo:hi], np.float64)
    w = max(3, int(round(0.6 * bw_hz / hz)))
    sm = np.convolve(seg, np.ones(w) / w, "same")
    thr = floor * 10 ** (min_db / 10)
    half = max(2, int(round(0.4 * bw_hz / hz)))
    out = []
    i = 1
    while i < len(sm) - 1:
        if sm[i] >= thr and sm[i] >= sm[i - 1] and sm[i] >= sm[i + 1]:
            a, b = max(0, i - half), min(len(seg), i + half + 1)
            e = np.clip(seg[a:b] - floor, 0, None)
            if e.sum() > 0:
                kc = lo + a + float(np.sum(np.arange(b - a) * e) / e.sum())
                f = (kc - k0) * hz
                if abs(f) <= span_hz:
                    out.append((f, 10 * np.log10(sm[i] / floor)))
            i += half          # un segnale solo per finestra
        else:
            i += 1
    return sorted(out, key=lambda t: abs(t[0]))


def channel_dbfs(p, fs, offset_hz, bw_hz):
    """Potenza del canale in dBFS (0 dBFS = sinusoide a piena scala), dalla PSD di psd().
    Somma i bin nella banda del canale e toglie il guadagno della finestra di Hann (Parseval)."""
    nfft = len(p)
    w = _windows.get(nfft)
    if w is None:
        w = np.hanning(nfft).astype(np.float32)
        _windows[nfft] = w
    kc = nfft / 2.0 + offset_hz / fs * nfft
    half = max(1.0, 0.5 * bw_hz / fs * nfft)
    lo = int(np.clip(round(kc - half), 0, nfft - 1))
    hi = int(np.clip(round(kc + half) + 1, lo + 1, nfft))
    pw = float(np.sum(p[lo:hi])) / (nfft * float(np.sum(w.astype(np.float64) ** 2)))
    return 10.0 * np.log10(pw + 1e-20)


def s_unit(dbm):
    """S-meter IARU sopra i 30 MHz: S9 = -93 dBm, 6 dB per unità S."""
    if dbm is None:
        return None
    if dbm >= -93.0:
        over = int(round((dbm + 93.0) / 10.0)) * 10
        return "S9" if over <= 0 else f"S9+{over}"
    return f"S{max(0, min(9, int(round(9 + (dbm + 93.0) / 6.0))))}"


def to_dsd_pcm(demod):
    """Scala del discriminatore come rtl_fm (pi -> 2^14), int16 LE a 48 kHz."""
    return np.clip(demod * (16384.0 / np.pi), -32767, 32767).astype("<i2").tobytes()


def spectrum_db(p, points=256):
    """Riduce lo spettro a `points` valori in dB per il grafico."""
    n = len(p) - len(p) % points
    q = p[:n].reshape(points, -1).mean(axis=1)
    return np.round(10.0 * np.log10(q + 1e-20), 1)


def patch_dc(p, half=2):
    """Sostituisce i bin centrali (picco DC della chiavetta) con il livello dei vicini."""
    k = len(p) // 2
    ref = np.concatenate((p[k - 12:k - half - 1], p[k + half + 2:k + 13]))
    p = p.copy()
    p[k - half:k + half + 1] = np.median(ref)
    return p


def imd_compare(p_lo, p_hi, dg, n_lo=96, n_hi=96):
    """Intermodulazione con il gradino di guadagno: confronta due spettri medi (potenza lineare per bin) presi
    a pochi istanti di distanza, il primo con il guadagno più basso di dg dB.

    Un segnale vero sale di 1 dB per ogni dB di guadagno; un prodotto d'intermodulazione nato nello stadio
    d'ingresso sale di 2-3 dB per dB (terz'ordine: 3). Una riga che sale almeno il doppio del gradino e almeno
    3 dB più di lui, o che emerge dal fondo più in fretta del gradino, è un prodotto del ricevitore.
    Una riga che cambia più di quanto qualsiasi stadio possa fare (oltre 3 dB per dB e 6 dB di margine) vuol
    dire che nel frattempo è cambiata la scena (un trasmettitore che si accende o si spegne): niente verdetto.
    Si guarda a due scale: righe strette (3 bin) e a larghezza di canale (11 bin), perché il prodotto di due
    segnali FM modulati si allarga su 15-20 kHz e bin per bin può restare sotto la soglia.
    Restituisce un dizionario: overload, spurs (prodotti trovati), bins, scene (scena cambiata), slope (dB di
    crescita dei segnali forti per dB di guadagno: sotto 0,6 lo stadio è compresso).
    """
    lo = np.asarray(p_lo, np.float64)
    hi = np.asarray(p_hi, np.float64)
    n = min(len(lo), len(hi))
    out = {"overload": False, "spurs": 0, "bins": [], "scene": False, "slope": 1.0, "valid": False}
    if n < 64 or dg < 2.0:
        return out
    lo, hi = lo[:n], hi[:n]
    use = np.ones(n, bool)
    edge = max(3, n // 20)                                 # bordi: lì taglia il filtro antiripiegamento
    use[:edge] = use[n - edge:] = False
    use[n // 2 - 3:n // 2 + 4] = False                     # il picco della componente continua
    found = []
    for width in (3, 11):
        kw = np.ones(width) / width
        sl = 10 * np.log10(np.convolve(lo, kw, "same") + 1e-30)
        sh = 10 * np.log10(np.convolve(hi, kw, "same") + 1e-30)
        floor_lo = float(np.percentile(sl, 25))
        floor_hi = float(np.percentile(sh, 25))
        # dispersione di due medie di rumore: 4,34 dB / sqrt(medie indipendenti) per bin; la media su w bin
        # vicini (finestra di Hann) vale circa w/2 bin indipendenti
        sigma = 4.34 * np.sqrt((1.0 / max(n_lo, 1) + 1.0 / max(n_hi, 1)) / max(1.5, width / 2.0))
        guard = max(0.0, 4.0 * sigma - 3.0)
        rise = sh - sl
        clear = (sh >= floor_hi + 10) | (sl >= floor_lo + 10)
        if np.any(use & clear & (np.abs(rise - dg) > 2.0 * dg + 6.0 + guard)):
            out.update(scene=True, valid=True)
            return out
        strong_hi = use & (sh >= floor_hi + 8)            # con 96 medie 8 dB sopra il fondo sono una riga certa
        # (quasi) sparite nel fondo al guadagno basso: un segnale vero scende esattamente del gradino, e il rumore
        # che gli si somma lo fa semmai sembrare più alto, mai più basso. Se dovrebbe stare a sh - dg (almeno 4 dB
        # sopra il fondo basso) e invece manca di almeno 3 dB, è sceso più del gradino: è un prodotto. Vale anche
        # quando il fondo non segue il guadagno (a guadagni bassi comanda il rumore di quantizzazione del
        # convertitore). Un trasmettitore che si spegne tra due letture lo esclude la conferma con una terza lettura
        expect = sh - dg
        from_floor = strong_hi & (sl < floor_lo + 3) & (expect >= floor_lo + 4) & (expect - sl >= 3.0 + guard)
        # presenti anche al guadagno basso (da 3 dB sopra il fondo in su: lì il rumore gonfia il livello basso,
        # quindi la salita misurata è semmai minore di quella vera e la regola resta prudente)
        grown = strong_hi & (sl >= floor_lo + 3) & (rise > 2.0 * dg + guard) & (rise - dg > 3.0 + guard)
        found.extend(np.flatnonzero(from_floor | grown).tolist())
        if width == 3:
            # crescita dei segnali forti (presenti anche al guadagno basso): meno di 0,6 dB per dB = compressione
            sel = use & (sl >= floor_lo + 10)
            if np.any(sel):
                out["slope"] = float((10 * np.log10(hi[sel].sum()) - 10 * np.log10(lo[sel].sum())) / dg)
    groups = []
    for b in sorted(set(found)):                          # bin vicini di uno stesso prodotto: uno solo
        if not groups or b > groups[-1][-1] + 6:
            groups.append([b])
        else:
            groups[-1].append(b)
    out.update(valid=True, spurs=len(groups), bins=[int(round(np.mean(g))) for g in groups])
    out["overload"] = out["spurs"] >= 1 or out["slope"] < 0.6
    return out
