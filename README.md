# Spectra

Ricevitore e scanner VHF/UHF per Raspberry Pi 4 con una chiavetta RTL-SDR, comandato dal browser (computer,
tablet o telefono). Versione 7.37, creato da IW0FZP.

![Spectra in ascolto su un ponte DMR: frequenza, S-meter, talkgroup e ID della chiamata, spettro del canale](docs/schermata.jpg)

## Cosa fa

- **Ascolto** in FM, AM (aeronautica), CW, DMR, D-STAR, NXDN, YSF e AUTO, con l'audio direttamente nel browser
  e un flusso MP3 per VLC e app radio.
- **Tre ricevitori**: RTL-SDR generica (V2), RTL-SDR Blog V3 (TCXO, bias-tee) e Airspy Mini (12 bit, 3 o 6 MS/s,
  guadagno sul profilo di linearità), scelti nelle Impostazioni, ognuno con il suo profilo di configurazione.
- **Cursore di sintonia** sotto lo spettro: in ascolto si cambia frequenza dentro la banda ricevuta senza buchi
  nell'audio; al rilascio si centra sul segnale.
- **Scanner a banchi** (intervalli con passo o elenchi di frequenze), con memorie prioritarie, esclusioni e
  conferma con la decodifica nei banchi digitali: un segnale entra nel registro solo se è reale.
- **Registro** delle attività, raggruppabile per frequenza, con TG, ID, slot, nominativi e toni; esportazione CSV.
- **Toni delle chiamate FM**: subtono CTCSS o codice DCS, cifre DTMF e chiamate selettive a cinque toni (CCIR,
  ZVEI, EEA), mostrati in diretta e scritti nel registro.
- **Decodifica digitale** con dsd-fme oppure, per il DMR, con digiham (il decoder di OpenWebRX).
- **CW (telegrafia)**: ricezione con aggancio automatico della nota, anche fuori centro, ascolto a 700 Hz e
  decodifica del Morse in una riga sotto la frequenza, da 4 a 60 parole al minuto con la velocità imparata da
  sola; ogni trasmissione entra nel registro con il testo e il nominativo riconosciuto.
- **Altro**: ACARS, DAB/DAB+, ADS-B con mappa, satelliti radioamatoriali con correzione Doppler, APRS,
  radiosonde meteo.
- Hotspot Wi-Fi automatico per usarlo in giro dal telefono, accesso con password facoltativo, backup sulla
  chiavetta dati, aggiornamento e riavvio dalla pagina.

## Cosa serve

- Raspberry Pi 4 (basta quello da 1 GB) con Raspberry Pi OS Lite 64 bit (Trixie o Bookworm).
- Un ricevitore tra RTL-SDR generica (V2), RTL-SDR Blog V3 e Airspy Mini (si sceglie nelle Impostazioni; ognuno
  ha il suo profilo) e un'antenna adatta alle bande.
- Facoltativa: una chiavetta USB per dati e backup (etichetta SPECTRA).

## Installazione rapida

Con nome host `spectra` e utente `spectra` impostati in Raspberry Pi Imager:

```bash
ssh spectra@spectra.local
sudo apt install -y git
git clone https://github.com/iw0fzp/spectra.git ~/spectra
cd ~/spectra && sudo ./install.sh
```

