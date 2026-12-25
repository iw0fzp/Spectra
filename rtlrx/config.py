"""Configurazione persistente (JSON): dispositivo, scansione, ascolto, decoder, banchi."""
import copy
import json
import os
import threading
import uuid

MODES = ["FM", "AM", "CW", "APRS", "AUTO", "DMR", "DMRDM", "DSTAR", "YSF", "M17", "NXDN48", "NXDN96", "DPMR"]

DEFAULT = {
    "general": {
        "autoscan": False,       # all'avvio di Spectra (anche dopo riavvio) parte la scansione
    },
    "device": {
        "type": "rtl_generic",   # ricevitore: rtl_generic (RTL-SDR generica, V2), rtl_v3 (RTL-SDR Blog V3), airspy_mini
        "index": 0,
        "bias_tee": False,       # alimentazione di un preamplificatore d'antenna (V3 e Airspy)
        "sample_rate": 2048000,  # Airspy: campionamento in scansione (3 o 6 MS/s); con le RTL-SDR vale scan.sample_rate
        "gain": "auto",          # "auto" (guadagno gestito da Spectra, sintonia per sintonia) oppure dB fissi
        "agc_max_db": 40.2,      # guadagno automatico: valore massimo (più in alto crescono i disturbi)
        "ppm": 0,                # correzione frequenza del quarzo
        "offset_hz": 60000,      # sintonia spostata per evitare il picco DC
        "level_cal_db": -50.0,   # S-meter: dBm stimati = dBFS - guadagno + questo valore
        "level_calibrated": False,  # True dopo la taratura su un segnale di livello noto
    },
    "scan": {
        "imd_check": True,       # intermodulazione: prova del gradino di guadagno e guadagno limitato dove serve
        "learn_threshold": True,  # soglia imparata per canale (fondo e oscillazione di ogni canale)
        "auto_spurs": True,       # esclude da sola le portanti fisse non modulate (spurie)
        "sample_rate": 2048000,
        "threshold_db": 10.0,    # SNR minimo per considerare un segnale "rilevante"
        "hang_s": 3.0,           # attesa dopo la fine del segnale prima di riprendere
        "max_hold_s": 60.0,      # durata massima dell'ascolto su un canale
        "skip_s": 30.0,          # pausa di un canale dopo "Salta" o dopo max_hold
        "session_gap_s": 8.0,    # oltre questo silenzio si apre una nuova registrazione
        "skip_memories": False,
        "digital_only": False,   # banchi AUTO: solo segnali digitali confermati dal decoder
        "confirm_s": 8.0,        # tempo per trovare il sincronismo digitale (anche con segnali deboli)
        "ghost_skip_s": 180.0,   # un segnale senza sincronismo si salta per 3 minuti  # la scansione salta le frequenze già memorizzate
        "priority": True,        # controlla le memorie prioritarie durante la scansione
        "priority_s": 2.0,       # ogni quanti secondi
        "priority_in_hold": False,  # anche mentre ascolta un segnale (breve buco nell'audio)
    },
    "listen": {
        "squelch_db": 8.0,
        "auto_squelch": False,   # soglia regolata da sola sul rumore del canale
        "auto_margin_db": 5.0,   # quanto sopra il rumore si apre lo squelch automatico
        "audio_gain": 1.0,
        "afc": True,             # ricentra da sola la frequenza nei modi digitali (chiavette senza TCXO)
        "afc_max_khz": 7.5,      # correzione massima attorno al centro
        "afc_wide": True,        # modi digitali: cerca la portante anche lontano dal centro (chiavette fuori)
        "afc_wide_khz": 18.0,    # fin dove si cerca
        "tones": True,           # riconosce CTCSS, DCS, DTMF e selettive nelle chiamate FM
    },
    "decoder": {
        "engine": "dsd-fme",     # decoder DMR: "dsd-fme" oppure "digiham" (quello di OpenWebRX)
        "codecserver": "/tmp/codecserver.sock",
        "binary": "dsd-fme",
        "tcp_port": 7356,        # dsd-fme legge l'audio del discriminatore da qui (-i tcp)
        "udp_port": 23456,       # dsd-fme invia l'audio decodificato qui (-o udp)
        "audio_rate": 8000,
        "stereo_modes": ["DMR", "DMRDM"],
        "mode_args": {
            "AUTO": ["-ft"],      # DMR, YSF e P25 (consigliato dall'autore di dsd-fme)
            "AUTO2": ["-fa"],     # seconda prova in AUTO: D-STAR, NXDN e altri (rilevamento "legacy")
            "DMR": ["-fs"],
            "DMRDM": ["-fs"],     # DMR diretto/simplex e DCDM (due slot senza ripetitore)
            "DSTAR": ["-fd"],
            "NXDN48": ["-fi"],
            "NXDN96": ["-fn"],
            "YSF": ["-fy"],
            "M17": ["-fz"],
            "DPMR": ["-fm"],
        },
        "extra_args": [],
        "dmr_slot": "both",      # audio DMR: "both", "1" o "2"
        "dmr_audio": "auto",     # formato dell'audio DMR di dsd-fme: "auto", "stereo" o "mono"
        "dmr_inverted": False,   # aggiunge -xr (DMR con polarità invertita)
        "learn_modes": True,     # ricorda il modo digitale di ogni frequenza
    },
    "recording": {
        "enabled": False,        # un file WAV per ogni chiamata
        "fm": True,              # registra anche le trasmissioni FM analogiche
        "min_s": 1.0,            # scarta le chiamate più brevi
        "max_mb": 2000,          # oltre questo spazio cancella le registrazioni più vecchie
    },
    "acars": {
        "binary": "acarsdec",
        "freqs": [131.725, 131.525, 131.825],   # principale e secondarie europee (MHz)
        "downlink_only": False,  # solo messaggi trasmessi dagli aerei (opzione -A)
        "autostart": False,      # all'accensione parte l'ACARS invece della scansione
        "extra_args": [],
    },
    "sats": {
        "favs": [25544, 27607, 43678],   # ISS, SO-50, PO-101
        "auto": False,                   # ascolto automatico dei passaggi dei preferiti
        "min_el": 10.0,                  # elevazione massima minima per elencare un passaggio
        "freq": {},                      # norad -> frequenza scelta
    },
    "sonde": {
        "min_mhz": 400.05,       # tutta la banda delle radiosonde meteo
        "max_mhz": 406.0,
        "lat": 0.0, "lon": 0.0, "alt": 0.0,   # posizione della stazione, per la distanza delle sonde
        "callsign": "",
        "sondehub": False,       # invio dei dati alla rete SondeHub (facoltativo)
        "share_position": False,
    },
    # profili salvati degli altri ricevitori (quello in uso sta in "device")
    "device_profiles": {"rtl_generic": {}, "rtl_v3": {}, "airspy_mini": {}},
    "memscan": {
        "dwell_s": 30.0,         # sosta massima su una memoria con segnale (0 = finché dura)
        "resume_s": 3.0,         # silenzio dopo il segnale prima di passare alla memoria successiva
    },
    "registro": {
        "keep_days": 90,         # sessioni, chiamate e ACARS più vecchi vengono cancellati (0 = mai)
    },
    "backup": {
        "auto": True,            # backup completo automatico ogni giorno
        "hour": 3,               # ora del backup
        "keep": 14,              # numero di backup conservati
    },
    "dab": {
        "binary": "welle-cli",
        "port": 7979,            # server web interno di welle-cli
        "extra_args": [],
        "ensembles": [],         # multiplex trovati dall'ultima ricerca
        "last": None,            # ultimo servizio ascoltato {"channel": "12C", "sid": "0x..."}
    },
    "stream": {
        "enabled": True,         # flusso MP3 su /stream.mp3
        "bitrate": 32,           # kbit/s (mono, 16 kHz)
        "name": "Spectra IW0FZP",
    },
    "radioid": {
        "auto_days": 0,          # aggiornamento automatico del database ID (0 = manuale)
        "url": "https://radioid.net/static/user.csv",
    },
    "banks": [
        {"id": "aircv", "name": "Air Civ", "enabled": True, "start_mhz": 118.000,
         "end_mhz": 137.000, "step_khz": 25 / 3, "bw_khz": 8.0, "mode": "AM",
         "listen": True, "freqs": []},
        {"id": "airml", "name": "Air Mil", "enabled": True, "start_mhz": 225.000,
         "end_mhz": 400.000, "step_khz": 25.0, "bw_khz": 8.0, "mode": "AM",
         "listen": True, "freqs": []},
        {"id": "vhfhi", "name": "VHF HIGHT", "enabled": True, "start_mhz": 143.000,
         "end_mhz": 174.000, "step_khz": 12.5, "bw_khz": 12.5, "mode": "AUTO",
         "listen": True, "freqs": []},
        {"id": "vhflo", "name": "VHF LOW", "enabled": True, "start_mhz": 30.000,
         "end_mhz": 80.000, "step_khz": 12.5, "bw_khz": 12.5, "mode": "FM",
         "listen": True, "freqs": []},
        {"id": "uhf", "name": "UHF", "enabled": True, "start_mhz": 380.000,
         "end_mhz": 470.000, "step_khz": 12.5, "bw_khz": 12.5, "mode": "AUTO",
         "listen": True, "freqs": []},
        {"id": "b2m", "name": "VHF 2 m", "enabled": False, "start_mhz": 144.000,
         "end_mhz": 146.000, "step_khz": 12.5, "bw_khz": 12.5, "mode": "AUTO",
         "listen": True, "freqs": []},
        {"id": "b70", "name": "UHF 70 cm ripetitori", "enabled": False, "start_mhz": 430.000,
         "end_mhz": 440.000, "step_khz": 12.5, "bw_khz": 12.5, "mode": "AUTO",
         "listen": True, "freqs": []},
        {"id": "pmr", "name": "PMR446", "enabled": False, "start_mhz": 446.00625,
         "end_mhz": 446.19375, "step_khz": 12.5, "bw_khz": 12.5, "mode": "FM",
         "listen": True, "freqs": []},
    ],
    "presets": 2,                # versione dei banchi predefiniti
    "lockout": [],
    "aliases": [],               # {"kind": "tg"|"id", "number": int, "name": str, "ignore": bool}
    "memories": [],              # memorie dell'Ascolto: frequenza, modo, banda, squelch, slot DMR, nome
}


