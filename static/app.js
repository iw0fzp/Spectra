'use strict';
const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const MODE_LABEL = { APRS: 'APRS', 'FM?': 'FM o non riconosciuto', FM: 'FM', AM: 'AM', CW: 'CW', AUTO: 'AUTO', DMR: 'DMR', DMRDM: 'DMR diretto/DCDM', DSTAR: 'D-STAR', YSF: 'YSF (C4FM)', M17: 'M17', NXDN48: 'NXDN48', NXDN96: 'NXDN96', DPMR: 'dPMR', NXDN: 'NXDN', P25: 'P25' };
const STATE_LABEL = { sonde: 'RADIOSONDE', memscan: 'MEMORIE', paused: 'PAUSA', dab: 'DAB', dabscan: 'RICERCA DAB', iq: 'REGISTRAZIONE IQ', calib: 'CALIBRAZIONE', acars: 'ACARS', adsb: 'ADS-B', idle: 'FERMO', listen: 'ASCOLTO', scan: 'SCANSIONE', hold: 'SEGNALE', wait: 'ATTESA CHIAVETTA' };
let CFG = null, MODES = [], STATUS = {}, lastSweep = null, lastSpec = null;

const fmtF = hz => (hz / 1e6).toFixed(5);
const fmtT = ts => new Date(ts * 1000).toLocaleTimeString('it-IT');
const fmtDT = ts => new Date(ts * 1000).toLocaleString('it-IT', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' });
const fmtDur = s => s < 60 ? `${s.toFixed(1)} s` : `${Math.floor(s / 60)}m ${Math.round(s % 60)}s`;
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

function toast(msg, ok = false) {
  const d = document.createElement('div');
  d.textContent = msg; if (ok) d.className = 'ok';
  $('#toast').appendChild(d); setTimeout(() => d.remove(), ok ? 2500 : 6000);
}

async function api(method, url, body) {
  const r = await fetch(url, { method, headers: body ? { 'Content-Type': 'application/json' } : {}, body: body ? JSON.stringify(body) : undefined });
  const j = await r.json().catch(() => ({}));
  if (r.status === 401 && j.login) { location.href = '/login'; throw new Error('accesso richiesto'); }
  if (!r.ok) { toast(j.error || `Errore ${r.status}`); throw new Error(j.error); }
  return j;
}

/* ---------------- audio nel browser ---------------- */
/* iPhone e iPad: senza indicazioni Safari tratta l'audio della pagina come «ambiente» e lo zittisce con
   l'interruttore del silenzioso. Si dichiara che è riproduzione (come un'app musicale): con l'Audio Session API
   (Safari 16.4 e successivi) e, per i sistemi più vecchi, con un <audio> muto in loop avviato dallo stesso tocco,
   che porta la pagina nella categoria «playback». */
// campi password: dove i caratteri non si possono nascondere via CSS torna il campo password classico
if (!(window.CSS && CSS.supports && CSS.supports('-webkit-text-security', 'disc')))
  document.querySelectorAll('.pwmask').forEach(i => { i.type = 'password'; });
let silentEl = null;
function iosPlayback() {
  try { if (navigator.audioSession) navigator.audioSession.type = 'playback'; } catch (_) { }
  if (navigator.audioSession || !/iP(hone|ad|od)|Macintosh/.test(navigator.userAgent) || !('ontouchend' in document)) return;
  if (!silentEl) {
    const n = 800, b = new DataView(new ArrayBuffer(44 + n));          // WAV 8 kHz, 8 bit, 0,1 s di silenzio
    const w = (o, t) => [...t].forEach((c, i) => b.setUint8(o + i, c.charCodeAt(0)));
    w(0, 'RIFF'); b.setUint32(4, 36 + n, true); w(8, 'WAVEfmt '); b.setUint32(16, 16, true);
    b.setUint16(20, 1, true); b.setUint16(22, 1, true); b.setUint32(24, 8000, true); b.setUint32(28, 8000, true);
    b.setUint16(32, 1, true); b.setUint16(34, 8, true); w(36, 'data'); b.setUint32(40, n, true);
    for (let i = 0; i < n; i++) b.setUint8(44 + i, 128);
    silentEl = new Audio(URL.createObjectURL(new Blob([b], { type: 'audio/wav' })));
    silentEl.loop = true; silentEl.setAttribute('playsinline', '');
  }
  silentEl.play().catch(() => { });
}
const player = {
  ctx: null, gain: null, next: 0, on: false,
  start() {
    iosPlayback();
    if (!this.ctx) {
      this.ctx = new (window.AudioContext || window.webkitAudioContext)();
      this.gain = this.ctx.createGain(); this.gain.connect(this.ctx.destination);
      this.gain.gain.value = +$('#vol').value;
    }
    this.ctx.resume(); this.on = true;
  },
  stop() { this.on = false; if (silentEl) silentEl.pause(); },
  push(rate, i16) {
    if (!this.on || !this.ctx) return;
    const n = i16.length; if (!n) return;
    const buf = this.ctx.createBuffer(1, n, rate), ch = buf.getChannelData(0);
    for (let i = 0; i < n; i++) ch[i] = i16[i] / 32768;
    const src = this.ctx.createBufferSource(); src.buffer = buf; src.connect(this.gain);
    const now = this.ctx.currentTime;
    // margine di 0,3 s contro i ritardi del Wi-Fi; se si esaurisce si riparte con lo stesso margine
    if (this.next < now + 0.02 || this.next > now + 1.5) this.next = now + 0.3;
    src.start(this.next); this.next += buf.duration;
  },
};
$('#btnAudio').onclick = () => {
  if (player.on) { player.stop(); $('#btnAudio').innerHTML = '🔇<span class="t"> Audio spento</span>'; }
  else { player.start(); $('#btnAudio').innerHTML = '🔊<span class="t"> Audio attivo</span>'; }
  wsSend({ audio: player.on });
};
$('#vol').oninput = e => { if (player.gain) player.gain.gain.value = +e.target.value; };

/* ---------------- WebSocket ---------------- */
let ws;
function wsSend(o) { if (ws && ws.readyState === 1) ws.send(JSON.stringify(o)); }
function connect() {
  ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws`);
  ws.binaryType = 'arraybuffer';
  ws.onopen = () => wsSend({ audio: player.on });
  ws.onclose = () => {
    $('#badge').textContent = 'DISCONNESSO'; $('#badge').className = 'badge idle';
    // sessione scaduta o password cambiata da un altro dispositivo: torna alla pagina di accesso
    fetch('/api/auth').then(r => { if (r.status === 401) location.href = '/login'; }).catch(() => {});
    setTimeout(connect, 2000);
  };
  ws.onmessage = ev => {
    if (typeof ev.data !== 'string') {
      const rate = new DataView(ev.data).getUint32(0, true);
      player.push(rate, new Int16Array(ev.data, 4));
      return;
    }
    const m = JSON.parse(ev.data);
    const h = HANDLERS[m.t]; if (h) h(m);
  };
}

const HANDLERS = {
  status: onStatus,
  sonde: m => { SONDE[m.sonde.id] = m.sonde; renderSonde(); },
  aprs: m => onAprs(m),
  adsb_log: m => { const pre = $('#adsbLog'); pre.textContent = (pre.textContent + '\n' + m.line).slice(-6000); pre.scrollTop = pre.scrollHeight; },
  sat_track: m => onSatTrack(m),
  health: m => { HEALTH = { ...HEALTH, ...m }; renderHealth(); if ($('#rpiBox').open) loadHealth(); },
  aprs_state: m => { APRS.running = m.running; renderAprsStatus(); },
  sonde_log: m => { $('#sdStatus').dataset.log = m.line; renderSondeStatus(); },
  // un solo grafico, sempre: lo spettro classico (in scansione, della porzione di banda esaminata)
  spectrum: m => { if (['sonde', 'acars', 'dab', 'dabscan', 'adsb'].includes(STATUS.state)) return; lastSpec = m; drawSpectrum(m); },
  sweep: m => { lastSweep = m; },
  plan: m => { $('#planInfo').textContent = `${m.channels} canali in ${m.windows} finestre`; },
  hit: m => addLiveHit(m),
  hold: m => { },
  resume: () => { },
  error: m => toast(m.msg),
  info: m => { toast(m.msg, true); if (/spuria|portante fissa/.test(m.msg || '')) loadSpurs(true); },
  call: m => addLiveCall(m),
  acars: m => addAcars(m),
  calib: m => onCalib(m),
  dupcheck: m => onDupcheck(m),
  gainfind: m => onGainFind(m),
  iq: m => onIq(m),
  dab_scan: m => onDabScan(m),
  dab_log: m => dabLog(m.line),
  backup: () => loadBackups(),
  acars_log: m => acarsLog(m.line),
  radioid: m => { if (m.state === 'error') toast(m.msg); else if (m.state === 'done') toast(m.msg, true); refreshRid(); },
  decoder: m => decLine(m.line),
};

let memKey = '';
function onStatus(s) {
  STATUS = s;
  const k = `${s.freq}|${s.mode}`;
  if (k !== memKey) { memKey = k; if (CFG) renderMemories(); }
  const st = s.waiting ? 'wait' : s.state;
  const b = $('#badge'); b.textContent = STATE_LABEL[st] || st; b.className = 'badge ' + st;
  $('#autoBadge').hidden = !s.autoscan;
  if (CFG && document.activeElement !== $('#autoScan')) $('#autoScan').checked = !!s.autoscan;
  if (s.sim) b.textContent += ' · SIM';
  const f = s.state === 'scan' ? s.scan_freq : s.freq;
  if (s.state === 'dab' && s.dab) {
    $('#dFreq').textContent = s.dab.freq ? (+s.dab.freq).toFixed(3) : '---.---';
    $('#dMode').textContent = 'DAB ' + (s.dab.channel || '');
    $('#canvasLbl').textContent = `DAB attivo sul canale ${s.dab.channel || ''}`;
  } else if (s.state === 'sonde') {
    const c = CFG && CFG.sonde ? CFG.sonde : { min_mhz: 400.05, max_mhz: 406 };
    $('#dFreq').textContent = `${(+c.min_mhz).toFixed(2)}-${(+c.max_mhz).toFixed(0)}`;
    $('#dMode').textContent = 'Radiosonde';
    $('#canvasLbl').textContent = `Ricerca radiosonde · ${s.sonde ? s.sonde.count : 0} ricevute · dettagli in Altro → Radiosonde`;
  } else if (s.state === 'adsb') {
    $('#dFreq').textContent = '1090.000';
    $('#dMode').textContent = 'ADS-B';
    const a = s.adsb || {};
    $('#canvasLbl').textContent = `ADS-B attivo · ${a.count || 0} aerei, ${a.with_pos || 0} con posizione · dettagli in Altro → ADS-B`;
  } else if (s.state === 'acars' && s.acars) {
    $('#dFreq').textContent = (+s.acars.freqs[0]).toFixed(3);
    $('#dMode').textContent = 'ACARS';
    const per = s.acars.per_freq || {};
    const txt = s.acars.freqs.map(x => `${(+x).toFixed(3)}: ${per[String(Math.round(x * 1e6))] || 0}`).join(' · ');
    $('#acStatus').textContent = `${s.acars.running ? 'acarsdec in funzione' : 'acarsdec non attivo'} · ${s.acars.count} messaggi da avvio · ${txt}`;
    $('#canvasLbl').textContent = `ACARS attivo su ${s.acars.freqs.map(x => (+x).toFixed(3)).join(', ')} MHz · ${s.acars.count} messaggi`;
  } else {
    $('#dFreq').textContent = f ? fmtF(f) : '---.-----';
    // frequenza già nelle memorie: il nome sotto la frequenza (sosta dello scanner e ascolto)
    const mem = (s.state === 'hold' || s.state === 'listen') && s.freq ? memoryAt(s.freq) : null;
    const sat = window.satLine && s.state === 'listen' && s.freq === window.satLine.f ? window.satLine.txt : '';
    const mtxt = sat || (s.state === 'memscan' && s.memscan ? `★ ${s.memscan.name}  ·  ${s.memscan.i}/${s.memscan.n}` : (mem ? '★ ' + mem.name : ''));
    $('#dMemName').hidden = !mtxt; $('#dMemName').textContent = mtxt;
    $('#dMode').textContent = s.state === 'scan' ? 'scansione' : (MODE_LABEL[s.mode] || '-');
  }
  $('#btnAcars').textContent = s.state === 'acars' ? '■ Ferma ACARS' : '▶ Avvia ACARS';
  $('#btnAdsb').textContent = s.state === 'adsb' ? '■ Ferma ADS-B' : '▶ Avvia ADS-B';
  $('#btnAdsb').className = s.state === 'adsb' ? 'danger' : 'primary';
  $('#dDet').textContent = s.detected ? (MODE_LABEL[s.detected] || s.detected) : '-';
  $('#dBank').textContent = (s.bank || '-') + (s.confirming ? ' · verifica del digitale…' : '');
  const snr = s.snr ?? null;
  drawSMeter(snr, s.dbm, s.s_unit, s.open);
  renderCalls(s.calls || []);
  renderCw(s);
  if (CFG && CFG.listen && CFG.listen.auto_squelch) {
    $('#lSqV').textContent = s.sq_auto != null ? `auto ${s.sq_auto}` : 'auto';
    if (s.sq_auto != null) $('#lSq').value = s.sq_auto;
  }
  // blocchi di campioni persi (il Raspberry non tiene il passo): nei modi digitali spezzano le trame
  if (s.async_drops) {
    if (window.lastDrops != null && s.async_drops > window.lastDrops) window.dropsAt = Date.now();
    window.lastDrops = s.async_drops;
  }
  const dropsRecent = window.dropsAt && Date.now() - window.dropsAt < 15000;
  const agcAuto = String(s.gain || '').startsWith('auto');
  if (s.clip_pct != null && s.clip_pct >= 0.1 && (!agcAuto || s.agc_floor)) {
    $('#clipWarn').hidden = false;
    $('#btnClipFix').hidden = agcAuto;
    $('#clipTxt').textContent = agcAuto
      ? `⚠ Chiavetta saturata anche al guadagno più basso (${String(s.clip_pct).replace('.', ',')}% dei campioni a fondo scala): il segnale è troppo forte per la chiavetta. Serve un attenuatore (10-20 dB) sull'antenna o un'antenna meno esposta.`
      : `⚠ Chiavetta saturata: ${String(s.clip_pct).replace('.', ',')}% dei campioni a fondo scala (guadagno ${s.gain}). Possibili copie false su altre frequenze: abbassa il guadagno o mettilo su «auto».`;
  } else if (dropsRecent) {
    $('#clipWarn').hidden = false;
    $('#clipTxt').textContent = `⚠ Il Raspberry non tiene il passo: persi blocchi di campioni (${s.async_drops} in tutto). Nei modi digitali la decodifica si interrompe: chiudi le altre funzioni attive o controlla temperatura e alimentazione.`;
    $('#btnClipFix').hidden = true;
  } else if (s.imd && Date.now() / 1000 - s.imd.ts < 120) {
    // intermodulazione trovata dalla prova del gradino: è un avviso informativo, Spectra ha già rimediato
    const fr = (s.imd.freqs || []).slice(0, 3).map(f => f.toFixed(4).replace('.', ',')).join(', ');
    $('#clipWarn').hidden = false;
    $('#btnClipFix').hidden = true;
    $('#clipTxt').textContent = `ⓘ Intermodulazione evitata intorno a ${(s.imd.center / 1e6).toFixed(3).replace('.', ',')} MHz`
      + (fr ? ` (copie false a ${fr} MHz)` : '') + `: lì il guadagno è sceso da ${s.imd.from} a ${s.imd.to} dB per 15 minuti.`;
  } else $('#clipWarn').hidden = true;
  const d = s.decoder || {};
  const parts = [];
  if (s.eff_mode && s.mode === 'AUTO' && s.eff_mode !== 'AUTO') parts.push(`decoder ${MODE_LABEL[s.eff_mode] || s.eff_mode} (modo imparato)`);
  if (d.cc) parts.push(`CC ${d.cc}`);
  if (d.ran) parts.push(`RAN ${d.ran}`);
  if (s.state === 'hold' && s.hold_s != null) parts.push(`in ascolto da ${s.hold_s.toFixed(0)} s`);
  if (s.afc_hz != null) parts.push(`AFC ${s.afc_hz >= 0 ? '+' : ''}${(s.afc_hz / 1000).toFixed(2).replace('.', ',')} kHz`);
  // afc_ppm è la correzione applicata dall'AFC: l'errore della chiavetta ha segno opposto
  const err = s.afc_ppm != null ? -s.afc_ppm : null;
  const sug = err !== null ? Math.round(s.ppm + err) : null;
  if (sug !== null && sug !== s.ppm && Math.abs(err) >= 1) {
    $('#afcSug').hidden = false;
    $('#afcSugTxt').textContent = `L'AFC misura un errore della chiavetta di ${err >= 0 ? '+' : ''}${err.toFixed(1).replace('.', ',')} ppm: correzione consigliata ${sug} ppm (ora ${s.ppm}).`;
    $('#btnAfcApply').dataset.ppm = sug;
  } else $('#afcSug').hidden = true;
  $('#dInfo').innerHTML = parts.length ? esc(parts.join('  ·  ')) : '&nbsp;';
  $('#btnSkip').disabled = !['hold', 'memscan'].includes(s.state);
  const paused = s.state === 'paused' || (s.state === 'hold' && s.paused) || (s.state === 'memscan' && s.memscan && s.memscan.paused);
  $('#btnPause').disabled = !['scan', 'hold', 'paused', 'memscan'].includes(s.state);
  syncMemScan(s);
  $('#btnPause').textContent = paused ? '▶ Riprendi' : '⏸ Pausa';
  $('#btnPause').classList.toggle('primary', paused);
  if (s.state === 'hold' && s.paused) { $('#badge').textContent = 'SEGNALE · PAUSA'; $('#badge').className = 'badge paused'; }
  $('#btnLock').disabled = !(s.state === 'hold' || s.state === 'listen');
  $('#btnScan').textContent = (s.state === 'scan' || s.state === 'hold') ? '■ Ferma scansione' : '▶ Avvia scansione';
  renderSkips(s.skipped || []);
  if (!['hold', 'listen', 'memscan'].includes(s.state)) $('#dMemName').hidden = true;
  if (sondeRun !== (s.state === 'sonde')) { sondeRun = s.state === 'sonde'; renderSondeStatus(); }
  if (s.state === 'sonde') clearCanvas();
  if (s.state === 'idle' || s.state === 'acars' || s.state === 'adsb' || s.state === 'dab' || s.state === 'dabscan') { clearCanvas(); $('#canvasLbl').innerHTML = '&nbsp;'; }
}