La prima installazione compila dsd-fme, digiham, acarsdec, welle-cli, readsb e radiosonde_auto_rx: sul Pi 4 da
1 GB servono circa un'ora e mezza. Poi si apre https://spectra.local (oppure http://spectra.local:8080).
Per aggiornare: Impostazioni → Aggiorna Spectra → **Aggiorna da GitHub** (oppure da SSH
`cd ~/spectra && git pull && sudo systemctl restart spectra`). Le novità di ogni versione sono in [CHANGELOG.md](CHANGELOG.md).
La guida completa, scheda per scheda, è nel [Manuale](MANUALE.md).
Il file di aggiornamento dell'ultima versione, da caricare in Impostazioni → Aggiorna Spectra → Da file, si
scarica dalla pagina [install-spectra.sh](https://github.com/iw0fzp/Spectra/blob/main/install-spectra.sh) con il pulsante
«Download raw file» (la freccia verso il basso in alto a destra).

## Connessione sicura

Spectra crea una propria piccola autorità di certificazione (CA,
10 anni) e un certificato del server per spectra.local, spectra e i suoi indirizzi IP (397 giorni, rinnovato da solo
all'avvio quando scade o cambiano gli indirizzi). Risponde in https sulla porta 443 (https://spectra.local), o 8443
se la 443 non è disponibile; l'http resta attivo (serve all'hotspot). Per togliere «Non sicura» si scarica una volta
il certificato da Impostazioni → Connessione sicura e si dice al dispositivo di fidarsene (istruzioni nella pagina
per Mac, iPhone/iPad e Android). File in ~/spectra/data/tls, fuori dai backup; si disattiva con --no-https.


## Altre funzioni

APRS (dalla v5.5, modo APRS e Altro → APRS): ricezione dei pacchetti a 1200 baud con Dire Wolf (solo ricezione,
nessuna porta di rete). Pulsanti per 144.800 e 432.500; elenco delle stazioni con posizione, distanza, commento o
messaggio, percorso, link a OpenStreetMap e aprs.fi, e pacchetti in transito. Elenco conservato 48 ore.

Radiosonde meteo (dalla v5.2, Altro → Radiosonde): con un pulsante Spectra libera la chiavetta e avvia
radiosonde_auto_rx (Project Horus), che cerca le sonde in tutta la banda 400-406 MHz e decodifica RS41, RS92, DFM,
M10/M20, iMet, LMS6, Meisei e altre. Spectra mostra tipo, numero di serie, frequenza, quota, salita/discesa,
temperatura, distanza dalla stazione e ultimo dato, con link alla mappa (OpenStreetMap) e a SondeHub; la pagina
di auto_rx con la sua mappa è sulla porta 5000 (solo consultazione). Elenco conservato 48 ore. Posizione,
nominativo e invio facoltativo a SondeHub nelle impostazioni della scheda. Installato in /opt/radiosonde_auto_rx
da install.sh (si salta con --no-sonde); il file station.cfg viene ricreato a ogni avvio partendo da
station.cfg.example della versione installata.

Menu: Ascolto, Scanner, Registro, Memorie, Impostazioni (⚙ sul telefono) e **Altro**, che apre una seconda
riga con le schede usate di rado: Alias e ID, ACARS, DAB, Decoder.

Scrittura su scheda SD ridotta: il registro raccoglie gli aggiornamenti continui e li scrive ogni 20 secondi
(gli eventi, come un nuovo segnale o la fine di una chiamata, subito), e il database non forza la scrittura
fisica a ogni salvataggio (SQLite in WAL con synchronous=NORMAL). In caso di mancanza di corrente si possono
perdere al massimo gli ultimi secondi di registro, senza danni al database.

## Come funziona

Un solo processo Python possiede la chiavetta.

- **Scansione**: la chiavetta lavora a 2,048 MS/s; i canali dei banchi attivi vengono raggruppati in finestre
  di circa 1,5 MHz e misurati tutti insieme con una FFT (1 kHz per bin). Ogni finestra richiede circa 40 ms:
  i ~960 canali da 12,5 kHz di 144-146 e 430-440 MHz si spazzano in meno di un secondo.
  Un canale è "rilevante" quando la sua potenza supera di *soglia* dB il rumore di fondo stimato nella stessa finestra.
- **Ascolto**: la chiavetta passa a 240 kS/s, sintonizzata 60 kHz a lato per evitare il picco in continua;
  il Raspberry filtra il canale e demodula in FM. L'audio FM va al browser a 16 kHz; il segnale del discriminatore
  a 48 kHz va a **dsd-fme** (via TCP), che restituisce l'audio digitale decodificato (via UDP) e il testo di stato
  da cui si leggono modo, TG, ID ecc.
- In modo **AUTO** dsd-fme cerca qualsiasi sincronismo digitale; se non ne trova, si ascolta l'audio FM.

Il carico sul Raspberry Pi 4 è modesto (indicativamente 20-35% di un core in scansione).

## Installazione

Configurazione di riferimento: nome host `spectra`, utente `spectra` (impostati in Raspberry Pi Imager).
Collegamento: `ssh spectra@spectra.local`, interfaccia: `http://spectra.local:8080/`.

Su Raspberry Pi OS (64 bit consigliato), copiare la cartella sul Raspberry e:

```bash
cd spectra
chmod +x install.sh
sudo ./install.sh            # oppure: sudo ./install.sh --no-dsd
```

Lo script installa i pacchetti, esclude il driver DVB-T, compila mbelib e dsd-fme (da github.com/lwvmobile),
crea l'ambiente Python e il servizio `spectra`. Poi aprire `http://spectra.local:8080/` (nome host `spectra`; in alternativa l'indirizzo IP del Raspberry).

Comandi utili:

```bash
sudo systemctl status spectra          # stato
journalctl -u spectra -f              # log in diretta
sudo systemctl restart spectra        # riavvio
```

### Prova senza chiavetta

```bash
python3 -m venv venv && ./venv/bin/pip install aiohttp numpy
./venv/bin/python -m rtlrx --sim --port 8080
```

Con `--sim` una chiavetta simulata genera portanti FM intermittenti su 145,5125, 145,600, 430,975, 433,500 e 446,03125 MHz.

## Uso

1. **Attiva l'audio** con il pulsante in alto (i browser lo richiedono).
2. Scheda **Ascolto**: frequenza, modo, banda, ▶. Squelch regolabile; ±12,5/25 kHz per spostarsi.
3. Scheda **Scanner**: attiva i banchi, regola la soglia, ▶ Avvia scansione.
   - Colonna *Ascolta*: se attiva lo scanner si ferma sul segnale; se disattiva si limita a registrarlo e prosegue.
   - Durante l'ascolto: **Salta** mette il canale in pausa (30 s, configurabile); **Escludi frequenza** lo toglie dalla scansione.
   - Clic su una barra del grafico di scansione per ascoltare quel canale.
4. Scheda **Registro**: sessioni e frequenze più attive, clic sulla frequenza per ascoltarla, esportazione CSV
   (separatore `;`, apribile in Excel/LibreOffice).

