"""Server web (aiohttp): API REST, WebSocket per stato e audio, file statici."""
import argparse
import asyncio
import ipaddress
import subprocess
import re
import hmac
import json
import logging
import os
import struct
import threading
import time

from aiohttp import ClientSession, ClientTimeout, WSMsgType, web

from . import __author__, __version__
from . import tls
from .auth import COOKIE, REMEMBER_S, Auth
from .config import MODES, Config
from .backup import Backupper
from .dab import CHANNELS as DAB_CHANNELS, summarize as dab_summarize
from . import devices
from .engine import Engine
from .storage import USB_MOUNT, Storage
from .stream import Mp3Streamer
from .sonde import SondeRunner
from .aprs import AprsDecoder
from .health import Health
from .sats import SatTracker
from .radioid import RadioID
from .recorder import Recorder
from .store import Store

log = logging.getLogger("rtlrx")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOTSPOT_IP = os.environ.get("SPECTRA_HOTSPOT_IP", "10.42.0.1")


def _run(cmd, timeout=15):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.returncode, (r.stdout or "").strip(), (r.stderr or "").strip()
    except (OSError, subprocess.TimeoutExpired) as e:
        return 1, "", str(e)


@web.middleware
async def no_stale_page(request, handler):
    """Pagina, stile e script: il browser deve sempre controllare se sono cambiati (risposta 304 se no).
    Senza questo, dopo un aggiornamento i telefoni continuano a mostrare la versione vecchia."""
    resp = await handler(request)
    p = request.path
    if p == "/" or p.startswith("/static/"):
        resp.headers["Cache-Control"] = "no-cache"
    return resp


@web.middleware
async def captive_portal(request, handler):
    """Collegati all'hotspot Spectra, i controlli di connettività di telefoni e computer
    (generate_204, hotspot-detect...) vengono rimandati a Spectra, che così si apre da sola."""
    sock = request.transport.get_extra_info("sockname") if request.transport else None
    if sock and sock[0] == HOTSPOT_IP:
        host = request.host.rsplit(":", 1)[0].strip("[]")
        try:
            ipaddress.ip_address(host)
            is_ip = True
        except ValueError:
            is_ip = False
        if not is_ip and not host.endswith(".local") and host not in ("spectra", "localhost"):
            raise web.HTTPFound(f"http://{HOTSPOT_IP}/")
    return await handler(request)
STATIC = os.path.join(ROOT, "static")


class Hub:
    """Distribuisce eventi JSON e audio binario ai browser collegati."""

    def __init__(self):
        self.loop = None
        self.clients = {}
        self.streamer = None

    def emit(self, msg):
        if self.loop and self.clients:
            asyncio.run_coroutine_threadsafe(self._send_text(json.dumps(msg)), self.loop)

    def audio(self, rate, pcm):
        if self.streamer is not None:
            self.streamer.feed(rate, pcm)
        if self.loop and any(v["audio"] for v in self.clients.values()):
            frame = struct.pack("<I", int(rate)) + pcm
            asyncio.run_coroutine_threadsafe(self._send_bin(frame), self.loop)

    async def _send_text(self, data):
        for ws in list(self.clients):
            try:
                await ws.send_str(data)
            except Exception:  # noqa: BLE001
                self.clients.pop(ws, None)

    async def _send_bin(self, frame):
        for ws, st in list(self.clients.items()):
            if st["audio"]:
                try:
                    await ws.send_bytes(frame)
                except Exception:  # noqa: BLE001
                    self.clients.pop(ws, None)


def bad(msg, code=400):
    return web.json_response({"error": msg}, status=code)


