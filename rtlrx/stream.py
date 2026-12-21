"""Flusso MP3 dell'audio di Spectra (http://spectra.local:8080/stream.mp3), per ascoltare con VLC,
app del telefono, lettori di rete. Un solo encoder (lame, oppure ffmpeg) serve tutti gli ascoltatori;
quando non arriva audio (squelch chiuso, scansione) si trasmette silenzio, così il flusso non cade."""
import asyncio
import logging
import shutil
import subprocess
import threading
import time

import numpy as np

log = logging.getLogger("rtlrx.stream")
RATE = 16000


def encoder_command(bitrate):
    lame = shutil.which("lame")
    if lame:
        return [lame, "--quiet", "-r", "-s", "16", "--bitwidth", "16", "--signed", "--little-endian",
                "-m", "m", "--cbr", "-b", str(int(bitrate)), "-", "-"]
    ff = shutil.which("ffmpeg")
    if ff:
        return [ff, "-loglevel", "error", "-f", "s16le", "-ar", str(RATE), "-ac", "1", "-i", "-",
                "-f", "mp3", "-b:a", f"{int(bitrate)}k", "-flush_packets", "1", "-"]
    return None


class Mp3Streamer:
    def __init__(self, config):
        self.cfg = config
        self.loop = None
        self.clients = set()
        self.lock = threading.Lock()
        self.proc = None
        self.pending = []           # blocchi PCM 16 kHz in attesa di codifica
        self.last_audio = 0.0
        self.stop_at = None
        self.served_bytes = 0

    # --- audio in ingresso (dal motore e dal decoder) ----------------------------
    def feed(self, rate, pcm):
        if self.proc is None:
            return
        a = np.frombuffer(pcm, dtype="<i2")
        if not len(a):
            return
        if rate != RATE:
            n = max(1, int(round(len(a) * RATE / rate)))
            a = np.interp(np.linspace(0, len(a) - 1, n), np.arange(len(a)), a.astype(np.float32))
            a = np.clip(a, -32767, 32767).astype("<i2")
        with self.lock:
            self.pending.append(a.tobytes())
            self.last_audio = time.monotonic()

    # --- encoder condiviso ---------------------------------------------------------
    def available(self):
        return encoder_command(32) is not None

    def _start(self):
        cmd = encoder_command(self.cfg.section("stream").get("bitrate", 32))
        if cmd is None:
            return False
        try:
            self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.DEVNULL, bufsize=0)
        except OSError as e:
            log.warning("encoder MP3 non avviato: %s", e)
            self.proc = None
            return False
        proc = self.proc
        threading.Thread(target=self._writer, args=(proc,), daemon=True, name="mp3-in").start()
        threading.Thread(target=self._reader, args=(proc,), daemon=True, name="mp3-out").start()
        log.info("flusso MP3 avviato (%s)", cmd[0])
        return True

    def _stop(self):
        p, self.proc = self.proc, None
        with self.lock:
            self.pending.clear()
        if p and p.poll() is None:
            try:
                p.stdin.close()
            except OSError:
                pass
            p.terminate()
            try:
                p.wait(timeout=2)
            except subprocess.TimeoutExpired:
                p.kill()

    def _writer(self, proc):
        """Mantiene il ritmo reale: inoltra l'audio e riempie con silenzio i vuoti."""
        t0 = time.monotonic()
        written = 0
        while self.proc is proc and proc.poll() is None:
            time.sleep(0.05)
            now = time.monotonic()
            with self.lock:
                chunks, self.pending = self.pending, []
                last = self.last_audio
            data = b"".join(chunks)
            target = int((now - t0) * RATE)
            ahead = written // 2 - target
            if data and ahead > RATE * 2:            # troppo avanti: scarta per non accumulare ritardo
                data = b""
            if not data and now - last > 0.3 and written // 2 < target - RATE // 10:
                data = bytes(2 * (target - written // 2))   # silenzio fino al tempo reale
            if data:
                try:
                    proc.stdin.write(data)
                    written += len(data)
                except (BrokenPipeError, OSError):
                    break
            if self.stop_at and now >= self.stop_at and not self.clients:
                self.stop_at = None
                self._stop()
                break

    def _reader(self, proc):
        while True:
            chunk = proc.stdout.read(2048)
            if not chunk:
                break
            self.served_bytes += len(chunk)
            if self.loop:
                self.loop.call_soon_threadsafe(self._dispatch, chunk)

    def _dispatch(self, chunk):
        for q in list(self.clients):
            if q.full():
                try:
                    q.get_nowait()             # ascoltatore lento: perde il blocco più vecchio
                except asyncio.QueueEmpty:
                    pass
            q.put_nowait(chunk)

    # --- ascoltatori -------------------------------------------------------------------
    def add_client(self):
        q = asyncio.Queue(maxsize=200)
        self.clients.add(q)
        self.stop_at = None
        if self.proc is None or self.proc.poll() is not None:
            self.proc = None
            if not self._start():
                self.clients.discard(q)
                return None
        return q

    def remove_client(self, q):
        self.clients.discard(q)
        if not self.clients:
            self.stop_at = time.monotonic() + 30.0   # l'encoder si ferma dopo 30 s senza ascoltatori

    def status(self):
        return {"listeners": len(self.clients), "running": self.proc is not None and self.proc.poll() is None,
                "encoder": (encoder_command(32) or ["nessuno"])[0].rsplit("/", 1)[-1]}