/* ---------------- chiamate in corso e recenti ---------------- */
// in DCDM gli slot si indicano D1/D2 (convenzione MotoTRBO)
const slotLabel = c => (c.mode === 'DMRDM' ? 'D' : 'TS') + c.slot;
function callText(c) {
  const p = [];
  if (c.tg) p.push(`TG ${c.tg}${c.tg_name ? ' ' + c.tg_name : ''}`);
  if (c.who) p.push(c.who + (c.src && !String(c.who).includes(c.src) ? ` [${c.src}]` : ''));
  else if (c.src) p.push(`ID ${c.src}`);
  if (c.tones) p.push(c.tones);
  return p.join('  ·  ');
}
let cwCut = 0;      // il testo prima di questo punto è stato cancellato con ✕
function renderCw(s) {
  const box = $('#dCw');
  if (!s.cw || s.mode !== 'CW') { box.hidden = true; cwCut = 0; return; }
  box.hidden = false;
  const cw = s.cw;
  if (cwCut > cw.total) cwCut = 0;
  const meta = [cw.active ? `${cw.wpm} wpm` : 'in attesa di segnale'];
  if (cw.tone_hz != null) meta.push(`${cw.tone_hz >= 0 ? '+' : ''}${cw.tone_hz} Hz`);
  $('#cwMeta').textContent = 'CW · ' + meta.join(' · ');
  $('#cwMeta').classList.toggle('on', !!cw.key);
  const n = cw.total - cwCut;
  const txt = n <= 0 ? '' : cw.text.slice(-Math.min(n, 120));
  $('#cwText').innerHTML = `<span>${esc(txt || '…')}</span>`;
  box.dataset.len = cw.total;
}
$('#btnCwClear').onclick = () => { cwCut = +($('#dCw').dataset.len || 0); $('#cwText').innerHTML = '<span>…</span>'; };
let lastCallsKey = '';
function renderCalls(calls) {
  const key = JSON.stringify(calls.map(c => [c.slot, c.tg, c.src, c.who, c.enc, c.ignore, c.tones, Math.floor(c.dur)]));
  if (key === lastCallsKey) return; lastCallsKey = key;
  $('#dCalls').innerHTML = calls.map(c => `<div class="callrow${c.ignore ? ' ign' : ''}">
    ${c.slot === '1' || c.slot === '2' ? `<span class="slot">${slotLabel(c)}</span>` : ''}
    <span class="md">${esc(MODE_LABEL[c.mode] || c.mode || '')}</span>
    ${c.tg ? `<span class="tg">TG ${esc(c.tg)}${c.tg_name ? ' · ' + esc(c.tg_name) : ''}</span>` : ''}
    ${c.who ? `<span class="who">${esc(c.who)}</span>` : (c.src ? `<span class="who">ID ${esc(c.src)}</span>` : '')}
    ${c.enc ? '<span class="enc">CIFRATA</span>' : ''}
    ${c.tones ? `<span class="tones">${esc(c.tones)}</span>` : ''}
    <span class="muted">${Math.floor(c.dur)} s</span></div>`).join('');
}
const liveCalls = [];
function addLiveCall(m) {
  liveCalls.unshift(m); if (liveCalls.length > 40) liveCalls.pop();
  const ul = $('#liveCalls'); ul.innerHTML = '';
  for (const c of liveCalls) {
    const li = document.createElement('li');
    li.innerHTML = `<span class="t">${fmtT(c.start_ts)}</span><a class="f">${fmtF(c.freq)}</a>
      <span>${esc(MODE_LABEL[c.mode] || c.mode || '')}${c.slot ? ' ' + slotLabel(c) : ''}</span>
      <span>${esc(callText(c))}${c.enc ? ' · CIFRATA' : ''}</span><span class="muted">${fmtDur(c.duration)}</span>
      ${c.audio ? `<audio class="mini" controls preload="none" src="/audio/${encodeURI(c.audio)}"></audio>` : ''}`;
    $('a', li).onclick = () => listenTo(c.freq / 1e6, c.mode && MODE_LABEL[c.mode] && c.mode !== 'NXDN' ? c.mode : 'AUTO');
    ul.appendChild(li);
  }
}

/* ---------------- S-meter ---------------- */
// S-meter graduato: scala IARU (S1-S9, poi +20/+40/+60 dB) se c'è la stima in dBm (guadagno fisso),
// altrimenti scala dello SNR in dB. Barra a segmenti, verde fino a S9 e rossa oltre, con picco trattenuto.
const sm = { v: 0, peak: 0, peakT: 0 };
function drawSMeter(snr, dbm, sUnit, open) {
  const c = $('#sMeter'), dpr = devicePixelRatio, W = c.clientWidth * dpr, H = 46 * dpr;
  if (!W) return;
  if (c.width !== W || c.height !== H) { c.width = W; c.height = H; }
  const x = c.getContext('2d'), hasS = dbm != null;
  // posizione 0..1 sulla scala
  let pos = 0;
  if (snr !== null) {
    if (hasS) pos = dbm <= -93 ? 0.6 * Math.max(0, dbm + 147) / 54 : 0.6 + 0.4 * Math.min(60, dbm + 93) / 60;
    else pos = Math.max(0, Math.min(1, snr / 40));
  }
  sm.v += (pos - sm.v) * 0.5;
  const now = Date.now();
  if (sm.v >= sm.peak) { sm.peak = sm.v; sm.peakT = now; } else if (now - sm.peakT > 1500) sm.peak = Math.max(sm.v, sm.peak - 0.02);
  x.clearRect(0, 0, W, H);
  const L = 8 * dpr, R = W - 8 * dpr, PW = R - L, yL = 12 * dpr, yT0 = 17 * dpr, yB0 = 24 * dpr, yB1 = 38 * dpr;
  const red = hasS ? 0.6 : 2;
  const marks = hasS
    ? [[1, 0.6 * 6 / 54, 0], [3, 0.6 * 18 / 54, 0], [5, 0.6 * 30 / 54, 0], [7, 0.6 * 42 / 54, 0], [9, 0.6, 0], ['+20', 0.6 + 0.4 / 3, 1], ['+40', 0.6 + 0.8 / 3, 1], ['+60', 1, 1]]
    : [[0, 0, 0], [10, .25, 0], [20, .5, 0], [30, .75, 0], ['40 dB', 1, 0]];
  x.font = `600 ${10.5 * dpr}px system-ui, sans-serif`; x.textBaseline = 'alphabetic';
  // tacche fini
  const minor = hasS ? 30 : 40;
  for (let i = 0; i <= minor; i++) {
    const p = i / minor, xx = Math.round(L + p * PW) + .5;
    x.strokeStyle = p > red + 1e-6 ? 'rgba(255,92,92,.55)' : 'rgba(200,220,210,.35)'; x.lineWidth = dpr;
    x.beginPath(); x.moveTo(xx, yB0 - 4 * dpr); x.lineTo(xx, yB0 - 1 * dpr); x.stroke();
  }
  const narrow = PW / dpr < 300;
  for (const [t, p, r] of marks) {
    const xx = Math.round(L + p * PW) + .5;
    const skipLbl = narrow && (t === '+40' || t === 3 || t === 7);   // su schermi stretti meno numeri
    x.strokeStyle = r ? '#ff5c5c' : '#cfe3d8'; x.lineWidth = 1.2 * dpr;
    x.beginPath(); x.moveTo(xx, yT0); x.lineTo(xx, yB0 - 1 * dpr); x.stroke();
    if (skipLbl) continue;
    x.fillStyle = r ? '#ff6b6b' : '#d9e6df';
    x.textAlign = p === 0 ? 'left' : p === 1 ? 'right' : 'center';
    x.fillText(String(t), xx, yL);
  }
  // barra a segmenti
  const N = 40, gap = 1.5 * dpr, sw = (PW - gap * (N - 1)) / N;
  for (let i = 0; i < N; i++) {
    const p0 = i / N, xx = L + i * (sw + gap), lit = (i + 0.5) / N <= sm.v, over = p0 >= red - 1e-6;
    x.fillStyle = lit ? (over ? '#ff5c5c' : (p0 > red - 0.1 && hasS ? '#ffd166' : '#3fd18b'))
      : (over ? 'rgba(255,92,92,.12)' : 'rgba(63,209,139,.10)');
    x.fillRect(xx, yB0, sw, yB1 - yB0);
  }
  // picco trattenuto
  if (sm.peak > 0.01) {
    const xx = L + Math.min(1, sm.peak) * PW;
    x.fillStyle = sm.peak > red ? '#ff9b9b' : '#e8fff3'; x.fillRect(xx - dpr, yB0 - 1 * dpr, 2 * dpr, yB1 - yB0 + 2 * dpr);
  }
  // lettura numerica
  $('#sVal').textContent = snr === null ? '-' : (hasS ? sUnit : `${snr.toFixed(1)} dB`);
  $('#sVal').classList.toggle('open', !!open);
  $('#dSnr').textContent = snr === null ? 'SNR -' : (hasS ? `≈${dbm} dBm · SNR ${snr.toFixed(1)} dB` : 'SNR');
  $('.smeter').title = hasS ? 'S-meter indicativo (± 10 dB), scala IARU: S9 = -93 dBm' : 'Per la scala in unità S imposta un guadagno fisso in Impostazioni';
}

/* ---------------- grafici ---------------- */
const cv = $('#canvas'), g = cv.getContext('2d');
function fitCanvas() { cv.style.height = '220px'; cv.width = cv.clientWidth * devicePixelRatio; cv.height = 220 * devicePixelRatio; }
window.addEventListener('resize', () => { fitCanvas(); if (lastSpec && !['idle', 'sonde', 'acars', 'adsb', 'dab', 'dabscan'].includes(STATUS.state)) drawSpectrum(lastSpec); });
fitCanvas();
function clearCanvas() { g.fillStyle = '#080a0b'; g.fillRect(0, 0, cv.width, cv.height); }

// spettro in stile analizzatore: scala dB a sinistra, frequenze in basso, griglia, traccia luminosa
// con riempimento sfumato e mantenimento dei picchi (che scende piano) finché la sintonia non cambia
let specPeak = null, specKey = '';
const AX_L = 40, AX_B = 18;
function niceStep(span, target) {
  const raw = span / target, p = Math.pow(10, Math.floor(Math.log10(raw)));
  return [1, 2, 2.5, 5, 10].map(k => k * p).find(s => s >= raw) || 10 * p;
}
function drawSpectrum(m) {
  const W = cv.width, H = cv.height, n = m.db.length, dpr = devicePixelRatio;
  const L = AX_L * dpr, B = H - AX_B * dpr, T = 6 * dpr, PW = W - L - 4 * dpr;
  const peakDb = Math.max(...m.db);
  const lo = Math.floor((m.floor - 6) / 5) * 5, hi = Math.max(lo + 40, Math.ceil((peakDb + 6) / 5) * 5);
  const y = v => B - (Math.max(lo, Math.min(hi, v)) - lo) / (hi - lo) * (B - T);
  const fx = f => L + (f - (m.center - m.span / 2)) / m.span * PW;
  // sfondo
  const bg = g.createLinearGradient(0, 0, 0, H); bg.addColorStop(0, '#04070a'); bg.addColorStop(1, '#0a1013');
  g.fillStyle = bg; g.fillRect(0, 0, W, H);
  g.font = `${10 * dpr}px ui-monospace, monospace`; g.lineWidth = 1;
  // griglia orizzontale e scala dB
  g.textAlign = 'right'; g.textBaseline = 'middle';
  for (let v = Math.ceil(lo / 10) * 10; v <= hi; v += 10) {
    const yy = Math.round(y(v)) + .5;
    g.strokeStyle = 'rgba(110,190,150,.10)'; g.beginPath(); g.moveTo(L, yy); g.lineTo(L + PW, yy); g.stroke();
    g.fillStyle = '#5d7b6d'; g.fillText(`${v}`, L - 5 * dpr, yy);
  }
  // griglia verticale e frequenze
  const step = niceStep(m.span, Math.max(4, Math.round(PW / (110 * dpr))));
  const f0 = m.center - m.span / 2, dec = step >= 1e6 ? 1 : step >= 1e5 ? 2 : step >= 1e4 ? 3 : 4;
  g.textAlign = 'center'; g.textBaseline = 'top';
  for (let f = Math.ceil(f0 / step) * step; f <= f0 + m.span; f += step) {
    const xx = Math.round(fx(f)) + .5;
    g.strokeStyle = 'rgba(110,190,150,.10)'; g.beginPath(); g.moveTo(xx, T); g.lineTo(xx, B); g.stroke();
    if (xx > L + 24 * dpr && xx < L + PW - 24 * dpr) { g.fillStyle = '#5d7b6d'; g.fillText((f / 1e6).toFixed(dec), xx, B + 4 * dpr); }
  }
  g.strokeStyle = 'rgba(110,190,150,.35)'; g.strokeRect(L + .5, T + .5, PW, B - T);
  g.save(); g.beginPath(); g.rect(L, T, PW, B - T); g.clip();
  // canale in ascolto e squelch, oppure soglia di scansione
  let thrLine = null;
  if (m.freq && tunePreview !== null && Math.abs(tunePreview - m.freq) >= 1) {
    const xp = Math.round(fx(tunePreview)) + .5;
    g.strokeStyle = 'rgba(98,245,176,.9)'; g.lineWidth = 1.5 * dpr;
    g.beginPath(); g.moveTo(xp, T); g.lineTo(xp, B); g.stroke(); g.lineWidth = 1;
  }
  if (m.freq) {
    const x0 = fx(m.freq - m.bw / 2), x1 = fx(m.freq + m.bw / 2);
    g.fillStyle = 'rgba(74,168,255,.13)'; g.fillRect(x0, T, x1 - x0, B - T);
    g.strokeStyle = 'rgba(74,168,255,.75)'; g.setLineDash([2 * dpr, 3 * dpr]);
    g.beginPath(); g.moveTo(Math.round(fx(m.freq)) + .5, T); g.lineTo(Math.round(fx(m.freq)) + .5, B); g.stroke(); g.setLineDash([]);
    const sq = STATUS.sq_auto != null ? STATUS.sq_auto : (STATUS.state === 'hold' ? CFG.scan.threshold_db : CFG.listen.squelch_db);
    thrLine = [x0, x1, m.floor + sq];
  } else if (m.thr != null) thrLine = [L, L + PW, m.floor + m.thr];
  // traccia: riempimento sfumato, picchi trattenuti, linea luminosa
  const px = i => L + (i + 0.5) / n * PW;      // ogni punto è il centro della sua fascia di frequenze
  const key = `${m.center}:${m.span}:${n}`;
  if (!specPeak || specKey !== key) { specPeak = Float32Array.from(m.db); specKey = key; }
  else for (let i = 0; i < n; i++) specPeak[i] = Math.max(m.db[i], specPeak[i] - 0.4);
  const fill = g.createLinearGradient(0, T, 0, B);
  fill.addColorStop(0, 'rgba(255,200,90,.55)'); fill.addColorStop(.45, 'rgba(63,209,139,.32)'); fill.addColorStop(1, 'rgba(63,209,139,.03)');
  g.beginPath(); g.moveTo(L, B); for (let i = 0; i < n; i++) g.lineTo(px(i), y(m.db[i])); g.lineTo(L + PW, B); g.closePath();
  g.fillStyle = fill; g.fill();
  g.beginPath(); for (let i = 0; i < n; i++) { const yy = y(specPeak[i]); i ? g.lineTo(px(i), yy) : g.moveTo(px(i), yy); }
  g.strokeStyle = 'rgba(255,255,255,.30)'; g.lineWidth = dpr; g.stroke();
  g.beginPath(); for (let i = 0; i < n; i++) { const yy = y(m.db[i]); i ? g.lineTo(px(i), yy) : g.moveTo(px(i), yy); }
  g.strokeStyle = '#62f5b0'; g.lineWidth = 1.4 * dpr; g.shadowColor = 'rgba(98,245,176,.7)'; g.shadowBlur = 5 * dpr; g.stroke();
  g.shadowBlur = 0;
  if (thrLine) {
    g.strokeStyle = '#ffb547'; g.setLineDash([5 * dpr, 4 * dpr]); g.lineWidth = 1.2 * dpr;
    const yy = Math.round(y(thrLine[2])) + .5; g.beginPath(); g.moveTo(thrLine[0], yy); g.lineTo(thrLine[1], yy); g.stroke(); g.setLineDash([]);
  }
  g.restore();
  g.fillStyle = '#5d7b6d'; g.textAlign = 'left'; g.textBaseline = 'top'; g.fillText('dB', 4 * dpr, T);
  g.textAlign = 'left'; g.textBaseline = 'alphabetic';
  syncTune(m);
  $('#canvasLbl').textContent = `${m.freq ? 'In ascolto' : 'Scansione'} · ${fmtF(m.center - m.span / 2)} – ${fmtF(m.center + m.span / 2)} MHz · fondo ${m.floor} dB · picco ${peakDb.toFixed(1)} dB`;
}
cv.onclick = e => {
  if (!lastSpec || STATUS.state === 'idle') return;
  const pw = cv.clientWidth - AX_L - 4, x = e.offsetX - AX_L; if (x < 0 || x > pw) return;
  const raw = lastSpec.center - lastSpec.span / 2 + x / pw * lastSpec.span;
  if (STATUS.state === 'listen' && lastSpec.freq && tuneOk(raw)) {
    // dentro la banda: sintonia digitale senza buchi, centrata sul segnale vicino come col cursore
    const f = tuneClamp(tuneSnap(Math.round(raw / 250) * 250));
    tuneUser = Date.now(); tunePreview = f; tuneShow(f); drawSpectrum(lastSpec); fineTune(f, true);
  } else listenTo(Math.round(raw / 1250) * 1250 / 1e6);
};

/* ---------------- cursore di sintonia ---------------- */
// Disegnato da Spectra (non il cursore del browser): il binario ha la stessa posizione e la stessa larghezza
// dell'area del grafico, quindi ogni punto del cursore è la frequenza che sta sopra nello spettro. Si tocca o si
// trascina ovunque; al rilascio si centra sul segnale vicino. Arriva fino a ±100 kHz dal centro (filtro
// d'ingresso dell'ascolto, come nel motore); le zone oltre sono tratteggiate.
const TUNE_EDGE = 100000;
let tuneDrag = false, tuneLast = 0, tuneTimer = null, tuneWant = null, tuneUser = 0, tunePreview = null;
function tuneLimits() {
  const m = lastSpec; if (!m || !m.freq) return null;
  const half = TUNE_EDGE - (m.bw || 12500) / 2;
  return [m.center - half, m.center + half];
}
function tuneOk(f) { const l = tuneLimits(); return !!l && f >= l[0] && f <= l[1]; }
function tuneClamp(f) { const l = tuneLimits(); return l ? Math.min(l[1], Math.max(l[0], f)) : f; }
function tunePW() { return cv.clientWidth - AX_L - 4; }
function tuneX2F(x) { const m = lastSpec; return m.center - m.span / 2 + x / tunePW() * m.span; }
function tuneF2X(f) { const m = lastSpec; return (f - (m.center - m.span / 2)) / m.span * tunePW(); }
// una richiesta alla volta, sempre con l'ultima frequenza scelta: due richieste in viaggio insieme possono
// arrivare in ordine inverso e lasciare il ricevitore sulla frequenza sbagliata
let tuneBusy = false, tuneSent = null;
function tunePump() {
  if (tuneBusy || tuneWant === null || tuneWant === tuneSent) return;
  tuneBusy = true; tuneSent = tuneWant; tuneLast = Date.now();
  api('POST', '/api/tune', { freq_mhz: tuneSent / 1e6 }).catch(() => { }).finally(() => { tuneBusy = false; tunePump(); });
}
function fineTune(f, now) {
  tuneWant = f;
  if (now || Date.now() - tuneLast > 120) { clearTimeout(tuneTimer); tuneTimer = null; tunePump(); }
  else if (!tuneTimer) tuneTimer = setTimeout(() => { tuneTimer = null; tunePump(); }, 120);
}
// aggancio al segnale sotto il cursore: si cerca solo dentro il canale dove lo si lascia (±metà banda) e, se ci
// sono più picchi, si prende il più vicino, non il più forte (un vicino forte a un canale di distanza non deve
// «tirare» il cursore). Il centro è il baricentro della potenza intorno al picco, senza le fasce di un vicino più
// forte; se cade a meno di 1,5 kHz da un canale da 6,25 kHz si prende il canale esatto. Senza un segnale chiaro
// (10 dB sopra il fondo) il cursore resta dove lo si è lasciato.
function tuneSnap(f) {
  const m = lastSpec; if (!m || !m.db) return f;
  const n = m.db.length, bw = m.bw || 12500, lo = m.center - m.span / 2;
  const fi = i => lo + (i + 0.5) / n * m.span, idx = fr => (fr - lo) / m.span * n - 0.5;
  const i0 = Math.max(1, Math.ceil(idx(f - bw / 2))), i1 = Math.min(n - 2, Math.floor(idx(f + bw / 2)));
  let best = -1;
  for (let i = i0; i <= i1; i++) {
    const v = m.db[i];
    if (v < m.floor + 10 || v < m.db[i - 1] || v < m.db[i + 1]) continue;       // massimo locale e chiaro
    if (best < 0 || Math.abs(fi(i) - f) < Math.abs(fi(best) - f)) best = i;
  }
  if (best < 0) return f;
  const pk = m.db[best], half = Math.max(1, Math.round(bw / 2 / m.span * n));
  let sw = 0, sf = 0;
  for (let i = Math.max(0, best - half); i <= Math.min(n - 1, best + half); i++) {
    const v = m.db[i];
    if (v > pk + 3) continue;                       // fascia di un vicino più forte
    const e = v - (m.floor + 6); if (e <= 0) continue;
    const w = Math.pow(10, e / 10); sw += w; sf += w * fi(i);
  }
  if (!sw) return f;
  const c = sf / sw, grid = Math.round(c / 6250) * 6250;
  return Math.abs(c - grid) < 1500 ? grid : Math.round(c / 250) * 250;
}
function tuneShow(f) {
  const th = $('#tuneThumb'); th.style.left = tuneF2X(f) + 'px';
  $('#tuneVal').textContent = fmtF(f);
  $('#tuneTrack').setAttribute('aria-valuenow', String(f));
}
function syncTune(m) {
  const row = $('#tuneRow'), tr = $('#tuneTrack');
  const on = STATUS.state === 'listen' && m.freq;
  row.hidden = !on; if (!on) { tunePreview = null; return; }
  tr.style.width = tunePW() + 'px';
  const l = tuneLimits();
  $('.tune-off-l', tr).style.width = Math.max(0, tuneF2X(l[0])) + 'px';
  $('.tune-off-r', tr).style.width = Math.max(0, tunePW() - tuneF2X(l[1])) + 'px';
  if (tuneWant !== null && !tuneBusy && Math.abs(m.freq - tuneWant) < 1) { tuneWant = null; tuneSent = null; }   // il motore è arrivato
  // appena il motore è sulla frequenza scelta il cursore segue lo spettro vero (se la chiavetta si è dovuta
  // spostare di qualche kHz per il picco centrale, cursore e segnale scorrono insieme, senza salti dopo);
  // altrimenti si aspetta un attimo prima di tornare alla frequenza del motore
  const arrived = tunePreview !== null && tuneWant === null && Math.abs(m.freq - tunePreview) < 1;
  if (!tuneDrag && (arrived || Date.now() - tuneUser > 1500)) { tunePreview = null; tuneShow(m.freq); }
  // il campo Frequenza segue il cursore: i tasti ±12,5k, Ascolta e Memorizza partono da lì
  const fld = $('#lFreq');
  if (!tuneDrag && tuneWant === null && document.activeElement !== fld && Math.abs(+fld.value * 1e6 - m.freq) >= 1)
    fld.value = (m.freq / 1e6).toFixed(5);
}
{
  const tr = $('#tuneTrack');
  const at = e => { const r = tr.getBoundingClientRect(); return tuneClamp(Math.round(tuneX2F(e.clientX - r.left) / 250) * 250); };
  const show = f => { tuneUser = Date.now(); tunePreview = f; tuneShow(f); if (lastSpec) drawSpectrum(lastSpec); };
  let downX = 0, moved = false;
  tr.addEventListener('pointerdown', e => {
    if (!lastSpec || !lastSpec.freq) return;
    tuneDrag = true; moved = false; downX = e.clientX;
    tr.classList.add('drag'); tr.setPointerCapture(e.pointerId); show(at(e)); e.preventDefault();
  });
  tr.addEventListener('pointermove', e => {
    if (!tuneDrag) return;
    if (Math.abs(e.clientX - downX) > 3) moved = true;
    const f = at(e); show(f);
    if (moved) fineTune(f, false);          // si ascolta mentre si trascina; un tocco secco aspetta il rilascio
  });
  const end = e => {
    if (!tuneDrag) return;
    tuneDrag = false; tr.classList.remove('drag');
    const f = tuneClamp(tuneSnap(at(e)));
    tuneUser = Date.now(); tunePreview = f; tuneShow(f); if (lastSpec) drawSpectrum(lastSpec); fineTune(f, true);
  };
  tr.addEventListener('pointerup', end); tr.addEventListener('pointercancel', end);
  tr.addEventListener('keydown', e => {
    if (!lastSpec || !lastSpec.freq) return;
    const d = { ArrowLeft: -1250, ArrowRight: 1250, ArrowDown: -1250, ArrowUp: 1250, PageDown: -12500, PageUp: 12500 }[e.key];
    if (!d) return;
    e.preventDefault();
    const base = tunePreview ?? tuneWant ?? lastSpec.freq;
    const f = tuneClamp(Math.round((base + d) / 1250) * 1250);
    tuneUser = Date.now(); tunePreview = f; tuneShow(f); drawSpectrum(lastSpec); fineTune(f, false);
  });
  window.addEventListener('resize', () => { if (lastSpec && !$('#tuneRow').hidden) syncTune(lastSpec); });
}
/* ---------------- ascolto ---------------- */
function listenTo(fmhz, mode, bw) {
  $('#lFreq').value = (+fmhz).toFixed(5);
  if (mode) $('#lMode').value = mode;
  if (bw) $('#lBw').value = String(bw);
  return api('POST', '/api/listen', { freq_mhz: +$('#lFreq').value, mode: $('#lMode').value, bw_khz: +$('#lBw').value });
}
$('#btnListen').onclick = () => listenTo($('#lFreq').value);