def make_app(data_dir, sim=False, usb_mount=USB_MOUNT, check_mount=True):
    os.makedirs(data_dir, exist_ok=True)
    # la configurazione resta sulla SD (piccola, scritta di rado); il resto va sulla chiavetta
    cfg = Config(os.path.join(data_dir, "config.json"))
    storage = Storage(data_dir, usb_mount, check_mount)
    store = Store(storage.path("registro.db"))
    if store.drop_fixed_analog():
        log.info("tolti i modi FM/AM fissati a mano: lo scanner torna a riconoscerli da solo")
    if store.drop_learned_digital():
        log.info("tolti i modi imparati: in AUTO il modo si riconosce ogni volta dal segnale")
    hub = Hub()
    streamer = Mp3Streamer(cfg)
    hub.streamer = streamer
    audio_dir = storage.path("audio")
    recorder = Recorder(audio_dir, cfg, free_mb=storage.free_mb)
    radioid = RadioID(storage.path("radioid.db"), hub)
    engine = Engine(cfg, store, hub, sim=sim, recorder=recorder, radioid=radioid)
    engine.sonde = SondeRunner(cfg, hub, data_dir)
    engine.aprs = AprsDecoder(cfg, hub, data_dir)
    health = Health(hub, data_dir)
    sats = SatTracker(cfg, hub, data_dir, engine)
    engine.iq_dir = storage.path("iq")
    engine.learn_path = storage.path("scanner_appreso.json")
    try:
        os.remove(storage.path("trasmettitori.json"))     # archivio lasciato dalla 7.27, non più usato
    except OSError:
        pass
    engine.free_mb = storage.free_mb
    routes = web.RouteTableDef()
    auth = Auth(os.path.join(data_dir, "accesso.json"))

    OPEN_PATHS = ("/login", "/api/login", "/favicon.ico", "/spectra-ca.crt")

    @web.middleware
    async def require_login(request, handler):
        """Con la password impostata, tutto tranne la pagina di accesso e i file statici
        richiede il cookie di sessione; il flusso MP3 accetta anche la chiave ?k=."""
        p = request.path
        if (not auth.enabled or p in OPEN_PATHS or p.startswith("/static/")
                or auth.valid(request.cookies.get(COOKIE))):
            return await handler(request)
        if p in ("/stream.mp3", "/stream.m3u") and hmac.compare_digest(request.query.get("k", ""), auth.stream_key):
            return await handler(request)
        if p.startswith("/api/") or p == "/ws" or p.startswith("/audio/") or p.startswith("/dab/"):
            return web.json_response({"error": "accesso richiesto", "login": True}, status=401)
        raise web.HTTPFound("/login")

    def build_backup(with_log=True):
        return {"format": "spectra-backup", "version": 1, "app_version": __version__, "created": time.time(),
                "created_text": time.strftime("%Y-%m-%d %H:%M:%S"),
                "config": cfg.all(), "sessions": store.export_rows() if with_log else None,
                "extra": store.export_extra() if with_log else None}

    backupper = Backupper(storage.path("backup"), cfg, hub, build_backup)

    def restart_soon(msg, delay=3.0):
        """Uscita con codice 3: systemd (Restart=on-failure) riavvia Spectra."""
        log.warning(msg)
        hub.emit({"t": "error", "msg": msg})
        def go():
            time.sleep(delay)
            try:
                store.db.commit()
            except Exception:  # noqa: BLE001
                pass
            os._exit(3)
        threading.Thread(target=go, daemon=True).start()

    prune_state = {"last": 0.0, "result": None}

    def prune_now():
        days = int(cfg.section("registro").get("keep_days", 90) or 0)
        prune_state["last"] = time.time()
        if days <= 0:
            prune_state["result"] = None
            return None
        res = store.prune(days)
        prune_state["result"] = res
        if any(res.values()):
            log.info("pulizia registro (oltre %d giorni): %s", days, res)
        return res

    async def backup_scheduler():
        n = 0
        while True:
            await asyncio.sleep(60)
            n += 1
            if backupper.due():
                await asyncio.get_running_loop().run_in_executor(None, backupper.run_now, "automatico")
            # pulizia del registro: 5 minuti dopo l'avvio, poi una volta al giorno
            if n >= 5 and time.time() - prune_state["last"] > 86400:
                try:
                    await asyncio.get_running_loop().run_in_executor(None, prune_now)
                except Exception as e:  # noqa: BLE001
                    log.warning("pulizia registro non riuscita: %s", e)

    async def on_startup(app):
        hub.loop = asyncio.get_running_loop()
        streamer.loop = hub.loop
        engine.start()
        rc = cfg.section("radioid")
        radioid.maybe_auto_update(rc.get("auto_days", 0), rc.get("url"))
        app["bk_task"] = asyncio.create_task(backup_scheduler())
        app["health_task"] = asyncio.create_task(health_loop())
        app["sats_task"] = asyncio.create_task(sats_loop())
        if check_mount:
            storage.start_watchdog(restart_soon)
        if not storage.on_usb:
            log.warning("chiavetta dati assente: registro e audio sulla scheda SD (%s)", storage.dir)

    # --- accesso con password ---------------------------------------------
    @routes.get("/login")
    async def login_page(request):
        if not auth.enabled or auth.valid(request.cookies.get(COOKIE)):
            raise web.HTTPFound("/")
        return web.FileResponse(os.path.join(STATIC, "login.html"))

    @routes.post("/api/login")
    async def login(request):
        ip = request.remote or "?"
        wait = auth.locked_for(ip)
        if wait:
            return bad(f"troppi tentativi sbagliati: riprova tra {wait} secondi", 429)
        body = await request.json()
        if not auth.check_password(str(body.get("password", ""))):
            auth.note_fail(ip)
            log.warning("accesso rifiutato da %s", ip)
            return bad("password sbagliata", 403)
        auth.fails.pop(ip, None)
        remember = bool(body.get("remember"))
        resp = web.json_response({"ok": True})
        resp.set_cookie(COOKIE, auth.new_token(remember), max_age=REMEMBER_S if remember else None,
                        httponly=True, samesite="Lax", path="/")
        return resp

    @routes.post("/api/logout")
    async def logout(request):
        auth.drop(request.cookies.get(COOKIE))
        resp = web.json_response({"ok": True, "enabled": auth.enabled})
        resp.del_cookie(COOKIE, path="/")
        return resp

    @routes.get("/api/auth")
    async def auth_info(request):
        return web.json_response({"enabled": auth.enabled, "stream_key": auth.stream_key})

    @routes.put("/api/auth")
    async def auth_set(request):
        body = await request.json()
        old, new = str(body.get("old", "")), str(body.get("new", ""))
        if auth.enabled and not auth.check_password(old):
            return bad("la password attuale non è giusta", 403)
        if new and not 6 <= len(new) <= 64:
            return bad("la password deve avere da 6 a 64 caratteri")
        auth.set_password(new)
        log.warning("password di accesso %s", "impostata" if new else "tolta")
        resp = web.json_response({"ok": True, "enabled": auth.enabled, "stream_key": auth.stream_key})
        if new:     # chi l'ha cambiata resta dentro; tutti gli altri dispositivi devono rientrare
            resp.set_cookie(COOKIE, auth.new_token(True), max_age=REMEMBER_S, httponly=True,
                            samesite="Lax", path="/")
        return resp

    # --- pagina e WebSocket ------------------------------------------------
    @routes.get("/")
    async def index(request):
        return web.FileResponse(os.path.join(STATIC, "index.html"))

    @routes.get("/favicon.ico")
    async def favicon(request):
        return web.FileResponse(os.path.join(STATIC, "favicon-32.png"))

    @routes.get("/ws")
    async def ws_handler(request):
        ws = web.WebSocketResponse(heartbeat=20, max_msg_size=1 << 16)
        await ws.prepare(request)
        hub.clients[ws] = {"audio": False}
        await ws.send_str(json.dumps(engine.status))
        if getattr(engine, "last_sweep_msg", None):
            await ws.send_str(json.dumps(engine.last_sweep_msg))   # la panoramica compare subito
        async for msg in ws:
            if msg.type == WSMsgType.TEXT:
                try:
                    data = json.loads(msg.data)
                except ValueError:
                    continue
                if "audio" in data and ws in hub.clients:
                    hub.clients[ws]["audio"] = bool(data["audio"])
            elif msg.type == WSMsgType.ERROR:
                break
        hub.clients.pop(ws, None)
        return ws

    # --- stato e configurazione -------------------------------------------
    @routes.get("/api/state")
    async def state(request):
        return web.json_response({"status": engine.status, "config": cfg.all(), "modes": MODES,
                                  "receivers": {k: {kk: v[kk] for kk in ("label", "note", "rates", "bias_tee",
                                                                         "tcxo", "external", "driver")}
                                                for k, v in devices.MODELS.items()},
                                  "version": __version__, "author": __author__, "storage": storage.status(),
                                  "digiham": engine.decoder.digiham_status()})

    @routes.put("/api/config/{section}")
    async def put_config(request):
        sec = request.match_info["section"]
        if sec not in ("general", "device", "scan", "listen", "decoder", "recording", "radioid", "acars", "backup",
                       "stream", "registro", "memscan"):
            return bad("sezione sconosciuta")
        body = await request.json()
        try:
            clean = {}
            for k, v in body.items():
                if k in ("autoscan", "enabled", "fm", "dmr_inverted", "learn_modes", "downlink_only", "autostart", "auto",
                         "auto_squelch", "afc", "afc_wide", "tones", "bias_tee", "imd_check", "learn_threshold", "auto_spurs", "level_calibrated", "priority", "priority_in_hold", "skip_memories", "digital_only"):
                    clean[k] = bool(v)
                elif k == "freqs":
                    fl = [round(float(x), 4) for x in v][:8]
                    if not fl or any(f < 118 or f > 137 for f in fl) or max(fl) - min(fl) > 1.8:
                        return bad("frequenze ACARS: da 1 a 8, tra 118 e 137 MHz, entro 1,8 MHz")
                    clean[k] = fl
                elif k == "dmr_audio":
                    clean[k] = str(v) if str(v) in ("auto", "stereo", "mono") else "auto"
                elif k == "engine":
                    clean[k] = str(v) if str(v) in ("dsd-fme", "digiham") else "dsd-fme"
                elif k == "dmr_slot":
                    clean[k] = str(v) if str(v) in ("both", "1", "2") else "both"
                elif sec == "device" and k == "type":
                    continue                # il ricevitore si cambia con /api/device/model (cambia profilo)
                elif sec == "device" and k == "gain":
                    clean[k] = "auto" if str(v).lower() == "auto" else float(v)
                elif k in ("index", "ppm", "offset_hz", "tcp_port", "udp_port", "audio_rate",
                           "sample_rate", "hour", "keep", "bitrate", "keep_days"):
                    clean[k] = int(v)
                elif k in ("binary", "url", "name"):
                    clean[k] = str(v)
                elif k in ("extra_args", "stereo_modes"):
                    clean[k] = [str(a) for a in v]
                elif k == "mode_args":
                    clean[k] = {m: [str(a) for a in v.get(m, [])] for m in MODES + ["AUTO2"] if m in v}
                else:
                    clean[k] = float(v)
        except (TypeError, ValueError):
            return bad("valore non valido")
        if sec == "stream" and "bitrate" in clean and clean["bitrate"] not in (16, 24, 32, 48, 64):
            return bad("bitrate non valido (16, 24, 32, 48 o 64 kbit/s)")
        if sec == "backup" and (not 0 <= clean.get("hour", 3) <= 23 or not 1 <= clean.get("keep", 14) <= 365):
            return bad("ora (0-23) o numero di backup (1-365) non validi")
        if sec == "memscan" and not (0 <= clean.get("dwell_s", 30) <= 3600 and 0 <= clean.get("resume_s", 3) <= 600):
            return bad("tempi della scansione memorie non validi")
        if sec == "registro" and not 0 <= clean.get("keep_days", 90) <= 3650:
            return bad("giorni di conservazione non validi (0-3650)")
        if sec == "scan" and "sample_rate" in clean and not 1_000_000 <= clean["sample_rate"] <= 2_400_000:
            return bad("sample rate di scansione fuori intervallo (1.0-2.4 MS/s)")
        if sec == "device" and "sample_rate" in clean:
            mi = devices.info(cfg.section("device"))
            if mi["driver"] == "rtl":
                clean.pop("sample_rate")    # con le RTL-SDR il campionamento di scansione è scan.sample_rate
            elif clean["sample_rate"] not in mi["rates"]:
                return bad(f"campionamento non disponibile per {mi['label']}")
        res = cfg.update(sec, clean)
        engine.command("reload")
        return web.json_response(res)

    @routes.post("/api/device/model")
    async def device_model(request):
        """Cambio di ricevitore: il profilo di quello in uso si salva, quello del nuovo si carica."""
        b = await request.json()
        new_type = str(b.get("type", ""))
        if new_type not in devices.MODELS:
            return bad("ricevitore sconosciuto")
        dev = cfg.section("device")
        if devices.model_of(dev) != new_type:
            new_dev, profiles = devices.switch_profile(dev, cfg.section("device_profiles"), new_type)
            cfg.update("device_profiles", profiles)
            cfg.update("device", new_dev)
            engine.command("reload")
        return web.json_response({"device": cfg.section("device"), "scan": cfg.section("scan")})

    # --- backup e ripristino ---------------------------------------------
    @routes.get("/api/backup")
    async def backup(request):
        data = build_backup(request.query.get("log", "1") != "0")
        name = time.strftime("spectra_backup_%Y%m%d_%H%M.json")
        return web.Response(text=json.dumps(data, ensure_ascii=False, indent=1),
                            content_type="application/json",
                            headers={"Content-Disposition": f'attachment; filename="{name}"'})

    def do_restore(data, restore_log):
        if data.get("format") != "spectra-backup" or not isinstance(data.get("config"), dict):
            return bad("il file non è un backup di Spectra")
        engine.command("stop")
        try:
            newcfg = cfg.replace(data["config"])
            n = None
            if restore_log and data.get("sessions") is not None:
                n, idmap = store.import_rows(data["sessions"])
                if data.get("extra"):
                    store.import_extra(data["extra"], idmap)
        except (ValueError, TypeError, KeyError) as e:
            return bad(f"backup non valido: {e}")
        engine.command("reload")
        if newcfg["acars"].get("autostart"):
            engine.command("acars_start")
        elif newcfg["general"].get("autoscan"):
            engine.command("scan")
        return web.json_response({"ok": True, "banks": len(newcfg["banks"]),
                                  "lockout": len(newcfg["lockout"]), "sessions": n})

    @routes.post("/api/restore")
    async def restore(request):
        try:
            body = await request.json()
        except ValueError:
            return bad("il file non è un backup valido (JSON non leggibile)")
        return do_restore(body.get("backup") or {}, bool(body.get("restore_log")))

    # --- backup automatici e archivio dati -------------------------------
    @routes.get("/api/backups")
    async def backups(request):
        return web.json_response({"items": backupper.list(), "storage": storage.status(),
                                  "busy": backupper.busy})

    @routes.post("/api/backups/run")
    async def backups_run(request):
        name = await asyncio.get_running_loop().run_in_executor(None, backupper.run_now, "manuale")
        if not name:
            return bad("backup non riuscito o già in corso")
        return web.json_response({"name": name})

    @routes.get("/api/backups/{name}")
    async def backups_get(request):
        try:
            p = backupper.path_of(request.match_info["name"])
        except (ValueError, FileNotFoundError):
            return bad("backup inesistente", 404)
        return web.FileResponse(p, headers={"Content-Disposition":
                                            f'attachment; filename="{os.path.basename(p)}"'})

    @routes.post("/api/backups/delete-all")
    async def backups_delete_all(request):
        if backupper.busy:
            return bad("backup in corso, riprova tra poco")
        return web.json_response({"deleted": backupper.delete_all()})

    @routes.delete("/api/backups/{name}")
    async def backups_delete(request):
        try:
            backupper.delete(request.match_info["name"])
        except (ValueError, FileNotFoundError):
            return bad("backup inesistente", 404)
        except OSError as e:
            return bad(f"eliminazione non riuscita: {e}")
        return web.json_response({"ok": True})

    @routes.post("/api/backups/{name}/restore")
    async def backups_restore(request):
        body = await request.json()
        try:
            data = await asyncio.get_running_loop().run_in_executor(
                None, backupper.read, request.match_info["name"])
        except (ValueError, FileNotFoundError, OSError) as e:
            return bad(f"backup non leggibile: {e}")
        return do_restore(data, bool(body.get("restore_log", True)))

    # --- aggiornamento dalla pagina -----------------------------------------
    def _sys_hash():
        """Impronta dei file di sistema: se cambiano serve anche l'installazione completa (SSH)."""
        import hashlib
        h = hashlib.sha256()
        for rel in ("install.sh", "requirements.txt", "system/spectra-net", "system/spectra-wifi-auto"):
            try:
                with open(os.path.join(ROOT, rel), "rb") as f:
                    h.update(rel.encode() + f.read())
            except OSError:
                pass
        return h.hexdigest()

    def _apply_update(text):
        import shutil
        home = os.path.dirname(ROOT)
        upd_dir = os.path.join(data_dir, "aggiornamenti")
        os.makedirs(upd_dir, exist_ok=True)
        path = os.path.join(upd_dir, "install-spectra.sh")
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        try:                                    # copia in ~ per l'eventuale installazione completa via SSH
            shutil.copyfile(path, os.path.join(home, "install-spectra.sh"))
        except OSError:
            pass
        prev = os.path.join(home, "spectra.prev")   # copia della versione attuale, per tornare indietro
        shutil.rmtree(prev, ignore_errors=True)
        shutil.copytree(ROOT, prev, ignore=shutil.ignore_patterns("data", "venv", ".git", "__pycache__", "*.pyc"))
        before = _sys_hash()
        env = {**os.environ, "HOME": home, "SPECTRA_FILES_ONLY": "1"}
        r = subprocess.run(["bash", path], cwd=home, env=env, capture_output=True, text=True, timeout=180)
        if r.returncode != 0:
            return False, (r.stderr or r.stdout or "errore sconosciuto")[-800:], False
        return True, r.stdout[-300:], before != _sys_hash()

    @routes.post("/api/update")
    async def update(request):
        """Aggiorna Spectra con il file install-spectra.sh caricato dal browser."""
        text = (await request.read()).decode("utf-8", errors="replace")
        marker = "__SPECTRA_" + "FINE_FILE__"   # spezzato: il marcatore non deve comparire in questo file
        if marker not in text or "cat > rtlrx/__init__.py" not in text:
            return bad("Questo non è un file di aggiornamento di Spectra (install-spectra.sh).")
        m = re.search(r'__version__ = "([^"]+)"', text)
        if not m:
            return bad("Nel file non trovo il numero di versione.")
        if os.path.basename(ROOT) != "spectra":
            return bad("Installazione in una cartella non standard: aggiorna da SSH.")
        loop = asyncio.get_running_loop()
        try:
            ok, msg, sys_changed = await loop.run_in_executor(None, _apply_update, text)
        except (OSError, subprocess.SubprocessError) as e:
            return bad(f"Aggiornamento non riuscito: {e}")
        if not ok:
            return bad(f"Aggiornamento non riuscito: {msg}")
        restart_soon(f"Spectra aggiornato alla versione {m.group(1)}: riavvio in corso…", delay=1.5)
        return web.json_response({"ok": True, "version": m.group(1), "previous": __version__,
                                  "system_changed": sys_changed})

    def _prev_dir():
        return os.path.join(os.path.dirname(ROOT), "spectra.prev")

    def _prev_version():
        try:
            with open(os.path.join(_prev_dir(), "rtlrx", "__init__.py"), encoding="utf-8") as f:
                m = re.search(r'__version__ = "([^"]+)"', f.read())
            return m.group(1) if m else None
        except OSError:
            return None

    KEEP = {"data", "venv", ".git"}     # restano sempre: dati, ambiente Python, collegamento a GitHub

    def _rollback():
        """Scambia la versione attuale con quella conservata in ~/spectra.prev (i dati restano)."""
        import shutil
        prev = _prev_dir()
        swap = os.path.join(os.path.dirname(ROOT), "spectra.swap")
        shutil.rmtree(swap, ignore_errors=True)
        shutil.copytree(ROOT, swap, ignore=shutil.ignore_patterns("data", "venv", ".git", "__pycache__", "*.pyc"))
        for name in os.listdir(ROOT):
            if name in KEEP:
                continue
            p = os.path.join(ROOT, name)
            if os.path.isdir(p) and not os.path.islink(p):
                shutil.rmtree(p)
            else:
                os.remove(p)
        for name in os.listdir(prev):
            if name in KEEP:
                continue
            src, dst = os.path.join(prev, name), os.path.join(ROOT, name)
            if os.path.isdir(src):
                shutil.copytree(src, dst)
            else:
                shutil.copy2(src, dst)
        shutil.rmtree(prev)
        os.rename(swap, prev)       # la versione appena tolta diventa a sua volta "precedente"

    @routes.get("/api/update/previous")
    async def update_previous(request):
        return web.json_response({"current": __version__, "previous": _prev_version()})

    @routes.post("/api/update/rollback")
    async def update_rollback(request):
        ver = _prev_version()
        if not ver:
            return bad("Non c'è una versione precedente da ripristinare.")
        if os.path.basename(ROOT) != "spectra":
            return bad("Installazione in una cartella non standard: torna indietro da SSH.")
        try:
            await asyncio.get_running_loop().run_in_executor(None, _rollback)
        except OSError as e:
            return bad(f"Ripristino non riuscito: {e}. Da SSH: cp -a ~/spectra.prev/. ~/spectra/")
        restart_soon(f"Tornato alla versione {ver}: riavvio in corso…", delay=1.5)
        return web.json_response({"ok": True, "version": ver, "previous": __version__})

    # --- aggiornamento da GitHub ------------------------------------------------
    REPO = os.environ.get("SPECTRA_REPO", "https://github.com/iw0fzp/Spectra.git")
    SYS_FILES = ("install.sh", "requirements.txt", "system/spectra-net", "system/spectra-wifi-auto")
    gh_lock = threading.Lock()

    def _git(*args, timeout=60, check=True):
        env = {**os.environ, "GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C"}
        r = subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True, timeout=timeout, env=env)
        if check and r.returncode != 0:
            raise RuntimeError((r.stderr or r.stdout or "git: errore").strip().splitlines()[-1][:300])
        return r.stdout

    def _gh_fetch():
        """Collega la cartella al repository (la prima volta) e scarica l'ultima versione, senza applicarla."""
        import shutil
        if not shutil.which("git"):
            raise RuntimeError("git non è installato: da SSH  sudo apt install -y git")
        if not os.path.isdir(os.path.join(ROOT, ".git")):
            _git("init", "-q", "-b", "main")
        remotes = _git("remote").split()
        if "origin" not in remotes:
            _git("remote", "add", "origin", REPO)
        elif _git("remote", "get-url", "origin").strip() != REPO:
            _git("remote", "set-url", "origin", REPO)
        _git("fetch", "-q", "origin", "main", timeout=120)
        ref = "origin/main"
        remote_commit = _git("rev-parse", ref).strip()
        m = re.search(r'__version__ = "([^"]+)"', _git("show", f"{ref}:rtlrx/__init__.py"))
        remote_ver = m.group(1) if m else "?"
        head = _git("rev-parse", "-q", "--verify", "HEAD", check=False).strip()
        commits = []
        if head and head != remote_commit:
            out = _git("log", "--format=%h\t%cs\t%s", f"HEAD..{ref}", "-n", "30", check=False)
            commits = [dict(zip(("id", "date", "msg"), ln.split("\t", 2))) for ln in out.splitlines() if ln]
        elif not head:
            out = _git("log", "--format=%h\t%cs\t%s", ref, "-n", "5")
            commits = [dict(zip(("id", "date", "msg"), ln.split("\t", 2))) for ln in out.splitlines() if ln]
        # file di sistema: si confrontano quelli su disco con quelli su GitHub (vale anche al primo collegamento)
        sys_changed = []
        for rel in SYS_FILES:
            try:
                with open(os.path.join(ROOT, rel), "rb") as f:
                    here = f.read()
            except OSError:
                here = None
            r = subprocess.run(["git", "-C", ROOT, "show", f"{ref}:{rel}"], capture_output=True, timeout=30)
            there = r.stdout if r.returncode == 0 else None
            if here != there:
                sys_changed.append(rel)
        differs = bool(_git("diff", "--name-only", ref, "--", ".", check=False).strip()) if head else True
        return {"repo": REPO.removesuffix(".git"), "current": __version__, "remote": remote_ver,
                "commit": remote_commit[:7], "linked": bool(head), "commits": commits,
                "up_to_date": bool(head) and head == remote_commit and not differs,
                "system_changed": sys_changed}

    def _gh_apply():
        import shutil
        with gh_lock:
            info = _gh_fetch()
            prev = _prev_dir()
            shutil.rmtree(prev, ignore_errors=True)
            shutil.copytree(ROOT, prev, ignore=shutil.ignore_patterns("data", "venv", ".git", "__pycache__", "*.pyc"))
            _git("reset", "-q", "--hard", "origin/main")
            pip = os.path.join(ROOT, "venv", "bin", "pip")
            if "requirements.txt" in info["system_changed"] and os.path.exists(pip):
                subprocess.run([pip, "install", "-q", "-r", os.path.join(ROOT, "requirements.txt")],
                               capture_output=True, timeout=600)
            return info

    @routes.get("/api/update/github")
    async def update_github_check(request):
        if os.path.basename(ROOT) != "spectra":
            return bad("Installazione in una cartella non standard: aggiorna da SSH.")
        try:
            info = await asyncio.get_running_loop().run_in_executor(None, _gh_fetch)
        except (OSError, subprocess.SubprocessError, RuntimeError) as e:
            return bad(f"GitHub non raggiungibile: {e}")
        return web.json_response(info)

    @routes.post("/api/update/github")
    async def update_github(request):
        if os.path.basename(ROOT) != "spectra":
            return bad("Installazione in una cartella non standard: aggiorna da SSH.")
        try:
            info = await asyncio.get_running_loop().run_in_executor(None, _gh_apply)
        except (OSError, subprocess.SubprocessError, RuntimeError) as e:
            return bad(f"Aggiornamento da GitHub non riuscito: {e}")
        restart_soon(f"Spectra aggiornato da GitHub alla versione {info['remote']}: riavvio in corso…", delay=1.5)
        return web.json_response({"ok": True, "version": info["remote"], "previous": __version__,
                                  "system_changed": info["system_changed"]})

    @routes.post("/api/system/restart")
    async def system_restart(request):
        restart_soon("Riavvio di Spectra in corso…", delay=1.0)
        return web.json_response({"ok": True})

    # --- satelliti radioamatoriali ---------------------------------------------------
    async def sats_loop():
        loop = asyncio.get_running_loop()
        last_upd = 0.0
        while True:
            try:
                if sats.lib and time.time() - last_upd > 3600:
                    last_upd = time.time()
                    loop.run_in_executor(None, sats.update)       # al massimo una volta al giorno davvero
                await loop.run_in_executor(None, sats.tick)
            except Exception:  # noqa: BLE001
                log.exception("satelliti: errore nel ciclo")
            await asyncio.sleep(1.0)

    @routes.get("/api/sats")
    async def sats_get(request):
        snap = await asyncio.get_running_loop().run_in_executor(None, sats.snapshot)
        return web.json_response(snap)

    @routes.post("/api/sats/update")
    async def sats_update(request):
        if not sats.lib:
            return bad("manca la libreria sgp4: completa l'aggiornamento (serve Internet sul Raspberry)")
        await asyncio.get_running_loop().run_in_executor(None, lambda: sats.update(force=True))
        if sats.error:
            return bad(sats.error)
        return web.json_response({"ok": True, "n": len(sats.sats)})

    @routes.post("/api/sats/settings")
    async def sats_settings(request):
        b = await request.json()
        cur = sats.settings()
        new = {}
        try:
            if "favs" in b:
                new["favs"] = sorted({int(x) for x in b["favs"]})[:30]
            if "auto" in b:
                new["auto"] = bool(b["auto"])
            if "min_el" in b:
                new["min_el"] = max(0.0, min(80.0, float(b["min_el"])))
            if "freq" in b and isinstance(b["freq"], dict):
                fr = dict(cur["freq"])
                for k, v in b["freq"].items():
                    fr[str(int(k))] = int(v)
                new["freq"] = fr
        except (TypeError, ValueError):
            return bad("valore non valido")
        cfg.update("sats", new)
        sats._pass_cache = (0.0, None)
        return web.json_response(sats.settings())

    @routes.get("/api/sats/path/{norad}")
    async def sats_path(request):
        q = request.query
        try:
            pts = sats.path(int(request.match_info["norad"]), float(q["aos"]), float(q["los"]))
        except (KeyError, ValueError):
            return bad("parametri non validi")
        return web.json_response({"path": pts})

    @routes.post("/api/sats/listen")
    async def sats_listen(request):
        b = await request.json()
        if not sats.home():
            return bad("imposta prima la posizione della stazione (Altro → Radiosonde → Impostazioni)")
        try:
            sats.start_listen(int(b["norad"]), b.get("f"))
        except (KeyError, TypeError, ValueError) as e:
            return bad(str(e) or "satellite non valido")
        return web.json_response({"ok": True})

    @routes.post("/api/sats/stop")
    async def sats_stop(request):
        sats.stop_listen(resume=False)
        return web.json_response({"ok": True})

    # --- salute: alimentazione e temperatura ---------------------------------------
    def _health_msg():
        h = health.snapshot()
        h.pop("events")
        return {"t": "health", **h}

    async def health_loop():
        loop = asyncio.get_running_loop()
        while True:
            try:
                if await loop.run_in_executor(None, health.check):
                    hub.emit(_health_msg())
            except Exception:  # noqa: BLE001
                log.exception("controllo di alimentazione e temperatura non riuscito")
            await asyncio.sleep(5)

    @routes.get("/api/health")
    async def health_get(request):
        return web.json_response(health.snapshot())

    @routes.post("/api/health/clear")
    async def health_clear(request):
        health.clear_events()
        return web.json_response({"ok": True})

    # --- Raspberry: aggiornamento del sistema, riavvio, spegnimento ------------
    HELPER = "/usr/local/sbin/spectra-net"

    async def _helper(*args, timeout=20):
        return await asyncio.get_running_loop().run_in_executor(
            None, lambda: _run(["sudo", "-n", HELPER, *args], timeout))

    @routes.get("/api/system/info")
    async def system_info(request):
        code, out, _ = await _helper("version", timeout=8)
        ready = code == 0 and out.strip().isdigit() and int(out.strip()) >= 2
        res = {"ready": ready, "upgrade_running": False, "reboot_required": False, "log": ""}
        if ready:
            code, out, _ = await _helper("upgrade-status", timeout=10)
            lines = out.splitlines()
            res["upgrade_running"] = bool(lines) and lines[0] == "running"
            res["reboot_required"] = len(lines) > 1 and lines[1] == "reboot-required"
            res["log"] = "\n".join(lines[2:])
        try:
            with open("/sys/class/thermal/thermal_zone0/temp") as f:
                res["temp_c"] = round(int(f.read().strip()) / 1000, 1)
        except (OSError, ValueError):
            pass
        try:
            with open("/proc/uptime") as f:
                res["uptime_s"] = int(float(f.read().split()[0]))
        except (OSError, ValueError):
            pass
        return web.json_response(res)

    async def _helper_action(action):
        code, out, err = await _helper(action)
        if code != 0:
            return bad(err or out or "operazione non riuscita: serve l'installazione completa da SSH")
        return web.json_response({"ok": True, "msg": out})

    @routes.post("/api/system/upgrade")
    async def system_upgrade(request):
        return await _helper_action("upgrade")

    @routes.post("/api/system/reboot")
    async def system_reboot(request):
        return await _helper_action("reboot")

    @routes.post("/api/system/poweroff")
    async def system_poweroff(request):
        return await _helper_action("poweroff")

    # --- rete: hotspot e ora dal telefono ---------------------------------------
    @routes.post("/api/time")
    async def set_time(request):
        """Il browser comunica l'ora del telefono: serve quando il Raspberry è in hotspot senza
        Internet e, non avendo un orologio a batteria, dopo un riavvio avrebbe l'ora sbagliata."""
        body = await request.json()
        try:
            client = float(body["epoch"])
        except (KeyError, TypeError, ValueError):
            return bad("ora non valida")
        diff = client - time.time()
        if abs(diff) < 30:
            return web.json_response({"adjusted": False, "diff": round(diff)})
        loop = asyncio.get_running_loop()
        code, out, _ = await loop.run_in_executor(None, _run, ["timedatectl", "show", "-p", "NTPSynchronized", "--value"])
        if out == "yes":
            return web.json_response({"adjusted": False, "diff": round(diff), "reason": "ora già sincronizzata"})
        code, out, err = await loop.run_in_executor(
            None, _run, ["sudo", "-n", "/usr/local/sbin/spectra-net", "time", str(int(client))])
        return web.json_response({"adjusted": code == 0, "diff": round(diff), "msg": out or err})

    @routes.get("/api/net")
    async def net_status(request):
        loop = asyncio.get_running_loop()
        code, out, _ = await loop.run_in_executor(
            None, _run, ["nmcli", "-t", "-f", "NAME,TYPE,DEVICE", "connection", "show", "--active"])
        res = {"available": code == 0, "active": [], "hotspot": False, "hotspot_ip": HOTSPOT_IP}
        if code == 0:
            for line in out.splitlines():
                parts = line.split(":")
                if len(parts) >= 3 and parts[2] and parts[1] != "loopback":
                    res["active"].append({"name": parts[0], "type": parts[1], "device": parts[2]})
                    if parts[0] == "spectra-hotspot":
                        res["hotspot"] = True
            c2, ssid, _ = await loop.run_in_executor(
                None, _run, ["nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "spectra-hotspot"])
            res["hotspot_configured"] = c2 == 0
            res["hotspot_ssid"] = ssid if c2 == 0 else None
        c3, ips, _ = await loop.run_in_executor(None, _run, ["hostname", "-I"])
        res["ips"] = ips.split() if c3 == 0 else []
        c4, sync, _ = await loop.run_in_executor(None, _run, ["timedatectl", "show", "-p", "NTPSynchronized", "--value"])
        res["time_synced"] = sync == "yes"
        res["time"] = time.time()
        return web.json_response(res)

    @routes.post("/api/net/hotspot")
    async def net_hotspot(request):
        body = await request.json()
        loop = asyncio.get_running_loop()
        msgs = []
        for key, action in (("name", "hotspot-name"), ("password", "hotspot-password")):
            v = str(body.get(key) or "").strip()
            if not v:
                continue
            code, out, err = await loop.run_in_executor(
                None, _run, ["sudo", "-n", "/usr/local/sbin/spectra-net", action, v])
            if code != 0:
                return bad(err or out or "operazione non riuscita")
            msgs.append(out)
        return web.json_response({"ok": True, "msg": "; ".join(msgs)})

    # --- flusso MP3 per altre app ------------------------------------------
    MODE_TXT = {"DMRDM": "DMR DCDM", "DSTAR": "D-STAR", "DPMR": "dPMR"}

    def stream_title():
        s = engine.status or {}
        st = s.get("state")
        if st in ("listen", "hold") and s.get("freq"):
            parts = [f"{s['freq'] / 1e6:.4f} MHz"]
            mode = s.get("detected") or s.get("mode")
            if mode:
                parts.append(MODE_TXT.get(mode, mode))
            calls = s.get("calls") or []
            if calls:
                c = calls[0]
                if c.get("tg"):
                    parts.append(f"TG {c['tg']}" + (f" {c['tg_name']}" if c.get("tg_name") else ""))
                if c.get("who"):
                    parts.append(c["who"])
                elif c.get("src"):
                    parts.append(f"ID {c['src']}")
            elif s.get("bank"):
                parts.append(s["bank"])
            return " · ".join(parts)
        return {"scan": "Scansione in corso", "acars": "ACARS", "dab": "DAB attivo (usa /dab/stream)",
                "idle": "Ricevitore fermo"}.get(st, "Spectra")

    def icy_block(title):
        meta = f"StreamTitle='{title.replace(chr(39), ' ')}';".encode("utf-8")[:4000]
        n = (len(meta) + 15) // 16
        return bytes([n]) + meta.ljust(n * 16, b"\0")

    @routes.get("/stream.mp3")
    async def stream_mp3(request):
        sc = cfg.section("stream")
        if not sc.get("enabled", True):
            return bad("flusso MP3 disattivato nelle impostazioni", 403)
        q = streamer.add_client()
        if q is None:
            return bad("nessun encoder MP3 disponibile (installa lame o ffmpeg)", 503)
        icy = request.headers.get("Icy-MetaData") == "1"
        metaint = 8192
        headers = {"Content-Type": "audio/mpeg", "Cache-Control": "no-cache, no-store",
                   "icy-name": sc.get("name", "Spectra"), "icy-br": str(sc.get("bitrate", 32)),
                   "icy-description": "Ricevitore RTL-SDR Spectra"}
        if icy:
            headers["icy-metaint"] = str(metaint)
        resp = web.StreamResponse(headers=headers)
        try:
            await resp.prepare(request)
            left = metaint
            last_title = None
            while True:
                chunk = await q.get()
                if not icy:
                    await resp.write(chunk)
                    continue
                while chunk:
                    part, chunk = chunk[:left], chunk[left:]
                    await resp.write(part)
                    left -= len(part)
                    if left == 0:
                        t = stream_title()
                        await resp.write(icy_block(t) if t != last_title else b"\0")
                        last_title = t
                        left = metaint
        except (ConnectionResetError, asyncio.CancelledError):
            pass
        finally:
            streamer.remove_client(q)
        return resp

    @routes.get("/stream.m3u")
    async def stream_m3u(request):
        url = f"http://{request.url.host}:8080/stream.mp3" + (f"?k={auth.stream_key}" if auth.enabled else "")
        body = f"#EXTM3U\n#EXTINF:-1,{cfg.section('stream').get('name', 'Spectra')}\n{url}\n"
        return web.Response(text=body, content_type="audio/x-mpegurl",
                            headers={"Content-Disposition": 'attachment; filename="spectra.m3u"'})

    @routes.get("/api/stream")
    async def stream_status(request):
        st = streamer.status()
        st.update(enabled=cfg.section("stream").get("enabled", True), title=stream_title(),
                  bitrate=cfg.section("stream").get("bitrate", 32), available=streamer.available())
        return web.json_response(st)

    # --- DAB / DAB+ ---------------------------------------------------------------
    SID_RX = re.compile(r"^(0x)?[0-9a-fA-F]{1,8}$")

    async def _welle(path, timeout=3.0):
        url = f"http://127.0.0.1:{engine.dab.port}{path}"
        async with ClientSession(timeout=ClientTimeout(total=timeout)) as s:
            async with s.get(url) as r:
                if r.status != 200:
                    return None, None
                return await r.read(), r.headers.get("Content-Type")

    @routes.get("/api/dab")
    async def dab_state(request):
        res = {"ensembles": cfg.section("dab")["ensembles"], "last": cfg.section("dab").get("last"),
               "status": engine.dab.snapshot(), "available": engine.dab.available(),
               "channels": DAB_CHANNELS, "mux": None}
        if engine.dab.running():
            try:
                body, _ = await _welle("/mux.json", 2.0)
                if body:
                    res["mux"] = dab_summarize(json.loads(body.decode("utf-8", "replace")))
            except Exception:  # noqa: BLE001
                pass
        return web.json_response(res)

    @routes.post("/api/dab/start")
    async def dab_start(request):
        body = await request.json()
        ch = str(body.get("channel", "")).upper()
        if ch not in DAB_CHANNELS:
            return bad("canale DAB non valido")
        sid = str(body.get("sid", "")) or None
        if sid and not SID_RX.match(sid):
            return bad("servizio non valido")
        cfg.update("dab", {"last": {"channel": ch, "sid": sid}})
        if not (engine.state == "dab" and engine.dab.channel == ch and engine.dab.running()):
            engine.command("dab_start", ch)
        return web.json_response({"ok": True})

    @routes.post("/api/dab/stop")
    async def dab_stop(request):
        engine.command("dab_stop")
        return web.json_response({"ok": True})

    @routes.post("/api/dab/scan")
    async def dab_scan(request):
        engine.command("dab_scan")
        return web.json_response({"ok": True})

    @routes.post("/api/dab/scan/cancel")
    async def dab_scan_cancel(request):
        engine.command("dab_cancel")
        return web.json_response({"ok": True})

    @routes.get("/dab/slide/{sid}")
    async def dab_slide(request):
        sid = request.match_info["sid"]
        if not SID_RX.match(sid) or not engine.dab.running():
            return bad("non disponibile", 404)
        try:
            body, ctype = await _welle(f"/slide/{sid}", 4.0)
        except Exception:  # noqa: BLE001
            body = None
        if not body:
            return bad("nessuna immagine", 404)
        return web.Response(body=body, content_type=(ctype or "image/jpeg").split(";")[0],
                            headers={"Cache-Control": "no-cache"})

    @routes.get("/dab/stream/{sid}")
    async def dab_stream(request):
        """Inoltra al browser l'audio (MP3) decodificato da welle-cli."""
        sid = request.match_info["sid"]
        if not SID_RX.match(sid) or not engine.dab.running():
            return bad("non disponibile", 404)
        url = f"http://127.0.0.1:{engine.dab.port}/mp3/{sid}"
        resp = web.StreamResponse(headers={"Content-Type": "audio/mpeg", "Cache-Control": "no-cache"})
        try:
            async with ClientSession(timeout=ClientTimeout(total=None, sock_connect=5, sock_read=30)) as s:
                async with s.get(url) as r:
                    if r.status != 200:
                        return bad("flusso audio non disponibile", 502)
                    await resp.prepare(request)
                    async for chunk in r.content.iter_chunked(8192):
                        await resp.write(chunk)
        except (ConnectionResetError, asyncio.CancelledError):
            pass
        except Exception as e:  # noqa: BLE001
            if not resp.prepared:
                return bad(f"flusso audio non disponibile: {e}", 502)
        return resp

    # --- registrazioni IQ --------------------------------------------------
    IQ_RX = re.compile(r"^iq_\d{8}_\d{6}_[\d.]+MHz_\d+k$")

    def _iq_items():
        d = engine.iq_dir
        out = []
        if not os.path.isdir(d):
            return out
        for fn in os.listdir(d):
            if not fn.endswith(".sigmf-meta") or not IQ_RX.match(fn[:-11]):
                continue
            name = fn[:-11]
            try:
                with open(os.path.join(d, fn), encoding="utf-8") as fh:
                    meta = json.load(fh)
                g = meta["global"]
                size = os.path.getsize(os.path.join(d, name + ".sigmf-data"))
                out.append({"name": name, "freq": g.get("spectra:signal_frequency"),
                            "rate": g["core:sample_rate"], "size": size,
                            "seconds": round(size / 2 / g["core:sample_rate"], 1),
                            "label": (meta.get("annotations") or [{}])[0].get("core:label"),
                            "time": os.path.getmtime(os.path.join(d, fn))})
            except (OSError, ValueError, KeyError):
                continue
        return sorted(out, key=lambda x: x["time"], reverse=True)

    @routes.get("/api/iq")
    async def iq_list(request):
        return web.json_response({"items": _iq_items(), "free_mb": round(storage.free_mb())})

    @routes.post("/api/iq/record")
    async def iq_record(request):
        body = await request.json()
        try:
            freq = int(round(float(body["freq_mhz"]) * 1e6))
            rate = int(body.get("rate", 240000))
            seconds = float(body.get("seconds", 60))
        except (KeyError, TypeError, ValueError):
            return bad("parametri non validi")
        if not 24e6 <= freq <= 1766e6:
            return bad("frequenza fuori copertura (24-1766 MHz)")
        if rate not in (240000, 1024000, 2048000) or not 2 <= seconds <= 600:
            return bad("larghezza (240k, 1024k, 2048k) o durata (2-600 s) non valida")
        label = str(body.get("label", "")).strip()[:40]
        engine.command("iq_record", {"freq": freq, "rate": rate, "seconds": seconds, "label": label})
        return web.json_response({"ok": True})

    @routes.post("/api/iq/cancel")
    async def iq_cancel(request):
        engine.command("iq_cancel")
        return web.json_response({"ok": True})

    @routes.get("/api/iq/{name}/{part}")
    async def iq_get(request):
        name, part = request.match_info["name"], request.match_info["part"]
        if not IQ_RX.match(name) or part not in ("data", "meta"):
            return bad("file inesistente", 404)
        p = os.path.join(engine.iq_dir, f"{name}.sigmf-{part}")
        if not os.path.exists(p):
            return bad("file inesistente", 404)
        return web.FileResponse(p, headers={"Content-Disposition": f'attachment; filename="{os.path.basename(p)}"'})

    @routes.delete("/api/iq/{name}")
    async def iq_delete(request):
        name = request.match_info["name"]
        if not IQ_RX.match(name):
            return bad("file inesistente", 404)
        for part in ("data", "meta"):
            try:
                os.remove(os.path.join(engine.iq_dir, f"{name}.sigmf-{part}"))
            except OSError:
                pass
        return web.json_response({"ok": True})

    # --- calibrazione PPM ----------------------------------------------------
    @routes.post("/api/calibrate")
    async def calibrate(request):
        body = await request.json()
        try:
            freq = int(round(float(body["freq_mhz"]) * 1e6))
            bw = float(body.get("bw_khz", 12.5)) * 1000
            timeout = min(max(float(body.get("seconds", 60)), 10), 300)
        except (KeyError, TypeError, ValueError):
            return bad("parametri non validi")
        if not 24e6 <= freq <= 1766e6:
            return bad("frequenza fuori copertura (24-1766 MHz)")
        engine.command("calibrate", {"freq": freq, "bw": bw, "timeout": timeout})
        return web.json_response({"ok": True})

    @routes.post("/api/dupcheck")
    async def dupcheck(request):
        body = await request.json()
        try:
            f1 = int(round(float(str(body["f1_mhz"]).replace(",", ".")) * 1e6))
            f2 = int(round(float(str(body["f2_mhz"]).replace(",", ".")) * 1e6))
            bw = float(body.get("bw_khz", 12.5)) * 1000
        except (KeyError, TypeError, ValueError):
            return bad("frequenze non valide")
        if not (24e6 <= f1 <= 1766e6 and 24e6 <= f2 <= 1766e6) or abs(f1 - f2) < 25_000:
            return bad("frequenze fuori copertura o troppo vicine (servono almeno 25 kHz)")
        engine.command("dupcheck", {"f1": f1, "f2": f2, "bw": bw})
        return web.json_response({"ok": True})

    @routes.post("/api/gainfind")
    async def gainfind(request):
        engine.command("gainfind", {})
        return web.json_response({"ok": True})

    @routes.post("/api/gainfind/cancel")
    async def gainfind_cancel(request):
        engine.command("gainfind_cancel")
        return web.json_response({"ok": True})

    @routes.post("/api/dupcheck/cancel")
    async def dupcheck_cancel(request):
        engine.command("dupcheck_cancel")
        return web.json_response({"ok": True})

    @routes.post("/api/calibrate/cancel")
    async def calibrate_cancel(request):
        engine.command("calib_cancel")
        return web.json_response({"ok": True})

    @routes.post("/api/calibrate/apply")
    async def calibrate_apply(request):
        body = await request.json()
        try:
            ppm = int(body["ppm"])
        except (KeyError, TypeError, ValueError):
            return bad("valore non valido")
        if abs(ppm) > 200:
            return bad("correzione fuori intervallo")
        res = cfg.update("device", {"ppm": ppm})
        engine.command("reload")
        return web.json_response(res)

    # --- memorie dell'Ascolto ------------------------------------------------
    @routes.post("/api/level/calibrate")
    async def level_calibrate(request):
        """Taratura dell'S-meter: con un segnale di livello noto in ascolto, ricava la costante
        che porta i dBFS misurati ai dBm veri (vale per qualunque guadagno fisso)."""
        body = await request.json()
        if body.get("reset"):
            res = cfg.update("device", {"level_cal_db": -50.0, "level_calibrated": False})
            engine.command("reload")
            return web.json_response(res)
        try:
            known = float(body["dbm"])
        except (KeyError, TypeError, ValueError):
            return bad("livello in dBm non valido")
        if not -150 <= known <= 10:
            return bad("livello fuori intervallo (-150 ... +10 dBm)")
        g = engine._cur_gain        # guadagno in uso (anche con il guadagno automatico di Spectra)
        if g is None:
            return bad("guadagno della chiavetta non ancora noto: metti in ascolto il segnale e riprova")
        ch = engine.chain
        if ch is None or ch.lvl is None or engine.state != "listen":
            return bad("metti prima in ascolto il segnale di riferimento (sezione Ascolto)")
        k = round(known - (ch.lvl - float(g)), 1)
        res = cfg.update("device", {"level_cal_db": k, "level_calibrated": True})
        engine.command("reload")
        return web.json_response(res)

    @routes.get("/api/memories")
    async def get_memories(request):
        return web.json_response(cfg.section("memories"))

    @routes.post("/api/memories")
    async def add_memory(request):
        try:
            m = cfg.add_memory(await request.json())
        except (ValueError, TypeError, KeyError) as e:
            return bad(str(e) or "dati non validi")
        _replan_if_skip()
        return web.json_response(m)

    @routes.put("/api/memories/{mid}")
    async def put_memory(request):
        try:
            m = cfg.update_memory(request.match_info["mid"], await request.json())
        except KeyError:
            return bad("memoria inesistente", 404)
        except (ValueError, TypeError) as e:
            return bad(str(e))
        _replan_if_skip()
        return web.json_response(m)

    @routes.delete("/api/memories/{mid}")
    async def del_memory(request):
        cfg.delete_memory(request.match_info["mid"])
        _replan_if_skip()
        return web.json_response({"ok": True})

    def _replan_if_skip():
        if cfg.section("scan").get("skip_memories"):
            engine.command("replan")

    @routes.post("/api/memscan/start")
    async def memscan_start(request):
        if not any(m.get("scan", True) for m in cfg.section("memories")):
            return bad("nessuna memoria da scansionare: sono tutte escluse o non ce ne sono")
        engine.command("memscan")
        return web.json_response({"ok": True})

    @routes.post("/api/memories/{mid}/recall")
    async def recall_memory(request):
        """Richiama una memoria: applica squelch e slot DMR salvati e si mette in ascolto."""
        try:
            m = cfg.get_memory(request.match_info["mid"])
        except KeyError:
            return bad("memoria inesistente", 404)
        lst = cfg.update("listen", {"squelch_db": m["squelch_db"], "auto_squelch": m["auto_squelch"]})
        dec = cfg.update("decoder", {"dmr_slot": m["dmr_slot"]})
        engine.command("listen", {"freq": int(round(m["freq_mhz"] * 1e6)), "mode": m["mode"],
                                  "bw": m["bw_khz"] * 1000})
        return web.json_response({"memory": m, "listen": lst, "decoder": dec})

    # --- banchi ------------------------------------------------------------
    @routes.post("/api/banks")
    async def add_bank(request):
        try:
            b = cfg.add_bank(await request.json())
        except (ValueError, TypeError) as e:
            return bad(str(e))
        engine.command("reload")
        return web.json_response(b)

    @routes.put("/api/banks/{bid}")
    async def put_bank(request):
        try:
            b = cfg.update_bank(request.match_info["bid"], await request.json())
        except KeyError:
            return bad("banco inesistente", 404)
        except (ValueError, TypeError) as e:
            return bad(str(e))
        engine.command("reload")
        return web.json_response(b)

    @routes.delete("/api/banks/{bid}")
    async def del_bank(request):
        cfg.delete_bank(request.match_info["bid"])
        engine.command("reload")
        return web.json_response({"ok": True})

    @routes.post("/api/lockout")
    async def lockout(request):
        body = await request.json()
        try:
            f = float(body["freq_mhz"]) * 1e6
        except (KeyError, TypeError, ValueError):
            return bad("frequenza non valida")
        lo = cfg.set_lockout(f, bool(body.get("add", True)))
        engine.command("reload")
        if body.get("add", True) and engine.state == "hold" and engine.hold \
                and engine.hold["ch"].freq == int(round(f)):
            engine.command("skip")
        return web.json_response({"lockout": lo})

    # --- comandi ricevitore ---------------------------------------------
    @routes.post("/api/listen")
    async def listen(request):
        body = await request.json()
        try:
            freq = int(round(float(body["freq_mhz"]) * 1e6))
            mode = body.get("mode", "FM")
            bw = float(body.get("bw_khz", 12.5)) * 1000
        except (KeyError, TypeError, ValueError):
            return bad("parametri non validi")
        if not 24e6 <= freq <= 1766e6:
            return bad("frequenza fuori copertura (24-1766 MHz)")
        if mode not in MODES:
            return bad("modo non valido")
        if not 3000 <= bw <= 50000:
            return bad("larghezza di banda non valida")
        engine.command("listen", {"freq": freq, "mode": mode, "bw": bw})
        return web.json_response({"ok": True})

    # --- spurie escluse da sole ---------------------------------------------
    @routes.get("/api/spurs")
    async def spurs_list(request):
        lr = engine.learn
        items = [{"freq": f, "level": v.get("level"), "width": v.get("width"), "since": v.get("since"),
                  "last": v.get("last")} for f, v in sorted(lr.spurs.items())]
        return web.json_response({"items": items, "on": bool(cfg.section("scan").get("auto_spurs", True))})

    @routes.post("/api/spurs/forget")
    async def spurs_forget(request):
        b = await request.json()
        engine.learn.forget(None if b.get("all") else int(b.get("freq", 0)))
        engine.learn_save(force=True)
        return web.json_response({"ok": True})

    @routes.post("/api/spurs/lock")
    async def spurs_lock(request):
        """Spuria esclusa da sola -> esclusione permanente (come «Escludi»)."""
        b = await request.json()
        f = int(b.get("freq", 0))
        if f:
            cfg.set_lockout(f, True)
        engine.learn.forget(f)
        engine.learn_save(force=True)
        engine.command("reload")
        return web.json_response({"ok": True})

    @routes.post("/api/tune")
    async def tune(request):
        """Sintonia fine dal cursore sotto lo spettro (solo in ascolto)."""
        b = await request.json()
        try:
            f = int(round(float(b["freq_mhz"]) * 1e6))
        except (KeyError, TypeError, ValueError):
            return bad("frequenza non valida")
        mi = engine.model_info
        if not mi["fmin"] <= f <= mi["fmax"]:
            return bad("frequenza fuori dalla copertura del ricevitore")
        engine.command("tune", f)
        return web.json_response({"ok": True})

    @routes.post("/api/scan/start")
    async def scan_start(request):
        engine.command("scan")
        return web.json_response({"ok": True})

    @routes.post("/api/scan/pause")
    async def scan_pause(request):
        engine.command("pause")
        return web.json_response({"ok": True})

    @routes.post("/api/scan/skip")
    async def scan_skip(request):
        engine.command("skip")
        return web.json_response({"ok": True})

    @routes.post("/api/scan/clearskip")
    async def scan_clearskip(request):
        engine.command("tempskip_clear")
        return web.json_response({"ok": True})

    @routes.post("/api/stop")
    async def stop(request):
        engine.command("stop")
        return web.json_response({"ok": True})

    # --- registro ------------------------------------------------------------
    def _filters(q):
        f = {}
        if q.get("bank"):
            f["bank"] = q["bank"]
        if q.get("freq_mhz"):
            f["freq"] = int(round(float(q["freq_mhz"]) * 1e6))
        if q.get("hours"):
            f["since"] = time.time() - float(q["hours"]) * 3600
        if q.get("min_snr"):
            f["min_snr"] = float(q["min_snr"])
        if q.get("q", "").strip():
            f["q"] = q["q"].strip()[:40]
        return f

    @routes.get("/api/sessions")
    async def sessions(request):
        q = request.query
        try:
            f = _filters(q)
            res = store.sessions(limit=min(int(q.get("limit", 200)), 2000),
                                 offset=int(q.get("offset", 0)), **f)
        except ValueError:
            return bad("filtro non valido")
        return web.json_response(res)

    @routes.get("/api/sessions/grouped")
    async def sessions_grouped(request):
        q = request.query
        try:
            res = store.grouped(limit=min(int(q.get("limit", 300)), 1000), **_filters(q))
        except ValueError:
            return bad("filtro non valido")
        return web.json_response(res)

    @routes.get("/api/activity")
    async def activity(request):
        q = request.query
        since = time.time() - float(q["hours"]) * 3600 if q.get("hours") else None
        return web.json_response(store.activity(since))

    @routes.get("/api/sessions.csv")
    async def sessions_csv(request):
        try:
            f = _filters(request.query)
        except ValueError:
            return bad("filtro non valido")
        name = time.strftime("registro_%Y%m%d_%H%M.csv")
        return web.Response(text="﻿" + store.csv(**f), content_type="text/csv",
                            headers={"Content-Disposition": f'attachment; filename="{name}"'})

    @routes.delete("/api/sessions")
    async def clear_sessions(request):
        store.clear()
        recorder.clear_all()
        return web.json_response({"ok": True})

    # --- chiamate e registrazioni ------------------------------------------
    @routes.post("/api/sessions/prune")
    async def sessions_prune(request):
        if int(cfg.section("registro").get("keep_days", 90) or 0) <= 0:
            return bad("conservazione impostata su «per sempre»: niente da cancellare")
        res = await asyncio.get_running_loop().run_in_executor(None, prune_now)
        return web.json_response(res)

    @routes.get("/api/calls")
    async def calls(request):
        q = request.query
        try:
            f = _filters(q)
            f.pop("min_snr", None)
            if q.get("q"):
                f["q"] = q["q"].strip()[:30]
            res = store.calls(limit=min(int(q.get("limit", 300)), 2000), offset=int(q.get("offset", 0)), **f)
        except ValueError:
            return bad("filtro non valido")
        res["recording"] = recorder.usage()
        return web.json_response(res)

    @routes.get("/api/calls.csv")
    async def calls_csv(request):
        try:
            f = _filters(request.query)
            f.pop("min_snr", None)
        except ValueError:
            return bad("filtro non valido")
        name = time.strftime("chiamate_%Y%m%d_%H%M.csv")
        return web.Response(text="\ufeff" + store.calls_csv(**f), content_type="text/csv",
                            headers={"Content-Disposition": f'attachment; filename="{name}"'})

    @routes.delete("/api/recordings")
    async def clear_recordings(request):
        recorder.clear_all()
        return web.json_response(recorder.usage())

    @routes.get("/api/learned")
    async def learned(request):
        return web.json_response(store.learned_list())

    @routes.delete("/api/learned/{freq}")
    async def forget_learned(request):
        store.forget_mode(int(request.match_info["freq"]))
        engine.command("reload")
        return web.json_response({"ok": True})

    # --- alias talkgroup/ID ------------------------------------------------
    @routes.get("/api/aliases")
    async def aliases(request):
        return web.json_response(cfg.section("aliases"))

    @routes.post("/api/aliases")
    async def set_alias(request):
        try:
            a = cfg.set_alias(await request.json())
        except (ValueError, TypeError, KeyError) as e:
            return bad(f"alias non valido: {e}")
        engine.command("reload")
        return web.json_response(a)

    @routes.delete("/api/aliases/{kind}/{number}")
    async def del_alias(request):
        cfg.delete_alias(request.match_info["kind"], request.match_info["number"])
        engine.command("reload")
        return web.json_response({"ok": True})

    @routes.get("/api/aliases.csv")
    async def aliases_csv(request):
        # formato compatibile con il group.csv di dsd-fme / dsd-neo: id,mode,name (A consenti, B blocca)
        lines = ["id,mode,name,kind"]
        for a in cfg.section("aliases"):
            name = a["name"].replace(",", " ")
            lines.append(f"{a['number']},{'B' if a['ignore'] else 'A'},{name},{a['kind']}")
        return web.Response(text="\n".join(lines) + "\n", content_type="text/csv",
                            headers={"Content-Disposition": 'attachment; filename="spectra_alias.csv"'})

    @routes.post("/api/aliases/import")
    async def import_aliases(request):
        body = await request.json()
        text = str(body.get("text", ""))
        default_kind = "id" if body.get("kind") == "id" else "tg"
        items, bad_lines = [], 0
        for i, line in enumerate(text.splitlines()):
            parts = [p.strip() for p in line.replace(";", ",").split(",")]
            if not parts or not parts[0]:
                continue
            try:
                num = int(parts[0])
            except ValueError:
                if i > 0:
                    bad_lines += 1
                continue  # intestazione
            mode = parts[1].upper() if len(parts) > 1 else "A"
            name = parts[2] if len(parts) > 2 else ""
            kind = parts[3].lower() if len(parts) > 3 and parts[3].lower() in ("tg", "id") else default_kind
            items.append({"kind": kind, "number": num, "name": name, "ignore": mode.startswith("B")})
        try:
            total = cfg.import_aliases(items, replace=bool(body.get("replace")))
        except (ValueError, TypeError) as e:
            return bad(f"importazione non riuscita: {e}")
        engine.command("reload")
        return web.json_response({"imported": len(items), "skipped": bad_lines, "total": total})

    # --- ACARS -------------------------------------------------------------
    @routes.get("/api/adsb")
    async def adsb_get(request):
        snap = engine.adsb.snapshot()
        home = cfg.section("sonde")
        try:
            snap["home"] = [float(home["lat"]), float(home["lon"])] if (home.get("lat") or home.get("lon")) else None
        except (TypeError, ValueError, KeyError):
            snap["home"] = None
        return web.json_response(snap)

    @routes.post("/api/adsb/start")
    async def adsb_start(request):
        engine.command("adsb_start")
        return web.json_response({"ok": True})

    @routes.post("/api/adsb/stop")
    async def adsb_stop(request):
        engine.command("adsb_stop")
        return web.json_response({"ok": True})

    @routes.post("/api/acars/start")
    async def acars_start(request):
        engine.command("acars_start")
        return web.json_response({"ok": True})

    @routes.post("/api/acars/stop")
    async def acars_stop(request):
        engine.command("acars_stop")
        return web.json_response({"ok": True})

    def _acars_filters(q):
        f = {}
        if q.get("hours"):
            f["since"] = time.time() - float(q["hours"]) * 3600
        if q.get("q"):
            f["q"] = q["q"].strip()[:30]
        if q.get("label"):
            f["label"] = q["label"].strip()[:4]
        if q.get("tail"):
            f["tail"] = q["tail"].strip()[:12]
        return f

    @routes.get("/api/acars")
    async def acars_list(request):
        q = request.query
        try:
            f = _acars_filters(q)
            res = store.acars(limit=min(int(q.get("limit", 300)), 3000), offset=int(q.get("offset", 0)), **f)
        except ValueError:
            return bad("filtro non valido")
        res["aircraft"] = store.acars_aircraft(f.get("since"))
        res["status"] = engine.acars.snapshot()
        res["available"] = engine.acars.available()
        return web.json_response(res)

    @routes.get("/api/acars.csv")
    async def acars_csv(request):
        try:
            f = _acars_filters(request.query)
        except ValueError:
            return bad("filtro non valido")
        name = time.strftime("acars_%Y%m%d_%H%M.csv")
        return web.Response(text="\ufeff" + store.acars_csv(**f), content_type="text/csv",
                            headers={"Content-Disposition": f'attachment; filename="{name}"'})

    @routes.delete("/api/acars")
    async def acars_clear(request):
        store.clear_acars()
        return web.json_response({"ok": True})

    # --- database RadioID --------------------------------------------------
    @routes.get("/api/radioid")
    async def radioid_status(request):
        st = radioid.status()
        if request.query.get("id"):
            st["lookup"] = radioid.lookup(request.query["id"])
        return web.json_response(st)

    @routes.post("/api/radioid/update")
    async def radioid_update(request):
        return web.json_response({"started": radioid.update_async(cfg.section("radioid").get("url") or None)})

    async def on_cleanup(app):
        # arresto ordinato (systemctl stop/restart): scrive tutto su disco
        try:
            engine.learn_save(force=True)
            engine.acars.stop()
            engine.aprs.stop()
            store.db.commit()
            store.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        except Exception:  # noqa: BLE001
            pass

    # --- APRS (Dire Wolf) ---------------------------------------------------------
    @routes.get("/api/aprs")
    async def aprs_state(request):
        snap = engine.aprs.snapshot()
        home = cfg.section("sonde")
        snap["home"] = bool(home.get("lat") or home.get("lon"))
        return web.json_response(snap)

    @routes.post("/api/aprs/clear")
    async def aprs_clear(request):
        engine.aprs.clear()
        return web.json_response({"ok": True})

    # --- radiosonde meteo ------------------------------------------------------
    @routes.get("/api/sonde")
    async def sonde_state(request):
        snap = engine.sonde.snapshot()
        snap["config"] = cfg.section("sonde")
        return web.json_response(snap)

    @routes.post("/api/sonde/start")
    async def sonde_start(request):
        if not engine.sonde.available():
            return bad("radiosonde_auto_rx non è installato: completa da SSH con  bash ~/install-spectra.sh")
        engine.command("sonde_start")
        return web.json_response({"ok": True})

    @routes.post("/api/sonde/stop")
    async def sonde_stop(request):
        engine.command("sonde_stop")
        return web.json_response({"ok": True})

    @routes.post("/api/sonde/clear")
    async def sonde_clear(request):
        engine.sonde.clear()
        return web.json_response({"ok": True})

    @routes.get("/api/sonde/track/{sid}")
    async def sonde_track(request):
        return web.json_response(engine.sonde.track(request.match_info["sid"]))

    @routes.post("/api/sonde/config")
    async def sonde_config(request):
        b = await request.json()
        try:
            c = {"min_mhz": float(b.get("min_mhz", 400.05)), "max_mhz": float(b.get("max_mhz", 406.0)),
                 "lat": float(b.get("lat") or 0), "lon": float(b.get("lon") or 0), "alt": float(b.get("alt") or 0),
                 "callsign": "".join(ch for ch in str(b.get("callsign", "")).upper() if ch.isalnum() or ch in "-/")[:12],
                 "sondehub": bool(b.get("sondehub")), "share_position": bool(b.get("share_position"))}
        except (TypeError, ValueError):
            return bad("valore non valido")
        if not (400.0 <= c["min_mhz"] < c["max_mhz"] <= 406.5):
            return bad("banda: tra 400 e 406 MHz")
        if not (-90 <= c["lat"] <= 90 and -180 <= c["lon"] <= 180):
            return bad("posizione non valida")
        if c["sondehub"] and (not c["callsign"] or not (c["lat"] or c["lon"])):
            return bad("per SondeHub servono nominativo e posizione")
        return web.json_response(cfg.update("sonde", c))

    # --- connessione sicura (https) ------------------------------------------
    tls_state = {"port": None, "ca": None}

    @routes.get("/api/tls")
    async def tls_info(request):
        t = tls_state
        fp = await asyncio.get_running_loop().run_in_executor(None, tls.ca_fingerprint, t["ca"]) if t["ca"] else ""
        return web.json_response({"available": bool(t["port"]), "port": t["port"], "fingerprint": fp,
                                  "secure": request.secure})

    @routes.get("/spectra-ca.crt")
    async def tls_ca(request):
        t = tls_state
        if not t["ca"]:
            raise web.HTTPNotFound(text="https non attivo")
        with open(t["ca"], "rb") as f:
            data = f.read()
        return web.Response(body=data, content_type="application/x-x509-ca-cert",
                            headers={"Content-Disposition": 'attachment; filename="spectra-ca.crt"'})


    routes.static("/static", STATIC)
    routes.static("/audio", audio_dir)
    app = web.Application(client_max_size=128 * 1024 * 1024, middlewares=[captive_portal, no_stale_page, require_login])
    app.add_routes(routes)
    app.on_startup.append(on_startup)
    app.on_cleanup.append(on_cleanup)
    app["engine"] = engine
    app["tls"] = tls_state
    return app


def main():
    ap = argparse.ArgumentParser(description="Spectra: ricevitore/scanner RTL-SDR via web")
    ap.add_argument("--host", default="0.0.0.0")
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--data", default=os.path.join(ROOT, "data"), help="cartella dati")
    ap.add_argument("--sim", action="store_true", help="chiavetta simulata (prova senza hardware)")
    ap.add_argument("--usb", default=USB_MOUNT, help="punto di montaggio della chiavetta dati")
    ap.add_argument("--no-https", action="store_true", help="non attivare la connessione https")
    ap.add_argument("--port80", action="store_true", help="risponde anche sulla porta 80 (hotspot)")
    ap.add_argument("--usb-nocheck", action="store_true", help="usa --usb anche se non è un punto di montaggio (prove)")
    ap.add_argument("-v", "--verbose", action="store_true")
    a = ap.parse_args()
    logging.basicConfig(level=logging.DEBUG if a.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    app = make_app(a.data, sim=a.sim, usb_mount=a.usb, check_mount=not a.usb_nocheck)

    async def serve():
        runner = web.AppRunner(app, access_log=None)
        await runner.setup()
        await web.TCPSite(runner, a.host, a.port).start()
        if a.port80:
            try:
                await web.TCPSite(runner, a.host, 80).start()   # http://10.42.0.1 senza :8080
            except OSError as e:
                logging.getLogger("rtlrx").warning("porta 80 non disponibile: %s", e)
        logging.getLogger("rtlrx").info("Spectra in ascolto sulla porta %s%s", a.port, " e 80" if a.port80 else "")
        if not a.no_https:
            import ssl
            paths = await asyncio.get_running_loop().run_in_executor(None, tls.ensure, a.data)
            if paths:
                ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
                ctx.load_cert_chain(paths["cert"], paths["key"])
                # 443: https://spectra.local senza numero di porta (serve lo stesso permesso della porta 80)
                for port in ((443, 8443) if a.port80 else (8443,)):
                    try:
                        await web.TCPSite(runner, a.host, port, ssl_context=ctx).start()
                    except OSError as e:
                        logging.getLogger("rtlrx").warning("https: porta %s non disponibile: %s", port, e)
                        continue
                    app["tls"].update(port=port, ca=paths["ca"])
                    logging.getLogger("rtlrx").info("https attivo sulla porta %s", port)
                    break
        stop = asyncio.Event()
        loop = asyncio.get_running_loop()
        import signal
        for sig in (signal.SIGINT, signal.SIGTERM):   # arresto ordinato con systemctl stop/restart
            loop.add_signal_handler(sig, stop.set)
        try:
            await stop.wait()
        finally:
            await runner.cleanup()

    try:
        asyncio.run(serve())
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