Una **sessione** raggruppa le rilevazioni della stessa frequenza finché non resta silenziosa per più di 8 s
(*Nuova sessione dopo silenzio di*).

## Avvio automatico

Nella scheda **Scanner** la spunta *Avvio automatico* fa sì che, ogni volta che il Raspberry
si accende o Spectra si riavvia (anche dopo un blackout), la scansione dei banchi attivi parta da sola e registri
le frequenze ricevute, senza aprire il browser. In alto compare il riquadro AVVIO AUTOMATICO.

- Se all'accensione la chiavetta non è ancora pronta o è scollegata, Spectra lo segnala (ATTESA CHIAVETTA) e riprova
  ogni 10 secondi; lo stesso succede se la chiavetta si scollega durante la scansione.
- Il pulsante Stop ferma la scansione fino al prossimo avvio; la spunta resta attiva finché non la togli.
- Per un funzionamento senza sorveglianza conviene disattivare *Ascolta* nei banchi: lo scanner registra soltanto,
  senza fermarsi sui segnali, e copre tutti i canali più spesso.

## Backup e ripristino

Nella scheda **Impostazioni**, sezione *Backup e ripristino*:

- **Scarica backup completo** salva un unico file `spectra_backup_AAAAMMGG_HHMM.json` con impostazioni, banchi,
  frequenze escluse, opzione di avvio automatico e (se spuntato) l'intero registro delle frequenze ricevute.
- **Ripristina** carica un file di backup: mostra cosa contiene, chiede conferma e sostituisce configurazione e,
  se spuntato, registro. Se il backup ha l'avvio automatico attivo, la scansione riparte subito.

Il backup serve anche per passare a un altro Raspberry o dopo aver riscritto la scheda SD. In alternativa, a mano,
basta copiare la cartella `~/spectra/data` (`config.json` e `registro.db`).

## Aggiornare Spectra

Dalla versione 2.2 si aggiorna dalla pagina: Impostazioni → **Aggiorna Spectra** → scegli il file
`install-spectra.sh` ricevuto (anche dal telefono) → **Aggiorna**. Spectra controlla che il file sia suo e ne
mostra la versione, installa i file nuovi, si riavvia e la pagina si ricarica da sola. Impostazioni, memorie e
registro restano; la versione precedente viene conservata in `~/spectra.prev`.

Se un aggiornamento cambia anche parti di sistema (pacchetti, servizi), Spectra lo segnala: in quel caso, quando
si può, va completato da SSH con `bash ~/install-spectra.sh` (il file è già sul Raspberry).

Per tornare alla versione precedente (da SSH):
`rm -rf ~/spectra/rtlrx ~/spectra/static && cp -a ~/spectra.prev/rtlrx ~/spectra.prev/static ~/spectra/ && sudo systemctl restart spectra`

## Accesso con password

Impostazioni → Accesso con password. Finché non la imposti, Spectra resta aperto come prima a chiunque sia sulla tua rete o sull'hotspot. Con la password, pagina, comandi, audio e aggiornamenti richiedono l'accesso; "Ricorda questo dispositivo" vale 90 giorni (altrimenti 12 ore). Dopo 5 tentativi sbagliati l'accesso si blocca per un minuto.

Il flusso MP3 per VLC e app radio funziona anche con la password: l'indirizzo mostrato in Ascolto contiene una chiave (`?k=...`) che cambia ogni volta che cambi la password.

La password sta in `~/spectra/data/accesso.json`, fuori dalla configurazione: backup e ripristino non la toccano. Se la dimentichi:

```
sudo rm ~/spectra/data/accesso.json && sudo systemctl restart spectra
```

## Pulizia automatica del registro

Impostazioni → Archivio dati. Sessioni, chiamate e messaggi ACARS più vecchi del periodo scelto (90 giorni di base, oppure "sempre") vengono cancellati una volta al giorno, la prima volta 5 minuti dopo l'avvio. Memorie, banchi, alias e modi fissati restano. "Pulisci ora" la esegue subito.

## S-meter

In Ascolto, accanto allo SNR, compaiono l'unità S (scala IARU sopra i 30 MHz: S9 = -93 dBm, 6 dB per unità) e i dBm stimati, preceduti da "≈": la chiavetta non è uno strumento tarato e il valore è indicativo (± 10 dB). Compare solo con un guadagno fisso (es. 38.6 in Impostazioni → Chiavetta); con "auto" il livello non è stimabile.

La soglia dello scanner e lo squelch restano in SNR: è la misura giusta per decidere se c'è un segnale, perché non cambia con il guadagno.

## Pausa della scansione

Accanto a Salta c'è **⏸ Pausa**:
- durante la scansione la ferma dov'è; **▶ Riprendi** continua dallo stesso punto;
- su un segnale trovato resta in ascolto su quella frequenza senza limiti di tempo (niente "ascolto massimo"
  né ritorno alla scansione quando il segnale cessa); Riprendi torna alla scansione.

**■ Stop** invece ferma tutto e la scansione successiva riparte da capo.

## Memorie