/* ---------------- memorie ---------------- */
function curParams() {
  return {
    freq_mhz: +$('#lFreq').value, mode: $('#lMode').value, bw_khz: +$('#lBw').value,
    squelch_db: +$('#lSq').value, auto_squelch: $('#lSqAuto').checked, dmr_slot: $('#lSlot').value,
  };
}
const SLOT_LABEL = { both: 'entrambi', 1: 'TS1', 2: 'TS2' };
const isDigital = m => !['FM', 'AM', 'CW', 'APRS'].includes(m);
function paramText(p) {
  return `${(+p.freq_mhz).toFixed(5)} MHz · ${MODE_LABEL[p.mode] || p.mode} · ${String(p.bw_khz).replace('.', ',')} kHz · squelch ${p.auto_squelch ? 'automatico' : String(p.squelch_db).replace('.', ',') + ' dB'}${isDigital(p.mode) ? ' · slot ' + SLOT_LABEL[p.dmr_slot] : ''}`;
}
function openMemForm(m) {
  const f = $('#memForm').elements;
  f.namedItem('mid').value = m ? m.id : '';
  f.namedItem('name').value = m ? m.name : '';
  f.namedItem('note').value = m ? m.note : '';
  f.namedItem('upd').checked = false;
  $('#memUpdRow').hidden = !m;
  $('#memParams').textContent = m ? paramText(m) : paramText(curParams());
  $('#memForm').hidden = false;
  f.namedItem('name').focus();
}
// ★ Memorizza in Ascolto: si passa alla scheda Memorie con il modulo già aperto
$('#btnMemSave').onclick = () => { $('[data-tab=tMem]').click(); openMemForm(null); };
$('#btnMemCancel').onclick = () => { $('#memForm').hidden = true; };
$('#memForm').onsubmit = async e => {
  e.preventDefault();
  const f = e.target.elements, mid = f.namedItem('mid').value;
  const body = { name: f.namedItem('name').value.trim(), note: f.namedItem('note').value.trim() };
  if (!mid || f.namedItem('upd').checked) Object.assign(body, curParams());
  const m = await api(mid ? 'PUT' : 'POST', mid ? `/api/memories/${mid}` : '/api/memories', body);
  const list = CFG.memories || (CFG.memories = []);
  const i = list.findIndex(x => x.id === m.id);
  if (i >= 0) list[i] = m; else list.push(m);
  $('#memForm').hidden = true; renderMemories();
  toast(`Memoria «${m.name}» salvata`, true);
};
// stesse bande dell'Ascolto; un valore diverso (banchi o memorie vecchie) si aggiunge all'elenco
function setSelBw(sel, bw) {
  const v = String(+bw);
  if (![...sel.options].some(o => o.value === v)) sel.add(new Option(`${v.replace('.', ',')} kHz`, v));
  sel.value = v;
}
function setBw(bw) { setSelBw($('#lBw'), bw); }
async function recallMemory(m) {
  const r = await api('POST', `/api/memories/${m.id}/recall`);
  CFG.listen = r.listen; CFG.decoder = r.decoder;
  $('#lFreq').value = (+m.freq_mhz).toFixed(5); $('#lMode').value = m.mode; setBw(m.bw_khz);
  syncControls(); fillSettings(); renderMemories();
}
/* ---------------- scansione delle memorie ---------------- */
function syncMemScan(s) {
  const on = s.state === 'memscan';
  $('#btnMsStart').disabled = on; $('#btnMsStop').disabled = !on;
  $('#msStatus').textContent = on && s.memscan
    ? `In scansione: ${s.memscan.name} (${s.memscan.i} di ${s.memscan.n})${s.memscan.paused ? ' · in pausa' : ''}` : '';
}
function fillMemScan() {
  const c = CFG.memscan || {};
  $('#msDwell').value = c.dwell_s ?? 30; $('#msResume').value = c.resume_s ?? 3;
}
async function saveMemScan() {
  const dwell = Math.max(0, +$('#msDwell').value || 0), resume = Math.max(0, +$('#msResume').value || 0);
  try { CFG.memscan = await api('PUT', '/api/config/memscan', { dwell_s: dwell, resume_s: resume }); } catch (_) { }
}
$('#msDwell').onchange = $('#msResume').onchange = saveMemScan;
/* memorie prioritarie */
function fillPrio() {
  const c = CFG.scan || {};
  $('#prOn').checked = c.priority ?? true; $('#prEvery').value = c.priority_s ?? 2; $('#prInHold').checked = !!c.priority_in_hold;
  renderPrio();
}
function renderPrio() {
  const pr = (CFG.memories || []).filter(m => m.priority);
  $('#prStatus').textContent = !pr.length ? 'Nessuna memoria prioritaria.'
    : `Prioritarie (${pr.length} di 5): ` + pr.map(m => `${m.name} ${(+m.freq_mhz).toFixed(4)}`).join(' · ')
      + (CFG.scan && CFG.scan.priority === false ? ' · controllo spento' : '');
}
async function savePrio() {
  const every = Math.min(30, Math.max(0.5, +$('#prEvery').value || 2));
  try { CFG.scan = await api('PUT', '/api/config/scan', { priority: $('#prOn').checked, priority_s: every, priority_in_hold: $('#prInHold').checked }); } catch (_) { }
  fillPrio();
}
$('#prOn').onchange = $('#prEvery').onchange = $('#prInHold').onchange = savePrio;
$('#btnMsStart').onclick = async () => { await saveMemScan(); await api('POST', '/api/memscan/start'); };
$('#btnMsStop').onclick = () => api('POST', '/api/stop');

function renderMemories() {
  const tb = $('#memTable tbody'); tb.innerHTML = '';
  // in ordine alfabetico per nome (maiuscole e accenti ignorati, numeri in ordine naturale)
  const list = [...(CFG.memories || [])].sort((a, b) =>
    (a.name || '').localeCompare(b.name || '', 'it', { sensitivity: 'base', numeric: true }) || a.freq_mhz - b.freq_mhz);
  $('#memTotal').textContent = list.length ? `(${list.length})` : '';
  renderPrio();
  if (!list.length) { tb.innerHTML = '<tr><td colspan="9" class="muted">Nessuna memoria: sintonizza una frequenza e premi ★ Memorizza.</td></tr>'; return; }
  const cur = STATUS && STATUS.freq ? STATUS.freq : null;
  for (const m of list) {
    const tr = document.createElement('tr');
    if (cur && Math.round(m.freq_mhz * 1e6) === cur && STATUS.mode === m.mode) tr.className = 'active';
    if (m.scan === false) tr.classList.add('mexcl');
    tr.innerHTML = `<td title="${esc(m.note || '')}">${esc(m.name)}${m.note ? ` <small class="muted">${esc(m.note)}</small>` : ''}</td>
      <td class="mono">${(+m.freq_mhz).toFixed(5)}</td><td>${MODE_LABEL[m.mode] || m.mode}</td>
      <td>${String(m.bw_khz).replace('.', ',')} kHz</td>
      <td>${m.auto_squelch ? 'auto' : String(m.squelch_db).replace('.', ',') + ' dB'}</td>
      <td>${isDigital(m.mode) ? SLOT_LABEL[m.dmr_slot] : '-'}</td>
      <td><button data-a="prio" class="prio${m.priority ? ' on' : ''}" title="${m.priority ? 'Prioritaria: clic per togliere' : 'Rendi prioritaria'}">⚑</button></td>
      <td><button data-a="scan" class="mscan${m.scan === false ? ' off' : ''}" title="${m.scan === false ? 'Esclusa dalla scansione delle memorie: clic per includerla' : 'Inclusa nella scansione delle memorie: clic per escluderla'}">${m.scan === false ? '⊘ Esclusa' : '✓ Inclusa'}</button></td>
      <td><button data-a="go" class="primary" title="Ascolta">▶</button> <button data-a="edit" title="Rinomina o aggiorna">✎</button> <button data-a="del" class="danger" title="Elimina">✕</button></td>`;
    $('[data-a=go]', tr).onclick = () => recallMemory(m);
    $('[data-a=scan]', tr).onclick = async () => {
      const nm = await api('PUT', `/api/memories/${m.id}`, { scan: m.scan === false });
      const i = CFG.memories.findIndex(x => x.id === nm.id); if (i >= 0) CFG.memories[i] = nm;
      renderMemories();
    };
    $('[data-a=prio]', tr).onclick = async () => {
      const nm = await api('PUT', `/api/memories/${m.id}`, { priority: !m.priority });
      const i = CFG.memories.findIndex(x => x.id === nm.id); if (i >= 0) CFG.memories[i] = nm;
      renderMemories();
    };
    $('[data-a=edit]', tr).onclick = () => openMemForm(m);
    $('[data-a=del]', tr).onclick = async () => {
      if (!confirm(`Eliminare la memoria «${m.name}»?`)) return;
      await api('DELETE', `/api/memories/${m.id}`);
      CFG.memories = CFG.memories.filter(x => x.id !== m.id); renderMemories();
    };
    tb.appendChild(tr);
  }
}
$$('.step').forEach(b => b.onclick = () => {
  const f = +$('#lFreq').value + (+b.dataset.step) / 1000;
  $('#lFreq').value = f.toFixed(5);
  if (STATUS.state === 'listen') listenTo(f);
});
$('#lFreq').addEventListener('keydown', e => { if (e.key === 'Enter') listenTo($('#lFreq').value); });
$('#lSq').oninput = e => { $('#lSqV').textContent = e.target.value; };
$('#lSlot').onchange = async e => { CFG.decoder = await api('PUT', '/api/config/decoder', { dmr_slot: e.target.value }); };
$('#lSq').onchange = async e => { CFG.listen = await api('PUT', '/api/config/listen', { squelch_db: +e.target.value }); };
$('#lSqAuto').onchange = async e => {
  CFG.listen = await api('PUT', '/api/config/listen', { auto_squelch: e.target.checked });
  syncControls(); fillSettings();
};
$('#btnStop').onclick = () => api('POST', '/api/stop');
$('#btnPause').onclick = () => api('POST', '/api/scan/pause');
$('#btnSkip').onclick = () => api('POST', '/api/scan/skip');
$('#btnLock').onclick = async () => {
  if (!STATUS.freq) return;
  const r = await api('POST', '/api/lockout', { freq_mhz: STATUS.freq / 1e6, add: true });
  CFG.lockout = r.lockout; renderLockout(); toast(`${fmtF(STATUS.freq)} esclusa dalla scansione`, true);
};

/* ---------------- scanner e banchi ---------------- */
$('#btnScan').onclick = () => api('POST', (STATUS.state === 'scan' || STATUS.state === 'hold' || STATUS.waiting) ? '/api/stop' : '/api/scan/start');
$('#digOnly').onchange = async e => {
  const on = e.target.checked;
  try {
    CFG.scan = await api('PUT', '/api/config/scan', { digital_only: on });
    toast(on ? 'Banchi AUTO: solo segnali digitali confermati dal decoder.' : 'Banchi AUTO: tutti i segnali, anche analogici.', true);
  } catch (_) { e.target.checked = !on; }
};
$('#skipMem').onchange = async e => {
  const on = e.target.checked;
  try {
    CFG.scan = await api('PUT', '/api/config/scan', { skip_memories: on });
    const n = (CFG.memories || []).length;
    toast(on ? `La scansione salta le ${n} frequenze memorizzate.` : 'La scansione include di nuovo le frequenze memorizzate.', true);
  } catch (_) { e.target.checked = !on; }
};
$('#autoScan').onchange = async e => {
  const on = e.target.checked;
  try {
    CFG.general = await api('PUT', '/api/config/general', { autoscan: on });
    $('#autoBadge').hidden = !on;
    toast(on ? 'Avvio automatico attivo: dopo ogni accensione Spectra scansiona e registra da solo.' : 'Avvio automatico disattivato.', true);
    if (on && STATUS.state === 'idle' && confirm('Avviare la scansione adesso?')) api('POST', '/api/scan/start');
  } catch (_) { e.target.checked = !on; }
};
$('#sThr').oninput = e => { $('#sThrV').textContent = e.target.value; };
$('#sThr').onchange = async e => { CFG.scan = await api('PUT', '/api/config/scan', { threshold_db: +e.target.value }); };

// banchi sempre in ordine alfabetico (senza distinguere maiuscole e accenti, "Banco 2" prima di "Banco 10")
const byName = (a, b) => a.name.localeCompare(b.name, 'it', { sensitivity: 'base', numeric: true });
function renderBanks() {
  const tb = $('#bankTable tbody'); tb.innerHTML = '';
  CFG.banks.sort(byName);
  for (const b of CFG.banks) {
    const tr = document.createElement('tr');
    const range = [b.start_mhz && b.end_mhz ? `${b.start_mhz.toFixed(5)} – ${b.end_mhz.toFixed(5)}` : '', b.freqs.length ? `${b.freqs.length} freq. singole` : ''].filter(Boolean).join(' + ');
    tr.innerHTML = `<td><input type="checkbox" ${b.enabled ? 'checked' : ''} data-k="enabled"></td>
      <td>${esc(b.name)}</td><td class="mono">${range}</td><td>${Math.abs(b.step_khz - 25 / 3) < 1e-6 ? '8,33 (25/3)' : String(+b.step_khz.toFixed(3)).replace('.', ',')} kHz</td><td>${+b.bw_khz.toFixed(2)} kHz</td>
      <td>${MODE_LABEL[b.mode]}</td><td><input type="checkbox" ${b.listen ? 'checked' : ''} data-k="listen"></td>
      <td><button data-a="edit">Modifica</button> <button data-a="del" class="danger">✕</button></td>`;
    $$('input[data-k]', tr).forEach(cb => cb.onchange = async () => {
      const nb = await api('PUT', `/api/banks/${b.id}`, { ...b, [cb.dataset.k]: cb.checked });
      Object.assign(b, nb);
    });
    $('[data-a=edit]', tr).onclick = () => editBank(b);
    $('[data-a=del]', tr).onclick = async () => {
      if (!confirm(`Eliminare il banco "${b.name}"?`)) return;
      await api('DELETE', `/api/banks/${b.id}`); CFG.banks = CFG.banks.filter(x => x.id !== b.id); renderBanks(); fillBankFilter();
    };
    tb.appendChild(tr);
  }
}
function editBank(b) {
  const f = $('#bankForm').elements;
  f.namedItem('id').value = b ? b.id : ''; f.namedItem('name').value = b ? b.name : '';
  f.start_mhz.value = b && b.start_mhz ? b.start_mhz : ''; f.end_mhz.value = b && b.end_mhz ? b.end_mhz : '';
  f.step_khz.value = b ? b.step_khz : 12.5; setSelBw(f.bw_khz, b ? b.bw_khz : 12.5);
  f.mode.value = b ? b.mode : 'AUTO'; f.freqs.value = b ? b.freqs.join(', ') : '';
  f.enabled.checked = b ? b.enabled : true; f.listen.checked = b ? b.listen : true;
  $('#bankFormTitle').textContent = b ? `✎ Modifica "${b.name}"` : '＋ Nuovo banco';
  $('#bankFormBox').open = true; f.namedItem('name').focus();
}
$('#bankCancel').onclick = () => { editBank(null); $('#bankFormBox').open = false; };
$('#bankForm').onsubmit = async e => {
  e.preventDefault();
  const f = e.target.elements, bid = f.namedItem('id').value;
  const body = {
    name: f.namedItem('name').value, start_mhz: +f.start_mhz.value || 0, end_mhz: +f.end_mhz.value || 0,
    step_khz: +f.step_khz.value, bw_khz: +f.bw_khz.value, mode: f.mode.value,
    freqs: f.freqs.value.split(/[,;\s]+/).map(s => s.trim().replace(',', '.')).filter(Boolean).map(Number).filter(x => !isNaN(x)),
    enabled: f.enabled.checked, listen: f.listen.checked,
  };
  const nb = bid ? await api('PUT', `/api/banks/${bid}`, body) : await api('POST', '/api/banks', body);
  const i = CFG.banks.findIndex(x => x.id === nb.id);
  if (i >= 0) CFG.banks[i] = nb; else CFG.banks.push(nb);
  renderBanks(); fillBankFilter(); editBank(null); $('#bankFormBox').open = false; toast('Banco salvato', true);
};