def _merge(base, over):
    out = copy.deepcopy(base)
    for k, v in (over or {}).items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = _merge(out[k], v)
        else:
            out[k] = v
    return out


class Config:
    def __init__(self, path):
        self.path = path
        self.lock = threading.RLock()
        data = {}
        if os.path.exists(path):
            with open(path, encoding="utf-8") as f:
                data = json.load(f)
        self.data = _merge(DEFAULT, data)
        ma = self.data["decoder"]["mode_args"]
        if ma.get("AUTO") == ["-fa"]:
            # fino alla v3.0 AUTO usava -fa ("legacy auto, not recommended"), che manca spesso il DMR
            ma["AUTO"] = ["-ft"]
            ma.setdefault("AUTO2", ["-fa"])
        ma.setdefault("AUTO2", ["-fa"])
        if data and int(data.get("presets", 1)) < DEFAULT["presets"]:
            # installazione precedente: aggiunge i nuovi banchi predefiniti mancanti, in testa
            have = {b.get("id") for b in self.data["banks"]}
            new = [copy.deepcopy(b) for b in DEFAULT["banks"][:5] if b["id"] not in have]
            self.data["banks"] = new + self.data["banks"]
            self.data["presets"] = DEFAULT["presets"]
        self.save()

    def save(self):
        with self.lock:
            tmp = self.path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self.data, f, indent=2, ensure_ascii=False)
            os.replace(tmp, self.path)

    def section(self, name):
        with self.lock:
            return copy.deepcopy(self.data[name])

    def all(self):
        with self.lock:
            return copy.deepcopy(self.data)

    def update(self, name, values):
        with self.lock:
            for k, v in values.items():
                if k in self.data[name]:
                    self.data[name][k] = v
            self.save()
            return copy.deepcopy(self.data[name])

    def replace(self, data):
        """Sostituisce l'intera configurazione (ripristino da backup), con verifica."""
        new = _merge(DEFAULT, {k: v for k, v in data.items() if k in DEFAULT})
        banks = []
        for b in data.get("banks", []):
            nb = self.validate_bank(b)
            nb["id"] = str(b.get("id") or uuid.uuid4().hex[:8])[:16]
            banks.append(nb)
        new["banks"] = banks
        new["lockout"] = sorted({int(round(float(f))) for f in data.get("lockout", [])})
        new["general"]["autoscan"] = bool(new["general"].get("autoscan"))
        new["aliases"] = self._clean_aliases(data.get("aliases", []))
        mems = []
        for m in data.get("memories", []) or []:
            try:
                nm = self.validate_memory(m)
            except (ValueError, TypeError, KeyError):
                continue
            nm["id"] = str(m.get("id") or uuid.uuid4().hex[:8])[:16]
            mems.append(nm)
        new["memories"] = mems
        with self.lock:
            self.data = new
            self.save()
        return copy.deepcopy(new)

    # --- banchi -----------------------------------------------------------
    @staticmethod
    def validate_bank(b):
        out = {
            "name": str(b.get("name", "Banco")).strip()[:40] or "Banco",
            "enabled": bool(b.get("enabled", True)),
            "start_mhz": float(b.get("start_mhz", 0) or 0),
            "end_mhz": float(b.get("end_mhz", 0) or 0),
            "step_khz": float(b.get("step_khz", 12.5) or 12.5),
            "bw_khz": float(b.get("bw_khz", 12.5) or 12.5),
            "mode": b.get("mode", "AUTO"),
            "listen": bool(b.get("listen", True)),
            "freqs": [float(x) for x in (b.get("freqs") or []) if str(x).strip()],
        }
        if out["mode"] not in MODES:
            raise ValueError("modo non valido")
        if 8.3 <= out["step_khz"] <= 8.34:     # 8,33 kHz aeronautico = 25/3 kHz esatti
            out["step_khz"] = 25.0 / 3.0
        if out["step_khz"] <= 0 or out["bw_khz"] <= 0:
            raise ValueError("passo e banda devono essere positivi")
        has_range = out["start_mhz"] > 0 and out["end_mhz"] > 0
        if has_range and out["end_mhz"] < out["start_mhz"]:
            raise ValueError("la frequenza finale è minore di quella iniziale")
        if not has_range and not out["freqs"]:
            raise ValueError("indicare un intervallo o un elenco di frequenze")
        allf = out["freqs"] + ([out["start_mhz"], out["end_mhz"]] if has_range else [])
        if any(f < 24 or f > 1766 for f in allf):
            raise ValueError("frequenze fuori dalla copertura RTL-SDR (24-1766 MHz)")
        if has_range and (out["end_mhz"] - out["start_mhz"]) * 1000 / out["step_khz"] > 8000:
            raise ValueError("troppi canali (max 8000 per banco)")
        return out

    def add_bank(self, b):
        nb = self.validate_bank(b)
        nb["id"] = uuid.uuid4().hex[:8]
        with self.lock:
            self.data["banks"].append(nb)
            self.save()
        return nb

    def update_bank(self, bid, b):
        nb = self.validate_bank(b)
        with self.lock:
            for i, old in enumerate(self.data["banks"]):
                if old["id"] == bid:
                    nb["id"] = bid
                    self.data["banks"][i] = nb
                    self.save()
                    return nb
        raise KeyError(bid)

    def delete_bank(self, bid):
        with self.lock:
            self.data["banks"] = [b for b in self.data["banks"] if b["id"] != bid]
            self.save()

    # --- memorie dell'Ascolto ----------------------------------------------
    @staticmethod
    def validate_memory(m):
        out = {
            "name": str(m.get("name", "")).strip()[:40],
            "freq_mhz": round(float(m["freq_mhz"]), 6),
            "mode": str(m.get("mode", "FM")),
            "bw_khz": float(m.get("bw_khz", 12.5) or 12.5),
            "squelch_db": float(m.get("squelch_db", 8.0)),
            "auto_squelch": bool(m.get("auto_squelch", False)),
            "dmr_slot": str(m.get("dmr_slot", "both")),
            "note": str(m.get("note", "")).strip()[:80],
            "priority": bool(m.get("priority", False)),
            "scan": bool(m.get("scan", True)),       # False: esclusa dalla scansione delle memorie
        }
        if not out["name"]:
            out["name"] = f"{out['freq_mhz']:.5f}"
        if out["mode"] not in MODES:
            raise ValueError("modo non valido")
        if not 24 <= out["freq_mhz"] <= 1766:
            raise ValueError("frequenza fuori dalla copertura RTL-SDR (24-1766 MHz)")
        if not 3 <= out["bw_khz"] <= 50:
            raise ValueError("larghezza di banda non valida")
        out["squelch_db"] = max(0.0, min(30.0, out["squelch_db"]))
        if out["dmr_slot"] not in ("both", "1", "2"):
            out["dmr_slot"] = "both"
        return out

    MAX_PRIORITY = 5

    def _check_priority(self, nm, mid=None):
        if nm["priority"] and sum(1 for x in self.data.get("memories", [])
                                  if x.get("priority") and x["id"] != mid) >= self.MAX_PRIORITY:
            raise ValueError(f"al massimo {self.MAX_PRIORITY} memorie prioritarie")

    def add_memory(self, m):
        nm = self.validate_memory(m)
        nm["id"] = uuid.uuid4().hex[:8]
        self._check_priority(nm)
        with self.lock:
            self.data.setdefault("memories", []).append(nm)
            self.save()
        return nm

    def update_memory(self, mid, m):
        with self.lock:
            for i, old in enumerate(self.data.get("memories", [])):
                if old["id"] == mid:
                    nm = self.validate_memory({**old, **m})
                    nm["id"] = mid
                    self._check_priority(nm, mid)
                    self.data["memories"][i] = nm
                    self.save()
                    return nm
        raise KeyError(mid)

    def delete_memory(self, mid):
        with self.lock:
            self.data["memories"] = [m for m in self.data.get("memories", []) if m["id"] != mid]
            self.save()

    def get_memory(self, mid):
        with self.lock:
            for m in self.data.get("memories", []):
                if m["id"] == mid:
                    return copy.deepcopy(m)
        raise KeyError(mid)

    # --- alias di talkgroup e ID (come le alias list di SDRTrunk) -------
    @staticmethod
    def validate_alias(a):
        kind = str(a.get("kind", "tg")).lower()
        if kind not in ("tg", "id"):
            raise ValueError("tipo alias non valido (tg o id)")
        num = int(a.get("number"))
        if num < 0 or num > 16777215:
            raise ValueError("numero fuori intervallo")
        name = str(a.get("name", "")).strip()[:40]
        return {"kind": kind, "number": num, "name": name, "ignore": bool(a.get("ignore", False))}

    def _clean_aliases(self, items):
        out = {}
        for a in items:
            v = self.validate_alias(a)
            out[(v["kind"], v["number"])] = v
        return sorted(out.values(), key=lambda x: (x["kind"], x["number"]))

    def set_alias(self, a):
        v = self.validate_alias(a)
        with self.lock:
            items = [x for x in self.data["aliases"] if (x["kind"], x["number"]) != (v["kind"], v["number"])]
            items.append(v)
            self.data["aliases"] = self._clean_aliases(items)
            self.save()
        return v

    def delete_alias(self, kind, number):
        with self.lock:
            self.data["aliases"] = [x for x in self.data["aliases"]
                                    if (x["kind"], x["number"]) != (kind, int(number))]
            self.save()

    def import_aliases(self, items, replace=False):
        with self.lock:
            base = [] if replace else list(self.data["aliases"])
            self.data["aliases"] = self._clean_aliases(base + list(items))
            self.save()
            return len(self.data["aliases"])

    # --- lockout ----------------------------------------------------------
    def set_lockout(self, freq_hz, add=True):
        freq_hz = int(round(freq_hz))
        with self.lock:
            lo = set(self.data["lockout"])
            if add:
                lo.add(freq_hz)
            else:
                lo.discard(freq_hz)
            self.data["lockout"] = sorted(lo)
            self.save()
            return list(self.data["lockout"])