Dalla scheda Ascolto, **★ Memorizza** salva con un nome (e una nota facoltativa) frequenza, modo, larghezza di
banda, squelch (valore o automatico) e slot DMR. Le memorie compaiono nella tabella sotto i comandi: ▶ le
richiama con tutti i parametri, ✎ le rinomina o le aggiorna con i parametri attuali, ✕ le elimina. La memoria
in ascolto è evidenziata. Le memorie fanno parte della configurazione, quindi entrano nei backup.

## Lettura continua in ascolto

In ascolto la chiavetta viene letta in modo continuo (asincrono, come fa rtl_fm): nessun campione va perso
mentre Spectra elabora il blocco precedente. Con la lettura a blocchi i modi digitali perdevano il passo dei
simboli e le supertrame vocali DMR si spezzavano (voci incomprensibili, `Frame Sync Err`). La scansione usa
ancora la lettura a blocchi, dove le pause non contano.

L'audio DMR di dsd-fme può arrivare stereo (uno slot per canale) o mono secondo versione e opzioni. Spectra
lo riconosce dalla quantità di dati (8 kHz stereo = 32000 byte/s, mono = 16000) e ogni 5 secondi di audio
scrive nel Decoder una riga di controllo (`# audio dsd-fme: ... byte/s, formato ..., livello pari/dispari ...`).
Con "entrambi gli slot", se un canale è muto si ascolta l'altro, e se i due canali portano la stessa voce se ne
fa la media invece di sommarli. In caso di dubbio il formato si può forzare in Impostazioni → Decoder.

## AFC: frequenza ricentrata nei modi digitali

I modi digitali (DMR, D-STAR, NXDN, YSF, dPMR, M17) sopportano pochissimo errore di frequenza: con una
chiavetta senza TCXO, che sbaglia di decine di ppm e deriva scaldandosi, il segnale arriva fuori centro e
il decoder perde bit (voci robotiche, talkgroup illeggibili). L'AFC misura di quanto il segnale è spostato
e lo riporta al centro da solo, seguendo anche la deriva. Funziona quando il segnale supera 10 dB di SNR.

- In Ascolto compare `AFC ±x,xx kHz`, la correzione in uso.
- Dopo qualche secondo su un segnale stabile Spectra stima l'errore della chiavetta in ppm e propone la
  correzione da impostare, con il pulsante **Applica**: così anche l'FM e la scansione partono centrati.
- La stima passa da una frequenza all'altra: un nuovo canale digitale parte già corretto.
- Si spegne in Impostazioni → Ascolto ("AFC"); la correzione massima predefinita è 7,5 kHz attorno al centro.
- Non agisce su FM e AM, dove il filtro di canale è già abbastanza largo.
- **Ricerca larga della portante** (canali da 12,5 kHz): finché l'errore della chiavetta non è noto, se il canale
  è vuoto ma vicino c'è un segnale, Spectra si sposta lì. Cerca fino a 30 ppm (circa 13 kHz a 433 MHz, al
  massimo 18 kHz), mai dove starebbe il canale accanto, e torna indietro se il decoder non aggancia entro due
  secondi. Con 20 ppm di errore a 433 MHz il DMR passa da niente al 93% di trame giuste. Si spegne in
  Impostazioni → Ascolto.
- **Ripasso dell'inizio**: dopo un aggancio il decoder riceve di nuovo gli ultimi 0,64 s rifatti alla frequenza
  giusta, così l'intestazione con ID e talkgroup non va persa.

## Hotspot Wi-Fi: Spectra in giro, dal telefono

