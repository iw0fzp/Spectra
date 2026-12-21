"""Gestione di dsd-fme: riceve l'audio del discriminatore via TCP, restituisce
l'audio decodificato via UDP e legge dal testo di stato modo, slot, TG, ID e nominativi.
Ricostruisce le singole chiamate (per slot DMR), come il registro eventi di SDRTrunk."""
import itertools
import logging
import os
import queue
import re
import shutil
import socket
import subprocess
import threading
import time

import numpy as np

from . import dsp

log = logging.getLogger("rtlrx.decoder")

CALL_GAP = 2.0          # silenzio oltre il quale una chiamata è finita
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
RX = {
    "sync": re.compile(r"Sync:\s*[+-]?\s*([A-Za-z0-9\-]+)"),
    "tg": re.compile(r"\b(?:TGT|TG|Target|DST|DEST)\s*[=:]\s*(\d+)", re.I),
    "src": re.compile(r"\b(?:SRC|Source|RID|FROM)\s*[=:]\s*(\d+)", re.I),
    "cc": re.compile(r"\b(?:Color Code|CC)\s*[=:]\s*(\d+)", re.I),
    "ran": re.compile(r"\bRAN\s*[=:]?\s*(\d+)", re.I),
    "slot_br": re.compile(r"\[\s*slot\s*([12])\s*\]", re.I),
    "slot": re.compile(r"\b(?:slot|TS)\s*([12])\b", re.I),
    # nominativi (D-STAR, YSF, M17): almeno una lettera
    "call": re.compile(r"\b(?:MY|RPT1|RPT2|UR|Call(?:sign)?|SRC|Source|From|CS)\s*[=:]\s*"
                       r"((?=[A-Z0-9/]*[A-Z])(?=[A-Z0-9/]*\d)[A-Z0-9]{3,8}(?:/[A-Z0-9]{1,4})?)"),
    "enc": re.compile(r"\b(ENC|Encrypted|ALG ID|Scrambled)\b", re.I),
    # DMR in modo diretto: sincronismi MS (simplex) o TDMA diretto (DCDM)
    "direct": re.compile(r"\bDMR\b.*\b(MS|DM|Direct|Simplex|DCDM|TDMA\s*DM)\b", re.I),
}
TDMA_MODES = ("DMR", "DMRDM")
DIGIHAM_MODES = ("DMR", "DMRDM")
DIGIHAM_BINS = ("rrc_filter", "gfsk_demodulator", "dmr_decoder", "mbe_synthesizer", "digitalvoice_filter")


def _mode_from_sync(s):
    s = s.upper()
    if "DMR" in s or "MOTOTRBO" in s:
        return "DMR"
    if "DSTAR" in s or "D-STAR" in s:
        return "DSTAR"
    if "NXDN" in s:
        return "NXDN96" if "96" in s else ("NXDN48" if "48" in s else "NXDN")
    if "YSF" in s or "C4FM" in s or "FUSION" in s:
        return "YSF"
    if "M17" in s:
        return "M17"
    if "DPMR" in s:
        return "DPMR"
    if "P25" in s:
        return "P25"
    return s[:12]