const liveHits = [];
function addLiveHit(m) {
  liveHits.unshift(m); if (liveHits.length > 60) liveHits.pop();
  const ul = $('#liveHits'); ul.innerHTML = '';
  for (const h of liveHits) {
    const li = document.createElement('li');
    li.innerHTML = `<span class="t">${fmtT(h.ts)}</span><a class="f">${fmtF(h.freq)}</a><span>${esc(h.bank)}</span><span>${h.snr} dB</span><button>⛔</button>`;
    $('a', li).onclick = () => listenTo(h.freq / 1e6);
    $('button', li).title = 'Escludi'; $('button', li).onclick = () => lockout(h.freq / 1e6, true);
    ul.appendChild(li);
  }
}
async function lockout(fmhz, add) {
  const r = await api('POST', '/api/lockout', { freq_mhz: fmhz, add }); CFG.lockout = r.lockout; renderLockout();
}
function renderLockout() {
  loadSpurs(false);
  const ul = $('#lockList'); ul.innerHTML = CFG.lockout.length ? '' : '<li class="muted">nessuna</li>';
  for (const f of CFG.lockout) {
    const li = document.createElement('li');
    li.innerHTML = `<span class="mono">${fmtF(f)}</span><button>Riattiva</button>`;
    $('button', li).onclick = () => lockout(f / 1e6, false);
    ul.appendChild(li);
  }
}
/* spurie escluse da Spectra (portanti fisse non modulate) */
let lastSpurs = '';
async function loadSpurs(force) {
  let r; try { r = await api('GET', '/api/spurs'); } catch (_) { return; }
  const k = JSON.stringify(r.items.map(x => x.freq)); if (!force && k === lastSpurs) return; lastSpurs = k;
  const ul = $('#spurList');
  ul.innerHTML = r.items.length ? '' : `<li class="muted">${r.on ? 'nessuna' : 'riconoscimento spento'}</li>`;
  for (const x of r.items) {
    const li = document.createElement('li');
    li.innerHTML = `<span class="mono" title="Livello ${x.level} dB, larghezza ${(x.width / 1000).toFixed(1).replace('.', ',')} kHz">${fmtF(x.freq)}</span> <button title="Torna normale (se è ancora una portante fissa verrà riconosciuta di nuovo)">Ripristina</button><button title="Esclusione permanente, come «Escludi»">Escludi per sempre</button>`;
    const [b1, b2] = $$('button', li);
    b1.onclick = async () => { await api('POST', '/api/spurs/forget', { freq: x.freq }); loadSpurs(true); };
    b2.onclick = async () => { await api('POST', '/api/spurs/lock', { freq: x.freq }); CFG.lockout = [...new Set([...CFG.lockout, x.freq])].sort((a, b) => a - b); renderLockout(); loadSpurs(true); };
    ul.appendChild(li);
  }
}
setInterval(() => { if ($('#spurList').offsetParent) loadSpurs(false); }, 10000);
let lastSkips = '';
function renderSkips(list) {
  const k = list.join(','); if (k === lastSkips) return; lastSkips = k;
  $('#skipList').innerHTML = list.length ? list.map(f => `<li class="mono">${fmtF(f)}</li>`).join('') : '<li class="muted">nessuna</li>';
}
$('#btnLockAdd').onclick = () => { const v = +$('#lockFreq').value; if (v) { lockout(v, true); $('#lockFreq').value = ''; } };
$('#btnClearSkip').onclick = () => api('POST', '/api/scan/clearskip');

/* ---------------- registro ---------------- */
function logQuery() {
  const p = new URLSearchParams();
  if ($('#fBank').value) p.set('bank', $('#fBank').value);
  if ($('#fHours').value) p.set('hours', $('#fHours').value);
  if ($('#fQ').value.trim()) p.set('q', $('#fQ').value.trim());
  return p;
}
function fillBankFilter() {
  const cur = $('#fBank').value;
  $('#fBank').innerHTML = '<option value="">tutti</option>' + [...CFG.banks].sort(byName).map(b => `<option>${esc(b.name)}</option>`).join('');
  $('#fBank').value = cur;
}
$('#fQ').addEventListener('keydown', e => { if (e.key === 'Enter') loadLog(); });

// chi trasmette e su quale talkgroup, dalle chiamate digitali della sessione (o dalle info del decoder)
function whoText(r) {
  const one = c => {
    const tg = c.tg ? `TG ${esc(c.tg)}${c.tg_name ? ' ' + esc(c.tg_name) : ''}` : '';
    const who = c.who || c.callsign || c.call || (c.src ? 'ID ' + c.src : '');
    const tn = c.tones ? `<span class="tones">${esc(c.tones)}</span>` : '';
    return [esc(who), tg, tn].filter(Boolean).join(' · ') + (c.enc ? ' <span class="muted">cifrata</span>' : '');
  };
  const list = (r.calls && r.calls.length ? r.calls : (r.info && (r.info.tg || r.info.src || r.info.call) ? [r.info] : []))
    .map(one).filter(Boolean);
  return list.slice(0, 3).join('<br>') + (list.length > 3 ? ` <span class="muted">+${list.length - 3}</span>` : '');
}

// registro raggruppato per frequenza: una riga per frequenza, con i passaggi e «di nuovo» quando torna
let GROUPED = true;
try { GROUPED = localStorage.getItem('spectra.logGrouped') !== '0'; } catch (_) { }
$('#fGroup').checked = GROUPED;
$('#fGroup').onchange = () => { GROUPED = $('#fGroup').checked; try { localStorage.setItem('spectra.logGrouped', GROUPED ? '1' : '0'); } catch (_) { } loadLog(); };
const LOG_SEEN = {};            // frequenza -> ultimo passaggio già mostrato
const OPEN_GROUPS = new Set();  // frequenze con i passaggi aperti
const AGAIN_S = 600;            // «di nuovo» resta per 10 minuti dall'ultimo passaggio
const fmtHM = t => new Date(t * 1000).toLocaleTimeString('it-IT', { hour: '2-digit', minute: '2-digit' });
function logActions(tr, r, mode) {
  const c0 = (r.calls || [])[0] || {};
  $('a.f', tr).onclick = $('button.play', tr).onclick = () => listenTo(r.freq / 1e6, mode || 'AUTO');
  $('button.mem', tr).onclick = () => memorizeFreq({
    freq: r.freq, bank: r.bank, mode,
    slot: ['1', '2'].includes(String(c0.slot)) ? String(c0.slot) : '',
    name: c0.tg_name ? `${c0.tg_name} ${fmtF(r.freq)}` : '',
  });
}
async function loadLogGrouped() {
  $('#logTable thead').innerHTML = '<tr><th>Ultimo passaggio</th><th>Frequenza</th><th>Banco</th><th>Passaggi</th><th>Durata</th><th>Modo</th><th>Chi / talkgroup</th><th>SNR max</th><th></th></tr>';
  const s = await api('GET', '/api/sessions/grouped?limit=300&' + logQuery());
  $('#logTotal').textContent = `(${s.freqs} frequenze, ${s.total} passaggi${s.freqs > s.items.length ? ', mostrate ' + s.items.length : ''})`;
  const tb = $('#logTable tbody');
  tb.innerHTML = s.items.length ? '' : '<tr><td colspan="9" class="muted">Nessun segnale nel periodo scelto</td></tr>';
  const now = Date.now() / 1000;
  for (const r of s.items) {
    const mode = r.mode && MODES.includes(r.mode) && r.mode !== 'AUTO' ? r.mode : '';
    const recent = now - r.last_ts < AGAIN_S;
    const changed = LOG_SEEN[r.freq] !== undefined && r.last_ts > LOG_SEEN[r.freq];
    LOG_SEEN[r.freq] = r.last_ts;
    const badge = recent ? (r.n > 1 ? `<span class="tag again">di nuovo ${fmtHM(r.last_ts)}</span>` : '<span class="tag new">nuovo</span>') : '';
    const tr = document.createElement('tr');
    tr.className = 'grp' + (changed ? ' flash' : '');
    tr.innerHTML = `<td class="mono">${fmtDT(r.last_ts)} ${badge}</td><td><a class="f">${fmtF(r.freq)}</a></td><td>${esc(r.bank)}</td>
      <td class="nowrap">${r.n > 1 ? `<button class="exp" title="Mostra i passaggi">×${r.n} ${OPEN_GROUPS.has(r.freq) ? '▴' : '▾'}</button><br><small class="muted">dal ${fmtDT(r.first_ts)}</small>` : '1'}</td>
      <td>${fmtDur(r.last_duration)}${r.n > 1 ? `<br><small class="muted">totale ${fmtDur(r.total_s)}</small>` : ''}</td>
      <td>${esc(MODE_LABEL[r.mode] || r.mode || '')}</td>
      <td class="mono">${whoText(r)}${r.listened ? '' : '<span class="muted">solo rilevato</span>'}</td><td>${r.max_snr} dB</td>
      <td class="nowrap"><button class="play" title="Ascolta">▶</button> ${memButton(r.freq)}</td>`;
    logActions(tr, r, mode);
    tb.appendChild(tr);
    const exp = $('button.exp', tr);
    if (exp) exp.onclick = () => { OPEN_GROUPS.has(r.freq) ? OPEN_GROUPS.delete(r.freq) : OPEN_GROUPS.add(r.freq); loadLog(); };
    if (r.n > 1 && OPEN_GROUPS.has(r.freq)) {
      const sub = await api('GET', `/api/sessions?limit=100&${logQuery()}&freq_mhz=${r.freq / 1e6}`);
      for (const x of sub.items) {
        const t2 = document.createElement('tr');
        t2.className = 'sub';
        t2.innerHTML = `<td class="mono">↳ ${fmtDT(x.start_ts)}</td><td></td><td>${esc(x.bank)}</td><td></td><td>${fmtDur(x.duration)}</td>
          <td>${esc(MODE_LABEL[x.mode] || x.mode || '')}</td><td class="mono">${whoText(x)}${x.listened ? '' : '<span class="muted">solo rilevato</span>'}</td><td>${x.max_snr} dB</td><td></td>`;
        tb.appendChild(t2);
      }
      if (sub.total > sub.items.length) {
        const t3 = document.createElement('tr'); t3.className = 'sub';
        t3.innerHTML = `<td colspan="9" class="muted">↳ … altri ${sub.total - sub.items.length} passaggi più vecchi</td>`; tb.appendChild(t3);
      }
    }
  }
}
async function loadLog() {
  if (GROUPED) { await loadLogGrouped(); loadRecUsage(); return; }
  $('#logTable thead').innerHTML = '<tr><th>Ora</th><th>Frequenza</th><th>Banco</th><th>Durata</th><th>Modo</th><th>Chi / talkgroup</th><th>SNR</th><th></th></tr>';
  const s = await api('GET', '/api/sessions?limit=300&' + logQuery());
  $('#logTotal').textContent = `(${s.total}${s.total > s.items.length ? ', mostrati ' + s.items.length : ''})`;
  const tb = $('#logTable tbody');
  tb.innerHTML = s.items.length ? '' : '<tr><td colspan="8" class="muted">Nessun segnale nel periodo scelto</td></tr>';
  for (const r of s.items) {
    const mode = r.mode && MODES.includes(r.mode) && r.mode !== 'AUTO' ? r.mode : '';
    const tr = document.createElement('tr');
    tr.innerHTML = `<td class="mono">${fmtDT(r.start_ts)}</td><td><a class="f">${fmtF(r.freq)}</a></td><td>${esc(r.bank)}</td>
      <td>${fmtDur(r.duration)}</td><td>${esc(MODE_LABEL[r.mode] || r.mode || '')}</td>
      <td class="mono">${whoText(r)}${r.listened ? '' : '<span class="muted">solo rilevato</span>'}</td><td>${r.max_snr} dB</td>
      <td class="nowrap"><button class="play" title="Ascolta">▶</button> ${memButton(r.freq)}</td>`;
    logActions(tr, r, mode);
    tb.appendChild(tr);
  }
  loadRecUsage();
}
function loadRecUsage() {
  api('GET', '/api/calls?limit=1').then(r => {
    const u = r.recording; $('#recUsage').textContent = u && u.bytes ? `Registrazioni audio: ${fmtSize(u.bytes)} su ${u.max_mb} MB` : '';
  }).catch(() => {});
}
// memoria già salvata su questa frequenza (entro 50 Hz)
function memoryAt(hz) {
  return (CFG.memories || []).find(m => Math.abs(m.freq_mhz * 1e6 - hz) < 50);
}
// banco che contiene la frequenza (intervallo o elenco), per banda e modo
function bankFor(hz) {
  const f = hz / 1e6;
  return (CFG.banks || []).find(b => (b.freqs && b.freqs.length) ? b.freqs.some(x => Math.abs(x - f) < 5e-5)
    : (b.start_mhz <= f + 5e-5 && f - 5e-5 <= b.end_mhz));
}
async function memorizeFreq(o) {
  const old = memoryAt(o.freq);
  if (old && !confirm(`${fmtF(o.freq)} è già nelle memorie come «${old.name}». Salvarla di nuovo?`)) return;
  const bank = (CFG.banks || []).find(b => b.name === o.bank) || bankFor(o.freq);
  const mode = o.mode && MODES.includes(o.mode) ? o.mode : (bank && MODES.includes(bank.mode) ? bank.mode : 'AUTO');
  const proposto = o.name || (bank ? `${bank.name} ${fmtF(o.freq)}` : fmtF(o.freq));
  const name = prompt(`Nome della memoria per ${fmtF(o.freq)}:`, proposto);
  if (name === null) return;
  const L = CFG.listen || {};
  const m = await api('POST', '/api/memories', {
    name: name.trim() || proposto, freq_mhz: o.freq / 1e6, mode, bw_khz: bank ? bank.bw_khz : 12.5,
    squelch_db: L.squelch_db ?? 8, auto_squelch: !!L.auto_squelch, dmr_slot: o.slot || 'both', note: 'dal registro',
  });
  (CFG.memories || (CFG.memories = [])).push(m);
  renderMemories(); loadLog();
  toast(`Memoria «${m.name}» salvata`, true);
}
function memButton(hz) {
  const mem = memoryAt(hz);
  return `<button class="mem${mem ? ' saved' : ''}" title="${mem ? 'Già nelle memorie: ' + esc(mem.name) : 'Salva questa frequenza nelle memorie'}">${mem ? '★ Memorizzata' : '☆ Memorizza'}</button>`;
}
$('#btnRefresh').onclick = loadLog;
['#fBank', '#fHours'].forEach(s => $(s).onchange = loadLog);
$('#btnCsv').onclick = () => { location.href = '/api/sessions.csv?' + logQuery(); };
$('#btnClear').onclick = async () => { if (confirm('Cancellare tutto il registro (sessioni, chiamate e registrazioni audio)?')) { await api('DELETE', '/api/sessions'); loadLog(); } };
let logTimer = null;

/* ---------------- impostazioni ---------------- */
function getPath(o, p) { return p.split('.').reduce((a, k) => a == null ? a : a[k], o); }
let RX = {};
function fillReceiver() {
  const sel = $('#devModel'), cur = (CFG.device && CFG.device.type) || 'rtl_generic';
  if (!sel.options.length) sel.innerHTML = Object.entries(RX).map(([k, r]) => `<option value="${k}">${esc(r.label)}</option>`).join('');
  sel.value = cur;
  const r = RX[cur] || {};
  $('#devNote').textContent = r.note || '';
  $$('.rx-bias').forEach(e => e.hidden = !r.bias_tee);
  $$('.rx-rate').forEach(e => e.hidden = r.driver !== 'airspy');
  const scanRate = $('[name="scan.sample_rate"]'); if (scanRate) scanRate.closest('label').hidden = r.driver === 'airspy';
  const agc = $('[name="device.agc_max_db"]');
  if (agc) {
    agc.max = r.driver === 'airspy' ? 42 : 49.6;
    agc.step = r.driver === 'airspy' ? 2 : 0.1;
    agc.closest('label').firstChild.textContent = r.driver === 'airspy'
      ? 'Guadagno automatico massimo (dB ≈, 2 per passo di linearità)' : 'Guadagno automatico massimo (dB)';
  }
}
$('#devModel').onchange = async e => {
  const t = e.target.value, prev = CFG.device.type || 'rtl_generic';
  if (t === prev) return;
  if (!confirm(`Passare a ${RX[t].label}? Le impostazioni di ${RX[prev].label} restano salvate nel suo profilo; ascolto e scansione si fermano e il ricevitore viene riaperto.`)) { e.target.value = prev; return; }
  try {
    const r = await api('POST', '/api/device/model', { type: t });
    CFG.device = r.device; CFG.scan = r.scan;
    fillSettings(); toast(`Ricevitore: ${RX[t].label}`, true);
  } catch (_) { e.target.value = prev; }
};
function fillSettings() {
  fillReceiver();
  for (const el of $$('form.setform [name]')) {
    const v = getPath(CFG, el.name);
    if (el.type === 'checkbox') el.checked = !!v;
    else el.value = Array.isArray(v) ? v.join(' ') : (v ?? '');
  }
}
$('#setForm').onsubmit = $('#setForm2').onsubmit = async e => {
  e.preventDefault();
  const out = { device: {}, scan: {}, listen: {}, decoder: { mode_args: {} }, recording: {} };
  for (const el of $$('form.setform [name]')) {
    if (el.closest('label') && el.closest('label').hidden) continue;     // campi che non valgono per questo ricevitore
    const parts = el.name.split('.'); let v = el.type === 'checkbox' ? el.checked : el.value.trim();
    if (parts[0] === 'decoder' && (parts[1] === 'extra_args' || parts[1] === 'mode_args')) v = v ? v.split(/\s+/) : [];
    if (parts.length === 3) out[parts[0]][parts[1]][parts[2]] = v; else out[parts[0]][parts[1]] = v;
  }
  out.decoder.mode_args = { ...CFG.decoder.mode_args, ...out.decoder.mode_args };
  try {
    for (const sec of ['device', 'scan', 'listen', 'decoder', 'recording']) CFG[sec] = await api('PUT', `/api/config/${sec}`, out[sec]);
    syncControls(); toast('Impostazioni salvate', true);
  } catch (_) { }
};
function syncControls() {
  $('#lSlot').value = (CFG.decoder && CFG.decoder.dmr_slot) || 'both';
  $('#ridAuto').value = String((CFG.radioid && CFG.radioid.auto_days) || 0);
  $('#ridUrl').value = (CFG.radioid && CFG.radioid.url) || 'https://radioid.net/static/user.csv';
  $('#lSq').value = CFG.listen.squelch_db; $('#lSqV').textContent = CFG.listen.squelch_db;
  $('#lSqAuto').checked = !!CFG.listen.auto_squelch; $('#lSq').disabled = !!CFG.listen.auto_squelch;
  $('#sThr').value = CFG.scan.threshold_db; $('#sThrV').textContent = CFG.scan.threshold_db;
}

/* ---------------- backup e ripristino ---------------- */
$('#btnBackup').onclick = () => { location.href = '/api/backup?log=' + ($('#bkLog').checked ? '1' : '0'); };
$('#btnRestore').onclick = async () => {
  const file = $('#rsFile').files[0];
  if (!file) { toast('Scegli prima il file di backup'); return; }
  let data;
  try { data = JSON.parse(await file.text()); } catch (_) { toast('Il file non è un backup valido'); return; }
  if (data.format !== 'spectra-backup' || !data.config) { toast('Il file non è un backup di Spectra'); return; }
  const nb = (data.config.banks || []).length, nl = (data.config.lockout || []).length;
  const ns = Array.isArray(data.sessions) ? data.sessions.length : null;
  const withLog = $('#rsLog').checked && ns !== null;
  const msg = `Backup del ${data.created_text || '?'}\n${nb} banchi, ${nl} frequenze escluse` +
    (ns !== null ? `, ${ns} sessioni nel registro` : ', registro non incluso') +
    `\n\nSostituire la configurazione attuale${withLog ? ' e il registro' : ''}?`;
  if (!confirm(msg)) return;
  const r = await api('POST', '/api/restore', { backup: data, restore_log: withLog });
  await loadState();
  toast(`Ripristino completato: ${r.banks} banchi, ${r.lockout} esclusioni` + (r.sessions != null ? `, ${r.sessions} sessioni` : ''), true);
  $('#rsFile').value = '';
};

