"""Archivio dati su chiavetta USB (etichetta SPECTRA, montata su /mnt/spectra).
Registro, chiamate, ACARS, database ID, audio e backup stanno sulla chiavetta per non
consumare la scheda SD; se la chiavetta manca si usa la SD e lo si segnala."""
import logging
import os
import shutil
import sqlite3
import threading
import time

log = logging.getLogger("rtlrx.storage")
USB_MOUNT = "/mnt/spectra"
MOVABLE = ("registro.db", "radioid.db")


class Storage:
    def __init__(self, sd_dir, usb_mount=USB_MOUNT, check_mount=True):
        self.sd = sd_dir
        self.mount = usb_mount
        self.check_mount = check_mount
        self.on_usb = False
        self.error = None
        self.dir = sd_dir
        self.migrated = []
        if self._usb_present():
            d = os.path.join(usb_mount, "spectra-data")
            try:
                os.makedirs(d, exist_ok=True)
                probe = os.path.join(d, ".prova_scrittura")
                with open(probe, "w") as f:
                    f.write("ok")
                os.remove(probe)
                self.dir = d
                self.on_usb = True
            except OSError as e:
                self.error = f"chiavetta presente ma non scrivibile: {e}"
                log.warning(self.error)
        if self.on_usb:
            self._migrate()
        for sub in ("audio", "backup"):
            os.makedirs(os.path.join(self.dir, sub), exist_ok=True)

    def _usb_present(self):
        if not os.path.isdir(self.mount):
            return False
        return os.path.ismount(self.mount) if self.check_mount else True

    def _migrate(self):
        """Primo uso della chiavetta: vi copia i dati già raccolti sulla SD."""
        for name in MOVABLE:
            src, dst = os.path.join(self.sd, name), os.path.join(self.dir, name)
            if os.path.exists(src) and not os.path.exists(dst):
                # copia coerente, compresi i dati ancora nel file WAL
                a, b = sqlite3.connect(src), sqlite3.connect(dst)
                with b:
                    a.backup(b)
                a.close()
                b.close()
                os.replace(src, src + ".copiato-su-chiavetta")
                for ext in ("-wal", "-shm"):
                    if os.path.exists(src + ext):
                        os.remove(src + ext)
                self.migrated.append(name)
        src, dst = os.path.join(self.sd, "audio"), os.path.join(self.dir, "audio")
        if os.path.isdir(src) and any(os.scandir(src)) and not (os.path.isdir(dst) and any(os.scandir(dst))):
            shutil.copytree(src, dst, dirs_exist_ok=True)
            shutil.rmtree(src, ignore_errors=True)
            self.migrated.append("audio")
        if self.migrated:
            log.info("dati spostati sulla chiavetta: %s", ", ".join(self.migrated))

    def path(self, name):
        return os.path.join(self.dir, name)

    def free_mb(self):
        try:
            return shutil.disk_usage(self.dir).free / 1048576
        except OSError:
            return 0.0

    def status(self):
        try:
            u = shutil.disk_usage(self.dir)
            total, free = u.total, u.free
        except OSError:
            total = free = 0
        return {"on_usb": self.on_usb, "dir": self.dir, "mount": self.mount, "error": self.error,
                "total_mb": round(total / 1048576), "free_mb": round(free / 1048576),
                "migrated": self.migrated}

    def start_watchdog(self, on_change):
        """Se la chiavetta viene tolta o inserita, chiede il riavvio di Spectra."""
        def loop():
            while True:
                time.sleep(15)
                present = self._usb_present()
                if self.on_usb and not present:
                    on_change("La chiavetta dati è stata rimossa: Spectra si riavvia e salva sulla scheda SD.")
                    return
                if not self.on_usb and present and self.error is None:
                    on_change("Chiavetta dati inserita: Spectra si riavvia e la usa per registro e audio.")
                    return
        threading.Thread(target=loop, daemon=True, name="storage").start()
