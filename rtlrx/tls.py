"""Connessione sicura (https) senza servizi esterni.

Un apparecchio di casa non può avere un certificato "ufficiale", quindi Spectra crea una propria piccola
autorità (CA) e con quella firma il certificato del server. Basta dire una volta a Mac, iPhone o Android di
fidarsi della CA (file spectra-ca.crt, scaricabile dalla pagina) e https://spectra.local diventa "sicura".

- La CA dura 10 anni e non cambia: la fiducia data una volta resta valida.
- Il certificato del server dura 397 giorni (limite dei browser) e viene rifatto da solo all'avvio
  quando sta per scadere o quando cambiano nomi e indirizzi del Raspberry.
- Tutto con il comando openssl, già presente in Raspberry Pi OS. I file stanno in <dati>/tls, fuori dai backup.
"""
import logging
import os
import socket
import subprocess

log = logging.getLogger("rtlrx.tls")

HOTSPOT_IP = os.environ.get("SPECTRA_HOTSPOT_IP", "10.42.0.1")


def _run(args, cwd):
    r = subprocess.run(args, cwd=cwd, capture_output=True, text=True, timeout=60)
    if r.returncode != 0:
        raise RuntimeError((r.stderr or r.stdout or "openssl: errore").strip()[-300:])
    return r.stdout


def _names():
    host = socket.gethostname() or "spectra"
    dns = sorted({"spectra.local", "spectra", "localhost", host, host + ".local"})
    ips = {"127.0.0.1", HOTSPOT_IP}
    try:
        out = subprocess.run(["hostname", "-I"], capture_output=True, text=True, timeout=5).stdout
        ips.update(x for x in out.split() if ":" not in x)       # solo IPv4
    except (OSError, subprocess.SubprocessError):
        pass
    return dns, sorted(ips)


def _days_left(crt, cwd):
    try:
        _run(["openssl", "x509", "-checkend", str(30 * 86400), "-noout", "-in", crt], cwd)
        return True
    except RuntimeError:
        return False


def ensure(data_dir):
    """Prepara CA e certificato del server. Restituisce i percorsi, oppure None se non si può."""
    d = os.path.join(data_dir, "tls")
    os.makedirs(d, exist_ok=True)
    ca_key, ca_crt = os.path.join(d, "ca.key"), os.path.join(d, "ca.crt")
    key, crt, sans_f = os.path.join(d, "server.key"), os.path.join(d, "server.crt"), os.path.join(d, "nomi.txt")
    try:
        if not (os.path.exists(ca_key) and os.path.exists(ca_crt)):
            _run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "3650",
                  "-keyout", "ca.key", "-out", "ca.crt", "-subj", "/CN=Spectra IW0FZP (CA locale)/O=Spectra",
                  "-addext", "basicConstraints=critical,CA:TRUE",
                  "-addext", "keyUsage=critical,keyCertSign,cRLSign"], d)
            for f in ("server.crt", "nomi.txt"):          # nuova CA: va rifatto anche il server
                try:
                    os.remove(os.path.join(d, f))
                except OSError:
                    pass
            log.info("creata la CA locale di Spectra")
        dns, ips = _names()
        sans = ",".join([f"DNS:{n}" for n in dns] + [f"IP:{i}" for i in ips])
        old = open(sans_f).read().strip() if os.path.exists(sans_f) else ""
        if not os.path.exists(crt) or old != sans or not _days_left(crt, d):
            with open(os.path.join(d, "ext.cnf"), "w") as f:
                f.write(f"subjectAltName={sans}\nbasicConstraints=CA:FALSE\n"
                        "keyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n")
            _run(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", "server.key",
                  "-out", "server.csr", "-subj", "/CN=spectra.local"], d)
            _run(["openssl", "x509", "-req", "-in", "server.csr", "-CA", "ca.crt", "-CAkey", "ca.key",
                  "-CAcreateserial", "-out", "server.crt", "-days", "397", "-sha256", "-extfile", "ext.cnf"], d)
            with open(sans_f, "w") as f:
                f.write(sans)
            log.info("certificato https rinnovato per %s", sans)
        for f in (ca_key, key):
            os.chmod(f, 0o600)
        return {"cert": crt, "key": key, "ca": ca_crt}
    except (OSError, RuntimeError, subprocess.SubprocessError) as e:
        log.warning("https non disponibile: %s", e)
        return None


def ca_fingerprint(ca_path):
    """Impronta SHA-256 della CA, per riconoscerla nelle impostazioni del telefono."""
    try:
        out = subprocess.run(["openssl", "x509", "-in", ca_path, "-noout", "-fingerprint", "-sha256"],
                             capture_output=True, text=True, timeout=10).stdout
        return out.split("=", 1)[1].strip() if "=" in out else ""
    except (OSError, subprocess.SubprocessError):
        return ""