/* ---------------- alias e database ID ---------------- */
function renderAliases() {
  const tb = $('#aliasTable tbody');
  const list = CFG.aliases || [];
  tb.innerHTML = list.length ? '' : '<tr><td colspan="5" class="muted">Nessun alias</td></tr>';
  for (const a of list) {
    const tr = document.createElement('tr');
    tr.innerHTML = `<td>${a.kind === 'tg' ? 'Talkgroup' : 'ID radio'}</td><td class="mono">${a.number}</td><td>${esc(a.name)}</td>
      <td><input type="checkbox" ${a.ignore ? 'checked' : ''}></td><td><button data-a="edit">Modifica</button> <button class="danger" data-a="del">✕</button></td>`;
    $('input', tr).onchange = async e => { await api('POST', '/api/aliases', { ...a, ignore: e.target.checked }); a.ignore = e.target.checked; };
    $('[data-a=edit]', tr).onclick = () => { const f = $('#aliasForm').elements; f.namedItem('kind').value = a.kind; f.namedItem('number').value = a.number; f.namedItem('name').value = a.name; f.namedItem('ignore').checked = a.ignore; f.namedItem('name').focus(); };
    $('[data-a=del]', tr).onclick = async () => { await api('DELETE', `/api/aliases/${a.kind}/${a.number}`); CFG.aliases = CFG.aliases.filter(x => x !== a); renderAliases(); };
    tb.appendChild(tr);
  }
}
$('#aliasForm').onsubmit = async e => {
  e.preventDefault();
  const f = e.target.elements;
  const a = await api('POST', '/api/aliases', { kind: f.namedItem('kind').value, number: +f.namedItem('number').value, name: f.namedItem('name').value, ignore: f.namedItem('ignore').checked });
  CFG.aliases = (CFG.aliases || []).filter(x => !(x.kind === a.kind && x.number === a.number)).concat([a]).sort((x, y) => x.kind.localeCompare(y.kind) || x.number - y.number);
  renderAliases(); e.target.reset();
};
$('#btnAliasCsv').onclick = () => { location.href = '/api/aliases.csv'; };
$('#btnAliasImport').onclick = async () => {
  const file = $('#aliasFile').files[0]; if (!file) { toast('Scegli prima un file CSV'); return; }
  const r = await api('POST', '/api/aliases/import', { text: await file.text(), kind: $('#aliasKind').value, replace: $('#aliasReplace').checked });
  CFG.aliases = await api('GET', '/api/aliases'); renderAliases();
  toast(`Importati ${r.imported} alias${r.skipped ? `, ${r.skipped} righe non valide` : ''}`, true);
};
async function refreshRid() {
  const st = await api('GET', '/api/radioid');
  $('#ridStatus').textContent = st.busy ? 'Aggiornamento in corso…' :
    st.count ? `${st.count.toLocaleString('it-IT')} ID · aggiornato il ${fmtDT(st.updated)}` : 'Database non ancora scaricato';
  $('#btnRidUpdate').disabled = !!st.busy;
}
$('#btnRidUpdate').onclick = async () => { await api('POST', '/api/radioid/update'); refreshRid(); };
$('#ridUrl').onchange = async e => {
  const v = e.target.value.trim() || 'https://radioid.net/static/user.csv';
  CFG.radioid = await api('PUT', '/api/config/radioid', { url: v }); e.target.value = v; toast('Indirizzo salvato', true);
};
$('#ridAuto').onchange = async e => { CFG.radioid = await api('PUT', '/api/config/radioid', { auto_days: +e.target.value }); };
$('#btnRidTest').onclick = async () => {
  const id = $('#ridTest').value; if (!id) return;
  const st = await api('GET', '/api/radioid?id=' + encodeURIComponent(id));
  const r = st.lookup;
  $('#ridResult').textContent = r ? `${r.callsign} · ${r.name}${r.loc ? ' · ' + r.loc : ''}` : 'ID non trovato';
};
async function loadLearned() {
  const list = await api('GET', '/api/learned');
  const ul = $('#learnedList'); ul.innerHTML = list.length ? '' : '<li class="muted">ancora nessuna</li>';
  for (const m of list) {
    const li = document.createElement('li');
    li.innerHTML = `<a class="f">${fmtF(m.freq)}</a><span>${esc(MODE_LABEL[m.mode] || m.mode)}</span><span class="muted">${m.hits} chiamate</span><button title="Dimentica">✕</button>`;
    $('a', li).onclick = () => listenTo(m.freq / 1e6, 'AUTO');
    $('button', li).onclick = async () => { await api('DELETE', `/api/learned/${m.freq}`); loadLearned(); };
    ul.appendChild(li);
  }
}

/* ---------------- ACARS ---------------- */
// significato delle label ACARS più comuni
const ACARS_LABELS = {
  '_d': 'risposta generica / nessuna informazione', 'Q0': 'test del collegamento', 'SQ': 'squitter della stazione di terra',
  'H1': 'messaggio da/per un terminale di bordo', 'SA': 'avviso sul mezzo di comunicazione', '5Z': 'messaggio della compagnia',
  '80': 'messaggio della compagnia', 'A6': 'richiesta ADS-C', 'B6': 'rapporto ADS-C', 'AA': 'CPDLC da terra', 'BA': 'CPDLC dall\'aereo',
  'RA': 'messaggio per la stampante di bordo', 'C1': 'messaggio per la cabina',
};
const labelDesc = l => ACARS_LABELS[l] || (l && l[0] === 'Q' ? 'evento di volo (OOOI) o rapporto' : '');
let acarsTimer = null;
function acarsQuery() {
  const p = new URLSearchParams();
  if ($('#acHours').value) p.set('hours', $('#acHours').value);
  if ($('#acQ').value.trim()) p.set('q', $('#acQ').value.trim());
  if ($('#acLabel').value.trim()) p.set('label', $('#acLabel').value.trim());
  return p;
}
function acarsRow(m, isNew) {
  const tr = document.createElement('tr'); if (isNew) tr.className = 'new';
  const lab = m.label ? `<span title="${esc(labelDesc(m.label))}">${esc(m.label)}</span>` : '';
  tr.innerHTML = `<td class="mono">${fmtDT(m.ts)}</td><td class="mono">${m.freq ? (m.freq / 1e6).toFixed(3) : ''}</td>
    <td>${m.level != null ? m.level : ''}</td><td class="mono"><a class="f">${esc(m.tail || '')}</a></td><td class="mono">${esc(m.flight || '')}</td>
    <td>${lab}<div class="muted" style="font-size:11px">${esc(labelDesc(m.label))}</div></td><td class="txt">${esc(m.text || '')}</td>`;
  if (m.tail) $('a', tr).onclick = () => { $('#acQ').value = m.tail; loadAcars(); };
  return tr;
}
async function loadAcars() {
  const r = await api('GET', '/api/acars?limit=300&' + acarsQuery());
  $('#acTotal').textContent = `(${r.total}${r.total > r.items.length ? ', mostrati ' + r.items.length : ''})`;
  if (!r.available) $('#acStatus').textContent = 'acarsdec non è installato: esegui di nuovo install.sh.';
  const tb = $('#acTable tbody'); tb.innerHTML = r.items.length ? '' : '<tr><td colspan="7" class="muted">Nessun messaggio nel periodo</td></tr>';
  for (const m of r.items) tb.appendChild(acarsRow(m, false));
  const tp = $('#acPlanes tbody'); tp.innerHTML = r.aircraft.length ? '' : '<tr><td colspan="4" class="muted">nessuno</td></tr>';
  for (const a of r.aircraft) {
    const tr = document.createElement('tr');
    tr.innerHTML = `<td class="mono"><a class="f">${esc(a.tail)}</a></td><td class="mono">${esc((a.flights || '').split(',').slice(0, 3).join(' '))}</td><td>${a.msgs}</td><td class="mono">${fmtT(a.last_ts)}</td>`;
    $('a', tr).onclick = () => { $('#acQ').value = a.tail; loadAcars(); };
    tp.appendChild(tr);
  }
}
function addAcars(m) {
  if (!$('#tAcars').classList.contains('active')) return;
  const q = $('#acQ').value.trim().toUpperCase(), lab = $('#acLabel').value.trim();
  if (q && ![m.tail, m.flight, m.text].some(x => (x || '').toUpperCase().includes(q))) return;
  if (lab && m.label !== lab) return;
  const tb = $('#acTable tbody');
  if (tb.querySelector('td.muted')) tb.innerHTML = '';
  tb.insertBefore(acarsRow(m, true), tb.firstChild);
  while (tb.children.length > 300) tb.lastChild.remove();
}
const acBuf = [];
function acarsLog(l) {
  acBuf.push(`${new Date().toLocaleTimeString('it-IT')}  ${l}`); if (acBuf.length > 200) acBuf.shift();
  const pre = $('#acLog'); pre.textContent = acBuf.join('\n'); pre.scrollTop = pre.scrollHeight;
}
$('#btnAcars').onclick = () => api('POST', STATUS.state === 'acars' ? '/api/acars/stop' : '/api/acars/start');
$('#acFreqs').onchange = async e => {
  const fl = e.target.value.split(/[\s;]+|,(?=\s*\d{3}[.,])/).map(x => x.trim().replace(',', '.')).filter(Boolean).map(Number);
  try {
    CFG.acars = await api('PUT', '/api/config/acars', { freqs: fl });
    toast('Frequenze ACARS salvate' + (STATUS.state === 'acars' ? ': riavvia l\'ACARS per applicarle' : ''), true);
  } catch (_) { }
  syncAcars();
};
$('#acDown').onchange = async e => { CFG.acars = await api('PUT', '/api/config/acars', { downlink_only: e.target.checked }); };
$('#acAuto').onchange = async e => {
  CFG.acars = await api('PUT', '/api/config/acars', { autostart: e.target.checked });
  toast(e.target.checked ? "All'accensione partirà l'ACARS (ha la precedenza sulla scansione automatica)." : 'ACARS automatico disattivato.', true);
};
$('#btnAcRefresh').onclick = loadAcars;
['#acHours', '#acLabel'].forEach(s => $(s).onchange = loadAcars);
$('#acQ').addEventListener('keydown', e => { if (e.key === 'Enter') loadAcars(); });
$('#btnAcCsv').onclick = () => { location.href = '/api/acars.csv?' + acarsQuery(); };
$('#btnAcClear').onclick = async () => { if (confirm('Cancellare tutti i messaggi ACARS?')) { await api('DELETE', '/api/acars'); loadAcars(); } };
function syncAcars() {
  const a = CFG.acars || {};
  $('#acFreqs').value = (a.freqs || []).map(x => (+x).toFixed(3)).join(' ');
  $('#acDown').checked = !!a.downlink_only; $('#acAuto').checked = !!a.autostart;
}

$('#btnAfcApply').onclick = async (e) => {
  const ppm = +e.target.dataset.ppm;
  CFG.device = await api('POST', '/api/calibrate/apply', { ppm });
  fillSettings();
  toast(`Correzione PPM impostata a ${ppm}`, true);
  $('#afcSug').hidden = true;
};

/* ---------------- rete Wi-Fi e hotspot ---------------- */
async function loadNet() {
  const r = await api('GET', '/api/net');
  if (!r.available) { $('#netStatus').textContent = 'Stato della rete non disponibile (NetworkManager assente).'; return; }
  const wifi = r.active.filter(a => a.type.includes('wireless') && a.name !== 'spectra-hotspot');
  const eth = r.active.filter(a => a.type.includes('ethernet'));
  const parts = [];
  if (r.hotspot) parts.push(`Hotspot «${r.hotspot_ssid || 'Spectra'}» attivo · dal telefono: http://${r.hotspot_ip}`);
  if (wifi.length) parts.push(`Wi-Fi di casa: ${wifi.map(w => w.name).join(', ')}`);
  if (eth.length) parts.push('Cavo di rete collegato');
  if (r.ips.length) parts.push(`indirizzi ${r.ips.join(' ')}`);
  parts.push(r.time_synced ? 'ora sincronizzata via Internet' : 'ora presa dal telefono (senza Internet)');
  if (!r.hotspot_configured) parts.push('hotspot non configurato');
  $('#netStatus').textContent = parts.join(' · ');
  if (r.hotspot_ssid && document.activeElement !== $('#hsName')) $('#hsName').value = r.hotspot_ssid;
}
$('#btnHs').onclick = async () => {
  const name = $('#hsName').value.trim(), password = $('#hsPw').value;
  if (password && password.length < 8) { toast('La password deve avere almeno 8 caratteri'); return; }
  const r = await api('POST', '/api/net/hotspot', { name, password });
  $('#hsPw').value = ''; toast(r.msg || 'Hotspot aggiornato', true); loadNet();
};
async function syncTime() {
  try {
    const r = await api('POST', '/api/time', { epoch: Date.now() / 1000 });
    if (r.adjusted) toast("Ora del Raspberry aggiornata dall'ora del telefono", true);
  } catch (_) { }
}

/* ---------------- archivio dati e backup automatici ---------------- */
function renderStorage(st) {
  if (!st) return;
  const u = $('#usbBadge');
  u.className = 'usbicon ' + (st.on_usb ? 'on' : 'off');
  u.title = st.on_usb ? `Chiavetta dati in uso (${st.dir})` : 'Chiavetta dati assente: registro e audio vanno sulla scheda SD';
  const gb = mb => (mb / 1024).toFixed(1).replace('.', ',') + ' GB';
  $('#dataStatus').textContent = st.on_usb
    ? `Chiavetta dati in uso: ${st.dir} · liberi ${gb(st.free_mb)} su ${gb(st.total_mb)}`
    : `Chiavetta assente${st.error ? ' (' + st.error + ')' : ''}: dati sulla scheda SD (${st.dir}) · liberi ${gb(st.free_mb)}`;
}
async function loadBackups() {
  const r = await api('GET', '/api/backups');
  renderStorage(r.storage);
  const b = CFG.backup || {};
  $('#bkAuto').checked = !!b.auto; $('#bkHour').value = String(b.hour ?? 3); $('#bkKeep').value = b.keep ?? 14;
  const tb = $('#bkTable tbody'); tb.innerHTML = r.items.length ? '' : '<tr><td colspan="4" class="muted">Nessun backup automatico ancora</td></tr>';
  for (const it of r.items) {
    const tr = document.createElement('tr');
    tr.innerHTML = `<td class="mono">${esc(it.name)}</td><td class="mono">${fmtDT(it.mtime)}</td><td>${it.size < 1048576 ? Math.max(1, Math.round(it.size / 1024)) + ' KB' : (it.size / 1048576).toFixed(1) + ' MB'}</td>
      <td><a class="f" href="/api/backups/${encodeURIComponent(it.name)}">Scarica</a> <button class="bkRes">Ripristina</button> <button class="bkDel danger">Elimina</button></td>`;
    $('.bkDel', tr).onclick = async () => {
      if (!confirm(`Eliminare definitivamente il backup ${it.name}?`)) return;
      await api('DELETE', `/api/backups/${encodeURIComponent(it.name)}`);
      toast('Backup eliminato', true); loadBackups();
    };
    $('.bkRes', tr).onclick = async () => {
      if (!confirm(`Ripristinare il backup ${it.name}?\nImpostazioni, banchi e registro attuali verranno sostituiti.`)) return;
      const res = await api('POST', `/api/backups/${encodeURIComponent(it.name)}/restore`, { restore_log: true });
      await loadState(); toast(`Ripristino completato: ${res.banks} banchi, ${res.sessions ?? 0} sessioni`, true);
    };
    tb.appendChild(tr);
  }
}
$('#bkHour').innerHTML = Array.from({ length: 24 }, (_, h) => `<option value="${h}">${String(h).padStart(2, '0')}:00</option>`).join('');
async function saveBackupCfg() {
  CFG.backup = await api('PUT', '/api/config/backup', { auto: $('#bkAuto').checked, hour: +$('#bkHour').value, keep: +$('#bkKeep').value || 14 });
  toast('Backup automatici aggiornati', true);
}
['#bkAuto', '#bkHour', '#bkKeep'].forEach(s => $(s).onchange = saveBackupCfg);
$('#btnBkDelAll').onclick = async () => {
  const n = $('#bkTable tbody').querySelectorAll('.bkDel').length;
  if (!n) { toast('Nessun backup da eliminare'); return; }
  if (!confirm(`Eliminare definitivamente tutti i ${n} backup salvati?`)) return;
  const r = await api('POST', '/api/backups/delete-all');
  toast(`Eliminati ${r.deleted} backup`, true); loadBackups();
};
$('#btnBkNow').onclick = async () => { $('#btnBkNow').disabled = true; try { await api('POST', '/api/backups/run'); loadBackups(); } finally { $('#btnBkNow').disabled = false; } };
$('#btnRestart').onclick = async () => {
  if (!confirm('Riavviare Spectra? La scansione riprenderà da sola se è attiva la scansione automatica.')) return;
  await api('POST', '/api/system/restart'); toast('Riavvio in corso: la pagina si ricollegherà da sola.', true);
};

/* ---------------- ADS-B ---------------- */
const ADSB = { map: null, markers: {}, trails: {}, home: null, timer: null, sel: null, lib: null };
function loadLeaflet() {
  if (ADSB.lib) return ADSB.lib;
  ADSB.lib = new Promise((ok, ko) => {
    const css = document.createElement('link'); css.rel = 'stylesheet';
    css.href = 'https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.css'; document.head.appendChild(css);
    const js = document.createElement('script'); js.src = 'https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.js';
    js.onload = ok; js.onerror = () => { ADSB.lib = null; ko(); }; document.head.appendChild(js);
  });
  return ADSB.lib;
}
async function initAdsbMap(home) {
  if (ADSB.map || !window.L) return;
  const c = home || [41.9, 12.5];
  ADSB.map = L.map('adsbMap', { zoomControl: true }).setView(c, 8);
  L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 13, attribution: '© OpenStreetMap' }).addTo(ADSB.map);
  if (home) {
    L.circleMarker(home, { radius: 6, color: '#3fd18b', fillOpacity: 1 }).addTo(ADSB.map).bindTooltip('Stazione');
    for (const km of [50, 100, 200]) L.circle(home, { radius: km * 1000, color: '#3fd18b', weight: 1, opacity: .35, fill: false }).addTo(ADSB.map);
  }
}
const acIcon = a => L.divIcon({ className: '', iconSize: [20, 20], iconAnchor: [10, 10],
  html: `<div class="ac-icon${a.emergency ? ' emer' : ''}" style="transform:rotate(${(a.track || 0) - 45}deg)">✈</div>` });
function fmtAlt(a) { return a.ground ? 'a terra' : a.alt_m != null ? a.alt_m.toLocaleString('it-IT') + ' m' : '-'; }
async function loadAdsb() {
  let r; try { r = await api('GET', '/api/adsb'); } catch { return; }
  const st = [];
  if (!r.available) st.push('readsb non è installato: completa l\'installazione da SSH (cd ~/spectra && sudo ./install.sh)');
  else st.push(r.running ? `in ricezione da ${fmtDur(Math.round(Date.now() / 1000 - r.since))}` : 'fermo: premi «Avvia ADS-B»');
  st.push(`${r.count} aerei, ${r.with_pos} con posizione`);
  if (r.seen_24h) st.push(`${r.seen_24h} diversi nelle ultime 24 ore`);
  if (r.max_km) st.push(`distanza massima ${String(r.max_km).replace('.', ',')} km`);
  if (!r.home) st.push('posizione della stazione non impostata: niente distanze');
  $('#adsbStatus').textContent = st.join(' · ');
  $('#adsbCount').textContent = r.count ? `(${r.count})` : '';
  const tb = $('#adsbTable tbody');
  tb.innerHTML = r.aircraft.length ? '' : `<tr><td colspan="9" class="muted">${r.running ? 'Nessun aereo ricevuto per ora' : 'ADS-B fermo'}</td></tr>`;
  for (const a of r.aircraft) {
    const tr = document.createElement('tr');
    tr.className = (a.emergency ? 'emer ' : '') + (ADSB.sel === a.hex ? 'sel' : '');
    const v = a.vrate ? (a.vrate > 0.5 ? ' ↗' : a.vrate < -0.5 ? ' ↘' : '') : '';
    tr.innerHTML = `<td><b>${esc(a.flight || '-')}</b>${a.emergency ? ` <span class="tag" style="background:#c53030;color:#fff">${esc(a.emergency)}</span>` : ''}</td>
      <td class="mono"><a class="f" href="https://globe.adsbexchange.com/?icao=${encodeURIComponent(a.hex.toLowerCase())}" target="_blank" rel="noopener">${esc(a.hex)}</a></td>
      <td>${fmtAlt(a)}${v}</td><td>${a.speed_kmh != null ? a.speed_kmh + ' km/h' : '-'}</td><td>${a.track != null ? a.track + '°' : '-'}</td>
      <td>${a.dist_km != null ? String(a.dist_km).replace('.', ',') + ' km ' + compass(a.bearing) : (a.lat != null ? 'posizione' : '-')}</td>
      <td class="mono">${esc(a.squawk || '-')}</td><td>${a.rssi != null ? a.rssi.toFixed(1) + ' dB' : '-'}</td><td>${a.seen} s</td>`;
    tr.onclick = e => { if (e.target.closest('a')) return; ADSB.sel = a.hex; if (ADSB.map && a.lat != null) ADSB.map.setView([a.lat, a.lon], Math.max(ADSB.map.getZoom(), 9)); loadAdsb(); };
    tb.appendChild(tr);
  }
  // mappa
  try { await loadLeaflet(); } catch { $('#adsbMap').innerHTML = '<p class="muted" style="padding:12px">Mappa non disponibile: serve Internet su questo dispositivo.</p>'; return; }
  await initAdsbMap(r.home);
  if (!ADSB.map) return;
  const keep = new Set();
  for (const a of r.aircraft) {
    if (a.lat == null) continue;
    keep.add(a.hex);
    const pos = [a.lat, a.lon], lbl = `${a.flight || a.hex} · ${fmtAlt(a)}`;
    let m = ADSB.markers[a.hex];
    if (!m) { m = ADSB.markers[a.hex] = L.marker(pos, { icon: acIcon(a) }).addTo(ADSB.map).bindTooltip(lbl, { permanent: true, direction: 'right', className: 'ac-lbl', offset: [10, 0] }); }
    else { m.setLatLng(pos); m.setIcon(acIcon(a)); m.setTooltipContent(lbl); }
    const t = ADSB.trails[a.hex] || (ADSB.trails[a.hex] = { pts: [], line: null });
    const last = t.pts[t.pts.length - 1];
    if (!last || last[0] !== pos[0] || last[1] !== pos[1]) t.pts.push(pos);
    if (t.pts.length > 120) t.pts.shift();
    if ($('#adsbTrails').checked) {
      if (!t.line) t.line = L.polyline(t.pts, { color: a.emergency ? '#ff5c5c' : '#ffd166', weight: 2, opacity: .6 }).addTo(ADSB.map);
      else t.line.setLatLngs(t.pts);
    } else if (t.line) { t.line.remove(); t.line = null; }
  }
  for (const h of Object.keys(ADSB.markers)) if (!keep.has(h)) { ADSB.markers[h].remove(); delete ADSB.markers[h]; const t = ADSB.trails[h]; if (t && t.line) t.line.remove(); delete ADSB.trails[h]; }
  setTimeout(() => ADSB.map.invalidateSize(), 50);
}
$('#btnAdsb').onclick = () => api('POST', STATUS.state === 'adsb' ? '/api/adsb/stop' : '/api/adsb/start').then(() => setTimeout(loadAdsb, 1500));
$('#adsbTrails').onchange = () => loadAdsb();

