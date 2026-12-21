"""Accesso protetto da password (facoltativo).

Senza password impostata Spectra resta aperto come prima. Con la password, pagina, comandi e
audio richiedono l'accesso; il flusso MP3 per i lettori esterni (VLC, telefono) usa una chiave
nell'indirizzo, perché quei programmi non possono fare l'accesso.

Il file accesso.json sta nella cartella dati della SD, fuori dalla configurazione: backup e
ripristino non toccano la password. Per azzerarla: cancellare il file e riavviare Spectra.
"""
import hashlib
import hmac
import json
import os
import secrets
import threading
import time

COOKIE = "spectra_auth"
REMEMBER_S = 90 * 86400      # "ricordami": 90 giorni
SESSION_S = 12 * 3600        # senza "ricordami": 12 ore (e cookie di sessione)
ITER = 200_000
MAX_FAIL = 5                 # tentativi sbagliati prima della pausa
LOCK_S = 60                  # pausa dopo troppi tentativi sbagliati


def _hash(pw, salt):
    return hashlib.pbkdf2_hmac("sha256", pw.encode("utf-8"), bytes.fromhex(salt), ITER).hex()


class Auth:
    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()
        self.fails = {}          # ip -> (numero, momento dell'ultimo errore)
        self.data = {}
        if os.path.exists(path):
            try:
                with open(path, encoding="utf-8") as f:
                    self.data = json.load(f)
            except (OSError, ValueError):
                self.data = {}
        if not self.data.get("stream_key"):
            self.data["stream_key"] = secrets.token_urlsafe(12)
            self._save()

    def _save(self):
        tmp = self.path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.data, f, indent=1)
        os.chmod(tmp, 0o600)
        os.replace(tmp, self.path)

    @property
    def enabled(self):
        return bool(self.data.get("hash"))

    @property
    def stream_key(self):
        return self.data["stream_key"]

    def check_password(self, pw):
        if not self.enabled:
            return True
        return hmac.compare_digest(_hash(pw or "", self.data["salt"]), self.data["hash"])

    # --- tentativi -----------------------------------------------------------
    def locked_for(self, ip):
        n, t = self.fails.get(ip, (0, 0))
        left = LOCK_S - (time.time() - t)
        return int(left) + 1 if n >= MAX_FAIL and left > 0 else 0

    def note_fail(self, ip):
        n, t = self.fails.get(ip, (0, 0))
        if time.time() - t > LOCK_S:
            n = 0
        self.fails[ip] = (n + 1, time.time())

    # --- sessioni ------------------------------------------------------------
    def new_token(self, remember):
        tok = secrets.token_urlsafe(24)
        now = time.time()
        with self.lock:
            toks = {k: v for k, v in self.data.get("tokens", {}).items() if v > now}
            toks[tok] = now + (REMEMBER_S if remember else SESSION_S)
            self.data["tokens"] = dict(sorted(toks.items(), key=lambda kv: kv[1])[-50:])
            self._save()
        return tok

    def valid(self, tok):
        if not self.enabled:
            return True
        exp = self.data.get("tokens", {}).get(tok or "")
        return bool(exp and exp > time.time())

    def drop(self, tok):
        with self.lock:
            if self.data.get("tokens", {}).pop(tok or "", None) is not None:
                self._save()

    def set_password(self, new):
        """Imposta o cambia la password (stringa vuota = toglie la protezione).
        Cambiandola si chiudono tutte le sessioni aperte su altri dispositivi."""
        with self.lock:
            if new:
                salt = secrets.token_hex(16)
                self.data.update(salt=salt, hash=_hash(new, salt))
            else:
                self.data.pop("salt", None)
                self.data.pop("hash", None)
            self.data["tokens"] = {}
            self.data["stream_key"] = secrets.token_urlsafe(12)
            self._save()