All'accensione il Raspberry cerca per 40 secondi il Wi-Fi di casa. Se non lo trova accende una propria rete
Wi-Fi, **Spectra** (password scelta durante l'installazione; se lasciata vuota ne viene creata una casuale, mostrata alla fine).

- Collegando il telefono alla rete Spectra, Spectra si apre da solo, come la pagina di accesso del Wi-Fi di un
  albergo. In ogni caso l'indirizzo è `http://10.42.0.1` (anche `http://10.42.0.1:8080`).
- Il telefono resta senza Internet su quella rete (Android e iPhone lo segnalano e usano i dati mobili per il
  resto); se il Raspberry ha il cavo di rete collegato, il telefono naviga attraverso di lui.
- **Ora**: il Raspberry non ha un orologio a batteria e senza Internet, dopo un riavvio, avrebbe l'ora sbagliata
  (e con lei gli orari di registro, chiamate e ACARS). Quando apri Spectra, il browser gli passa l'ora del
  telefono e Spectra corregge quella di sistema se è sbagliata di oltre 30 secondi. Con Internet vale l'ora di rete.
- Nome e password della rete si cambiano da Impostazioni → Rete Wi-Fi e hotspot.
- Per tornare al Wi-Fi di casa basta riavviare il Raspberry quando è in casa (oppure `sudo nmcli connection down
  spectra-hotspot`).
- Il Pi 4 ha una sola radio Wi-Fi: o è collegato al Wi-Fi di casa o fa da hotspot. Con il cavo di rete collegato
  al router può fare da hotspot restando raggiungibile anche da casa.
- Senza Internet non si aggiorna il database RadioID; tutto il resto funziona (ricezione, decodifica, registro,
  flusso MP3 sul telefono).

## Flusso MP3

L'audio che Spectra sta ascoltando è disponibile anche come flusso MP3 per altre app:

```
http://spectra.local:8080/stream.mp3
```

- Si apre con VLC, con le app radio del telefono, con lettori di rete o con altri programmi; c'è anche la playlist
  `http://spectra.local:8080/stream.m3u`.
- Contiene ciò che si sente nell'interfaccia: FM, AM e voce digitale decodificata, anche durante la scansione
  automatica quando lo scanner si ferma su un segnale. Quando lo squelch è chiuso trasmette silenzio, così la
  connessione resta aperta.
- I lettori che leggono i metadati (VLC, molte app radio) mostrano nel titolo frequenza, modo, talkgroup e
  nominativo, aggiornati in diretta.
- Mono, 16 kHz, 32 kbit/s di base (da 16 a 64 nella scheda Ascolto): circa 14 MB l'ora per ascoltatore.
- Un solo encoder (lame, installato da `install.sh`; in mancanza ffmpeg) serve tutti gli ascoltatori; si avvia
  al primo collegamento e si ferma 30 secondi dopo l'ultimo.
- Per il DAB ogni programma ha già il proprio flusso: `http://spectra.local:8080/dab/stream/<SID>`.
- Il flusso è raggiungibile da chiunque sia nella rete di casa; per ascoltarlo da fuori serve un accesso
  remoto (per esempio Tailscale), non l'apertura di porte sul router.

## Chiavetta dati e backup automatici

Registro, chiamate, messaggi ACARS, database RadioID, registrazioni audio e backup vengono salvati su una
chiavetta USB, per non consumare la scheda SD con le scritture continue. La configurazione (piccola e scritta
di rado) resta sulla SD ed è comunque compresa in ogni backup.

**Preparazione** (una volta sola; la chiavetta viene cancellata):

```bash
cd ~/spectra
sudo ./prepara-chiavetta.sh
```

Lo script elenca i dischi USB, chiede quale usare, chiede di scrivere CANCELLA, la formatta in ext4 con etichetta
`SPECTRA` e la monta su `/mnt/spectra`. Rifiuta dischi non USB e il disco di sistema. Una chiavetta da 16-32 GB
di buona marca basta per anni di registro e qualche migliaio di ore di audio compresso nel limite impostato.

- Montaggio automatico all'avvio e anche inserendo la chiavetta a Raspberry acceso.
- Al primo uso Spectra sposta sulla chiavetta i dati già raccolti sulla SD.
- Se la chiavetta manca, Spectra salva sulla SD e mostra in alto SENZA CHIAVETTA DATI. Togliendola o
  inserendola, Spectra si riavvia da solo entro 15 secondi e cambia supporto.
- Con meno di 300 MB liberi le registrazioni audio si sospendono; resta il limite di spazio delle registrazioni.

**Backup automatici** (Impostazioni → Backup e ripristino): ogni giorno all'ora scelta (predefinita 03:00) un
backup completo compresso `spectra_backup_AAAAMMGG_HHMM.json.gz` nella cartella `backup` della chiavetta; si
tengono gli ultimi 14 (modificabile). Dall'elenco si scarica o si ripristina ogni backup; c'è anche
*Esegui backup ora*. Le registrazioni audio non entrano nel backup (restano sulla chiavetta).

## Correzione PPM

Un solo numero in Impostazioni → Chiavetta → Correzione PPM. Con la RTL-SDR Blog V3 (TCXO) va bene 0. Con una chiavetta senza TCXO, se le stazioni compaiono spostate di qualche kHz, prova valori tra -60 e +60 finché il segnale non cade al centro del canale; nei modi digitali l'AFC ricentra da solo i piccoli scostamenti e la ricerca larga anche quelli grandi, ma un PPM giusto resta la soluzione migliore.
## DAB e DAB+

Scheda **DAB**: radio digitale della Banda III (174-240 MHz), decodificata da
[welle-cli](https://github.com/AlbrechtL/welle.io), compilato da `install.sh` senza interfaccia grafica.

- **Cerca multiplex**: misura in pochi secondi la potenza su tutti i canali da 5A a 13F, poi avvia welle-cli sui
  canali con segnale e ne legge nome del multiplex e programmi (circa 20 secondi ciascuno). Il risultato resta
  memorizzato ed è compreso nel backup.
- Cliccando ▶ su un programma: audio nel browser (welle-cli lo converte in MP3, Spectra lo inoltra), testo in
  scorrimento (DLS: titolo del brano, notizie), slideshow (copertine, loghi), tipo DAB o DAB+, genere, SNR.
- *Sintonizza* permette di scegliere a mano qualsiasi canale, anche quelli N.
- Come per l'ACARS, mentre il DAB è attivo la chiavetta è occupata: avviando scansione, ascolto o ACARS il DAB
  si ferma da solo. Durante la ricerca dei multiplex la scansione si sospende e poi riprende.
- Il filtro FM 88-108 MHz non tocca la Banda III. Per il DAB l'antenna ideale è verticale, lunga circa 30 cm
  per lato (dipolo a mezz'onda a 225 MHz).

## Registrazione IQ

Scheda Ascolto, riquadro *Registrazione IQ*: salva il segnale grezzo della chiavetta attorno a una frequenza,
per 10 secondi fino a 5 minuti, con larghezza di 240 kHz (0,5 MB/s), 1 MHz (2 MB/s) o 2 MHz (4 MB/s).

- Formato SigMF: un file `.sigmf-data` (campioni I/Q a 8 bit senza segno, `cu8`, come `rtl_sdr`) e un file
  `.sigmf-meta` con frequenza, sample rate, data, PPM, guadagno e nota. Si aprono con inspectrum, GNU Radio,
  SDR++, URH e strumenti simili.
- Il centro della registrazione è spostato di 60 kHz (200 kHz per le larghezze maggiori) rispetto alla frequenza
  indicata, perché il picco in continua della chiavetta non cada sul segnale; il file meta lo riporta.
- Durante la registrazione ascolto, scansione o ACARS si fermano e poi riprendono. I file vanno sulla chiavetta
  dati, nella cartella `iq`; Spectra rifiuta la registrazione se lo spazio libero non basta con 500 MB di margine.

## Banchi predefiniti

| Banco | Intervallo | Passo | Modo | Canali |
|-------|-----------|-------|------|--------|
| Air Civ | 118-137 MHz | 8,33 kHz | AM | 2.281 |
| Air Mil | 225-400 MHz | 25 kHz | AM | 7.001 |
| VHF HIGHT | 143-174 MHz | 12,5 kHz | tutti i modi (AUTO) | 2.481 |
| VHF LOW | 30-80 MHz | 12,5 kHz | FM | 4.001 |
| UHF | 380-470 MHz | 12,5 kHz | tutti i modi (AUTO) | 7.201 |

Sono inclusi, spenti, anche *VHF 2 m*, *UHF 70 cm ripetitori* e *PMR446*, utili per sorvegliare solo quelle bande.

- Con tutti e cinque i banchi attivi Spectra scansiona circa 22.000 canali in 228 finestre: una passata completa
  richiede circa 10 secondi (di più quando si ferma ad ascoltare). Per sorvegliare una banda con più rapidità,
  spegni gli altri banchi.
- Dove due banchi si sovrappongono (380-400 MHz tra Air Mil e UHF) vale il primo dell'elenco: le frequenze
  multiple di 25 kHz restano in AM, le altre passano a UHF.
- In AM la banda di ascolto predefinita è 8 kHz, adatta sia ai canali da 8,33 kHz sia a quelli da 25 kHz.
- *Soppressione dei canali adiacenti*: un segnale forte non "accende" anche i canali vicini; tra canali
  contigui sopra soglia viene registrato solo il più forte.
- Su una installazione precedente i cinque banchi vengono aggiunti in testa all'elenco al primo avvio,
  senza toccare quelli esistenti.

## Messa a punto

- **Guadagno**: per lo scanner è preferibile un valore fisso (es. 30-40 dB) ad "auto": evita che segnali forti
  vicini (broadcast, cercapersone) desensibilizzino la chiavetta. Con antenne esterne su siti affollati scendere a 20-28 dB.
- **PPM**: con la V3 lascia 0; con chiavette senza TCXO vedi "Correzione PPM" sopra.
- **Squelch automatico** (spunta *Automatico* accanto allo squelch, nella scheda Ascolto): mentre il canale è
  chiuso Spectra misura il suo rumore e tiene la soglia a "margine" dB (5 di base, in Impostazioni) sopra la media
  più due deviazioni standard, tra 3 e 25 dB. Su un canale pulito la soglia scende e passano anche i segnali deboli;
  su un canale disturbato sale e il rumore non apre lo squelch. Vale per l'ascolto manuale e per l'audio quando lo
  scanner si ferma su un segnale. La stima riparte da zero a ogni cambio di frequenza e si assesta in pochi secondi.
- **Soglia**: 8-12 dB è un buon compromesso. Più bassa trova segnali deboli ma registra anche disturbi.
- **Birdie**: le chiavette generano portanti spurie fisse. Spectra le riconosce da sola (portanti strette e
  ferme, presenti passata dopo passata) e le esclude in automatico; l'elenco è nella scheda Scanner, «Spurie
  escluse da Spectra», con Ripristina ed Escludi per sempre. Quelle che sfuggono si escludono con ⛔.
- **Soglia imparata**: per ogni canale Spectra impara il rumore abituale e alza la soglia dove il fondo è più
  alto, così un canale disturbato non riempie il registro di sessioni false.
- **Intermodulazione**: con segnali forti vicini la chiavetta crea copie false; Spectra se ne accorge confrontando
  due letture a guadagni diversi e abbassa il guadagno solo dove serve (avviso nella scheda Ascolto).
- **NXDN48** usa canali da 6,25 kHz: creare un banco con passo e banda 6,25.

## Decodifica digitale

Le funzioni riprendono idee di altri SDR open source (OpenWebRX+, SDRTrunk, DSDPlus, dsd-fme/dsd-neo):

- **Modi**: AM (banda aeronautica), CW con decodifica del testo, DMR, DMR diretto/DCDM, D-STAR, YSF (C4FM), M17, NXDN48,
  NXDN96, dPMR, oltre a FM e AUTO.
- **DMR diretto e DCDM**: il modo *DMR diretto/DCDM* è pensato per il simplex tra radio, compreso il Dual Capacity
  Direct Mode, in cui una radio fornisce il sincronismo e si usano entrambi gli slot senza ripetitore. Le chiamate
  dei due slot sono separate e indicate come D1 e D2 (convenzione MotoTRBO), anche nei nomi dei file WAV.
  Spectra riconosce il traffico diretto anche ascoltando in DMR o in AUTO.
  La decodifica vera e propria dipende da dsd-fme (opzione `-fs`, DMR TDMA da ripetitore e simplex): se la versione
  installata non aggancia il DCDM, si può provare dsd-neo indicandolo come eseguibile in Impostazioni.
- **Chiamate**: ogni trasmissione digitale diventa una riga del registro con modo, slot DMR, talkgroup, ID,
  nominativo e durata (scheda Registro, sezione Chiamate, esportabile in CSV). Le chiamate sui due slot DMR
  sono gestite separatamente e mostrate in diretta sotto la frequenza.
- **Database RadioID** (scheda Alias e ID): scarica da https://radioid.net/static/user.csv (indirizzo modificabile) l'elenco degli ID DMR radioamatoriali
  e mostra nominativo, nome e località di chi trasmette. Aggiornamento manuale o automatico ogni 7/30 giorni.
- **Alias**: nomi per talkgroup e ID radio; con *Ignora* la chiamata non si ascolta, non si registra e lo scanner
  passa oltre. Import/export in formato `group.csv` di dsd-fme/dsd-neo (`id,mode,name`, mode B = ignora).
- **Niente modi "imparati"** (dalla v5.0): in AUTO il modo si riconosce ogni volta dal segnale, senza ricordare
  quello delle volte precedenti; un modo ricordato male faceva partire il decoder sbagliato.
- **Registrazione audio** (Impostazioni): un WAV per chiamata, con nome tipo
  `231155_433.50000_DMR_TS1_TG2222_ID2221001_IW0FZP.wav`, ascoltabile dal Registro; spazio massimo configurabile,
  le registrazioni più vecchie vengono cancellate.
- **Audio DMR**: entrambi gli slot, solo TS1 o solo TS2 (scheda Ascolto). Opzione per DMR con polarità invertita (`-xr`).
- **Ripiego automatico**: se la versione di dsd-fme installata non accetta l'opzione di un modo, Spectra passa da
  solo al rilevamento automatico e lo segnala.

## ACARS

La scheda **ACARS** decodifica i messaggi dati tra aerei e stazioni di terra (AM, 2400 bit/s) con
[acarsdec](https://github.com/f00b4r0/acarsdec), compilato da `install.sh`. Frequenze predefinite:
131,725 MHz (principale) e 131,525 e 131,825 MHz (secondarie), decodificate contemporaneamente; si possono
cambiare (fino a 8, tra 118 e 137 MHz, entro 1,8 MHz).

- Mentre l'ACARS è attivo la chiavetta è usata da acarsdec: scansione e ascolto sono sospesi. Avviando la
  scansione o l'ascolto, l'ACARS si ferma da solo e la chiavetta torna a Spectra.
- Ogni messaggio finisce nel registro con ora, frequenza, livello, marche dell'aereo, volo, label (con il
  significato delle più comuni), numero di messaggio e testo; elenco degli aerei ricevuti; ricerca, filtro per
  label ed esportazione CSV. I messaggi sono compresi nel backup completo.
- *Solo messaggi degli aerei* (opzione `-A`) esclude quelli trasmessi da terra.
- *ACARS automatico all'accensione*: dopo ogni avvio parte l'ACARS invece della scansione (ha la precedenza
  sulla scansione automatica). Se acarsdec si chiude, Spectra lo riavvia dopo 10 secondi.
- Guadagno, PPM e indice della chiavetta sono quelli delle Impostazioni.

## Il decoder dsd-fme

Le opzioni passate a dsd-fme sono modificabili in *Impostazioni*, senza toccare il codice. Valori predefiniti:

| Modo   | Opzioni |
|--------|---------|
| AUTO   | `-ft` (DMR, YSF, P25); se in 3 s non aggancia niente, seconda prova con `-fa` (D-STAR, NXDN) |
| DMR    | `-fs` (DMR stereo, entrambi gli slot) |
| DMR diretto/DCDM | `-fs` |
| D-STAR | `-fd`   |
| NXDN48 | `-fi`   |
| NXDN96 | `-fn`   |
| YSF    | `-fy`   |
| M17    | `-fz`   |
| dPMR   | `-fm`   |

Sempre aggiunti: `-i tcp:127.0.0.1:7356 -o udp:127.0.0.1:23456`. Dopo l'installazione conviene verificare con
`dsd-fme -h` che le opzioni corrispondano alla versione compilata. Per DMR invertito aggiungere `-xr` negli argomenti
extra. La scheda **Decoder** mostra in diretta l'uscita di dsd-fme ed è il primo posto dove guardare se il digitale non si sente.
Le comunicazioni cifrate vengono segnalate come tali ma non decodificate.

## Struttura

```
rtlrx/app.py       server web, API REST, WebSocket
rtlrx/engine.py    thread della chiavetta: ascolto, scansione, hold
rtlrx/dsp.py       filtri, demodulatore FM, misure di potenza
rtlrx/decoder.py   gestione di dsd-fme (TCP in, UDP out, lettura stato)
rtlrx/store.py     registro SQLite (sessioni, chiamate)
rtlrx/auth.py      accesso con password (facoltativo), sessioni e chiave del flusso MP3
rtlrx/radioid.py   database ID RadioID (data/radioid.db)
rtlrx/recorder.py  registrazione WAV delle chiamate (data/audio)
rtlrx/acars.py     gestione di acarsdec e raccolta dei messaggi ACARS
rtlrx/dab.py       gestione di welle-cli per DAB/DAB+ (canali della Banda III)
rtlrx/stream.py    flusso MP3 /stream.mp3 con metadati del titolo
rtlrx/storage.py   chiavetta dati, ripiego su SD, spostamento dei dati
rtlrx/backup.py    backup completi automatici con rotazione
prepara-chiavetta.sh  formatta e monta la chiavetta dati
system/spectra-wifi-auto  sceglie all'avvio tra Wi-Fi di casa e hotspot
system/spectra-net    operazioni di sistema consentite a Spectra (ora, hotspot, aggiornamento del sistema, riavvio e spegnimento)
rtlrx/config.py    configurazione e banchi (data/config.json)
rtlrx/sim.py       chiavetta simulata
rtlrx/tones.py     CTCSS, DCS, DTMF e selettive delle chiamate FM
tests/sens/        prove di sensibilità della catena d'ascolto con valori di riferimento (vedi il suo README)
static/            interfaccia web, icone e manifest
data/              config.json (sulla SD)
/mnt/spectra/spectra-data/   registro.db, radioid.db, audio/, backup/ (sulla chiavetta)
```

## Icona e app sul telefono

L'icona (un'antenna che irradia) compare nella scheda del browser. Su telefono, dal menu del browser,
"Aggiungi a schermata Home" crea un'icona Spectra che apre l'interfaccia a tutto schermo.

## Problemi frequenti

- **"usb_claim_interface error -6"** o chiavetta occupata: è attivo il driver DVB-T o un altro programma
  (rtl_tcp, OpenWebRX) usa la chiavetta. Ricollegarla dopo `install.sh` o riavviare.
- **Audio a scatti**: rete Wi-Fi debole; l'audio viaggia sul WebSocket insieme ai grafici.
- **Il digitale non decodifica**: controllare PPM, provare il modo specifico invece di AUTO, guardare la scheda Decoder.

## Prove di sensibilità (per chi modifica il codice)

`tests/sens/sens.py` passa segnali generati al computer nella stessa catena d'ascolto di Spectra, per le RTL-SDR e
per l'Airspy, e misura DMR (trame voce giuste con dsd-fme e digiham), FM (SINAD), CW (caratteri giusti) e toni
(CTCSS, DCS, DTMF, selettive) con rumore, scostamento di frequenza, evanescenza, rumore di fase, canale accanto e
segnale forte vicino. Confronta i risultati con `tests/sens/baseline.json` e fallisce se qualcosa peggiora oltre la
tolleranza. Livello rapido circa 3 minuti, completo circa 15. Le prove DMR richiedono una registrazione del
discriminatore indicata con `SPECTRA_DMR_SAMPLE`. Dettagli nel [README della cartella](tests/sens/README.md).

## Nota

In Italia l'ascolto di comunicazioni non destinate al pubblico è regolato dalla legge: l'uso dei banchi
e delle registrazioni è responsabilità di chi utilizza il ricevitore.


## Licenza e crediti

Spectra è software libero, distribuito con licenza GNU GPL versione 3 (file [LICENSE](LICENSE)).

Spectra usa come programmi esterni, scaricati e compilati da `install.sh` dai rispettivi progetti:
[dsd-fme](https://github.com/lwvmobile/dsd-fme) e [mbelib](https://github.com/lwvmobile/mbelib),
[digiham](https://github.com/jketterl/digiham), [csdr](https://github.com/jketterl/csdr) e
[codecserver](https://github.com/jketterl/codecserver) di Jakob Ketterl (OpenWebRX),
[codecserver-softmbe](https://github.com/knatterfunker/codecserver-softmbe),
[acarsdec](https://github.com/f00b4r0/acarsdec), [welle.io](https://github.com/AlbrechtL/welle.io),
[readsb](https://github.com/wiedehopf/readsb), [radiosonde_auto_rx](https://github.com/projecthorus/radiosonde_auto_rx)
e [Dire Wolf](https://github.com/wb2osz/direwolf). L'elenco dei satelliti viene dal progetto
[Ferrite](https://github.com/FerriteFW) (licenza CC BY-SA 4.0); le mappe usano [Leaflet](https://leafletjs.com)
e OpenStreetMap.

Alcune idee delle versioni 7.32-7.36 (intermodulazione, soglia imparata e spurie, prove di sensibilità, toni FM,
ricerca larga della portante) vengono da [OnAir SDR](https://github.com/adswill/OnAir-SDR); il codice è scritto da
zero per Spectra.

La decodifica della voce AMBE (dsd-fme, softmbe) usa mbelib, che implementa algoritmi coperti da brevetti in
alcuni paesi: verificate le norme del vostro paese prima di usarla.