/* ---------------- satelliti ---------------- */
const SAT = { data: null, sel: null, timer: null, track: null };
const fmtClock = t => new Date(t * 1000).toLocaleString('it-IT', { weekday: 'short', hour: '2-digit', minute: '2-digit' });
const fmtMin = s => `${Math.floor(s / 60)}:${String(Math.round(s % 60)).padStart(2, '0')}`;
const compass = a => ['N', 'NE', 'E', 'SE', 'S', 'SO', 'O', 'NO'][Math.floor(((a + 22.5) % 360) / 45)];
function untilTxt(t, now) {
  const d = t - now;
  if (d <= 0) return 'in corso';
  const m = Math.round(d / 60);
  return m < 60 ? `tra ${m} min` : `tra ${Math.floor(m / 60)} h ${m % 60} min`;
}
async function loadSats() {
  let r; try { r = await api('GET', '/api/sats'); } catch { return; }
  SAT.data = r; renderSats();
}
function renderSats() {
  const r = SAT.data; if (!r) return;
  const st = [];
  if (!r.lib) st.push('manca la libreria sgp4: ripeti l\'aggiornamento con il Raspberry collegato a Internet');
  if (!r.home) st.push('posizione della stazione non impostata: inseriscila in Altro → Radiosonde → Impostazioni (pulsante 📍)');
  if (r.tle_time) st.push(`dati del ${fmtDT(r.tle_time)}`); else if (r.lib) st.push('elementi orbitali non ancora scaricati: premi «Aggiorna dati»');
  if (r.updating) st.push('aggiornamento in corso…');
  if (r.error) st.push(r.error);
  $('#satStatus').textContent = st.join(' · ');
  $('#satCredit').textContent = r.credit || '';
  if (document.activeElement !== $('#satMinEl')) $('#satMinEl').value = r.settings.min_el;
  $('#satAuto').checked = r.settings.auto;
  // passaggi
  const tb = $('#satPasses tbody'), now = Date.now() / 1000;
  tb.innerHTML = r.passes.length ? '' : `<tr><td colspan="7" class="muted">${r.home ? 'Nessun passaggio dei preferiti nelle prossime 48 ore (o elementi orbitali mancanti)' : 'Imposta la posizione della stazione'}</td></tr>`;
  for (const p of r.passes.slice(0, 40)) {
    const live = p.aos <= now && now < p.los;
    const tr = document.createElement('tr');
    tr.className = (live ? 'now ' : '') + (SAT.sel && SAT.sel.norad === p.norad && SAT.sel.aos === p.aos ? 'selp' : '');
    tr.innerHTML = `<td><b>${esc(p.name)}</b></td><td class="mono">${fmtClock(p.aos)}<br><small class="muted">${live ? '<b style="color:#3fd18b">in corso</b>' : untilTxt(p.aos, now)}</small></td>
      <td>${fmtMin(p.dur)}</td><td>${String(p.max_el).replace('.', ',')}°</td><td>${compass(p.az_aos)} → ${compass(p.az_los)}</td>
      <td class="mono">${p.f ? (p.f / 1e6).toFixed(3) + ' <small class="muted">' + esc(p.mode || '') + '</small>' : '-'}${p.up && p.up !== p.f ? `<br><small class="muted">salita ${(p.up / 1e6).toFixed(3)}${p.tone ? ' · tono ' + esc(String(p.tone)) : ''}${p.arm_tone ? ' (attivazione ' + esc(String(p.arm_tone)) + ')' : ''}</small>` : ''}</td>
      <td>${p.f ? `<button class="go" title="Ascolta con correzione Doppler">▶</button>` : ''}</td>`;
    tr.onclick = e => { if (e.target.closest('button')) return; SAT.sel = p; drawPolar(p); renderSats(); };
    const b = $('button.go', tr); if (b) b.onclick = () => satListen(p.norad, p.f);
    tb.appendChild(tr);
  }
  if (!SAT.sel && r.passes[0]) { SAT.sel = r.passes[0]; drawPolar(r.passes[0]); }
  // elenco satelliti
  const q = $('#satFilter').value.trim().toLowerCase();
  const list = r.sats.filter(x => !q || x.name.toLowerCase().includes(q) || String(x.norad).includes(q));
  $('#satCount').textContent = `(${r.sats.length}, preferiti ${r.settings.favs.length})`;
  const tl = $('#satList tbody'); tl.innerHTML = '';
  for (const x of list.slice(0, 200)) {
    const tr = document.createElement('tr');
    const opts = x.tx.map(t => `<option value="${t.f}" ${t.f === x.f ? 'selected' : ''}>${(t.f / 1e6).toFixed(3)} ${esc(t.mode)}${t.desc ? ' · ' + esc(t.desc) : ''}${t.up && t.up !== t.f ? ' · salita ' + (t.up / 1e6).toFixed(3) : ''}${t.tone ? ' · tono ' + esc(String(t.tone)) : ''}${t.arm_tone ? ' (attivazione ' + esc(String(t.arm_tone)) + ')' : ''}${t.listen ? '' : ' (non ascoltabile)'}</option>`).join('');
    tr.innerHTML = `<td><button class="fav${x.fav ? ' on' : ''}" title="${x.fav ? 'Togli dai preferiti' : 'Aggiungi ai preferiti'}">★</button></td><td><b>${esc(x.name)}</b></td><td class="mono">${x.norad}</td>
      <td>${x.tx.length ? `<select>${opts}</select>` : '<span class="muted">frequenza non nota</span>'}</td>
      <td>${x.now ? `<span style="color:#3fd18b">in vista, el ${Math.round(x.now.el)}° ${compass(x.now.az)}</span>` : ''}</td>
      <td>${x.tx.length ? '<button class="go" title="Ascolta ora con correzione Doppler">▶</button>' : ''}</td>`;
    $('button.fav', tr).onclick = async () => {
      const favs = new Set(r.settings.favs); x.fav ? favs.delete(x.norad) : favs.add(x.norad);
      await api('POST', '/api/sats/settings', { favs: [...favs] }); loadSats();
    };
    const sel = $('select', tr);
    if (sel) sel.onchange = async () => { await api('POST', '/api/sats/settings', { freq: { [x.norad]: +sel.value } }); loadSats(); };
    const go = $('button.go', tr); if (go) go.onclick = () => satListen(x.norad, sel ? +sel.value : null);
    tl.appendChild(tr);
  }
  onSatTrack(r.track ? { ...r.track, name: r.track.name } : { stop: true }, true);
}
async function satListen(norad, f) {
  try { await api('POST', '/api/sats/listen', { norad, f }); toast('Ascolto del satellite con correzione Doppler', true); } catch (_) { }
}
function onSatTrack(m, fromSnap) {
  const box = $('#satTrack');
  if (m.stop || !m.name) { box.hidden = true; $('#btnSatStop').hidden = true; SAT.track = null; window.satLine = null; return; }
  SAT.track = m;
  const dop = m.doppler != null ? `Doppler ${m.doppler >= 0 ? '+' : ''}${(m.doppler / 1000).toFixed(2).replace('.', ',')} kHz` : 'Doppler…';
  const pos = m.el != null ? `elevazione ${Math.round(m.el)}°, azimut ${Math.round(m.az)}° ${compass(m.az)}` : '';
  box.hidden = false; $('#btnSatStop').hidden = false;
  box.textContent = `🛰 ${m.name} · ${(m.f / 1e6).toFixed(3)} MHz · ${dop} · ${pos}${m.el != null && m.el < 0 ? ' (sotto l\'orizzonte: non si sente)' : ''}${m.auto ? ' · automatico' : ''}`;
  // la riga sotto la frequenza la scrive onStatus a ogni aggiornamento: così non va e viene
  window.satLine = { f: m.f, txt: `🛰 ${m.name} · ${dop}` };
}
function drawPolar(p) {
  const cv = $('#satPolar'), dpr = devicePixelRatio || 1, W = cv.clientWidth * dpr || 320;
  cv.width = W; cv.height = W; const x = cv.getContext('2d'), c = W / 2, R = W / 2 - 18 * dpr;
  x.fillStyle = '#080a0b'; x.fillRect(0, 0, W, W);
  x.strokeStyle = 'rgba(200,220,210,.25)'; x.lineWidth = dpr;
  for (const e of [0, 30, 60]) { x.beginPath(); x.arc(c, c, R * (90 - e) / 90, 0, 2 * Math.PI); x.stroke(); }
  for (let a = 0; a < 360; a += 45) { const r = a * Math.PI / 180; x.beginPath(); x.moveTo(c, c); x.lineTo(c + R * Math.sin(r), c - R * Math.cos(r)); x.stroke(); }
  x.fillStyle = '#cfe3d8'; x.font = `${11 * dpr}px system-ui`; x.textAlign = 'center'; x.textBaseline = 'middle';
  [['N', 0], ['E', 90], ['S', 180], ['O', 270]].forEach(([t, a]) => { const r = a * Math.PI / 180; x.fillText(t, c + (R + 10 * dpr) * Math.sin(r), c - (R + 10 * dpr) * Math.cos(r)); });
  x.fillStyle = 'rgba(200,220,210,.5)'; x.font = `${9 * dpr}px system-ui`; x.fillText('30°', c + 3 * dpr, c - R * 60 / 90 + 8 * dpr); x.fillText('60°', c + 3 * dpr, c - R * 30 / 90 + 8 * dpr);
  if (!p) return;
  $('#satPolarTitle').textContent = `Traiettoria · ${p.name} · ${fmtClock(p.aos)}`;
  api('GET', `/api/sats/path/${p.norad}?aos=${p.aos}&los=${p.los}`).then(r => {
    const pt = ([az, el]) => { const rr = R * (90 - Math.max(0, el)) / 90, a = az * Math.PI / 180; return [c + rr * Math.sin(a), c - rr * Math.cos(a)]; };
    x.strokeStyle = '#3fd18b'; x.lineWidth = 2.5 * dpr; x.beginPath();
    r.path.forEach((q, i) => { const [px, py] = pt(q); i ? x.lineTo(px, py) : x.moveTo(px, py); }); x.stroke();
    if (r.path.length) {
      const [ax, ay] = pt(r.path[0]), [lx, ly] = pt(r.path[r.path.length - 1]);
      x.fillStyle = '#3fd18b'; x.beginPath(); x.arc(ax, ay, 4 * dpr, 0, 7); x.fill();
      x.fillStyle = '#ff6b6b'; x.beginPath(); x.arc(lx, ly, 4 * dpr, 0, 7); x.fill();
    }
    const t = SAT.track;
    if (t && t.norad === p.norad && t.el != null && t.el > 0) { const [sx, sy] = pt([t.az, t.el]); x.fillStyle = '#ffd166'; x.beginPath(); x.arc(sx, sy, 6 * dpr, 0, 7); x.fill(); }
  });
}
$('#btnSatUpd').onclick = async () => { $('#satStatus').textContent = 'Scarico elementi orbitali e frequenze…'; try { const r = await api('POST', '/api/sats/update'); toast(`Aggiornati ${r.n} satelliti`, true); } catch (_) { } loadSats(); };
$('#satAuto').onchange = async e => { await api('POST', '/api/sats/settings', { auto: e.target.checked }); toast(e.target.checked ? 'Ascolto automatico dei passaggi attivo' : 'Ascolto automatico spento', true); loadSats(); };
$('#satMinEl').onchange = async e => { await api('POST', '/api/sats/settings', { min_el: +e.target.value || 0 }); SAT.sel = null; loadSats(); };
$('#satFilter').oninput = () => renderSats();
$('#btnSatStop').onclick = async () => { await api('POST', '/api/sats/stop'); loadSats(); };

/* ---------------- APRS ---------------- */
const APRS = { stations: {}, packets: [], running: false, available: true, count: 0, home: false };
const ago = t => { const s = Math.max(0, Date.now() / 1000 - t); return s < 60 ? Math.round(s) + ' s' : s < 3600 ? Math.round(s / 60) + ' min' : Math.floor(s / 3600) + ' h ' + Math.round(s % 3600 / 60) + ' min'; };
const fmtCoord = (la, lo) => `${Math.abs(la).toFixed(4).replace('.', ',')}° ${la >= 0 ? 'N' : 'S'} ${Math.abs(lo).toFixed(4).replace('.', ',')}° ${lo >= 0 ? 'E' : 'O'}`;
function aprsLine(p) {
  const hh = new Date(p.t * 1000).toLocaleTimeString('it-IT');
  return `${hh}  ${p.via_3rd ? '[' + p.via_3rd + '] ' : ''}${p.src}>${p.dest}${p.path ? ',' + p.path : ''}:${p.info}`;
}
function renderAprsStatus() {
  const bits = [];
  if (!APRS.available) bits.push('Dire Wolf non è installato: serve l\'installazione completa da SSH');
  else if (APRS.running) bits.push(`in ascolto${STATUS.freq ? ' su ' + fmtF(STATUS.freq) : ''}`);
  else bits.push('fermo: premi uno dei pulsanti oppure scegli il modo APRS in Ascolto');
  bits.push(`${Object.keys(APRS.stations).length} stazioni`);
  if (!APRS.home) bits.push('posizione della stazione non impostata: niente distanze');
  $('#apStatus').textContent = bits.join(' · ');
}
function renderAprs() {
  const tb = $('#apTable tbody');
  const list = Object.values(APRS.stations).sort((a, b) => b.t - a.t);
  tb.innerHTML = list.length ? '' : '<tr><td colspan="8" class="muted">Nessuna stazione ricevuta</td></tr>';
  for (const s of list) {
    const tr = document.createElement('tr');
    const call = s.object ? `${esc(s.object)} <span class="muted">da ${esc(s.by || s.src)}</span>` : esc(s.src);
    const pos = s.lat != null ? `<a class="f" href="https://www.openstreetmap.org/?mlat=${s.lat}&mlon=${s.lon}#map=13/${s.lat}/${s.lon}" target="_blank" rel="noopener">${fmtCoord(s.lat, s.lon)}</a>${s.alt_m != null ? ' · ' + s.alt_m + ' m' : ''}${s.speed_kmh ? ' · ' + s.speed_kmh + ' km/h' : ''}` : '';
    const txt = s.text != null && s.type === 'messaggio' ? `<b>→ ${esc(s.msg_to)}</b>: ${esc(s.text)}` : esc(s.comment || s.text || '');
    tr.innerHTML = `<td class="mono"><a class="f" href="https://aprs.fi/#!call=a%2F${encodeURIComponent(s.object || s.src)}" target="_blank" rel="noopener">${call}</a></td>
      <td>${esc(s.type || '')}</td><td class="mono">${pos}</td><td>${s.dist_km != null ? String(s.dist_km).replace('.', ',') + ' km' : ''}</td>
      <td class="cm">${txt}</td><td class="mono">${esc(s.path || '')}</td><td>${s.n || 1}</td><td class="mono">${ago(s.t)}</td>`;
    tb.appendChild(tr);
  }
  renderAprsStatus();
}
function onAprs(m) {
  APRS.stations[m.station.key] = m.station;
  APRS.packets.push(m.pkt); APRS.packets = APRS.packets.slice(-200);
  const log = $('#apLog'), atEnd = log.scrollTop + log.clientHeight >= log.scrollHeight - 20;
  log.textContent += (log.textContent ? '\n' : '') + aprsLine(m.pkt);
  if (log.textContent.length > 60000) log.textContent = log.textContent.slice(-50000);
  if (atEnd) log.scrollTop = log.scrollHeight;
  if ($('#tAprs').classList.contains('active')) renderAprs();
}
async function loadAprs() {
  const r = await api('GET', '/api/aprs');
  APRS.stations = {}; for (const s of r.stations) APRS.stations[s.key] = s;
  APRS.packets = r.packets; APRS.running = r.running; APRS.available = r.available; APRS.home = r.home;
  $('#apLog').textContent = r.packets.map(aprsLine).join('\n'); $('#apLog').scrollTop = $('#apLog').scrollHeight;
  renderAprs();
}
$('#btnAprs2m').onclick = () => listenTo(144.8, 'APRS', 12.5);
$('#btnAprs70').onclick = () => listenTo(432.5, 'APRS', 12.5);
$('#btnAprsStop').onclick = () => api('POST', '/api/stop');
$('#btnAprsClear').onclick = async () => { if (!confirm('Svuotare l\'elenco delle stazioni APRS e i pacchetti?')) return; await api('POST', '/api/aprs/clear'); loadAprs(); };

/* ---------------- Raspberry: sistema, riavvio, spegnimento ---------------- */
let rpiTimer = null;
const fmtUp = s => { const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60); return (d ? d + ' g ' : '') + h + ' h ' + m + ' min'; };
async function loadRpi() {
  let r;
  try { r = await api('GET', '/api/system/info'); } catch { return; }
  const bits = [];
  if (r.temp_c != null) bits.push(`temperatura ${String(r.temp_c).replace('.', ',')} °C`);
  if (r.uptime_s != null) bits.push(`acceso da ${fmtUp(r.uptime_s)}`);
  if (r.upgrade_running) bits.push('aggiornamento del sistema in corso…');
  if (r.reboot_required) bits.push('serve un riavvio per completare gli aggiornamenti');
  $('#rpiStatus').textContent = bits.join(' · ') || '-';
  $('#rpiNeedSsh').hidden = r.ready;
  document.querySelectorAll('.rpiCmd').forEach(b => b.disabled = !r.ready);
  $('#btnSysUpg').disabled = !r.ready || r.upgrade_running;
  $('#btnSysUpg').textContent = r.upgrade_running ? 'Aggiornamento in corso…' : 'Aggiorna il sistema';
  const log = $('#upgLog');
  log.hidden = !r.log; log.textContent = r.log || ''; log.scrollTop = log.scrollHeight;
  clearTimeout(rpiTimer);
  if (r.upgrade_running && $('#rpiBox').open && $('#tSet').classList.contains('active')) rpiTimer = setTimeout(loadRpi, 4000);
}
$('#rpiBox').addEventListener('toggle', () => { if ($('#rpiBox').open) { loadRpi(); loadHealth(); } });
$('#btnSysUpg').onclick = async () => {
  if (!confirm('Aggiornare il sistema del Raspberry (apt)?\nCi vorranno da pochi minuti a mezz\'ora; Spectra resta in funzione.')) return;
  await api('POST', '/api/system/upgrade'); toast('Aggiornamento del sistema avviato', true); loadRpi();
};
$('#btnReboot').onclick = async () => {
  if (!confirm('Riavviare il Raspberry?\nSpectra tornerà disponibile dopo circa un minuto.')) return;
  await api('POST', '/api/system/reboot'); toast('Il Raspberry si sta riavviando: la pagina si ricollegherà da sola.', true);
};
$('#btnPoweroff').onclick = async () => {
  if (!confirm('Spegnere il Raspberry?\nPer riaccenderlo bisognerà staccare e riattaccare l\'alimentazione.')) return;
  await api('POST', '/api/system/poweroff'); toast('Il Raspberry si sta spegnendo. Aspetta che il LED verde smetta di lampeggiare prima di staccare l\'alimentazione.', true);
};

