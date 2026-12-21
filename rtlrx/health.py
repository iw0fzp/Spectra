"""Salute del Raspberry: alimentazione insufficiente e temperatura.

Un alimentatore debole fa staccare la chiavetta dalla USB (lo scanner resta in "Attesa chiavetta"):
qui lo si rileva e lo si segnala. Fonti, nell'ordine:
  - /sys/devices/platform/soc/soc:firmware/get_throttled (stessi bit di "vcgencmd get_throttled");
  - vcgencmd get_throttled, se l'utente può usarlo;
  - hwmon "rpi_volt" (solo la sottotensione in corso).
La temperatura arriva da /sys/class/thermal/thermal_zone0/temp."""
import glob
import json
import logging
import os
import subprocess
import time

log = logging.getLogger("rtlrx.health")

TEMP_WARN = 75.0        # °C: avviso
TEMP_HOT = 80.0         # °C: il Raspberry 4 inizia a rallentare
MAX_EVENTS = 50

THROTTLED_SYSFS = "/sys/devices/platform/soc/soc:firmware/get_throttled"


def _read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return None


def read_throttled():
    """Valore intero dei bit di get_throttled, oppure None se non leggibile."""
    v = _read(THROTTLED_SYSFS)
    if v:
        try:
            return int(v, 16)
        except ValueError:
            pass
    try:
        out = subprocess.run(["vcgencmd", "get_throttled"], capture_output=True, text=True, timeout=3).stdout
        if "=" in out:
            return int(out.strip().split("=")[1], 16)
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    return None


def read_undervolt_hwmon():
    for d in glob.glob("/sys/class/hwmon/hwmon*"):
        if _read(os.path.join(d, "name")) == "rpi_volt":
            v = _read(os.path.join(d, "in0_lcrit_alarm"))
            if v is not None:
                return v == "1"
    return None


def read_temp():
    v = _read("/sys/class/thermal/thermal_zone0/temp")
    try:
        return round(int(v) / 1000, 1) if v else None
    except ValueError:
        return None


class Health:
    def __init__(self, events, data_dir):
        self.ev = events
        self.file = os.path.join(data_dir, "salute.json")
        self.state = {"supported": False, "undervolt": False, "undervolt_boot": False,
                      "throttled": False, "temp_c": None, "temp_level": "ok", "events": []}
        try:
            with open(self.file, encoding="utf-8") as f:
                self.state["events"] = json.load(f).get("events", [])[-MAX_EVENTS:]
        except (OSError, ValueError):
            pass

    def _event(self, level, msg):
        e = {"t": time.time(), "level": level, "msg": msg}
        self.state["events"].append(e)
        del self.state["events"][:-MAX_EVENTS]
        try:
            tmp = self.file + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump({"events": self.state["events"]}, f, ensure_ascii=False)
            os.replace(tmp, self.file)
        except OSError:
            pass
        log.warning(msg) if level != "ok" else log.info(msg)
        self.ev.emit({"t": "info" if level == "ok" else "error", "msg": msg})

    def check(self):
        """Da chiamare ogni pochi secondi. Restituisce True se qualcosa è cambiato."""
        s = self.state
        old = (s["undervolt"], s["undervolt_boot"], s["throttled"], s["temp_level"])
        bits = read_throttled()
        if bits is not None:
            s["supported"] = True
            uv, uv_boot = bool(bits & 0x1), bool(bits & 0x10000)
            s["throttled"] = bool(bits & 0x6)          # frequenza ridotta o rallentato in questo momento
        else:
            hw = read_undervolt_hwmon()
            s["supported"] = hw is not None
            uv = bool(hw)
            uv_boot = s["undervolt_boot"] or uv
            s["throttled"] = False
        temp = read_temp()
        s["temp_c"] = temp
        if temp is None:
            level = "ok"
        elif temp >= TEMP_HOT:
            level = "hot"
        elif temp >= TEMP_WARN:
            level = "warn"
        elif s["temp_level"] != "ok" and temp >= TEMP_WARN - 3:
            level = "warn"          # 3 °C di isteresi, così l'avviso non va e viene di continuo
        else:
            level = "ok"
        if uv and not s["undervolt"]:
            self._event("err", "Alimentazione insufficiente: il Raspberry riceve meno di 4,63 V. La chiavetta può "
                               "staccarsi dalla USB. Usa l'alimentatore ufficiale da 3 A e un cavo corto.")
        elif not uv and s["undervolt"]:
            self._event("ok", "Alimentazione tornata normale.")
        if level != s["temp_level"]:
            if level == "hot":
                self._event("err", f"Temperatura alta: {temp:.1f} °C. Il Raspberry sta rallentando: "
                                   "serve più aria o un dissipatore.".replace(".", ",", 1))
            elif level == "warn":
                self._event("warn", f"Temperatura elevata: {temp:.1f} °C.".replace(".", ",", 1))
            elif s["temp_level"] != "ok":
                self._event("ok", f"Temperatura tornata normale: {temp:.1f} °C.".replace(".", ",", 1)
                            if temp is not None else "Temperatura tornata normale.")
        s["undervolt"], s["undervolt_boot"], s["temp_level"] = uv, uv_boot, level
        return old != (s["undervolt"], s["undervolt_boot"], s["throttled"], s["temp_level"])

    def snapshot(self):
        s = dict(self.state)
        s["events"] = list(reversed(self.state["events"]))
        return s

    def clear_events(self):
        self.state["events"] = []
        try:
            os.remove(self.file)
        except OSError:
            pass