class Decoder:
    def __init__(self, config, events):
        self.cfg = config
        self.ev = events
        self.proc = None
        self.mode = None
        self.running = False
        self.client = None
        self.backlog = []           # audio arrivato mentre dsd-fme si avvia: gli si manda tutto appena collegato
        self.backlog_n = 0
        self.lock = threading.Lock()
        self.info = {}
        self.info_ver = 0
        self.last_sync = 0.0
        self.detected = None
        self.started_at = 0.0
        self.failed_mode = None
        self._srv = None
        self._udp = None
        self._stereo_seen = None
        # audio digitale verso il browser: raccolto in blocchi da 100 ms e portato a 16 kHz qui, con un
        # filtro continuo. Pacchetti da 20 ms a 8 kHz ricampionati uno per uno dal browser danno scatti.
        self._out = []
        self._out_n = 0
        self._up = dsp.DecimatingFIR((dsp.lowpass(3700, 16000, 63) * 2.0).astype(np.float32), 1, np.float32)
        self._last_pkt = None       # misura del formato dell'audio di dsd-fme (vedi _measure)
        self._acc_b, self._acc_t, self._bps = 0, 0.0, None
        self._diag, self._diag_t, self._warned_rate = [0.0, 0.0, 0.0, 0], time.monotonic(), False
        self._warned = False
        self._line_times = []
        # chiamate
        self.call_lock = threading.Lock()
        self.calls = {}             # slot ('0', '1', '2') -> chiamata in corso
        self.call_events = []       # ('start'|'end', dict)
        self._uid = itertools.count(1)
        self._last_slot = "1"
        self.audio_sink = None      # funzione(uid, rate, pcm) per la registrazione
        self.muted_slots = set()
        # digiham (secondo decoder DMR, quello di OpenWebRX)
        self.backend = "dsd-fme"
        self._dh = []               # processi della catena digiham
        self._dh_q = None
        self._dh_chains = []        # due catene: polarità diritta e invertita
        self._dh_lock = None        # indice della catena con la polarità giusta
        self._dh_p4 = None
        self._dh_dir = None
        self._dh_sync = {}          # slot ('1', '2') -> 'voice' | 'data' finché digiham non perde il sincronismo
        self._dh_voice_t = 0.0      # ultimo blocco di voce uscito da dmr_decoder
        self._dh_filter = None

    # --- socket persistenti ---------------------------------------------
    def _ensure_sockets(self):
        d = self.cfg.section("decoder")
        if self._srv is None:
            s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.bind(("127.0.0.1", int(d["tcp_port"])))
            s.listen(1)
            s.setblocking(False)
            self._srv = s
        if self._udp is None:
            u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            u.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            u.bind(("127.0.0.1", int(d["udp_port"])))
            u.settimeout(0.5)
            self._udp = u
            threading.Thread(target=self._udp_loop, daemon=True).start()

    def available(self):
        b = self.cfg.section("decoder")["binary"]
        return bool(shutil.which(b) or ("/" in b and shutil.os.path.exists(b)))

    def digiham_status(self):
        """'ok' se c'è tutta la catena; altrimenti l'elenco dei programmi mancanti.
        Senza codecserver con softmbe i dati (TG, ID, alias) arrivano lo stesso, la voce no."""
        missing = [b for b in DIGIHAM_BINS if not shutil.which(b)]
        return "ok" if not missing else "mancano: " + ", ".join(missing)

    def _use_digiham(self, mode):
        d = self.cfg.section("decoder")
        return (str(d.get("engine", "dsd-fme")) == "digiham" and mode in DIGIHAM_MODES
                and all(shutil.which(b) for b in DIGIHAM_BINS[:3]))

    def args_for(self, mode):
        d = self.cfg.section("decoder")
        args = list(d["mode_args"].get(mode, d["mode_args"].get("AUTO", ["-fa"])))
        if d.get("dmr_inverted") and mode in ("DMR", "DMRDM", "AUTO", "AUTO2") and "-xr" not in args:
            args.append("-xr")
        return args + list(d.get("extra_args", []))

    # --- ciclo di vita ----------------------------------------------------
    def start(self, mode):
        if self.running and self.mode == mode:
            return True
        self.stop()
        d = self.cfg.section("decoder")
        if self._use_digiham(mode):
            if self._start_digiham(mode):
                return True
            self.ev.emit({"t": "decoder", "line": "# digiham non partito: si usa dsd-fme"})
        self.backend = "dsd-fme"
        binary = shutil.which(d["binary"]) or (d["binary"] if "/" in d["binary"] else None)
        if not binary:
            if not self._warned:
                self.ev.emit({"t": "error", "msg": f"Decoder '{d['binary']}' non trovato: "
                              "i modi digitali non saranno decodificati (resta il rilevamento)."})
                self._warned = True
            return False
        try:
            self._ensure_sockets()
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Porte del decoder occupate: {e}"})
            return False
        args = [binary, "-i", f"tcp:127.0.0.1:{d['tcp_port']}",
                "-o", f"udp:127.0.0.1:{d['udp_port']}"] + self.args_for(mode)
        try:
            self.proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                         stderr=subprocess.STDOUT, bufsize=0)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Avvio di dsd-fme fallito: {e}"})
            return False
        self.mode = mode
        self.running = True
        with self.lock:
            self.backlog, self.backlog_n = [], 0
        self.failed_mode = None
        self.started_at = time.time()
        self.info = {}
        self.info_ver += 1
        self.detected = None
        self.last_sync = 0.0
        self.ev.emit({"t": "decoder", "line": "$ " + " ".join(args)})
        threading.Thread(target=self._read_output, args=(self.proc,), daemon=True).start()
        return True

    def stop(self):
        self.running = False
        self._stop_digiham()
        with self.lock:
            if self.client:
                try:
                    self.client.close()
                except OSError:
                    pass
                self.client = None
        self.backlog, self.backlog_n = [], 0
        p, self.proc = self.proc, None
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=2)
            except subprocess.TimeoutExpired:
                p.kill()
        self.mode = None
        # niente informazioni residue della decodifica precedente
        self.info = {}
        self.info_ver += 1
        self.detected = None
        with self.call_lock:
            for slot in list(self.calls):
                self._end_call_locked(slot)
        self.muted_slots.clear()

    def detach(self):
        """Fine di un ascolto durante la scansione: si chiudono le chiamate e si azzerano le informazioni,
        ma dsd-fme resta acceso e collegato. Alla frequenza digitale successiva decodifica subito,
        senza il secondo abbondante che serve per riavviarlo (e che faceva perdere l'inizio delle chiamate)."""
        if not self.running:
            return
        self.info = {}
        self.info_ver += 1
        self.detected = None
        self.last_sync = 0.0
        with self.call_lock:
            for slot in list(self.calls):
                self._end_call_locked(slot)
        self.muted_slots.clear()

    # --- ingresso audio verso dsd-fme -------------------------------------
    BACKLOG_MAX = 48_000 * 2 * 4    # 4 s di audio a 48 kHz, 16 bit

    def feed(self, pcm):
        if self.running and self.backend == "digiham":
            q = self._dh_q
            if q is not None:
                try:
                    q.put_nowait(pcm)
                except queue.Full:
                    pass                    # catena in ritardo: meglio perdere un blocco che rallentare la radio
            return
        if not self.running or self._srv is None:
            return
        with self.lock:
            if self.client is None:
                try:
                    c, _ = self._srv.accept()
                    c.setblocking(True)
                    c.settimeout(1.0)
                    c.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    self.client = c
                except (BlockingIOError, OSError):
                    # dsd-fme non si è ancora collegato (serve circa un secondo): si tiene da parte l'audio,
                    # così l'inizio della chiamata non va perso
                    self.backlog.append(pcm)
                    self.backlog_n += len(pcm)
                    while self.backlog_n > self.BACKLOG_MAX and len(self.backlog) > 1:
                        self.backlog_n -= len(self.backlog.pop(0))
                    return
                if self.backlog:
                    pcm = b"".join(self.backlog) + pcm
                    self.backlog, self.backlog_n = [], 0
            try:
                self.client.sendall(pcm)
            except OSError:
                try:
                    self.client.close()
                except OSError:
                    pass
                self.client = None

    # --- uscita audio da dsd-fme -----------------------------------------
    def _sink(self, slot, rate, a):
        if self.audio_sink is None:
            return
        with self.call_lock:
            c = self.calls.get(slot)
            uid = c["uid"] if c else None
        if uid:
            self.audio_sink(uid, rate, a.astype("<i2").tobytes())

    def _udp_loop(self):
        while True:
            try:
                data, _ = self._udp.recvfrom(65536)
            except socket.timeout:
                self._flush_out()               # fine della chiamata: manda il resto
                continue
            except OSError:
                break
            if not self.running or len(data) < 4:
                continue
            try:
                self._handle_audio(data)
            except Exception:  # noqa: BLE001
                # un pacchetto anomalo non deve fermare l'audio per sempre
                log.exception("audio di dsd-fme: pacchetto scartato")

    def _measure(self, data, a):
        """Misura il formato reale dell'audio di dsd-fme: byte al secondo (8 kHz mono = 16000,
        8 kHz stereo = 32000) e, ogni 5 s di audio, livello dei due canali e quanto si somigliano.
        Il risultato compare nel registro del Decoder."""
        now = time.monotonic()
        if self._last_pkt is not None and now - self._last_pkt < 0.25:
            self._acc_b += len(data)
            self._acc_t += now - self._last_pkt
        self._last_pkt = now
        if self._acc_t >= 2.0:
            self._bps = self._acc_b / self._acc_t
            self._acc_b, self._acc_t = 0, 0.0
        if len(a) >= 2 and len(a) % 2 == 0:
            L = a[0::2].astype(np.float64)
            R = a[1::2].astype(np.float64)
            st = self._diag
            st[0] += float(L @ L); st[1] += float(R @ R); st[2] += float(L @ R); st[3] += len(L)
        if now - self._diag_t >= 5.0 and self._diag[3]:
            ll, rr, lr, n = self._diag
            corr = lr / (ll * rr) ** 0.5 if ll > 0 and rr > 0 else 0.0
            fmt = "?" if not self._bps else ("stereo" if self._is_stereo(a) else "mono")
            bps = f"{self._bps:.0f} byte/s" if self._bps else "byte/s in misura"
            self.ev.emit({"t": "decoder", "line": (
                f"# audio dsd-fme: {bps}, pacchetti da {len(data)} byte, formato {fmt}; "
                f"livello pari/dispari {(ll / n) ** 0.5:.0f}/{(rr / n) ** 0.5:.0f}, somiglianza {corr:.2f}")})
            self._diag = [0.0, 0.0, 0.0, 0]
            self._diag_t = now
            if self._bps and self._bps > 64000 and not self._warned_rate:
                self._warned_rate = True
                self.ev.emit({"t": "decoder", "line": "# ATTENZIONE: dsd-fme manda audio oltre 8 kHz stereo, "
                                                       "formato non previsto"})

    def _is_stereo(self, a):
        """dsd-fme manda l'audio DMR stereo (due canali interleaved) oppure mono, secondo versione e
        opzioni. Scambiare l'uno per l'altro rende la voce incomprensibile. Il criterio sicuro è la
        quantità di dati: 8 kHz stereo sono 32000 byte/s, mono 16000. Finché la misura non è pronta
        (primi 2 s) si guarda l'audio: un canale muto indica stereo con un solo slot attivo."""
        forced = str(self.cfg.section("decoder").get("dmr_audio", "auto"))
        if forced in ("stereo", "mono"):
            return forced == "stereo"
        if self._bps:
            return 24000 < self._bps
        if len(a) >= 160 and len(a) % 2 == 0:
            L = a[0::2].astype(np.float64)
            R = a[1::2].astype(np.float64)
            eL, eR = float(np.mean(L * L)), float(np.mean(R * R))
            if max(eL, eR) > 400.0 and min(eL, eR) < 1e-3 * max(eL, eR):
                return True
        return True     # in attesa della misura: lo stereo è il formato più comune per il DMR

    @staticmethod
    def _mix(L, R):
        """Entrambi gli slot: se un canale è muto si prende l'altro; se i due canali portano la stessa
        voce (alcune versioni la copiano su entrambi) se ne fa la media, invece di sommarla e saturare."""
        Lf, Rf = L.astype(np.float64), R.astype(np.float64)   # in interi il prodotto traboccherebbe
        eL, eR = float(Lf @ Lf), float(Rf @ Rf)
        if eL == 0.0 and eR == 0.0:
            return L                # silenzio su entrambi
        if eR < 0.01 * eL:
            return L
        if eL < 0.01 * eR:
            return R
        if float(Lf @ Rf) / (eL * eR) ** 0.5 > 0.9:
            return (L + R) // 2
        return np.clip(L + R, -32767, 32767)

    def _handle_audio(self, data):
        d = self.cfg.section("decoder")
        rate = int(d["audio_rate"])
        a = np.frombuffer(data[: len(data) // 2 * 2], dtype="<i2")
        self._measure(data, a)
        stereo_modes = set(d.get("stereo_modes", [])) | ({"DMRDM"} if "DMR" in d.get("stereo_modes", []) else set())
        # in AUTO, quando dsd-fme ha agganciato il DMR, anche l'audio arriva stereo (uno slot per canale)
        tdma = self.mode in stereo_modes or (self.mode in ("AUTO", "AUTO2") and self.detected in TDMA_MODES)
        stereo = tdma and len(a) % 2 == 0 and self._is_stereo(a)
        if stereo != self._stereo_seen and self._bps:
            self._stereo_seen = stereo
            self.ev.emit({"t": "decoder", "line": "# audio di dsd-fme: " + ("stereo" if stereo else "mono")})
        if stereo:
            st = a.reshape(-1, 2).astype(np.int32)
            ch = {"1": st[:, 0], "2": st[:, 1]}
            for s in self.muted_slots:
                if s in ch:
                    ch[s] = np.zeros_like(ch[s])
            self._sink("1", rate, ch["1"])
            self._sink("2", rate, ch["2"])
            sel = str(d.get("dmr_slot", "both"))
            out = ch[sel] if sel in ("1", "2") else self._mix(ch["1"], ch["2"])
        else:
            slot = next(iter(self.calls), "0") if self.calls else "0"
            if slot in self.muted_slots:
                return
            self._sink(slot, rate, a)
            out = a
        self._queue_out(rate, out)

    def _queue_out(self, rate, a):
        if rate != 8000:                        # formato inatteso: passa com'è
            self.ev.audio(rate, a.astype("<i2").tobytes())
            return
        self._out.append(a.astype(np.float32))
        self._out_n += len(a)
        if self._out_n >= 800:
            self._flush_out()

    def _flush_out(self):
        if not self._out_n:
            return
        x = np.concatenate(self._out)
        self._out, self._out_n = [], 0
        z = np.zeros(len(x) * 2, dtype=np.float32)
        z[0::2] = x
        y = self._up.process(z)
        self.ev.audio(16000, np.clip(y, -32767, 32767).astype("<i2").tobytes())

    # --- analisi del testo prodotto da dsd-fme ---------------------------
    def _read_output(self, proc):
        buf = b""
        while True:
            chunk = proc.stdout.read(4096) if proc.stdout else b""
            if not chunk:
                break
            buf += chunk
            parts = re.split(rb"[\r\n]+", buf)
            buf = parts.pop()
            for raw in parts:
                line = ANSI.sub("", raw.decode("utf-8", "replace")).strip()
                if line:
                    self._parse(line)
        if self.proc is proc and self.running:
            self.running = False
            code = proc.poll()
            if time.time() - self.started_at < 4.0:
                # uscita immediata: probabilmente opzioni non accettate da questa versione
                self.failed_mode = self.mode
            self.ev.emit({"t": "error", "msg": f"dsd-fme terminato (codice {code})."})

    def _parse(self, line):
        now = time.time()
        changed = False
        m = RX["slot_br"].search(line) or RX["slot"].search(line)
        slot = m.group(1) if m else None
        synced = False
        m = RX["sync"].search(line)
        if m and "no sync" not in line.lower():
            self.last_sync = now
            synced = True
            mode = _mode_from_sync(m.group(1))
            if mode == "DMR" and (self.mode == "DMRDM" or RX["direct"].search(line)):
                mode = "DMRDM"
            if mode != self.detected:
                self.detected = mode
                changed = True
        fields = {}
        for key in ("tg", "src", "cc", "ran", "call"):
            m = RX[key].search(line)
            if m:
                fields[key] = m.group(1).strip()
        enc = bool(RX["enc"].search(line))
        for k, v in fields.items():
            if self.info.get(k) != v:
                self.info[k] = v
                changed = True
        if slot and self.info.get("slot") != slot:
            self.info["slot"] = slot
            changed = True
        if enc and not self.info.get("enc"):
            self.info["enc"] = "sì"
            changed = True
        if changed:
            self.info_ver += 1
        if synced or fields.get("tg") or fields.get("src") or fields.get("call") or enc:
            if self.detected in TDMA_MODES:
                key = slot or self._last_slot
                self._last_slot = key
            else:
                key = "0"
            self._touch_call(key, now, fields, enc)
        self._line_times = [t for t in self._line_times if now - t < 1.0]
        if len(self._line_times) < 15:
            self._line_times.append(now)
            self.ev.emit({"t": "decoder", "line": line[:200]})

    # --- chiamate -------------------------------------------------------------
    def _touch_call(self, key, now, fields, enc):
        with self.call_lock:
            c = self.calls.get(key)
            new_ident = c is not None and any(
                fields.get(k) and c.get(k) and fields[k] != c[k] for k in ("tg", "src"))
            if c is None or new_ident or now - c["last"] > CALL_GAP:
                if c is not None:
                    self._end_call_locked(key)
                c = {"uid": f"d{next(self._uid)}", "slot": key, "start": now, "last": now,
                     "mode": self.detected, "tg": None, "src": None, "callsign": None,
                     "cc": None, "ran": None, "enc": False}
                self.calls[key] = c
                self.call_events.append(("start", dict(c)))
            for k, f in (("tg", "tg"), ("src", "src"), ("callsign", "call"), ("cc", "cc"), ("ran", "ran")):
                if fields.get(f):
                    c[k] = fields[f]
            if enc:
                c["enc"] = True
            if self.detected:
                c["mode"] = self.detected
            c["last"] = now

    def _end_call_locked(self, key):
        c = self.calls.pop(key, None)
        if c:
            self.call_events.append(("end", dict(c)))
            self.muted_slots.discard(key)

    def drain(self, now):
        """Chiude le chiamate scadute e restituisce gli eventi accumulati."""
        if self.backend == "digiham" and self.running:
            self._digiham_tick(now)
        with self.call_lock:
            for key, c in list(self.calls.items()):
                if now - c["last"] > CALL_GAP:
                    self._end_call_locked(key)
            ev, self.call_events = self.call_events, []
        return ev

    def active_calls(self):
        with self.call_lock:
            return [dict(c) for c in self.calls.values()]

    def recent_sync(self, seconds=1.5):
        if self.running and self.backend == "digiham" and self._dh_sync:
            return True             # digiham segnala solo i cambi: il sincronismo vale finché non lo perde
        return self.running and (time.time() - self.last_sync) < seconds

    def snapshot(self):
        d = dict(self.info)
        if self.detected:
            d["mode"] = self.detected
        return d


    # --- digiham ----------------------------------------------------------------
    # Catena di OpenWebRX: discriminatore a 48 kHz (float) -> rrc_filter -> gfsk_demodulator -s 10
    # -> dmr_decoder (metadati su un FIFO) -> mbe_synthesizer (codecserver) -> digitalvoice_filter -> 8 kHz.
    # dsd-fme riconosce da solo il segnale invertito, digiham no: girano due catene (polarità diritta e
    # invertita) e vince la prima che decodifica un TG o un ID, che passano un controllo CRC. Con la
    # polarità sbagliata il sincronismo voce appare come "data" e TG/ID non escono mai.
    # Il sintetizzatore è collegato attraverso Spectra: se codecserver manca, la voce non c'è ma TG, ID e
    # conferma del sincronismo funzionano lo stesso.
    def _start_digiham(self, mode):
        import tempfile
        d = self.cfg.section("decoder")
        chains = []
        try:
            self._dh_dir = tempfile.mkdtemp(prefix="spectra-dh-", dir="/dev/shm" if os.path.isdir("/dev/shm") else None)
            pipe = dict(stderr=subprocess.DEVNULL, bufsize=0)
            for i, sign in enumerate((1.0, -1.0)):
                meta, ctl = os.path.join(self._dh_dir, f"meta{i}"), os.path.join(self._dh_dir, f"ctl{i}")
                os.mkfifo(meta)
                os.mkfifo(ctl)
                # aperture che non si bloccano: lato lettura dei metadati, controllo in lettura-scrittura
                mfd = os.open(meta, os.O_RDONLY | os.O_NONBLOCK)
                os.set_blocking(mfd, True)
                cfd = os.open(ctl, os.O_RDWR)
                p1 = subprocess.Popen(["rrc_filter"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, **pipe)
                p2 = subprocess.Popen(["gfsk_demodulator", "-s", "10"], stdin=p1.stdout, stdout=subprocess.PIPE, **pipe)
                p3 = subprocess.Popen(["dmr_decoder", "-f", meta, "-c", ctl], stdin=p2.stdout,
                                      stdout=subprocess.PIPE, **pipe)
                p1.stdout.close()
                p2.stdout.close()
                self._dh += [p1, p2, p3]
                chains.append({"sign": sign, "p1": p1, "p3": p3, "mfd": mfd, "ctl": cfd, "sync": {}})
            voice = None
            if shutil.which("mbe_synthesizer") and shutil.which("digitalvoice_filter"):
                sock = str(d.get("codecserver", "/tmp/codecserver.sock"))
                p4 = subprocess.Popen(["mbe_synthesizer", "-s", sock], stdin=subprocess.PIPE,
                                      stdout=subprocess.PIPE, **pipe)
                p5 = subprocess.Popen(["digitalvoice_filter"], stdin=p4.stdout, stdout=subprocess.PIPE, **pipe)
                p4.stdout.close()
                self._dh += [p4, p5]
                voice = (p4, p5)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Avvio di digiham fallito: {e}"})
            self._dh_chains = chains
            self._stop_digiham()
            return False
        self.backend = "digiham"
        self.mode = mode
        self.running = True
        self.failed_mode = None
        self.started_at = time.time()
        self.info = {}
        self.info_ver += 1
        self.detected = None
        self.last_sync = 0.0
        self._dh_chains = chains
        self._dh_lock = None
        self._dh_sync = {}
        self._dh_voice_t = 0.0
        self._dh_filter = None
        self._dh_p4 = voice[0] if voice else None
        self._dh_q = queue.Queue(maxsize=40)
        self._digiham_slot_filter()
        gen = self._dh
        self.ev.emit({"t": "decoder", "line": "$ digiham: rrc_filter | gfsk_demodulator -s 10 | dmr_decoder"
                      + (" | mbe_synthesizer | digitalvoice_filter" if voice else " (senza voce: manca mbe_synthesizer)")
                      + "  [polarità automatica]"})
        threading.Thread(target=self._dh_writer, args=(chains, self._dh_q), daemon=True).start()
        for i, ch in enumerate(chains):
            threading.Thread(target=self._dh_meta, args=(ch["mfd"], gen, i), daemon=True).start()
            threading.Thread(target=self._dh_frames, args=(ch["p3"], gen, i), daemon=True).start()
        if voice:
            threading.Thread(target=self._dh_audio, args=(voice[1],), daemon=True).start()
        return True

    def _stop_digiham(self):
        procs, self._dh = self._dh, []
        q, self._dh_q = self._dh_q, None
        if q is not None:
            try:
                q.put_nowait(None)
            except queue.Full:
                pass
        for p in procs:
            if p.poll() is None:
                p.terminate()
        for p in procs:
            try:
                p.wait(timeout=2)
            except subprocess.TimeoutExpired:
                p.kill()
        for ch in getattr(self, "_dh_chains", []) or []:
            try:
                os.close(ch["ctl"])
            except OSError:
                pass
        self._dh_chains = []
        self._dh_p4 = None
        if self._dh_dir:
            shutil.rmtree(self._dh_dir, ignore_errors=True)
            self._dh_dir = None
        self._dh_sync = {}
        if self.backend == "digiham":
            self.backend = "dsd-fme"

    def _digiham_slot_filter(self):
        """Slot da ascoltare: 1, 2 o entrambi (3), tolti quelli silenziati dall'utente."""
        sel = str(self.cfg.section("decoder").get("dmr_slot", "both"))
        f = {"1": 1, "2": 2}.get(sel, 3)
        for s in self.muted_slots:
            f &= ~(1 if s == "1" else 2)
        f = f or 3
        if f != self._dh_filter:
            for ch in getattr(self, "_dh_chains", []) or []:
                try:
                    os.write(ch["ctl"], f"{f}\n".encode())
                except OSError:
                    pass
            self._dh_filter = f

    def _dh_writer(self, chains, q):
        k = 1.0 / 32768.0
        while True:
            pcm = q.get()
            if pcm is None:
                break
            x = np.frombuffer(pcm, dtype="<i2").astype(np.float32) * k
            for ch in chains:
                try:
                    ch["p1"].stdin.write((x * ch["sign"]).astype(np.float32).tobytes())
                except (OSError, ValueError):
                    pass
        for ch in chains:
            try:
                ch["p1"].stdin.close()
            except OSError:
                pass

    def _dh_frames(self, p3, gen, idx):
        """Blocchi di voce da dmr_decoder: al sintetizzatore solo quelli della catena con la polarità giusta."""
        while True:
            try:
                b = p3.stdout.read(4096)
            except (OSError, ValueError):
                break
            if not b:
                break
            if self._dh_lock != idx:
                continue
            self._dh_voice_t = time.time()
            p4 = self._dh_p4
            if p4 is not None and p4.poll() is None:
                try:
                    p4.stdin.write(b)
                except (OSError, ValueError):
                    self._dh_p4 = None
        if self._dh is gen and self.running and idx == 0:
            self.running = False
            if time.time() - self.started_at < 4.0:
                self.failed_mode = self.mode
            self.ev.emit({"t": "error", "msg": "digiham terminato."})

    def _dh_audio(self, p5):
        rate = 8000
        while True:
            try:
                b = p5.stdout.read(320)
            except (OSError, ValueError):
                break
            if not b:
                break
            if not self.running or len(b) < 2:
                continue
            a = np.frombuffer(b[: len(b) // 2 * 2], dtype="<i2")
            with self.call_lock:
                slot = next(iter(self.calls), "0") if self.calls else "0"
            self._sink(slot, rate, a)       # gli slot silenziati li esclude già dmr_decoder (filtro di slot)
            self._queue_out(rate, a)

    def _dh_meta(self, fd, gen, idx):
        buf = b""
        while True:
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                if self._dh is not gen:
                    break
                time.sleep(0.05)        # nessuno scrive ancora: dmr_decoder sta aprendo il FIFO
                continue
            buf += chunk
            *lines, buf = buf.split(b"\n")
            for raw in lines:
                line = raw.decode("utf-8", "replace").strip()
                if line and self._dh is gen:
                    try:
                        self._parse_digiham(line, idx)
                    except Exception:  # noqa: BLE001
                        log.exception("metadati digiham: riga scartata")
        try:
            os.close(fd)
        except OSError:
            pass

    def _dh_effective_sync(self):
        chains = self._dh_chains or []
        if self._dh_lock is not None and self._dh_lock < len(chains):
            return dict(chains[self._dh_lock]["sync"])
        eff = {}
        for ch in chains:
            eff.update(ch["sync"])
        return eff

    def _parse_digiham(self, line, idx=0):
        """Riga di metadati di dmr_decoder: chiave:valore separati da ';', una per slot e solo quando
        qualcosa cambia (es. protocol:DMR;slot:1;sync:voice;type:group;source:2222223;target:19535).
        Una riga dello slot senza 'sync' vuol dire sincronismo perso."""
        now = time.time()
        kv = {}
        for part in line.split(";"):
            k, _, v = part.partition(":")
            kv[k.strip()] = v.strip()
        slot = {"0": "1", "1": "2"}.get(kv.get("slot", ""), None)
        sync = kv.get("sync")
        chains = self._dh_chains or []
        if idx < len(chains) and slot:
            if sync in ("voice", "data"):
                chains[idx]["sync"][slot] = sync
            else:
                chains[idx]["sync"].pop(slot, None)
        if self._dh_lock is None and (kv.get("source") or kv.get("target")):
            self._dh_lock = idx         # TG/ID decodificati (CRC valido): questa è la polarità giusta
            self.ev.emit({"t": "decoder", "line": "# digiham: polarità " + ("diritta" if idx == 0 else "invertita")})
        self._dh_sync = self._dh_effective_sync()
        if sync:
            self.last_sync = now        # un sincronismo (anche con polarità ancora da stabilire) è un segnale DMR
        if self._dh_lock != idx:
            return                      # finché la polarità non è nota non si aprono chiamate
        changed = False
        if sync and self.detected != self.mode:
            self.detected = self.mode
            changed = True
        fields = {}
        if kv.get("target"):
            fields["tg"] = kv["target"]
        if kv.get("source"):
            fields["src"] = kv["source"]
        if kv.get("talkeralias"):
            fields["call"] = kv["talkeralias"][:16]
        for k, v in fields.items():
            if self.info.get(k) != v:
                self.info[k] = v
                changed = True
        if slot and sync and self.info.get("slot") != slot:
            self.info["slot"] = slot
            changed = True
        if kv.get("type") == "direct" and self.info.get("call_type") != "privata":
            self.info["call_type"] = "privata"
            changed = True
        if changed:
            self.info_ver += 1
        if slot and sync == "voice":
            self._last_slot = slot
            self._touch_call(slot, now, fields, False)
        elif slot and sync != "voice":
            with self.call_lock:
                self._end_call_locked(slot)
        self.ev.emit({"t": "decoder", "line": "digiham " + line[:200]})

    def _digiham_tick(self, now):
        """digiham non ripete i metadati durante la chiamata: finché lo slot resta in sincronismo voce
        la chiamata è viva; il sincronismo conta come appena visto."""
        self._dh_sync = self._dh_effective_sync()
        if self._dh_sync:
            self.last_sync = now
        self._digiham_slot_filter()
        if self._dh_lock is None:
            return
        with self.call_lock:
            for key, c in self.calls.items():
                if self._dh_sync.get(key) == "voice":
                    c["last"] = now