/* ---------------- aggiornamento dalla pagina ---------------- */
let APPVER = null, updText = null, updVer = null;
const vcmp = (a, b) => { const x = a.split('.').map(v => parseInt(v) || 0), y = b.split('.').map(v => parseInt(v) || 0); for (let i = 0; i < Math.max(x.length, y.length); i++) { const d = (x[i] || 0) - (y[i] || 0); if (d) return d; } return 0; };
$('#updFile').onchange = async e => {
  const f = e.target.files[0]; updText = null; updVer = null; $('#btnUpd').disabled = true;
  if (!f) { $('#updStatus').textContent = ''; return; }
  const t = await f.text();
  const m = t.match(/__version__ = "([^"]+)"/);
  if (!m || !t.includes('__SPECTRA_' + 'FINE_FILE__')) { $('#updStatus').textContent = 'Questo file non è un aggiornamento di Spectra.'; return; }
  updText = t; updVer = m[1];
  const c = APPVER ? vcmp(updVer, APPVER) : 1;
  $('#updStatus').textContent = `Nel file: versione ${updVer} · installata: ${APPVER || '?'}` +
    (c > 0 ? ' · aggiornamento' : c === 0 ? ' · stessa versione (reinstalla)' : ' · ATTENZIONE: versione più vecchia');
  $('#btnUpd').disabled = false;
};
$('#btnUpd').onclick = async () => {
  if (!updText) return;
  if (!confirm(`Installare Spectra ${updVer}? Ora hai la ${APPVER || '?'}. Spectra si riavvierà da solo.`)) return;
  $('#btnUpd').disabled = true; $('#updStatus').textContent = 'Installazione in corso…';
  const r = await fetch('/api/update', { method: 'POST', headers: { 'Content-Type': 'text/plain' }, body: updText });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) { $('#updStatus').textContent = j.error || `Errore ${r.status}`; $('#btnUpd').disabled = false; return; }
  if (j.system_changed) toast('Questo aggiornamento cambia anche parti di sistema: quando puoi, completa da SSH con  bash ~/install-spectra.sh  (il file è già sul Raspberry).');
  $('#updStatus').textContent = `Installata la ${j.version}: riavvio in corso, la pagina si ricaricherà da sola…`;
  const t0 = Date.now();
  const poll = async () => {
    try {
      const s = await (await fetch('/api/state', { cache: 'no-store' })).json();
      if (s.version === j.version) { location.reload(); return; }
    } catch (_) { }
    if (Date.now() - t0 < 90000) setTimeout(poll, 2000);
    else $('#updStatus').textContent = 'Spectra non risponde ancora: ricarica la pagina tra poco.';
  };
  setTimeout(poll, 3000);
};

/* ---------------- aggiornamento da GitHub ---------------- */
let GH = null;
const SYS_NOTE = files => `Cambiano anche parti di sistema (${files.join(', ')}): dopo l'aggiornamento completa da SSH con  cd ~/spectra && sudo ./install.sh`;
$('#btnGhCheck').onclick = async () => {
  $('#btnGhCheck').disabled = true; $('#btnGhUpd').disabled = true;
  $('#ghStatus').textContent = 'Controllo su GitHub…'; $('#ghLog').innerHTML = '';
  const r = await fetch('/api/update/github', { cache: 'no-store' });
  const j = await r.json().catch(() => ({}));
  $('#btnGhCheck').disabled = false;
  if (!r.ok) { $('#ghStatus').textContent = j.error || `Errore ${r.status}`; return; }
  GH = j;
  const c = vcmp(j.remote, j.current);
  let t = `Su GitHub: versione ${j.remote} (${j.commit}) · installata: ${j.current}`;
  if (j.up_to_date) t += ' · già aggiornato';
  else if (c < 0) t += ' · ATTENZIONE: su GitHub c\'è una versione più vecchia';
  else if (!j.linked) t += ' · primo collegamento a GitHub';
  if (j.system_changed.length && !j.up_to_date) t += '\n' + SYS_NOTE(j.system_changed);
  $('#ghStatus').textContent = t;
  $('#ghLog').innerHTML = (j.commits || []).map(x => `<li><span class="mono">${esc(x.date)}</span> ${esc(x.msg)}</li>`).join('');
  $('#btnGhUpd').disabled = j.up_to_date;
};
$('#btnGhUpd').onclick = async () => {
  if (!GH) return;
  const old = vcmp(GH.remote, GH.current) < 0;
  if (!confirm(`Installare da GitHub Spectra ${GH.remote}? Ora hai la ${GH.current}.` + (old ? '\nATTENZIONE: è una versione più vecchia.' : '') + '\nSpectra si riavvierà da solo.')) return;
  $('#btnGhUpd').disabled = $('#btnGhCheck').disabled = true;
  $('#ghStatus').textContent = 'Aggiornamento da GitHub in corso…';
  const r = await fetch('/api/update/github', { method: 'POST' });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) { $('#ghStatus').textContent = j.error || `Errore ${r.status}`; $('#btnGhUpd').disabled = $('#btnGhCheck').disabled = false; return; }
  if (j.system_changed && j.system_changed.length) toast(SYS_NOTE(j.system_changed));
  $('#ghStatus').textContent = `Installata la ${j.version}: riavvio in corso, la pagina si ricaricherà da sola…`;
  const t0 = Date.now();
  const poll = async () => {
    try { const s = await (await fetch('/api/state', { cache: 'no-store' })).json(); if (s.version === j.version) { location.reload(); return; } } catch (_) { }
    if (Date.now() - t0 < 90000) setTimeout(poll, 2000); else $('#ghStatus').textContent = 'Spectra non risponde ancora: ricarica la pagina tra poco.';
  };
  setTimeout(poll, 3000);
};

/* ---------------- ritorno alla versione precedente ---------------- */
async function loadPrev() {
  let r; try { r = await api('GET', '/api/update/previous'); } catch { return; }
  const has = !!r.previous && r.previous !== r.current;
  $('#rbRow').hidden = $('#rbHint').hidden = !r.previous;
  $('#rbInfo').textContent = r.previous ? `conservata: v${r.previous}` + (has ? '' : ' (uguale a quella installata)') : '';
  $('#btnRollback').disabled = !r.previous;
  $('#btnRollback').dataset.ver = r.previous || '';
}
$('#btnRollback').onclick = async () => {
  const v = $('#btnRollback').dataset.ver;
  if (!confirm(`Tornare a Spectra ${v}? Ora hai la ${APPVER || '?'}.\nImpostazioni, memorie e registro restano; Spectra si riavvia da solo.`)) return;
  $('#btnRollback').disabled = true; $('#updStatus').textContent = `Ritorno alla ${v} in corso…`;
  const r = await fetch('/api/update/rollback', { method: 'POST' });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) { $('#updStatus').textContent = j.error || `Errore ${r.status}`; $('#btnRollback').disabled = false; return; }
  $('#updStatus').textContent = `Tornato alla ${j.version}: riavvio in corso, la pagina si ricaricherà da sola…`;
  const t0 = Date.now();
  const poll = async () => {
    try { const s = await (await fetch('/api/state', { cache: 'no-store' })).json(); if (s.version === j.version) { location.reload(); return; } } catch (_) { }
    if (Date.now() - t0 < 90000) setTimeout(poll, 2000); else $('#updStatus').textContent = 'Spectra non risponde ancora: ricarica la pagina tra poco.';
  };
  setTimeout(poll, 3000);
};

/* ---------------- alimentazione e temperatura ---------------- */
let HEALTH = {};
const fmtC = c => c == null ? '' : String(c.toFixed ? c.toFixed(1) : c).replace('.', ',') + ' °C';
function renderHealth() {
  const h = HEALTH, b = $('#healthBadge');
  let cls = '', t = '', sh = '';
  if (h.undervolt) { cls = 'err'; t = '⚡ ALIMENTAZIONE INSUFFICIENTE'; sh = '⚡'; }
  else if (h.temp_level === 'hot') { cls = 'err'; t = `🌡 ${fmtC(h.temp_c)} RALLENTA`; sh = '🌡'; }
  else if (h.temp_level === 'warn') { cls = 'warn'; t = `🌡 ${fmtC(h.temp_c)}`; sh = '🌡'; }
  else if (h.undervolt_boot) { cls = 'warn'; t = '⚡ SOTTOTENSIONE DALL\'ACCENSIONE'; sh = '⚡'; }
  b.hidden = !cls; b.className = 'badge health ' + cls;
  $('.t', b).textContent = t; $('.s', b).textContent = sh;
  b.title = h.undervolt ? 'Il Raspberry riceve meno di 4,63 V: la chiavetta può staccarsi. Clic per i dettagli.'
    : h.undervolt_boot ? 'Dall\'ultima accensione c\'è stata almeno una sottotensione. Clic per i dettagli.'
    : 'Temperatura della CPU. Clic per i dettagli.';
  const st = [];
  if (!h.supported) st.push('alimentazione: non rilevabile su questo sistema');
  else st.push(h.undervolt ? 'alimentazione: INSUFFICIENTE adesso' : h.undervolt_boot ? 'alimentazione: ora regolare, ma c\'è stata una sottotensione dall\'accensione' : 'alimentazione: regolare');
  if (h.temp_c != null) st.push(`temperatura ${fmtC(h.temp_c)}${h.temp_level === 'hot' ? ' (il Raspberry rallenta)' : h.temp_level === 'warn' ? ' (elevata)' : ''}`);
  if (h.throttled) st.push('CPU rallentata in questo momento');
  $('#hlStatus').textContent = st.join(' · ');
}
async function loadHealth() {
  let r; try { r = await api('GET', '/api/health'); } catch { return; }
  HEALTH = r; renderHealth();
  const tb = $('#hlTable tbody');
  tb.innerHTML = r.events.length ? '' : '<tr><td colspan="2" class="muted">Nessun avviso</td></tr>';
  for (const e of r.events) {
    const tr = document.createElement('tr');
    tr.innerHTML = `<td class="mono">${fmtDT(e.t)}</td><td class="${e.level}">${esc(e.msg)}</td>`;
    tb.appendChild(tr);
  }
}
$('#btnHlClear').onclick = async () => { await api('POST', '/api/health/clear'); loadHealth(); };
const openHealth = () => {
  $('#mainTabs [data-tab="tSet"]').click(); $('#rpiBox').open = true; loadRpi(); loadHealth();
  setTimeout(() => $('#hlStatus').scrollIntoView({ behavior: 'smooth', block: 'center' }), 150);
};
$('#healthBadge').onclick = openHealth;
$('#healthBadge').onkeydown = e => { if (e.key === 'Enter' || e.key === ' ') openHealth(); };
loadHealth();

/* ---------------- DAB / DAB+ ---------------- */
const dab = { channels: {}, ensembles: [], view: null, sel: null, timer: null, mux: null, slideTimer: null };
const dabBuf = [];
function dabLog(l) {
  dabBuf.push(`${new Date().toLocaleTimeString('it-IT')}  ${l}`); if (dabBuf.length > 150) dabBuf.shift();
  const pre = $('#dabLog'); pre.textContent = dabBuf.join('\n'); pre.scrollTop = pre.scrollHeight;
}
async function loadDab() {
  const r = await api('GET', '/api/dab');
  dab.channels = r.channels; dab.ensembles = r.ensembles || []; dab.mux = r.mux; dab.status = r.status;
  if (!r.available) $('#dabStatus').textContent = 'welle-cli non è installato: esegui di nuovo install.sh da SSH.';
  else if (!dab.ensembles.length && $('#btnDabScanStop').hidden) $('#dabStatus').textContent = 'Nessuna stazione in elenco: premi «Cerca stazioni».';
  if (!dab.sel && r.last) dab.sel = r.last;
  renderDabEns(); renderDabSvc(r);
  if (dab.sel && r.status.running && r.status.channel === dab.sel.channel && dab.sel.sid) startDabAudio();
}
function renderDabEns() {
  const tb = $('#dabEns tbody');
  tb.innerHTML = dab.ensembles.length ? '' : '<tr><td colspan="5" class="muted">Nessun multiplex: premi «Cerca stazioni»</td></tr>';
  const cur = dab.status && dab.status.running ? dab.status.channel : null;
  for (const e of dab.ensembles) {
    const tr = document.createElement('tr'); if (e.channel === cur) tr.className = 'sel';
    tr.innerHTML = `<td class="mono">${e.channel}</td><td class="mono">${e.freq.toFixed(3)}</td><td>${esc(e.label)}</td><td>${e.services.length}</td><td>+${e.level} dB</td>`;
    tb.appendChild(tr);
  }
}
// tutte le stazioni di tutti i multiplex in un solo elenco alfabetico
function renderDabSvc(r) {
  const live = dab.mux && r && r.status && r.status.running ? { ch: r.status.channel, mux: dab.mux } : null;
  const rows = [];
  for (const e of dab.ensembles) {
    for (const sv of e.services) {
      if (!sv.label) continue;
      const lv = live && live.ch === e.channel ? live.mux.services.find(x => x.sid === sv.sid) : null;
      rows.push({ ...sv, ...(lv || {}), channel: e.channel, ens: e.label });
    }
  }
  rows.sort((a, b) => a.label.localeCompare(b.label, 'it', { sensitivity: 'base', numeric: true }));
  $('#dabSvcTitle').textContent = rows.length ? `Stazioni (${rows.length})` : 'Stazioni';
  const tb = $('#dabSvc tbody');
  tb.innerHTML = rows.length ? '' : '<tr><td colspan="5" class="muted">Nessuna stazione: premi «Cerca stazioni»</td></tr>';
  for (const sv of rows) {
    const tr = document.createElement('tr');
    if (dab.sel && dab.sel.sid === sv.sid && dab.sel.channel === sv.channel) tr.className = 'sel';
    tr.innerHTML = `<td><button title="Ascolta">▶</button></td><td><b>${esc(sv.label)}</b></td><td><small>${esc(sv.ens)} <span class="muted">${sv.channel}</span></small></td><td>${esc([sv.type, sv.pty].filter(Boolean).join(' · '))}</td><td class="mono" style="font-size:12px">${esc(sv.dls || '')}</td>`;
    $('button', tr).onclick = () => playDab(sv.channel, sv.sid, sv.label);
    tb.appendChild(tr);
  }
  if (live && dab.sel) {
    const cur = live.mux.services.find(x => x.sid === dab.sel.sid);
    if (cur) {
      $('#dabNow').textContent = cur.label;
      $('#dabMeta').textContent = [live.mux.ensemble, cur.type, cur.pty, live.mux.snr != null ? `SNR ${(+live.mux.snr).toFixed(1)} dB` : ''].filter(Boolean).join(' · ');
      $('#dabDls').textContent = cur.dls || '';
    }
  }
}
async function playDab(channel, sid, label) {
  dab.sel = { channel, sid };
  $('#dabNow').textContent = label || sid; $('#dabDls').textContent = ''; $('#dabMeta').textContent = 'sintonizzazione…';
  const a = $('#dabAudio'); a.pause(); a.removeAttribute('src'); a.dataset.sid = '';
  await api('POST', '/api/dab/start', { channel, sid });
  renderDabSvc({});
}
function startDabAudio() {
  const a = $('#dabAudio');
  if (a.dataset.sid === dab.sel.sid && !a.paused) return;
  if (a.dataset.sid === dab.sel.sid && a.dataset.err !== '1') return;
  a.dataset.sid = dab.sel.sid; a.dataset.err = '';
  a.src = `/dab/stream/${encodeURIComponent(dab.sel.sid)}?t=${Date.now()}`;
  a.play().catch(() => { $('#dabMeta').textContent += ' · premi ▶ sul lettore per avviare l\'audio'; });
  refreshSlide();
}
$('#dabAudio').addEventListener('error', () => { $('#dabAudio').dataset.err = '1'; });
function refreshSlide() {
  if (!dab.sel || !dab.sel.sid) return;
  const img = $('#dabSlide');
  img.onload = () => { img.hidden = false; }; img.onerror = () => { img.hidden = true; };
  img.src = `/dab/slide/${encodeURIComponent(dab.sel.sid)}?t=${Date.now()}`;
}
$('#btnDabScan').onclick = () => { $('#dabStatus').textContent = 'Avvio della ricerca…'; $('#btnDabScanStop').hidden = false; api('POST', '/api/dab/scan'); };
$('#btnDabScanStop').onclick = () => api('POST', '/api/dab/scan/cancel');
$('#btnDabStop').onclick = () => { const a = $('#dabAudio'); a.pause(); a.removeAttribute('src'); a.dataset.sid = ''; api('POST', '/api/dab/stop'); };
function onDabScan(m) {
  const st = $('#dabStatus');
  $('#btnDabScanStop').hidden = m.phase === 'done' || m.phase === 'error';
  if (m.phase === 'power') st.textContent = `Ricerca dei segnali: canale ${m.channel} (${m.i} di ${m.n})`;
  else if (m.phase === 'decode') st.textContent = `Lettura delle stazioni del canale ${m.channel} (${m.i} di ${m.n})…`;
  else if (m.phase === 'done') {
    st.textContent = m.ensembles.length ? `Trovate ${m.ensembles.reduce((a, e) => a + e.services.length, 0)} stazioni in ${m.ensembles.length} multiplex.`
      : (m.candidates && !m.decoder ? `${m.candidates} canali con segnale, ma welle-cli non è installato.` : 'Nessun multiplex trovato: controlla antenna e guadagno.');
    dab.ensembles = m.ensembles; renderDabEns(); renderDabSvc({});
  } else if (m.phase === 'error') st.textContent = m.msg;
}

/* ---------------- flusso MP3 ---------------- */
$('#stUrl').textContent = `http://${location.hostname}:8080/stream.mp3`;
function setStreamKey(key) {
  const q = key ? `?k=${key}` : '';
  $('#stUrl').textContent = `http://${location.hostname}:8080/stream.mp3${q}`;
  $('#stM3u').href = `/stream.m3u${q}`;
}

/* ---------------- accesso con password ---------------- */
let AUTH = { enabled: false };
async function loadAuth() {
  AUTH = await api('GET', '/api/auth');
  $('#auStatus').textContent = AUTH.enabled ? '🔒 Password attiva: per entrare serve la password.'
    : '⚠ Nessuna password: Spectra è aperto a chiunque sia sulla tua rete.';
  $('#auOldL').hidden = !AUTH.enabled; $('#btnAuOff').hidden = !AUTH.enabled; $('#btnAuOut').hidden = !AUTH.enabled;
  setStreamKey(AUTH.enabled ? AUTH.stream_key : '');
}
$('#btnAuSave').onclick = async () => {
  const n = $('#auNew').value, n2 = $('#auNew2').value;
  if (n.length < 6) { toast('La nuova password deve avere almeno 6 caratteri'); return; }
  if (n !== n2) { toast('Le due password nuove non coincidono'); return; }
  try {
    await api('PUT', '/api/auth', { old: $('#auOld').value, new: n });
    for (const id of ['#auOld', '#auNew', '#auNew2']) $(id).value = '';
    toast(AUTH.enabled ? 'Password cambiata: gli altri dispositivi dovranno rientrare' : 'Password impostata', true);
    loadAuth();
  } catch (_) { }
};
$('#btnAuOff').onclick = async () => {
  if (!confirm('Togliere la password? Spectra tornerà aperto a chiunque sia sulla rete.')) return;
  try { await api('PUT', '/api/auth', { old: $('#auOld').value, new: '' }); $('#auOld').value = ''; toast('Password tolta', true); loadAuth(); } catch (_) { }
};
$('#btnAuOut').onclick = async () => { await api('POST', '/api/logout'); location.href = '/login'; };

/* ---------------- pulizia del registro ---------------- */
function syncRegistro() {
  const d = String((CFG.registro && CFG.registro.keep_days) ?? 90);
  if (![...$('#rgDays').options].some(o => o.value === d)) $('#rgDays').add(new Option(`${d} giorni`, d));
  $('#rgDays').value = d;
}
$('#btnRgSave').onclick = async () => {
  try { CFG.registro = await api('PUT', '/api/config/registro', { keep_days: +$('#rgDays').value }); toast('Conservazione del registro salvata', true); } catch (_) { }
};
$('#btnRgNow').onclick = async () => {
  try {
    const r = await api('POST', '/api/sessions/prune');
    $('#rgStatus').textContent = `Cancellate ${r.sessions} sessioni, ${r.calls} chiamate e ${r.acars} messaggi ACARS più vecchi di ${CFG.registro.keep_days} giorni.`;
    loadLog();
  } catch (_) { }
};

async function loadStream() {
  const r = await api('GET', '/api/stream');
  $('#stOn').checked = !!r.enabled; $('#stBr').value = String(r.bitrate);
  $('#stStatus').textContent = !r.available ? 'Encoder MP3 non installato (lame o ffmpeg)'
    : `${r.listeners} ascoltator${r.listeners === 1 ? 'e' : 'i'} collegat${r.listeners === 1 ? 'o' : 'i'} · titolo ora: ${r.title} · encoder ${r.encoder}`;
}
$('#btnStCopy').onclick = async () => {
  const t = $('#stUrl').textContent;
  try { await navigator.clipboard.writeText(t); toast('Indirizzo copiato', true); }
  catch (_) { const r = document.createRange(); r.selectNodeContents($('#stUrl')); const s = getSelection(); s.removeAllRanges(); s.addRange(r); toast('Indirizzo selezionato: premi Ctrl+C'); }
};
$('#stOn').onchange = async e => { await api('PUT', '/api/config/stream', { enabled: e.target.checked }); loadStream(); };
$('#stBr').onchange = async e => { await api('PUT', '/api/config/stream', { bitrate: +e.target.value }); toast('Qualità salvata: vale dal prossimo avvio del flusso', true); };

/* ---------------- registrazione IQ ---------------- */
function fmtSize(b) { return b < 1048576 ? Math.max(1, Math.round(b / 1024)) + ' KB' : (b / 1048576).toFixed(1).replace('.', ',') + ' MB'; }
async function loadIq() {
  const r = await api('GET', '/api/iq');
  const tb = $('#iqTable tbody'); tb.innerHTML = r.items.length ? '' : '<tr><td colspan="7" class="muted">Nessuna registrazione</td></tr>';
  for (const it of r.items) {
    const tr = document.createElement('tr');
    tr.innerHTML = `<td class="mono">${fmtDT(it.time)}</td><td class="mono">${it.freq ? fmtF(it.freq) : ''}</td><td>${Math.round(it.rate / 1000)} kHz</td>
      <td>${fmtDur(it.seconds)}</td><td>${fmtSize(it.size)}</td><td>${esc(it.label || '')}</td>
      <td><a class="f" href="/api/iq/${it.name}/data">dati</a> · <a class="f" href="/api/iq/${it.name}/meta">meta</a> <button class="danger">✕</button></td>`;
    $('button', tr).onclick = async () => { if (confirm('Eliminare la registrazione?')) { await api('DELETE', `/api/iq/${it.name}`); loadIq(); } };
    tb.appendChild(tr);
  }
  if (!$('#iqStatus').dataset.busy) $('#iqStatus').textContent = `Spazio libero: ${(r.free_mb / 1024).toFixed(1).replace('.', ',')} GB`;
}
$('#btnIq').onclick = async () => {
  const f = +$('#iqFreq').value || (STATUS.freq ? STATUS.freq / 1e6 : 0);
  if (!f) { toast('Inserisci la frequenza da registrare'); return; }
  $('#iqFreq').value = f;
  await api('POST', '/api/iq/record', { freq_mhz: f, rate: +$('#iqRate').value, seconds: +$('#iqSec').value, label: $('#iqLabel').value });
};
$('#btnDup').onclick = async () => {
  const f1 = $('#dupF1').value || (STATUS.freq ? (STATUS.freq / 1e6).toFixed(5) : '');
  const f2 = $('#dupF2').value;
  if (!f1 || !f2) { toast('Scrivi le due frequenze'); return; }
  $('#dupResult').innerHTML = '';
  $('#dupStatus').textContent = 'Avvio…';
  try { await api('POST', '/api/dupcheck', { f1_mhz: f1, f2_mhz: f2, bw_khz: 12.5 }); } catch (e) { $('#dupStatus').textContent = e.message || ''; }
};
$('#btnGainFind').onclick = async () => {
  $('#gainResult').innerHTML = ''; $('#gainStatus').textContent = 'Avvio…';
  try { await api('POST', '/api/gainfind', {}); } catch (e) { $('#gainStatus').textContent = e.message || ''; }
};
$('#btnGainStop').onclick = () => api('POST', '/api/gainfind/cancel');
$('#btnClipFix').onclick = () => {
  $('#mainTabs [data-tab="tSet"]').click();
  const d = $('#btnGainFind').closest('details'); if (d) d.open = true;
  $('#btnGainFind').scrollIntoView({ block: 'center' });
  $('#btnGainFind').click();
};
function onGainFind(m) {
  if (m.phase === 'measure') {
    $('#gainStatus').textContent = m.step === 'finestre'
      ? `Cerco i segnali più forti: finestra ${m.n}/${m.need}`
      : `Provo il guadagno ${m.gain} dB (${m.n}/${m.need})`;
  } else if (m.phase === 'error') {
    $('#gainStatus').textContent = m.msg;
  } else if (m.phase === 'done') {
    $('#gainStatus').textContent = `Provate le sintonie ${m.centers.map(c => String(c).replace('.', ',')).join(', ')} MHz`;
    const rows = m.table.map(t => `<tr><td>${t.gain} dB</td><td>${t.clip_pct}%</td><td>${Math.round(t.peak * 100)}%</td></tr>`).join('');
    $('#gainResult').innerHTML = `<p><b>${esc(m.msg)}</b> <button type="button" id="btnGainApply" class="primary">Applica ${m.best} dB</button></p>
      <div class="tablewrap"><table class="grid"><thead><tr><th>Guadagno</th><th>Campioni a fondo scala</th><th>Picco del segnale</th></tr></thead><tbody>${rows}</tbody></table></div>`;
    $('#btnGainApply').onclick = async () => {
      try {
        await api('PUT', '/api/config/device', { gain: m.best });
        toast(`Guadagno impostato a ${m.best} dB`, true); const i = $('[name="device.gain"]'); if (i) i.value = m.best;
      } catch (_) { }
    };
  }
}
$('#btnDupStop').onclick = () => api('POST', '/api/dupcheck/cancel');
function onDupcheck(m) {
  if (m.phase === 'measure') {
    $('#dupStatus').textContent = m.step === 'guadagno'
      ? `Prova del guadagno: ${m.n}/${m.need} misure · ${m.elapsed} s`
      : `Prova delle sintonie: ${m.n}/${m.need} misure valide · segnale principale ${m.snr1} dB · ${m.elapsed} s` + (m.n === 0 ? ' (aspetto che trasmetta)' : '');
  } else if (m.phase === 'error') {
    $('#dupStatus').textContent = m.msg;
  } else if (m.phase === 'done') {
    $('#dupStatus').textContent = `Fatto: ${fmtF(m.f1)} e ${fmtF(m.f2)}`;
    const rows = m.per_tuning.map(t => `<tr><td>${t.delta_khz > 0 ? '+' : ''}${t.delta_khz} kHz (2 MS/s)</td><td>${t.snr2} dB</td><td>${t.rel_db} dB</td></tr>`).join('')
      + `<tr><td>come in ascolto</td><td>${m.listen.snr2} dB</td><td>${m.listen.rel_db} dB</td></tr>`;
    const gt = m.gain_test ? `<p class="muted">Guadagno ${m.gain_test.g_hi} → ${m.gain_test.g_lo} dB: il segnale principale cala di ${m.gain_test.drop_main} dB, la copia di ${m.gain_test.drop_copy} dB.</p>` : '';
    $('#dupResult').innerHTML = `<p><b>${esc(m.msg)}</b></p>
      <div class="tablewrap"><table class="grid"><thead><tr><th>Sintonia della chiavetta</th><th>Copia sul rumore</th><th>Copia rispetto al principale</th></tr></thead><tbody>${rows}</tbody></table></div>
      ${gt}<p class="muted">Campioni a fondo scala: ${m.clip_pct}% · misure: ${m.cycles}</p>`;
  }
}
$('#btnIqStop').onclick = () => api('POST', '/api/iq/cancel');
function onIq(m) {
  const st = $('#iqStatus');
  if (m.phase === 'rec') { st.dataset.busy = '1'; st.textContent = `Registrazione in corso · ${m.elapsed} s su ${m.seconds} · ${m.mb} MB`; }
  else if (m.phase === 'done') { delete st.dataset.busy; st.textContent = `Salvata ${m.name} · ${m.seconds} s · ${m.mb} MB${m.cancelled ? ' (fermata prima della fine)' : ''}`; loadIq(); }
  else if (m.phase === 'error') { delete st.dataset.busy; st.textContent = m.msg; }
}

function onCalib(m) { }   // la calibrazione PPM dalla pagina è stata tolta (v3.1): la correzione si scrive in Chiavetta

/* ---------------- console decoder ---------------- */
const decBuf = [];
function decLine(l) {
  if ($('#decPause').checked) return;
  decBuf.push(`${new Date().toLocaleTimeString('it-IT')}  ${l}`); if (decBuf.length > 400) decBuf.shift();
  const pre = $('#decLog');
  if ($('#tDec').classList.contains('active')) { pre.textContent = decBuf.join('\n'); pre.scrollTop = pre.scrollHeight; }
}
$('#btnDecClear').onclick = () => { decBuf.length = 0; $('#decLog').textContent = ''; };

/* ---------------- radiosonde ---------------- */
const SONDE = {};
let sondeRun = false, sondeAvail = true;
const agoTxt = ts => { const s = Math.max(0, Date.now() / 1000 - ts); return s < 90 ? `${Math.round(s)} s fa` : s < 5400 ? `${Math.round(s / 60)} min fa` : new Date(ts * 1000).toLocaleString('it-IT', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }); };
const fmtN = (v, d = 0) => v == null ? '-' : (+v).toFixed(d).replace('.', ',');
function renderSondeStatus() {
  const n = Object.keys(SONDE).length;
  let t = !sondeAvail ? 'radiosonde_auto_rx non è installato: completa da SSH con  bash ~/install-spectra.sh'
    : sondeRun ? `Ricerca attiva in ${fmtN(CFG && CFG.sonde ? CFG.sonde.min_mhz : 400.05, 2)}-${fmtN(CFG && CFG.sonde ? CFG.sonde.max_mhz : 406, 2)} MHz · sonde ricevute: ${n}` : `Ricerca ferma · sonde in elenco: ${n}`;
  if (sondeRun && $('#sdStatus').dataset.log) t += ` · ${$('#sdStatus').dataset.log.replace(/^.*?(INFO|ERROR|WARNING):\s*/, '')}`;
  $('#sdStatus').textContent = t;
  $('#btnSonde').textContent = sondeRun ? '■ Ferma ricerca radiosonde' : '▶ Avvia ricerca radiosonde';
  $('#btnSonde').disabled = !sondeAvail;
  $('#sdMap').hidden = !sondeRun;
  $('#sdMap').href = `http://${location.hostname}:5000/`;
}
function renderSonde() {
  const tb = $('#sdTable tbody'); tb.innerHTML = '';
  const list = Object.values(SONDE).sort((a, b) => b.last - a.last);
  if (!list.length) { tb.innerHTML = '<tr><td colspan="8" class="muted">Nessuna radiosonda ricevuta.</td></tr>'; renderSondeStatus(); return; }
  for (const s of list) {
    const tr = document.createElement('tr');
    const vv = s.vel_v == null ? '-' : `${s.vel_v > 0 ? '▲' : s.vel_v < 0 ? '▼' : ''} ${fmtN(Math.abs(s.vel_v), 1)} m/s`;
    const pos = s.lat != null && s.lon != null ? `https://www.openstreetmap.org/?mlat=${s.lat}&mlon=${s.lon}#map=11/${s.lat}/${s.lon}` : null;
    tr.innerHTML = `<td><b>${esc(s.model || '')}</b> <span class="mono">${esc(s.id)}</span></td>
      <td class="mono">${s.freq ? fmtN(s.freq, 3) : '-'}</td>
      <td class="mono" title="massima ${fmtN(s.max_alt)} m">${fmtN(s.alt)} m</td><td class="mono">${vv}</td>
      <td class="mono">${s.temp == null ? '-' : fmtN(s.temp, 1) + ' °C'}</td>
      <td class="mono">${s.dist_km == null ? '-' : fmtN(s.dist_km, 1) + ' km'}</td>
      <td class="mono">${agoTxt(s.last)}</td>
      <td>${pos ? `<a class="btn" href="${pos}" target="_blank" rel="noopener" title="Ultima posizione sulla mappa">🗺</a>` : ''} <a class="btn" href="https://sondehub.org/${encodeURIComponent(s.id)}" target="_blank" rel="noopener" title="Traccia su SondeHub (serve Internet)">SondeHub</a></td>`;
    tb.appendChild(tr);
  }
  renderSondeStatus();
}
async function loadSonde() {
  const r = await api('GET', '/api/sonde');
  sondeRun = r.running; sondeAvail = r.available;
  for (const k of Object.keys(SONDE)) delete SONDE[k];
  r.sondes.forEach(s => { SONDE[s.id] = s; });
  if (CFG) CFG.sonde = r.config;
  const f = $('#sdCfg').elements, c = r.config;
  for (const k of ['min_mhz', 'max_mhz', 'lat', 'lon', 'alt', 'callsign']) f.namedItem(k).value = c[k] || (k === 'callsign' ? '' : c[k] === 0 ? '' : c[k]);
  f.namedItem('sondehub').checked = !!c.sondehub; f.namedItem('share_position').checked = !!c.share_position;
  renderSonde();
}
$('#btnSonde').onclick = async () => {
  await api('POST', sondeRun ? '/api/sonde/stop' : '/api/sonde/start');
  setTimeout(loadSonde, 1500);
};
$('#btnSdClear').onclick = async () => { if (!confirm('Svuotare l\'elenco delle radiosonde?')) return; await api('POST', '/api/sonde/clear'); loadSonde(); };
$('#btnSdGeo').onclick = () => {
  if (!navigator.geolocation) { toast('Questo browser non dà la posizione'); return; }
  navigator.geolocation.getCurrentPosition(p => {
    const f = $('#sdCfg').elements;
    f.namedItem('lat').value = p.coords.latitude.toFixed(5); f.namedItem('lon').value = p.coords.longitude.toFixed(5);
    if (p.coords.altitude != null) f.namedItem('alt').value = Math.round(p.coords.altitude);
    toast('Posizione inserita: premi Salva', true);
  }, () => toast('Posizione non disponibile (serve la connessione https e il permesso)'), { timeout: 15000 });
};
$('#sdCfg').onsubmit = async e => {
  e.preventDefault();
  const f = e.target.elements, v = k => f.namedItem(k).value.trim();
  const c = await api('POST', '/api/sonde/config', { min_mhz: +v('min_mhz') || 400.05, max_mhz: +v('max_mhz') || 406, lat: +v('lat') || 0, lon: +v('lon') || 0, alt: +v('alt') || 0, callsign: v('callsign'), sondehub: f.namedItem('sondehub').checked, share_position: f.namedItem('share_position').checked });
  CFG.sonde = c; toast(sondeRun ? 'Salvato: vale dal prossimo avvio della ricerca' : 'Impostazioni radiosonde salvate', true);
};

/* ---------------- connessione sicura (https) ---------------- */
async function loadTls() {
  let r;
  try { r = await api('GET', '/api/tls'); } catch (_) { return; }
  const host = location.hostname || 'spectra.local';
  if (!r.available) {
    $('#tlsStatus').textContent = 'https non attivo su questo Raspberry (manca openssl o la porta è occupata).';
    $('#tlsCa').hidden = $('#tlsOpen').hidden = true; return;
  }
  const url = `https://${host}${r.port === 443 ? '' : ':' + r.port}/`;
  $('#tlsOpen').href = url;
  $('#tlsStatus').textContent = r.secure ? `Stai già usando la connessione sicura: ${url}` : `https attivo: ${url}`;
  $('#tlsFp').textContent = r.fingerprint ? `Impronta del certificato (SHA-256): ${r.fingerprint}` : '';
}

/* ---------------- frequenze sempre con il punto ---------------- */
// I campi di frequenza sono di testo: con la tastiera italiana la virgola diventa subito un punto.
document.addEventListener('input', e => {
  const el = e.target;
  if (el.classList && el.classList.contains('fqin') && el.value.includes(',')) {
    const pos = el.selectionStart;
    el.value = el.value.replace(/,/g, '.');
    try { el.setSelectionRange(pos, pos); } catch (_) { }
  }
});

/* ---------------- schede ---------------- */
// «Altro» raccoglie le schede usate di rado (Alias e ID, ACARS, DAB, Decoder) in una seconda riga
let lastSub = 'tAlias';
let sondeTimer = null, aprsTimer = null;
$('#tabMore').onclick = () => $(`#subTabs [data-tab=${lastSub}]`).click();
$$('.tabs button[data-tab]').forEach(b => b.onclick = () => {
  $$('.tabs button[data-tab]').forEach(x => x.classList.toggle('active', x === b));
  const inMore = !!b.closest('#subTabs');
  if (inMore) lastSub = b.dataset.tab;
  $('#subTabs').hidden = !inMore;
  $('#tabMore').classList.toggle('active', inMore);
  $('#tabMore').setAttribute('aria-expanded', String(inMore));
  $$('.tab').forEach(t => t.classList.toggle('active', t.id === b.dataset.tab));
  clearInterval(logTimer);
  if (b.dataset.tab === 'tLog') { loadLog(); logTimer = setInterval(loadLog, 10000); }
  if (b.dataset.tab === 'tDec') { $('#decLog').textContent = decBuf.join('\n'); }
  clearInterval(acarsTimer);
  if (b.dataset.tab === 'tAcars') { syncAcars(); loadAcars(); acarsTimer = setInterval(() => { if (STATUS.state !== 'acars') loadAcars(); }, 30000); }
  clearInterval(dab.timer); clearInterval(dab.slideTimer);
  if (b.dataset.tab === 'tDab') { loadDab(); dab.timer = setInterval(loadDab, 2500); dab.slideTimer = setInterval(refreshSlide, 15000); }
  if (b.dataset.tab === 'tSet') { loadBackups(); loadNet(); loadTls(); loadPrev(); if ($('#rpiBox').open) { loadRpi(); loadHealth(); } }
  clearInterval(sondeTimer); clearInterval(aprsTimer); clearInterval(SAT.timer); clearInterval(ADSB.timer);
  if (b.dataset.tab === 'tAdsb') { loadAdsb(); ADSB.timer = setInterval(loadAdsb, 2000); }
  if (b.dataset.tab === 'tSat') { loadSats(); SAT.timer = setInterval(() => { if (document.activeElement !== $('#satFilter')) loadSats(); }, 5000); }
  if (b.dataset.tab === 'tAprs') { loadAprs(); aprsTimer = setInterval(renderAprs, 15000); }
  if (b.dataset.tab === 'tSonde') { loadSonde(); sondeTimer = setInterval(renderSonde, 15000); }
  if (b.dataset.tab === 'tListen') { loadIq(); loadStream(); }
  if (b.dataset.tab === 'tAlias') { renderAliases(); refreshRid(); }
});

/* ---------------- avvio ---------------- */
async function loadState() {
  const st = await api('GET', '/api/state');
  CFG = st.config; MODES = st.modes; RX = st.receivers || {};
  if (st.version) { $('#ver').textContent = 'v' + st.version; APPVER = st.version; }
  renderStorage(st.storage);
  if ($('#dhState')) $('#dhState').textContent = st.digiham === 'ok'
    ? 'digiham installato.' : 'digiham non installato (' + (st.digiham || '?') + '): con la scelta digiham si userà comunque dsd-fme. Per installarlo serve l\'SSH (vedi istruzioni).';
  if (st.author) $('.brand .by').textContent = 'creato da ' + st.author;
  const opts = MODES.map(m => `<option value="${m}">${MODE_LABEL[m]}</option>`).join('');
  $('#lMode').innerHTML = opts; $('#bankForm').elements.namedItem('mode').innerHTML = opts;
  renderBanks(); renderLockout(); fillBankFilter(); fillSettings(); syncControls(); syncRegistro(); fillMemScan(); fillPrio();
  STATUS = st.status || {}; renderMemories();
  editBank(null); $('#bankFormBox').open = false;
  $('#autoScan').checked = !!(CFG.general && CFG.general.autoscan);
  $('#skipMem').checked = !!(CFG.scan && CFG.scan.skip_memories);
  $('#digOnly').checked = !!(CFG.scan && CFG.scan.digital_only);
  syncAcars();
  onStatus(st.status);
}
(async function init() {
  await loadState();
  syncTime();
  loadIq(); loadStream(); loadAuth(); setInterval(() => { if ($('#tListen').classList.contains('active')) loadStream(); }, 10000);
  connect();
})();
