# Spectra: installazione completa
# Incollare tutto nel terminale SSH del Raspberry Pi 4
mkdir -p ~/spectra/rtlrx ~/spectra/static ~/spectra/system ~/spectra/docs
cd ~/spectra
# conserva registro e impostazioni di una eventuale installazione precedente (rtlscanner)
if [ -d ~/rtlscanner/data ] && [ ! -d ~/spectra/data ]; then cp -r ~/rtlscanner/data ~/spectra/data; fi

cat > README.md <<'__SPECTRA_FINE_FILE__'
# Spectra

Ricevitore e scanner VHF/UHF per Raspberry Pi 4 con una chiavetta RTL-SDR, comandato dal browser (computer,
tablet o telefono). Versione 7.20, creato da IW0FZP.

![Spectra in ascolto su un ponte DMR: frequenza, S-meter, talkgroup e ID della chiamata, spettro del canale](docs/schermata.jpg)

## Cosa fa

- **Ascolto** in FM, AM (aeronautica), CW, DMR, D-STAR, NXDN, YSF e AUTO, con l'audio direttamente nel browser
  e un flusso MP3 per VLC e app radio.
- **Scanner a banchi** (intervalli con passo o elenchi di frequenze), con memorie prioritarie, esclusioni e
  conferma con la decodifica nei banchi digitali: un segnale entra nel registro solo se è reale.
- **Registro** delle attività, raggruppabile per frequenza, con TG, ID, slot e nominativi; esportazione CSV.
- **Decodifica digitale** con dsd-fme oppure, per il DMR, con digiham (il decoder di OpenWebRX).
- **Altro**: ACARS, DAB/DAB+, ADS-B con mappa, satelliti radioamatoriali con correzione Doppler, APRS,
  radiosonde meteo.
- Hotspot Wi-Fi automatico per usarlo in giro dal telefono, accesso con password facoltativo, backup sulla
  chiavetta dati, aggiornamento e riavvio dalla pagina.

## Cosa serve

- Raspberry Pi 4 (basta quello da 1 GB) con Raspberry Pi OS Lite 64 bit (Trixie o Bookworm).
- Una chiavetta RTL-SDR (R820T/R828D; consigliata la RTL-SDR Blog V3 o V4) e un'antenna adatta alle bande.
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
- Si spegne in Impostazioni → Ascolto ("AFC"); la correzione massima predefinita è 7,5 kHz.
- Non agisce su FM e AM, dove il filtro di canale è già abbastanza largo.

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

Un solo numero in Impostazioni → Chiavetta → Correzione PPM. Con la RTL-SDR Blog V3 (TCXO) va bene 0. Con una chiavetta senza TCXO, se le stazioni compaiono spostate di qualche kHz, prova valori tra -60 e +60 finché il segnale non cade al centro del canale; nei modi digitali l'AFC ricentra comunque da solo i piccoli scostamenti.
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
- **Birdie**: le chiavette generano portanti spurie fisse. Si riconoscono perché compaiono sempre, con SNR costante:
  escluderle con ⛔.
- **NXDN48** usa canali da 6,25 kHz: creare un banco con passo e banda 6,25.

## Decodifica digitale

Le funzioni riprendono idee di altri SDR open source (OpenWebRX+, SDRTrunk, DSDPlus, dsd-fme/dsd-neo):

- **Modi**: AM (banda aeronautica), DMR, DMR diretto/DCDM, D-STAR, YSF (C4FM), M17, NXDN48, NXDN96, dPMR, oltre a FM e AUTO.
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

La decodifica della voce AMBE (dsd-fme, softmbe) usa mbelib, che implementa algoritmi coperti da brevetti in
alcuni paesi: verificate le norme del vostro paese prima di usarla.
__SPECTRA_FINE_FILE__

cat > MANUALE.md <<'__SPECTRA_FINE_FILE__'
# Manuale di Spectra

Guida all'uso di Spectra, ricevitore e scanner VHF/UHF per Raspberry Pi 4 con chiavetta RTL-SDR.
Per l'installazione rapida e i crediti vedi il [README](README.md); per le novità di ogni versione il
[CHANGELOG](CHANGELOG.md).

## Indice

1. [Prima di cominciare](#1-prima-di-cominciare)
2. [Installazione](#2-installazione)
3. [Il primo avvio](#3-il-primo-avvio)
4. [La pagina di Spectra](#4-la-pagina-di-spectra)
5. [Ascolto](#5-ascolto)
6. [Scanner](#6-scanner)
7. [Registro](#7-registro)
8. [Memorie](#8-memorie)
9. [Altro: Alias e ID](#9-alias-e-id)
10. [Altro: ACARS](#10-acars)
11. [Altro: DAB e DAB+](#11-dab-e-dab)
12. [Altro: ADS-B](#12-ads-b)
13. [Altro: Satelliti](#13-satelliti)
14. [Altro: APRS](#14-aprs)
15. [Altro: Radiosonde](#15-radiosonde)
16. [Altro: Decoder](#16-decoder)
17. [Impostazioni](#17-impostazioni)
18. [Usare Spectra in giro: l'hotspot](#18-usare-spectra-in-giro-lhotspot)
19. [Chiavetta dati e backup](#19-chiavetta-dati-e-backup)
20. [Aggiornare Spectra](#20-aggiornare-spectra)
21. [Messa a punto](#21-messa-a-punto)
22. [Problemi frequenti](#22-problemi-frequenti)
23. [Comandi utili da SSH](#23-comandi-utili-da-ssh)

---

## 1. Prima di cominciare

**Cosa serve**

- Raspberry Pi 4 (basta quello da 1 GB) con alimentatore ufficiale da 3 A: un alimentatore debole è la causa più
  comune della chiavetta che si stacca da sola.
- Scheda microSD da almeno 16 GB con Raspberry Pi OS Lite 64 bit (Trixie o Bookworm).
- Chiavetta RTL-SDR con sintonizzatore R820T o R828D. Le RTL-SDR Blog V3 e V4 hanno un oscillatore stabile
  (TCXO) e non richiedono correzioni di frequenza; le chiavette generiche funzionano ma vanno calibrate.
- Un'antenna adatta alle bande che vuoi ascoltare. L'antennina in dotazione basta per le prove.
- Facoltativa ma consigliata: una chiavetta USB da 16-32 GB per registro, audio e backup.

**Una nota legale.** In Italia l'ascolto di comunicazioni non destinate al pubblico è regolato dalla legge.
L'uso dei banchi, delle registrazioni e dei dati raccolti è responsabilità di chi usa il ricevitore.

## 2. Installazione

1. Con **Raspberry Pi Imager** scrivi Raspberry Pi OS Lite 64 bit sulla microSD. Nelle impostazioni dell'Imager
   scegli nome host `spectra`, utente `spectra`, la tua rete Wi-Fi e attiva SSH.
2. Accendi il Raspberry con la chiavetta RTL-SDR collegata e aspetta un paio di minuti.
3. Dal computer apri un terminale e collegati:
   ```bash
   ssh spectra@spectra.local
   ```
4. Scarica e installa Spectra:
   ```bash
   sudo apt install -y git
   git clone https://github.com/iw0fzp/Spectra.git ~/spectra
   cd ~/spectra && sudo ./install.sh
   ```
5. Durante l'installazione ti viene chiesta la password della rete Wi-Fi «Spectra» (l'hotspot per usarlo in
   giro, vedi capitolo 18). Se premi Invio ne viene creata una casuale, mostrata alla fine: annotala.

La prima installazione compila i decoder (dsd-fme, digiham, acarsdec, welle-cli, readsb, radiosonde_auto_rx):
sul Pi 4 da 1 GB serve circa un'ora e mezza. Si può saltare ciò che non interessa:

| Opzione | Cosa salta |
|---|---|
| `--no-dsd` | dsd-fme (niente modi digitali vocali) |
| `--no-digiham` | digiham (secondo decoder DMR) |
| `--no-acars` | acarsdec (niente ACARS) |
| `--no-dab` | welle-cli (niente DAB) |
| `--no-sonde` | radiosonde_auto_rx (niente radiosonde) |

Esempio: `sudo ./install.sh --no-dab --no-sonde`.

Alla fine l'installazione elenca cosa è stato installato. Se la chiavetta RTL-SDR era già collegata,
scollegala e ricollegala (o riavvia) per liberarla dal driver della TV digitale.

## 3. Il primo avvio

1. Apri il browser su **https://spectra.local** (oppure http://spectra.local:8080, o l'indirizzo IP del
   Raspberry). La prima volta il browser segnala la connessione come «non sicura»: è normale, vedi
   [Connessione sicura](#connessione-sicura-https) per togliere l'avviso.
2. Premi **🔇 Audio spento** in alto: i browser fanno partire l'audio solo dopo un tocco.
3. Vai in **Ascolto**, scrivi una frequenza (per esempio un ripetitore 2 m della tua zona), scegli il modo e
   premi **▶ Ascolta**.
4. Se usi una chiavetta senza TCXO, regola la **Correzione PPM** (capitolo 21).
5. Consigliato: imposta una password in Impostazioni → **Accesso con password**, altrimenti chiunque sia sulla
   tua rete può comandare Spectra.

**Sul telefono come un'app.** Da Safari (iPhone) o Chrome (Android) apri Spectra e scegli «Aggiungi alla
schermata Home»: si apre a tutto schermo con la sua icona.

## 4. La pagina di Spectra

**La testata**, sempre visibile, mostra:

- lo stato (FERMO, ASCOLTO, SCANSIONE, IN ASCOLTO su un segnale trovato, ACARS, DAB...);
- la frequenza, il modo scelto, il modo rilevato, il banco e l'S-meter con l'SNR;
- i pulsanti comuni:
  - **⏸ Pausa**: durante la scansione la ferma dov'è; su un segnale trovato resta in ascolto senza limiti di
    tempo. **▶ Riprendi** continua dallo stesso punto.
  - **⏭ Salta**: lascia il segnale e mette il canale in pausa per 30 secondi (regolabile).
  - **⛔ Escludi**: toglie per sempre quella frequenza dalla scansione (si riattiva dalla scheda Scanner).
  - **■ Stop**: ferma tutto; la scansione successiva riparte da capo.
- avvisi come SENZA CHIAVETTA DATI, alimentazione insufficiente o temperatura alta.

**Le schede principali** sono Ascolto, Scanner, Registro, Memorie e Impostazioni (⚙ sul telefono).
**Altro ▾** apre una seconda riga con le funzioni usate di rado: Alias e ID, ACARS, DAB, ADS-B, Satelliti,
APRS, Radiosonde e Decoder.

**Una sola chiavetta, una funzione alla volta.** ACARS, DAB, ADS-B, radiosonde e registrazione IQ occupano la
chiavetta: mentre sono attivi, ascolto e scansione si fermano e ripartono quando li fermi.

## 5. Ascolto

**Sintonizzarsi**

- **Frequenza (MHz)**: con il punto o la virgola, per esempio `145.6125`.
- **Modo**:

  | Modo | Uso |
  |---|---|
  | FM | ponti e simplex analogici, PMR446, servizi |
  | AM | banda aeronautica civile (118-137 MHz, canali da 8,33 kHz) e militare (225-400 MHz) |
  | CW | telegrafia, per esempio i beacon: trova la nota fino a 2,4 kHz dalla frequenza, la porta a 700 Hz e decodifica il testo |
  | DMR | DMR via ripetitore (due slot) |
  | DMR diretto/DCDM | DMR simplex tra radio, anche con due slot attivi (D1 e D2) |
  | D-STAR, YSF, M17, NXDN48, NXDN96, dPMR | modi digitali decodificati da dsd-fme |
  | APRS | pacchetti a 1200 baud (vedi capitolo 14) |
  | AUTO | riconosce il modo dal segnale |

  In **AUTO** Spectra prova prima DMR, YSF e P25, dopo 3 secondi D-STAR e NXDN; se non trova un segnale
  digitale fa sentire l'FM. Quando conosci il modo, sceglilo: l'aggancio è più rapido e sicuro.
- **Banda**: 6,25 kHz (NXDN48, dPMR), 8 kHz (AM aeronautica), 12,5 kHz (FM stretta, DMR, D-STAR), 25 kHz
  (FM larga).
- **−25k −12,5k +12,5k +25k** spostano la frequenza di un canale.
- **★ Memorizza** salva frequenza, modo, banda, squelch e slot in una memoria.

**Testo del CW.** In modo CW, sotto la frequenza compare una riga con il testo decodificato, la velocità in
parole al minuto e lo scostamento della nota; il pallino si accende a ogni segno. Funziona da 4 a 60 parole al
minuto e impara da solo la velocità: le prime lettere di una stazione nuova possono uscire sbagliate. La portante
fissa dei beacon viene ignorata. **✕** cancella la riga. Ogni trasmissione entra nel Registro con il suo testo
e il nominativo riconosciuto (quello dopo DE).

**Squelch.** Il valore in dB è quanto il segnale deve superare il rumore per aprire l'audio. Con
**Automatico** Spectra misura il rumore del canale mentre è chiuso e adatta da solo la soglia: passa anche i
segnali deboli su un canale pulito e resta chiuso su uno disturbato.

**Audio DMR**: slot 1, slot 2 o entrambi. In DMR via ripetitore i due slot portano conversazioni diverse.

**Ultime chiamate**: per i modi digitali l'elenco delle trasmissioni con slot, talkgroup, ID, nominativo
(dal database RadioID o dagli alias) e durata. Le trasmissioni ascoltate qui entrano anche nel Registro, sotto
il banco «Ascolto».

**Flusso MP3 per altre app.** Lo stesso audio che senti nel browser, come flusso MP3 da aprire in VLC, nelle
app radio del telefono o in un lettore di rete. **Copia indirizzo** o **Scarica playlist .m3u**; scegli la
qualità. Quando lo squelch è chiuso trasmette silenzio, così la connessione non cade. Con la password attiva
l'indirizzo contiene una chiave che cambia quando cambi la password.

**Registrazione IQ (segnale grezzo).** Salva il segnale com'è arrivato dalla chiavetta (formato SigMF, leggibile
da inspectrum, GNU Radio, SDR++) per analizzarlo dopo. Scegli frequenza centrale, larghezza, durata ed
eventualmente una nota, poi **● Registra**. Durante la registrazione ascolto e scansione si fermano. I file
vanno sulla chiavetta dati e si scaricano dall'elenco. Utile anche per mandare a chi sviluppa un esempio di
segnale che non viene riconosciuto.

## 6. Scanner

Lo scanner misura di continuo i canali dei **banchi** attivi e, quando trova un segnale, lo registra e, se il
banco lo prevede, si ferma ad ascoltarlo.

**Comandi**

- **▶ Avvia scansione**.
- **Escludi le frequenze memorizzate**: salta i canali che hai già nelle memorie (comodo per cercare attività
  nuova).
- **Solo digitali confermati**: nei banchi AUTO un segnale conta solo se il decoder ne trova davvero il
  sincronismo digitale. Nei banchi con un modo digitale (DMR, D-STAR, NXDN...) la conferma c'è sempre.
- **Avvio automatico**: all'accensione del Raspberry la scansione parte da sola.
- **Soglia**: quanti dB sopra il rumore deve stare un segnale. 10-12 dB è il valore consigliato: più bassa
  trova segnali più deboli ma anche disturbi.

**I banchi.** Ogni riga ha un interruttore **Attivo** e la colonna **Ascolta** (se spenta, lo scanner registra
il segnale e prosegue senza fermarsi). Per crearne uno apri **＋ Nuovo banco**:

- **Nome**;
- **Inizio** e **Fine** in MHz con il **Passo** in kHz, oppure un elenco di **Frequenze singole** separate da
  virgola (o entrambi);
- **Banda** e **Modo** come in Ascolto;
- **Fermati ad ascoltare quando trova un segnale**.

Si possono modificare o cancellare dalla tabella. I banchi predefiniti coprono aeronautica civile e militare,
VHF, UHF, 2 m, 70 cm e PMR446: attiva solo quelli che ti interessano, perché più canali significano un giro di
scansione più lungo.

**Come decide.** Lo scanner sceglie sempre il segnale più forte tra canali vicini, ignora le immagini e le
spurie della chiavetta (ogni segnale viene rimisurato con la chiavetta sintonizzata altrove) e, nei banchi
digitali, aspetta fino a 8 secondi la conferma del decoder. Un segnale non confermato è considerato un
fantasma e il canale viene saltato per 3 minuti. Lo scanner è pensato per essere preciso, non per essere il
più veloce possibile.

**Ultime rilevazioni**: gli ultimi segnali trovati. Un clic su una barra del grafico di scansione sintonizza
quel canale.

**Frequenze escluse (lockout)**: quelle tolte con ⛔, più quelle che aggiungi a mano. Si riattivano da qui.
Escludi le portanti spurie fisse della chiavetta («birdie»): si riconoscono perché compaiono sempre, con SNR
costante.

**In pausa temporanea**: i canali saltati con ⏭ o considerati fantasmi. **Riattiva tutte** li rimette subito
in scansione.

## 7. Registro

Tutti i segnali ricevuti: soste dello scanner, scansione delle memorie e ascolto manuale.

- **Cerca**: per talkgroup, ID, nominativo o nome.
- **Banco** e **Periodo** per filtrare.
- **Raggruppa per frequenza**: una riga per frequenza con numero di passaggi, primo e ultimo, durata
  dell'ultimo e totale, SNR massimo e chi è stato sentito. L'etichetta «di nuovo» (o «nuovo») resta 10 minuti
  dopo l'ultimo passaggio; **×N ▾** apre i singoli passaggi. La scelta viene ricordata dal browser.
- Ogni riga ha **▶** per ascoltare la frequenza e **☆ Memorizza** per salvarla.
- Con la registrazione audio attiva (Impostazioni) le chiamate hanno il loro file da riascoltare.
- **Esporta CSV** (separatore `;`, si apre in Excel e LibreOffice) e **Svuota registro**.

«solo rilevato» indica un segnale registrato senza fermarsi ad ascoltarlo (banco con Ascolta spento).

## 8. Memorie

**Le memorie** salvano frequenza, modo, banda, squelch e slot DMR. **▶** le richiama; dalla tabella si modificano
(con «aggiorna anche frequenza e parametri con quelli attuali» prendono i valori dell'ascolto in corso).

**Scansione delle memorie.** **▶ Avvia scansione memorie** le scorre in ordine alfabetico, ognuna con il suo
modo, banda e squelch. Su un segnale si ferma e riparte dopo il silenzio di **Ripresa dopo** o al massimo dopo
**Sosta massima** (0 = resta finché il segnale dura). Il pulsante **Inclusa/Esclusa** nella colonna Scansione
decide se una memoria entra nel giro.

**⚑ Memorie prioritarie** (fino a 5). Mentre lo scanner dei banchi gira, Spectra le controlla ogni pochi
secondi e, se una si attiva, ci salta sopra anche se si era fermato su un altro segnale. Il controllo avviene
nelle pause del segnale che sta ascoltando, quindi non si sente; con **anche mentre ascolta un altro segnale**
è più pronto, ma l'audio ha un breve buco a ogni controllo. Nel registro compaiono come «⚑ nome».

## 9. Alias e ID

**Alias di talkgroup e ID**: dai un nome a un talkgroup o a un ID radio. Con **Ignora** quella chiamata non si
ascolta, non si registra e lo scanner passa oltre. Si possono esportare e importare in CSV, nel formato
`group.csv` di dsd-fme (id,mode,name con A = consenti, B = blocca).

**Database ID RadioID**: per il DMR radioamatoriale mostra nominativo, nome e località di chi trasmette.
**Scarica / aggiorna** prende il file (circa 30 MB) e lo consulta in locale; si aggiorna da solo con la
cadenza scelta. **Prova un ID** per verificare.

## 10. ACARS

Messaggi dati tra aerei e terra (AM, 2400 bit/s), decodificati da acarsdec. In Europa 131,725 MHz è la
frequenza principale, 131,525 e 131,825 le secondarie: si ricevono insieme.

- **▶ Avvia ACARS**; **Frequenze** modificabili.
- **Solo messaggi degli aerei** nasconde quelli delle stazioni di terra.
- **ACARS automatico all'accensione**.
- Ricerca per marche, volo o testo, filtro per label e periodo, esportazione CSV.
- Tabelle dei **Messaggi** e degli **Aerei** sentiti; la **Console acarsdec** mostra l'uscita grezza.

## 11. DAB e DAB+

Radio digitale. La prima volta, o quando cambi antenna o posto, premi **🔍 Cerca stazioni**: Spectra prova
tutti i canali e trova multiplex e stazioni (uno o due minuti). Poi basta **▶** accanto alla stazione.
**■ Ferma DAB** libera la chiavetta. Ogni stazione ha anche il suo flusso MP3. In **Dettagli tecnici** ci sono i
multiplex trovati con il loro livello e la console di welle-cli.

## 12. ADS-B

Gli aerei in volo intorno a te, dai transponder a 1090 MHz (readsb, solo ricezione), su una mappa
OpenStreetMap e in tabella (volo, codice, quota, velocità, rotta, distanza, squawk, segnale). **Scie** mostra il
percorso. Per la distanza serve la posizione della stazione (Altro → Radiosonde → Impostazioni radiosonde). La
portata dipende dall'antenna: un'antenna verticale di circa 6,9 cm, all'aperto e in alto, fa molta differenza.
La mappa ha bisogno di Internet sul dispositivo con cui guardi.

## 13. Satelliti

Previsione dei passaggi dei satelliti radioamatoriali sulla tua posizione, con la correzione automatica
dell'effetto Doppler durante l'ascolto. Elenco, orbite e frequenze vengono dal progetto Ferrite e si aggiornano
da soli ogni giorno (**↻ Aggiorna dati** per forzarlo).

- Segna con **★** i preferiti: compaiono in **Prossimi passaggi dei preferiti**.
- Clic su un passaggio per vederne la **Traiettoria** (centro = zenit, bordo = orizzonte, nord in alto).
- **▶** su un satellite lo sintonizza e lo segue con il Doppler; **■ Smetti di seguire**.
- **Ascolto automatico dei passaggi dei preferiti**: quando un passaggio supera l'**Elevazione minima**,
  Spectra si sintonizza da solo e alla fine torna a ciò che stava facendo, scansione compresa.

Si ascoltano i satelliti in FM (ripetitori, ISS) e l'APRS. Per i transponder SSB e la telemetria digitale
servono altri programmi.

## 14. APRS

Pacchetti APRS a 1200 baud, decodificati da Dire Wolf (solo ricezione). **▶ Ascolta 144.800** o
**▶ Ascolta 432.500**; il modo APRS si può scegliere anche a mano, in una memoria o in un banco. Elenco delle
stazioni con tipo, posizione (link a OpenStreetMap e aprs.fi), distanza, commento o messaggio, percorso,
numero di pacchetti; sotto, i **Pacchetti in transito**. L'elenco si conserva 48 ore.

## 15. Radiosonde

Le radiosonde meteo in tutta la banda 400-406 MHz (Vaisala RS41/RS92, Graw DFM, Meteomodem M10/M20, iMet e
altre), con radiosonde_auto_rx. I lanci di solito sono verso le 00 e le 12 UTC; in quota si ricevono a centinaia
di chilometri.

- **▶ Avvia ricerca radiosonde**: la chiavetta resta occupata finché non premi Ferma.
- Tabella con sonda, frequenza, quota, salita/discesa, temperatura, distanza, ultimo dato e link alla mappa e a
  SondeHub; **🗺 Mappa di auto_rx** apre la sua pagina.
- **Impostazioni radiosonde**: intervallo di frequenze e **posizione della stazione** (latitudine, longitudine,
  quota, oppure **📍 Usa la posizione di questo dispositivo**). La stessa posizione serve ad ADS-B, APRS e
  Satelliti e resta sul Raspberry. Facoltativi: nominativo e invio dei dati a SondeHub, con o senza la tua
  posizione.

## 16. Decoder

L'uscita in diretta del decoder digitale in uso (dsd-fme o digiham): sincronismi, talkgroup, ID, errori.
**Pausa** la blocca per leggerla, **Pulisci** la svuota. È la prima cosa da guardare quando un segnale digitale
non viene decodificato.

## 17. Impostazioni

**Impostazioni principali**

- **Guadagno**: in dB o «auto». Per lo scanner è meglio un valore fisso (vedi capitolo 21).
- **Correzione PPM**: errore di frequenza della chiavetta.
- **Soglia SNR** dello scanner e **Squelch** dell'ascolto.
- **Squelch automatico**.
- **Registra ogni chiamata (WAV)**: salva l'audio delle chiamate, riascoltabile dal Registro.

**Rete Wi-Fi e hotspot**: nome e password della rete «Spectra» (capitolo 18).

### Connessione sicura (https)

Spectra ha un suo certificato. Per togliere «Non sicura» scarica una volta **⬇ Scarica il certificato di
Spectra** su ogni computer o telefono e diglielo di fidarsene (istruzioni nella pagina per Mac, iPhone/iPad e
Android), poi apri Spectra con l'indirizzo https. L'indirizzo http continua a funzionare.

**Accesso con password**: con la password, chi apre Spectra deve prima entrare. «Ricorda questo dispositivo»
vale 90 giorni. Dopo 5 tentativi sbagliati l'accesso si blocca per un minuto. Password dimenticata: da SSH
`sudo rm ~/spectra/data/accesso.json && sudo systemctl restart spectra`.

**Backup e ripristino**: capitolo 19.

**Archivio dati e pulizia del registro**: dove sono salvati i dati (chiavetta o SD) e per quanti giorni
conservare il registro; la pulizia avviene da sola una volta al giorno, oppure con **Pulisci ora**. Memorie,
banchi e alias non vengono toccati.

**Aggiorna Spectra**: capitolo 20.

**Raspberry**: stato (temperatura, memoria, tempo di accensione), **Riavvia Spectra**, **Aggiorna il sistema**
(aggiornamenti di Raspberry Pi OS, intanto Spectra continua a funzionare), **Riavvia Raspberry**,
**Spegni Raspberry** (per riaccenderlo bisogna staccare e riattaccare l'alimentazione). **Alimentazione e
temperatura** elenca gli avvisi: tensione insufficiente, temperatura sopra 75 °C, rallentamento sopra 80 °C.

**Avanzate** (di solito non serve toccarle)

- **Chiavetta**: indice del dispositivo (se ne hai più di una) e offset di sintonia.
- **Scansione**: attesa a fine segnale, ascolto massimo, durata della pausa dopo Salta, silenzio dopo cui si
  apre una nuova sessione nel registro, sample rate.
- **Ascolto**: margine dello squelch automatico, guadagno audio FM, **AFC** (ricentra la frequenza nei modi
  digitali) e sua correzione massima.
- **Decoder DMR**: **dsd-fme** oppure **digiham** (il decoder DMR di OpenWebRX). Con digiham si decodificano
  DMR e DMR diretto; AUTO e gli altri modi restano a dsd-fme. digiham riconosce da solo la polarità del segnale.
- **Decoder dsd-fme**: eseguibile, opzioni per ogni modo, polarità DMR invertita, uscita audio DMR.
- **Registrazione audio**: anche le trasmissioni FM, durata minima, spazio massimo.

## 18. Usare Spectra in giro: l'hotspot

All'accensione il Raspberry cerca per 40 secondi il Wi-Fi di casa. Se non lo trova accende una rete Wi-Fi
chiamata **Spectra**. Collega il telefono a quella rete (password scelta durante l'installazione): Spectra si
apre da solo, altrimenti vai su **http://10.42.0.1**. Per tornare al Wi-Fi di casa basta riavviare il Raspberry
quando sei in casa. Nome e password si cambiano da Impostazioni → Rete Wi-Fi e hotspot.

Sull'hotspot il telefono di solito resta senza Internet: le mappe di ADS-B (OpenStreetMap) non si caricano,
tutto il resto funziona.

## 19. Chiavetta dati e backup

**Chiavetta dati.** Registro, chiamate, audio, messaggi ACARS, database RadioID, registrazioni IQ e backup vanno
su una chiavetta USB con etichetta **SPECTRA**, per non consumare la microSD. Per prepararla (viene cancellata):

```bash
cd ~/spectra && sudo ./prepara-chiavetta.sh
```

Lo script elenca i dischi USB, chiede quale usare e la conferma scrivendo CANCELLA. Senza chiavetta Spectra
salva sulla SD e mostra SENZA CHIAVETTA DATI; inserendola o togliendola si riavvia da solo e cambia supporto.

**Backup.** Impostazioni → Backup e ripristino:

- **⬇ Scarica backup completo**: un file con impostazioni, banchi, memorie, alias, esclusioni e, se spuntato,
  il registro. Serve anche per passare a un altro Raspberry o dopo una reinstallazione.
- **⬆ Ripristina** da un file. Sostituisce le impostazioni attuali: conviene scaricare prima un backup.
- **Backup automatici**: ogni giorno all'ora scelta, conservando gli ultimi N; dall'elenco si scaricano, si
  ripristinano o si eliminano. Le registrazioni audio non entrano nei backup.

La password di accesso e i certificati non fanno parte dei backup.

## 20. Aggiornare Spectra

Impostazioni → **Aggiorna Spectra**:

- **Da GitHub**: **Controlla** mostra la versione disponibile e l'elenco delle modifiche; **Aggiorna da
  GitHub** la installa e riavvia Spectra. La pagina si ricarica da sola.
- **Da file**: carica un file `install-spectra.sh` e premi **Aggiorna**. Quello dell'ultima versione si scarica
  dalla pagina [install-spectra.sh](https://github.com/iw0fzp/Spectra/blob/main/install-spectra.sh) con il pulsante
  «Download raw file» (la freccia verso il basso in alto a destra).
- **↩ Torna alla versione precedente**: rimette la versione di prima (conservata in `~/spectra.prev`). Lo stesso
  pulsante permette di ripensarci.

Impostazioni, memorie e registro restano sempre. Se un aggiornamento cambia anche parti di sistema, Spectra lo
dice: in quel caso, dopo l'aggiornamento, collegati via SSH e lancia `cd ~/spectra && sudo ./install.sh`.

Da SSH si può aggiornare anche con `cd ~/spectra && git pull && sudo systemctl restart spectra`.

## 21. Messa a punto

- **Guadagno.** Per lo scanner è meglio un valore fisso, per esempio 30-40 dB, invece di «auto»: evita che
  segnali forti vicini (radio FM, cercapersone) assordino la chiavetta. Con antenne esterne in zone affollate
  scendi a 20-28 dB.
- **Correzione PPM.** Con le RTL-SDR Blog V3/V4 lascia 0. Con una chiavetta senza TCXO, se le stazioni
  compaiono spostate di qualche kHz, prova valori tra -60 e +60 finché il segnale non cade al centro del
  canale. Nei modi digitali l'AFC corregge da solo i piccoli scostamenti.
- **Soglia dello scanner.** 10-12 dB. Se registra troppi disturbi alzala; se perde segnali deboli abbassala di
  poco.
- **Birdie.** Le portanti spurie fisse della chiavetta vanno escluse con ⛔.
- **NXDN48 e dPMR** usano canali da 6,25 kHz: crea il banco con passo e banda 6,25.
- **DMR**: se dsd-fme fatica, prova digiham (Impostazioni → Avanzate → Decoder DMR) e confronta.

## 22. Problemi frequenti

| Problema | Cosa fare |
|---|---|
| «usb_claim_interface error -6» o chiavetta occupata | È attivo il driver della TV digitale o un altro programma usa la chiavetta (rtl_tcp, OpenWebRX). Scollega e ricollega la chiavetta, o riavvia. |
| La chiavetta si stacca da sola | Quasi sempre è l'alimentatore: guarda Impostazioni → Raspberry → Alimentazione e temperatura e usa quello ufficiale da 3 A. |
| Audio a scatti | Wi-Fi debole tra telefono e Raspberry: avvicinati o usa il cavo di rete. |
| Nessun audio | Premi 🔇 Audio spento in alto; controlla lo squelch. |
| Il digitale non decodifica | Controlla il PPM, scegli il modo esatto invece di AUTO, guarda la scheda Decoder. Per il DMR prova anche digiham. |
| Lo scanner si ferma su canali vuoti | Alza la soglia, imposta un guadagno fisso, escludi i birdie; nei banchi AUTO attiva «Solo digitali confermati». |
| «Non sicura» nel browser | Installa il certificato (Impostazioni → Connessione sicura). |
| Password dimenticata | Da SSH: `sudo rm ~/spectra/data/accesso.json && sudo systemctl restart spectra` |
| Spectra non si apre | Prova http://spectra.local:8080 o l'indirizzo IP; da SSH `sudo systemctl status spectra`. |

## 23. Comandi utili da SSH

```bash
ssh spectra@spectra.local                 # collegarsi al Raspberry
sudo systemctl status spectra             # stato di Spectra
journalctl -u spectra -f                  # messaggi in diretta (Ctrl+C per uscire)
sudo systemctl restart spectra            # riavviare Spectra
cd ~/spectra && git pull                  # scaricare l'ultima versione
cd ~/spectra && sudo ./install.sh         # reinstallare le parti di sistema
journalctl -u spectra-codecserver -n 20   # stato del servizio voce di digiham
```

**Prova senza chiavetta.** Su un computer qualsiasi con Python 3:

```bash
python3 -m venv venv && ./venv/bin/pip install aiohttp numpy
./venv/bin/python -m rtlrx --sim --port 8080
```

Una chiavetta simulata genera alcune portanti di prova per esplorare l'interfaccia.

---

Spectra è software libero (GPL-3.0), creato da IW0FZP. Segnalazioni e proposte su
[github.com/iw0fzp/Spectra/issues](https://github.com/iw0fzp/Spectra/issues).
__SPECTRA_FINE_FILE__

cat > CHANGELOG.md <<'__SPECTRA_FINE_FILE__'
# Novità delle versioni

Dalla più recente; le versioni precedenti alla 5.8 non sono elencate.

Decodifica CW rifatta (v7.20): la 7.19 scriveva E e T a caso nelle pause (decodificava anche il solo rumore) e
spezzava la portante dei beacon in file di T quando il segnale variava. Ora: si decodifica solo a squelch aperto;
i livelli del segno e del rumore si misurano in dB, il primo solo a tasto giù (segue l'evanescenza fino a 12 dB al
secondo), il secondo solo a tasto su; la soglia sta 6 dB sotto il segno e mai a meno di 7,5 dB dal rumore; un cambio
di stato vale solo se dura almeno un quarto di punto. Prove su segnali generati: beacon a 12-20 parole al minuto
decodificato senza errori anche a 10 dB, con deriva di 60 Hz al minuto, disturbi impulsivi e evanescenza di 12 dB
(qualche lettera persa nei minimi); 8 minuti di solo rumore con lo squelch forzato aperto: 1 carattere inventato.

Testo del CW (v7.19): in modo CW, sotto la frequenza, una riga mostra il testo decodificato, la velocità (da 4 a 60
parole al minuto, imparata da sola) e lo scostamento della nota; ✕ la cancella. Ogni trasmissione CW entra nel
Registro con il testo e il nominativo riconosciuto (quello dopo DE). La portante fissa dei beacon viene ignorata.
Il primo aggancio della nota ora vede anche un punto che cade sul bordo del blocco. Il beacon di prova del
simulatore ha il locatore JN61GV (Roma).

Modo CW (v7.18): telegrafia in Ascolto, nelle memorie e nei banchi, per esempio per i beacon. Spectra cerca la nota
fino a 2,4 kHz sopra o sotto la frequenza impostata (l'errore della chiavetta non conta), la porta a 700 Hz e la
ascolta con un filtro di 400 Hz; lo squelch resta aperto nelle pause tra le lettere e le parole. La Banda in CW è fissa.

Niente più segnali «ripiegati» in ascolto (v7.17): in ascolto la chiavetta lavorava a 240 kS/s, dove il filtro
interno dell'RTL2832 lascia entrare segnali lontani fino a qualche MHz, che ricomparivano su altre frequenze a passi
di 240 kHz (un segnale forte veniva sentito e decodificato anche su altri canali). Ora la chiavetta
lavora a 960 kS/s e Spectra scende a 240 kS/s con un suo filtro (oltre 80 dB di attenuazione sulle frequenze che
ricadrebbero nel canale). Vale per l'ascolto manuale, le soste dello scanner, le memorie e la calibrazione PPM.

Manuale (v7.16): nuovo file MANUALE.md con la guida completa, scheda per scheda: installazione, primo avvio,
Ascolto, Scanner, Registro, Memorie, le funzioni di Altro, Impostazioni, hotspot, chiavetta dati e backup,
aggiornamenti, messa a punto, problemi frequenti e comandi da SSH.

Posizioni d'esempio su Roma (v7.15): i pacchetti APRS del simulatore, il centro predefinito della mappa (finché
non si imposta la posizione della stazione) e gli esempi nei campi latitudine/longitudine.

Ascolto nel registro (v7.14): anche le trasmissioni ricevute in ascolto manuale (scheda Ascolto) entrano nel
Registro, sotto il banco «Ascolto», con modo, TG, ID e slot; prima comparivano solo le soste dello scanner e della
scansione delle memorie. Le chiamate della scansione memorie ora sono collegate alla loro riga «Memorie».
Corretto un errore (divisione per zero) con l'audio muto di dsd-fme su entrambi gli slot.

Aggiorna da GitHub (v7.13): Impostazioni → Aggiorna Spectra → Da GitHub. «Controlla» mostra la versione su
github.com/iw0fzp/Spectra e l'elenco delle modifiche; «Aggiorna da GitHub» conserva la versione attuale in
~/spectra.prev, scarica l'ultima e riavvia. La prima volta collega da solo la cartella al repository. Avvisa se
cambiano parti di sistema (install.sh, requirements, system/) che vanno completate da SSH. «Torna alla versione
precedente» e il caricamento di install-spectra.sh continuano a funzionare.

Pronto per GitHub (v7.12): licenza GPL-3.0, README riscritto come pagina d'ingresso, novità spostate in questo
file, .gitignore (data/ e venv/ non vanno mai nel repository). La password predefinita dell'hotspot, se lasciata
vuota durante l'installazione, ora è casuale invece di essere uguale per tutti.

Polarità automatica per digiham (v7.11): dsd-fme riconosce da solo il segnale invertito, digiham no (con la
polarità sbagliata vede solo falsi sincronismi «data» e nessun TG/ID). Ora girano due catene, diritta e invertita,
e vince la prima che decodifica TG o ID (protetti da CRC); la scheda Decoder scrive «# digiham: polarità ...».

Correzione v7.10: su Trixie digiham si compila in C++17 (le intestazioni ICU 76 non accettano il C++11) e un
errore di compilazione ora ferma la parte digiham invece di proseguire.

digiham, secondo decoder DMR (v7.9): Impostazioni → Decoder DMR, scelta tra dsd-fme e digiham (la catena di
OpenWebRX: rrc_filter | gfsk_demodulator | dmr_decoder | mbe_synthesizer | digitalvoice_filter, voce AMBE con
codecserver e il modulo softmbe, servizio spectra-codecserver). Con digiham si decodificano DMR e DMR diretto;
AUTO e gli altri modi restano a dsd-fme. Vale anche per la conferma digitale dello scanner: il sincronismo è quello
di dmr_decoder (tolleranza 3 bit su 48). Se digiham manca o non parte si usa dsd-fme. Si installa con
`sudo ./install.sh` (compilazione di 20-30 minuti; si salta con --no-digiham).

Novità della v6.0: Registro raggruppato per frequenza (spunta «Raggruppa per frequenza», ricordata dal browser):
una riga per frequenza con numero di passaggi, primo e ultimo, durata dell'ultimo e totale, SNR massimo e chi/TG
sentiti; etichetta «di nuovo» (o «nuovo») per 10 minuti dall'ultimo passaggio, riga evidenziata quando torna;
«×N ▾» apre i singoli passaggi.

Precisione prima della velocità (v7.7): misura in scansione su 96 ms (12 pezzi da 8 ms) invece di 48, stima del
livello più stabile (meno falsi segnali e meno segnali deboli persi); conferma digitale fino a 8 s.

Conferma con la decodifica (v7.6): nei banchi con un modo digitale (DMR, NXDN, D-STAR...) e, con la spunta
«Solo digitali confermati», nei banchi AUTO, un segnale entra nel registro e tiene fermo lo scanner solo se dsd-fme
ne trova il sincronismo entro 5 s (confirm_s); altrimenti è un fantasma (immagine, trabocco, spuria) e si salta per
3 minuti (ghost_skip_s). Una frequenza confermata vale 10 minuti senza nuova verifica. Vicini cercati per frequenza
(banchi sovrapposti a griglie diverse). Registrazione IQ: durate da 3 e 5 s per mandare lo spettro da analizzare.

Canali esclusi e bordi dei banchi (v7.5): le frequenze escluse e quelle memorizzate saltate restano nella misura
come canali "muti" (misurati ma mai registrati né ascoltati), e si aggiunge un canale di guardia oltre ciascun
estremo dei banchi. Così i canali a ±12,5 kHz da una portante forte esclusa (o appena fuori dal banco) vengono
riconosciuti come suo trabocco. Prima, togliendo la portante dalla misura, lo scanner si fermava proprio accanto.

Filtro di canale per il digitale (v7.4): in ascolto, per i canali fino a 16 kHz (non AM), un secondo filtro
stretto e ripido a 48 kHz (127 coefficienti, ±42% della larghezza del canale: ±5,25 kHz a 12,5 kHz). Prova con un
DMR sul canale accanto (12,5 kHz): simboli sbagliati con il vicino +10 dB dal 3,8% allo 0,07%, con +20 dB dal 19%
allo 0,06%. Parametri di dsd-fme controllati sul suo sorgente: ingresso TCP mono 16 bit a 48 kHz, -fs per il DMR
(BS e MS simplex), -ft in AUTO (DMR, P25), -fa come seconda prova.

Verifica dei segnali (v7.3): ogni canale sopra soglia viene rimisurato con la chiavetta sintonizzata altrove
(centro spostato del 22-30% della banda di scansione) e conta solo se resta sopra soglia (con 3 dB di margine).
Le immagini speculari dei segnali forti, le spurie del quarzo e l'intermodulazione cambiano posto o spariscono:
niente più portanti inesistenti né lo stesso audio su due frequenze. Esito tenuto 5 s. Prova con un'immagine a
-16 dB: senza verifica una portante fantasma a 430.5125, con la verifica nessuna.

Digitale in scansione (v7.1-7.2):
- dsd-fme riparte da zero a ogni frequenza (nella v7.1 restava acceso, ma nei suoi buffer restava audio della
  frequenza precedente: tolto nella v7.2). L'audio dei primi istanti, mentre dsd-fme si avvia e si collega
  (circa un secondo), viene conservato (fino a 4 s) e passato tutto insieme appena si collega: l'inizio delle
  chiamate non va perso;
- l'ascolto non viene interrotto finché il decoder ha un sincronismo recente o una chiamata in corso, anche se
  il livello scende sotto soglia;
- misura in scansione su 48 ms divisa in 6 pezzi da 8 ms, con il pezzo più forte meno 2 dB (DMR in diretta);
- AFC pesato sulla potenza e limitato a ±35% della larghezza del canale.

ADS-B (v7.0, Altro → ADS-B): aerei a 1090 MHz con readsb (compilato da install.sh in /usr/local/bin, avviato
senza porte di rete, aircraft.json scritto in /dev/shm). Tabella con volo, codice ICAO (link ad ADS-B Exchange),
quota, velocità, rotta, distanza e direzione, squawk (7500/7600/7700 evidenziati), segnale; mappa OpenStreetMap
(Leaflet da cdnjs, serve Internet sul dispositivo) con scie e cerchi a 50/100/200 km. Usa la chiavetta in esclusiva.

Satelliti, dati (v6.8): elenco curato del progetto Ferrite (data.ferritefw.dev/satellites/sats.json, licenza
CC BY-SA 4.0, ricavato da CelesTrak e SatNOGS DB): solo satelliti vivi con transponder FM e APRS, discesa e salita
nelle bande radioamatoriali, toni CTCSS e di attivazione. CelesTrak e SatNOGS restano come riserva.

Satelliti (v6.6-6.7, Altro → Satelliti; frequenza predefinita: la prima FM/APRS nelle bande radioamatoriali): previsione dei passaggi (SGP4, elementi orbitali del gruppo «amateur» di
CelesTrak aggiornati ogni giorno, frequenze da SatNOGS), elenco dei prossimi passaggi dei preferiti con inizio,
durata, elevazione massima e direzione, traiettoria sul cielo, ascolto con correzione Doppler continua e ascolto
automatico dei passaggi (al termine torna alla scansione). Posizione della stazione: quella delle radiosonde.
Libreria sgp4 installata nell'ambiente di Spectra dallo script di aggiornamento (serve Internet).

DAB semplificato (v6.5): solo «Cerca stazioni» e «Ferma DAB»; un unico elenco alfabetico di tutte le stazioni
di tutti i multiplex trovati, con ▶ per ascoltare. Tolti il menu dei canali e «Sintonizza». Multiplex e console
di welle-cli sono in «Dettagli tecnici». L'S-meter durante il DAB mostra l'SNR misurato da welle-cli.

Memorie escluse dalla scansione (v6.4): nella tabella delle memorie la colonna «Scansione» ha un pulsante
✓ Inclusa / ⊘ Esclusa; la scansione delle memorie salta le escluse (anche se cambiate mentre gira), che restano
richiamabili con ▶.

AM aeronautica (v6.3): secondo filtro di canale stretto e ripido a 48 kHz (255 coefficienti, circa ±3,5 kHz
per i canali a 8,33), audio 300-2800 Hz, controllo automatico del volume (guadagno da 1x a 4x, sale in fretta e
scende piano) e limitatore morbido. Con un vicino a 8,33 kHz più forte di 30 dB il vecchio audio era coperto,
il nuovo resta pulito; con modulazione al 30% il volume sale di circa 8 dB.

Escludi le frequenze memorizzate (v6.2, scheda Scanner): con la spunta la scansione salta i canali dei
banchi che coincidono (entro 500 Hz) con una memoria; le memorie prioritarie restano controllate a parte.

Canali vicini (v6.1): tra canali adiacenti vale il più forte; il più debole conta solo se è
chiaramente un segnale a sé (sopra soglia anche nella metà lontana dal vicino e separato da lui da una
"valle" di almeno 6 dB). Lo scanner sceglie di nuovo sempre il segnale più forte (l'alternanza a turno della
v5.9 è stata tolta).

Novità della v5.8:
- memorie prioritarie (⚑, fino a 5): durante la scansione Spectra le controlla ogni 2 s (regolabile) e, se una si
  attiva, ci salta sopra anche mentre ascolta un altro segnale; il controllo avviene nelle pause del segnale
  ascoltato (opzione per farlo sempre, con un breve buco nell'audio). Nel registro il banco è «⚑ nome»;
- avviso di alimentazione insufficiente e temperatura alta (testata e Impostazioni → Raspberry, elenco avvisi);
- «Torna alla versione precedente» in Impostazioni → Aggiorna Spectra: scambia i file con ~/spectra.prev
  (dati e ambiente Python restano) e riavvia.
__SPECTRA_FINE_FILE__

cat > LICENSE <<'__SPECTRA_FINE_FILE__'
                    GNU GENERAL PUBLIC LICENSE
                       Version 3, 29 June 2007

 Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>
 Everyone is permitted to copy and distribute verbatim copies
 of this license document, but changing it is not allowed.

                            Preamble

  The GNU General Public License is a free, copyleft license for
software and other kinds of works.

  The licenses for most software and other practical works are designed
to take away your freedom to share and change the works.  By contrast,
the GNU General Public License is intended to guarantee your freedom to
share and change all versions of a program--to make sure it remains free
software for all its users.  We, the Free Software Foundation, use the
GNU General Public License for most of our software; it applies also to
any other work released this way by its authors.  You can apply it to
your programs, too.

  When we speak of free software, we are referring to freedom, not
price.  Our General Public Licenses are designed to make sure that you
have the freedom to distribute copies of free software (and charge for
them if you wish), that you receive source code or can get it if you
want it, that you can change the software or use pieces of it in new
free programs, and that you know you can do these things.

  To protect your rights, we need to prevent others from denying you
these rights or asking you to surrender the rights.  Therefore, you have
certain responsibilities if you distribute copies of the software, or if
you modify it: responsibilities to respect the freedom of others.

  For example, if you distribute copies of such a program, whether
gratis or for a fee, you must pass on to the recipients the same
freedoms that you received.  You must make sure that they, too, receive
or can get the source code.  And you must show them these terms so they
know their rights.

  Developers that use the GNU GPL protect your rights with two steps:
(1) assert copyright on the software, and (2) offer you this License
giving you legal permission to copy, distribute and/or modify it.

  For the developers' and authors' protection, the GPL clearly explains
that there is no warranty for this free software.  For both users' and
authors' sake, the GPL requires that modified versions be marked as
changed, so that their problems will not be attributed erroneously to
authors of previous versions.

  Some devices are designed to deny users access to install or run
modified versions of the software inside them, although the manufacturer
can do so.  This is fundamentally incompatible with the aim of
protecting users' freedom to change the software.  The systematic
pattern of such abuse occurs in the area of products for individuals to
use, which is precisely where it is most unacceptable.  Therefore, we
have designed this version of the GPL to prohibit the practice for those
products.  If such problems arise substantially in other domains, we
stand ready to extend this provision to those domains in future versions
of the GPL, as needed to protect the freedom of users.

  Finally, every program is threatened constantly by software patents.
States should not allow patents to restrict development and use of
software on general-purpose computers, but in those that do, we wish to
avoid the special danger that patents applied to a free program could
make it effectively proprietary.  To prevent this, the GPL assures that
patents cannot be used to render the program non-free.

  The precise terms and conditions for copying, distribution and
modification follow.

                       TERMS AND CONDITIONS

  0. Definitions.

  "This License" refers to version 3 of the GNU General Public License.

  "Copyright" also means copyright-like laws that apply to other kinds of
works, such as semiconductor masks.

  "The Program" refers to any copyrightable work licensed under this
License.  Each licensee is addressed as "you".  "Licensees" and
"recipients" may be individuals or organizations.

  To "modify" a work means to copy from or adapt all or part of the work
in a fashion requiring copyright permission, other than the making of an
exact copy.  The resulting work is called a "modified version" of the
earlier work or a work "based on" the earlier work.

  A "covered work" means either the unmodified Program or a work based
on the Program.

  To "propagate" a work means to do anything with it that, without
permission, would make you directly or secondarily liable for
infringement under applicable copyright law, except executing it on a
computer or modifying a private copy.  Propagation includes copying,
distribution (with or without modification), making available to the
public, and in some countries other activities as well.

  To "convey" a work means any kind of propagation that enables other
parties to make or receive copies.  Mere interaction with a user through
a computer network, with no transfer of a copy, is not conveying.

  An interactive user interface displays "Appropriate Legal Notices"
to the extent that it includes a convenient and prominently visible
feature that (1) displays an appropriate copyright notice, and (2)
tells the user that there is no warranty for the work (except to the
extent that warranties are provided), that licensees may convey the
work under this License, and how to view a copy of this License.  If
the interface presents a list of user commands or options, such as a
menu, a prominent item in the list meets this criterion.

  1. Source Code.

  The "source code" for a work means the preferred form of the work
for making modifications to it.  "Object code" means any non-source
form of a work.

  A "Standard Interface" means an interface that either is an official
standard defined by a recognized standards body, or, in the case of
interfaces specified for a particular programming language, one that
is widely used among developers working in that language.

  The "System Libraries" of an executable work include anything, other
than the work as a whole, that (a) is included in the normal form of
packaging a Major Component, but which is not part of that Major
Component, and (b) serves only to enable use of the work with that
Major Component, or to implement a Standard Interface for which an
implementation is available to the public in source code form.  A
"Major Component", in this context, means a major essential component
(kernel, window system, and so on) of the specific operating system
(if any) on which the executable work runs, or a compiler used to
produce the work, or an object code interpreter used to run it.

  The "Corresponding Source" for a work in object code form means all
the source code needed to generate, install, and (for an executable
work) run the object code and to modify the work, including scripts to
control those activities.  However, it does not include the work's
System Libraries, or general-purpose tools or generally available free
programs which are used unmodified in performing those activities but
which are not part of the work.  For example, Corresponding Source
includes interface definition files associated with source files for
the work, and the source code for shared libraries and dynamically
linked subprograms that the work is specifically designed to require,
such as by intimate data communication or control flow between those
subprograms and other parts of the work.

  The Corresponding Source need not include anything that users
can regenerate automatically from other parts of the Corresponding
Source.

  The Corresponding Source for a work in source code form is that
same work.

  2. Basic Permissions.

  All rights granted under this License are granted for the term of
copyright on the Program, and are irrevocable provided the stated
conditions are met.  This License explicitly affirms your unlimited
permission to run the unmodified Program.  The output from running a
covered work is covered by this License only if the output, given its
content, constitutes a covered work.  This License acknowledges your
rights of fair use or other equivalent, as provided by copyright law.

  You may make, run and propagate covered works that you do not
convey, without conditions so long as your license otherwise remains
in force.  You may convey covered works to others for the sole purpose
of having them make modifications exclusively for you, or provide you
with facilities for running those works, provided that you comply with
the terms of this License in conveying all material for which you do
not control copyright.  Those thus making or running the covered works
for you must do so exclusively on your behalf, under your direction
and control, on terms that prohibit them from making any copies of
your copyrighted material outside their relationship with you.

  Conveying under any other circumstances is permitted solely under
the conditions stated below.  Sublicensing is not allowed; section 10
makes it unnecessary.

  3. Protecting Users' Legal Rights From Anti-Circumvention Law.

  No covered work shall be deemed part of an effective technological
measure under any applicable law fulfilling obligations under article
11 of the WIPO copyright treaty adopted on 20 December 1996, or
similar laws prohibiting or restricting circumvention of such
measures.

  When you convey a covered work, you waive any legal power to forbid
circumvention of technological measures to the extent such circumvention
is effected by exercising rights under this License with respect to
the covered work, and you disclaim any intention to limit operation or
modification of the work as a means of enforcing, against the work's
users, your or third parties' legal rights to forbid circumvention of
technological measures.

  4. Conveying Verbatim Copies.

  You may convey verbatim copies of the Program's source code as you
receive it, in any medium, provided that you conspicuously and
appropriately publish on each copy an appropriate copyright notice;
keep intact all notices stating that this License and any
non-permissive terms added in accord with section 7 apply to the code;
keep intact all notices of the absence of any warranty; and give all
recipients a copy of this License along with the Program.

  You may charge any price or no price for each copy that you convey,
and you may offer support or warranty protection for a fee.

  5. Conveying Modified Source Versions.

  You may convey a work based on the Program, or the modifications to
produce it from the Program, in the form of source code under the
terms of section 4, provided that you also meet all of these conditions:

    a) The work must carry prominent notices stating that you modified
    it, and giving a relevant date.

    b) The work must carry prominent notices stating that it is
    released under this License and any conditions added under section
    7.  This requirement modifies the requirement in section 4 to
    "keep intact all notices".

    c) You must license the entire work, as a whole, under this
    License to anyone who comes into possession of a copy.  This
    License will therefore apply, along with any applicable section 7
    additional terms, to the whole of the work, and all its parts,
    regardless of how they are packaged.  This License gives no
    permission to license the work in any other way, but it does not
    invalidate such permission if you have separately received it.

    d) If the work has interactive user interfaces, each must display
    Appropriate Legal Notices; however, if the Program has interactive
    interfaces that do not display Appropriate Legal Notices, your
    work need not make them do so.

  A compilation of a covered work with other separate and independent
works, which are not by their nature extensions of the covered work,
and which are not combined with it such as to form a larger program,
in or on a volume of a storage or distribution medium, is called an
"aggregate" if the compilation and its resulting copyright are not
used to limit the access or legal rights of the compilation's users
beyond what the individual works permit.  Inclusion of a covered work
in an aggregate does not cause this License to apply to the other
parts of the aggregate.

  6. Conveying Non-Source Forms.

  You may convey a covered work in object code form under the terms
of sections 4 and 5, provided that you also convey the
machine-readable Corresponding Source under the terms of this License,
in one of these ways:

    a) Convey the object code in, or embodied in, a physical product
    (including a physical distribution medium), accompanied by the
    Corresponding Source fixed on a durable physical medium
    customarily used for software interchange.

    b) Convey the object code in, or embodied in, a physical product
    (including a physical distribution medium), accompanied by a
    written offer, valid for at least three years and valid for as
    long as you offer spare parts or customer support for that product
    model, to give anyone who possesses the object code either (1) a
    copy of the Corresponding Source for all the software in the
    product that is covered by this License, on a durable physical
    medium customarily used for software interchange, for a price no
    more than your reasonable cost of physically performing this
    conveying of source, or (2) access to copy the
    Corresponding Source from a network server at no charge.

    c) Convey individual copies of the object code with a copy of the
    written offer to provide the Corresponding Source.  This
    alternative is allowed only occasionally and noncommercially, and
    only if you received the object code with such an offer, in accord
    with subsection 6b.

    d) Convey the object code by offering access from a designated
    place (gratis or for a charge), and offer equivalent access to the
    Corresponding Source in the same way through the same place at no
    further charge.  You need not require recipients to copy the
    Corresponding Source along with the object code.  If the place to
    copy the object code is a network server, the Corresponding Source
    may be on a different server (operated by you or a third party)
    that supports equivalent copying facilities, provided you maintain
    clear directions next to the object code saying where to find the
    Corresponding Source.  Regardless of what server hosts the
    Corresponding Source, you remain obligated to ensure that it is
    available for as long as needed to satisfy these requirements.

    e) Convey the object code using peer-to-peer transmission, provided
    you inform other peers where the object code and Corresponding
    Source of the work are being offered to the general public at no
    charge under subsection 6d.

  A separable portion of the object code, whose source code is excluded
from the Corresponding Source as a System Library, need not be
included in conveying the object code work.

  A "User Product" is either (1) a "consumer product", which means any
tangible personal property which is normally used for personal, family,
or household purposes, or (2) anything designed or sold for incorporation
into a dwelling.  In determining whether a product is a consumer product,
doubtful cases shall be resolved in favor of coverage.  For a particular
product received by a particular user, "normally used" refers to a
typical or common use of that class of product, regardless of the status
of the particular user or of the way in which the particular user
actually uses, or expects or is expected to use, the product.  A product
is a consumer product regardless of whether the product has substantial
commercial, industrial or non-consumer uses, unless such uses represent
the only significant mode of use of the product.

  "Installation Information" for a User Product means any methods,
procedures, authorization keys, or other information required to install
and execute modified versions of a covered work in that User Product from
a modified version of its Corresponding Source.  The information must
suffice to ensure that the continued functioning of the modified object
code is in no case prevented or interfered with solely because
modification has been made.

  If you convey an object code work under this section in, or with, or
specifically for use in, a User Product, and the conveying occurs as
part of a transaction in which the right of possession and use of the
User Product is transferred to the recipient in perpetuity or for a
fixed term (regardless of how the transaction is characterized), the
Corresponding Source conveyed under this section must be accompanied
by the Installation Information.  But this requirement does not apply
if neither you nor any third party retains the ability to install
modified object code on the User Product (for example, the work has
been installed in ROM).

  The requirement to provide Installation Information does not include a
requirement to continue to provide support service, warranty, or updates
for a work that has been modified or installed by the recipient, or for
the User Product in which it has been modified or installed.  Access to a
network may be denied when the modification itself materially and
adversely affects the operation of the network or violates the rules and
protocols for communication across the network.

  Corresponding Source conveyed, and Installation Information provided,
in accord with this section must be in a format that is publicly
documented (and with an implementation available to the public in
source code form), and must require no special password or key for
unpacking, reading or copying.

  7. Additional Terms.

  "Additional permissions" are terms that supplement the terms of this
License by making exceptions from one or more of its conditions.
Additional permissions that are applicable to the entire Program shall
be treated as though they were included in this License, to the extent
that they are valid under applicable law.  If additional permissions
apply only to part of the Program, that part may be used separately
under those permissions, but the entire Program remains governed by
this License without regard to the additional permissions.

  When you convey a copy of a covered work, you may at your option
remove any additional permissions from that copy, or from any part of
it.  (Additional permissions may be written to require their own
removal in certain cases when you modify the work.)  You may place
additional permissions on material, added by you to a covered work,
for which you have or can give appropriate copyright permission.

  Notwithstanding any other provision of this License, for material you
add to a covered work, you may (if authorized by the copyright holders of
that material) supplement the terms of this License with terms:

    a) Disclaiming warranty or limiting liability differently from the
    terms of sections 15 and 16 of this License; or

    b) Requiring preservation of specified reasonable legal notices or
    author attributions in that material or in the Appropriate Legal
    Notices displayed by works containing it; or

    c) Prohibiting misrepresentation of the origin of that material, or
    requiring that modified versions of such material be marked in
    reasonable ways as different from the original version; or

    d) Limiting the use for publicity purposes of names of licensors or
    authors of the material; or

    e) Declining to grant rights under trademark law for use of some
    trade names, trademarks, or service marks; or

    f) Requiring indemnification of licensors and authors of that
    material by anyone who conveys the material (or modified versions of
    it) with contractual assumptions of liability to the recipient, for
    any liability that these contractual assumptions directly impose on
    those licensors and authors.

  All other non-permissive additional terms are considered "further
restrictions" within the meaning of section 10.  If the Program as you
received it, or any part of it, contains a notice stating that it is
governed by this License along with a term that is a further
restriction, you may remove that term.  If a license document contains
a further restriction but permits relicensing or conveying under this
License, you may add to a covered work material governed by the terms
of that license document, provided that the further restriction does
not survive such relicensing or conveying.

  If you add terms to a covered work in accord with this section, you
must place, in the relevant source files, a statement of the
additional terms that apply to those files, or a notice indicating
where to find the applicable terms.

  Additional terms, permissive or non-permissive, may be stated in the
form of a separately written license, or stated as exceptions;
the above requirements apply either way.

  8. Termination.

  You may not propagate or modify a covered work except as expressly
provided under this License.  Any attempt otherwise to propagate or
modify it is void, and will automatically terminate your rights under
this License (including any patent licenses granted under the third
paragraph of section 11).

  However, if you cease all violation of this License, then your
license from a particular copyright holder is reinstated (a)
provisionally, unless and until the copyright holder explicitly and
finally terminates your license, and (b) permanently, if the copyright
holder fails to notify you of the violation by some reasonable means
prior to 60 days after the cessation.

  Moreover, your license from a particular copyright holder is
reinstated permanently if the copyright holder notifies you of the
violation by some reasonable means, this is the first time you have
received notice of violation of this License (for any work) from that
copyright holder, and you cure the violation prior to 30 days after
your receipt of the notice.

  Termination of your rights under this section does not terminate the
licenses of parties who have received copies or rights from you under
this License.  If your rights have been terminated and not permanently
reinstated, you do not qualify to receive new licenses for the same
material under section 10.

  9. Acceptance Not Required for Having Copies.

  You are not required to accept this License in order to receive or
run a copy of the Program.  Ancillary propagation of a covered work
occurring solely as a consequence of using peer-to-peer transmission
to receive a copy likewise does not require acceptance.  However,
nothing other than this License grants you permission to propagate or
modify any covered work.  These actions infringe copyright if you do
not accept this License.  Therefore, by modifying or propagating a
covered work, you indicate your acceptance of this License to do so.

  10. Automatic Licensing of Downstream Recipients.

  Each time you convey a covered work, the recipient automatically
receives a license from the original licensors, to run, modify and
propagate that work, subject to this License.  You are not responsible
for enforcing compliance by third parties with this License.

  An "entity transaction" is a transaction transferring control of an
organization, or substantially all assets of one, or subdividing an
organization, or merging organizations.  If propagation of a covered
work results from an entity transaction, each party to that
transaction who receives a copy of the work also receives whatever
licenses to the work the party's predecessor in interest had or could
give under the previous paragraph, plus a right to possession of the
Corresponding Source of the work from the predecessor in interest, if
the predecessor has it or can get it with reasonable efforts.

  You may not impose any further restrictions on the exercise of the
rights granted or affirmed under this License.  For example, you may
not impose a license fee, royalty, or other charge for exercise of
rights granted under this License, and you may not initiate litigation
(including a cross-claim or counterclaim in a lawsuit) alleging that
any patent claim is infringed by making, using, selling, offering for
sale, or importing the Program or any portion of it.

  11. Patents.

  A "contributor" is a copyright holder who authorizes use under this
License of the Program or a work on which the Program is based.  The
work thus licensed is called the contributor's "contributor version".

  A contributor's "essential patent claims" are all patent claims
owned or controlled by the contributor, whether already acquired or
hereafter acquired, that would be infringed by some manner, permitted
by this License, of making, using, or selling its contributor version,
but do not include claims that would be infringed only as a
consequence of further modification of the contributor version.  For
purposes of this definition, "control" includes the right to grant
patent sublicenses in a manner consistent with the requirements of
this License.

  Each contributor grants you a non-exclusive, worldwide, royalty-free
patent license under the contributor's essential patent claims, to
make, use, sell, offer for sale, import and otherwise run, modify and
propagate the contents of its contributor version.

  In the following three paragraphs, a "patent license" is any express
agreement or commitment, however denominated, not to enforce a patent
(such as an express permission to practice a patent or covenant not to
sue for patent infringement).  To "grant" such a patent license to a
party means to make such an agreement or commitment not to enforce a
patent against the party.

  If you convey a covered work, knowingly relying on a patent license,
and the Corresponding Source of the work is not available for anyone
to copy, free of charge and under the terms of this License, through a
publicly available network server or other readily accessible means,
then you must either (1) cause the Corresponding Source to be so
available, or (2) arrange to deprive yourself of the benefit of the
patent license for this particular work, or (3) arrange, in a manner
consistent with the requirements of this License, to extend the patent
license to downstream recipients.  "Knowingly relying" means you have
actual knowledge that, but for the patent license, your conveying the
covered work in a country, or your recipient's use of the covered work
in a country, would infringe one or more identifiable patents in that
country that you have reason to believe are valid.

  If, pursuant to or in connection with a single transaction or
arrangement, you convey, or propagate by procuring conveyance of, a
covered work, and grant a patent license to some of the parties
receiving the covered work authorizing them to use, propagate, modify
or convey a specific copy of the covered work, then the patent license
you grant is automatically extended to all recipients of the covered
work and works based on it.

  A patent license is "discriminatory" if it does not include within
the scope of its coverage, prohibits the exercise of, or is
conditioned on the non-exercise of one or more of the rights that are
specifically granted under this License.  You may not convey a covered
work if you are a party to an arrangement with a third party that is
in the business of distributing software, under which you make payment
to the third party based on the extent of your activity of conveying
the work, and under which the third party grants, to any of the
parties who would receive the covered work from you, a discriminatory
patent license (a) in connection with copies of the covered work
conveyed by you (or copies made from those copies), or (b) primarily
for and in connection with specific products or compilations that
contain the covered work, unless you entered into that arrangement,
or that patent license was granted, prior to 28 March 2007.

  Nothing in this License shall be construed as excluding or limiting
any implied license or other defenses to infringement that may
otherwise be available to you under applicable patent law.

  12. No Surrender of Others' Freedom.

  If conditions are imposed on you (whether by court order, agreement or
otherwise) that contradict the conditions of this License, they do not
excuse you from the conditions of this License.  If you cannot convey a
covered work so as to satisfy simultaneously your obligations under this
License and any other pertinent obligations, then as a consequence you may
not convey it at all.  For example, if you agree to terms that obligate you
to collect a royalty for further conveying from those to whom you convey
the Program, the only way you could satisfy both those terms and this
License would be to refrain entirely from conveying the Program.

  13. Use with the GNU Affero General Public License.

  Notwithstanding any other provision of this License, you have
permission to link or combine any covered work with a work licensed
under version 3 of the GNU Affero General Public License into a single
combined work, and to convey the resulting work.  The terms of this
License will continue to apply to the part which is the covered work,
but the special requirements of the GNU Affero General Public License,
section 13, concerning interaction through a network will apply to the
combination as such.

  14. Revised Versions of this License.

  The Free Software Foundation may publish revised and/or new versions of
the GNU General Public License from time to time.  Such new versions will
be similar in spirit to the present version, but may differ in detail to
address new problems or concerns.

  Each version is given a distinguishing version number.  If the
Program specifies that a certain numbered version of the GNU General
Public License "or any later version" applies to it, you have the
option of following the terms and conditions either of that numbered
version or of any later version published by the Free Software
Foundation.  If the Program does not specify a version number of the
GNU General Public License, you may choose any version ever published
by the Free Software Foundation.

  If the Program specifies that a proxy can decide which future
versions of the GNU General Public License can be used, that proxy's
public statement of acceptance of a version permanently authorizes you
to choose that version for the Program.

  Later license versions may give you additional or different
permissions.  However, no additional obligations are imposed on any
author or copyright holder as a result of your choosing to follow a
later version.

  15. Disclaimer of Warranty.

  THERE IS NO WARRANTY FOR THE PROGRAM, TO THE EXTENT PERMITTED BY
APPLICABLE LAW.  EXCEPT WHEN OTHERWISE STATED IN WRITING THE COPYRIGHT
HOLDERS AND/OR OTHER PARTIES PROVIDE THE PROGRAM "AS IS" WITHOUT WARRANTY
OF ANY KIND, EITHER EXPRESSED OR IMPLIED, INCLUDING, BUT NOT LIMITED TO,
THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
PURPOSE.  THE ENTIRE RISK AS TO THE QUALITY AND PERFORMANCE OF THE PROGRAM
IS WITH YOU.  SHOULD THE PROGRAM PROVE DEFECTIVE, YOU ASSUME THE COST OF
ALL NECESSARY SERVICING, REPAIR OR CORRECTION.

  16. Limitation of Liability.

  IN NO EVENT UNLESS REQUIRED BY APPLICABLE LAW OR AGREED TO IN WRITING
WILL ANY COPYRIGHT HOLDER, OR ANY OTHER PARTY WHO MODIFIES AND/OR CONVEYS
THE PROGRAM AS PERMITTED ABOVE, BE LIABLE TO YOU FOR DAMAGES, INCLUDING ANY
GENERAL, SPECIAL, INCIDENTAL OR CONSEQUENTIAL DAMAGES ARISING OUT OF THE
USE OR INABILITY TO USE THE PROGRAM (INCLUDING BUT NOT LIMITED TO LOSS OF
DATA OR DATA BEING RENDERED INACCURATE OR LOSSES SUSTAINED BY YOU OR THIRD
PARTIES OR A FAILURE OF THE PROGRAM TO OPERATE WITH ANY OTHER PROGRAMS),
EVEN IF SUCH HOLDER OR OTHER PARTY HAS BEEN ADVISED OF THE POSSIBILITY OF
SUCH DAMAGES.

  17. Interpretation of Sections 15 and 16.

  If the disclaimer of warranty and limitation of liability provided
above cannot be given local legal effect according to their terms,
reviewing courts shall apply local law that most closely approximates
an absolute waiver of all civil liability in connection with the
Program, unless a warranty or assumption of liability accompanies a
copy of the Program in return for a fee.

                     END OF TERMS AND CONDITIONS

            How to Apply These Terms to Your New Programs

  If you develop a new program, and you want it to be of the greatest
possible use to the public, the best way to achieve this is to make it
free software which everyone can redistribute and change under these terms.

  To do so, attach the following notices to the program.  It is safest
to attach them to the start of each source file to most effectively
state the exclusion of warranty; and each file should have at least
the "copyright" line and a pointer to where the full notice is found.

    <one line to give the program's name and a brief idea of what it does.>
    Copyright (C) <year>  <name of author>

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <https://www.gnu.org/licenses/>.

Also add information on how to contact you by electronic and paper mail.

  If the program does terminal interaction, make it output a short
notice like this when it starts in an interactive mode:

    <program>  Copyright (C) <year>  <name of author>
    This program comes with ABSOLUTELY NO WARRANTY; for details type `show w'.
    This is free software, and you are welcome to redistribute it
    under certain conditions; type `show c' for details.

The hypothetical commands `show w' and `show c' should show the appropriate
parts of the General Public License.  Of course, your program's commands
might be different; for a GUI interface, you would use an "about box".

  You should also get your employer (if you work as a programmer) or school,
if any, to sign a "copyright disclaimer" for the program, if necessary.
For more information on this, and how to apply and follow the GNU GPL, see
<https://www.gnu.org/licenses/>.

  The GNU General Public License does not permit incorporating your program
into proprietary programs.  If your program is a subroutine library, you
may consider it more useful to permit linking proprietary applications with
the library.  If this is what you want to do, use the GNU Lesser General
Public License instead of this License.  But first, please read
<https://www.gnu.org/licenses/why-not-lgpl.html>.
__SPECTRA_FINE_FILE__

cat > .gitignore <<'__SPECTRA_FINE_FILE__'
# dati locali, mai nel repository
data/
venv/
__pycache__/
*.pyc
*.log
.DS_Store
__SPECTRA_FINE_FILE__

cat > requirements.txt <<'__SPECTRA_FINE_FILE__'
aiohttp>=3.8
numpy>=1.21
pyrtlsdr>=0.5.2
__SPECTRA_FINE_FILE__

cat > install.sh <<'__SPECTRA_FINE_FILE__'
#!/bin/bash
# Installazione su Raspberry Pi 4 (Raspberry Pi OS Bookworm/Bullseye, 64 bit consigliato).
# Uso:  sudo ./install.sh              installa tutto (dsd-fme e acarsdec compresi)
#       sudo ./install.sh --no-dsd     salta dsd-fme (niente modi digitali vocali)
#       sudo ./install.sh --no-acars   salta acarsdec (niente ACARS)
#       sudo ./install.sh --no-dab     salta welle-cli (niente DAB/DAB+)
#       sudo ./install.sh --no-sonde   salta radiosonde_auto_rx (niente radiosonde meteo)
#       sudo ./install.sh --no-digiham salta digiham (secondo decoder DMR, quello di OpenWebRX)
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then echo "Eseguire con sudo"; exit 1; fi
APPDIR="$(cd "$(dirname "$0")" && pwd)"
RUN_USER="${SUDO_USER:-spectra}"
PORT="${PORT:-8080}"
BUILD_DSD=1
# con poca RAM (Pi 4 da 1 GB) si compila con meno processi in parallelo
MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
if [ "$MEM_MB" -lt 2000 ]; then JOBS=2; else JOBS=$(nproc); fi
BUILD_ACARS=1
BUILD_DAB=1
BUILD_SONDE=1
BUILD_DIGIHAM=1
for a in "$@"; do
  [ "$a" = "--no-digiham" ] && BUILD_DIGIHAM=0
  [ "$a" = "--no-sonde" ] && BUILD_SONDE=0
  [ "$a" = "--no-dab" ] && BUILD_DAB=0
  [ "$a" = "--no-dsd" ] && BUILD_DSD=0
  [ "$a" = "--no-acars" ] && BUILD_ACARS=0
done

echo "==> Pacchetti di sistema"
apt-get update
apt-get install -y python3-venv python3-pip python3-numpy rtl-sdr librtlsdr-dev git avahi-daemon lame
apt-get install -y direwolf || echo "ATTENZIONE: direwolf non installato, niente APRS"
if [ $BUILD_DSD -eq 1 ]; then
  apt-get install -y cmake make build-essential wget libpulse-dev libsndfile1-dev \
    libfftw3-dev liblapack-dev libusb-1.0-0-dev libncurses-dev libcodec2-dev || \
  apt-get install -y cmake make build-essential wget libpulse-dev libsndfile1-dev \
    libfftw3-dev liblapack-dev libusb-1.0-0-dev libncurses5-dev libcodec2-dev
fi

echo "==> Esclusione del driver DVB-T (altrimenti occupa la chiavetta)"
cat > /etc/modprobe.d/blacklist-rtlsdr.conf <<EOF
blacklist dvb_usb_rtl28xxu
blacklist rtl2832
blacklist rtl2830
EOF
modprobe -r dvb_usb_rtl28xxu 2>/dev/null || true

if [ $BUILD_DSD -eq 1 ] && ! command -v dsd-fme >/dev/null; then
  echo "==> Compilazione di mbelib e dsd-fme (alcuni minuti)"
  SRC=/opt/src; mkdir -p $SRC; cd $SRC
  [ -d mbelib ] || git clone https://github.com/lwvmobile/mbelib
  cd mbelib && git checkout ambe_tones && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig
  cd $SRC
  [ -d dsd-fme ] || git clone https://github.com/lwvmobile/dsd-fme
  cd dsd-fme && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig
fi

if [ $BUILD_DIGIHAM -eq 1 ] && ! command -v dmr_decoder >/dev/null; then
  echo "==> Compilazione di digiham, csdr e codecserver (decoder DMR di OpenWebRX, 20-30 minuti)"
  # se qualcosa va storto si avvisa e si prosegue: resta dsd-fme
  (
    set -e
    apt-get install -y cmake make build-essential pkg-config git libfftw3-dev libsamplerate0-dev \
      protobuf-compiler libprotobuf-dev libudev-dev libicu-dev
    SRC=/opt/src; mkdir -p $SRC; cd $SRC
    if [ ! -f /usr/local/include/mbelib.h ]; then
      [ -d mbelib ] || git clone https://github.com/lwvmobile/mbelib
      (cd mbelib && git checkout ambe_tones && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig) || exit 1
    fi
    for r in csdr codecserver digiham; do
      [ -d $r ] || git clone --depth 1 https://github.com/jketterl/$r || exit 1
      if [ $r = digiham ]; then
        # le intestazioni ICU 76 di Trixie richiedono il C++17 (digiham chiede il C++11)
        sed -i 's/set(CMAKE_CXX_STANDARD 1[14])/set(CMAKE_CXX_STANDARD 17)/' digiham/CMakeLists.txt
        rm -rf digiham/build
      fi
      (cd $r && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig) || exit 1
    done
    # modulo software per la voce AMBE (usa mbelib, la stessa libreria di dsd-fme)
    [ -d codecserver-softmbe ] || git clone --depth 1 https://github.com/knatterfunker/codecserver-softmbe
    (cd codecserver-softmbe && mkdir -p build && cd build && \
      cmake -DCMAKE_CXX_FLAGS=-I/usr/local/include/codecserver -DCMAKE_INSTALL_LIBDIR=lib .. && make -j"$JOBS") || exit 1
    MODDIR=$(dirname "$(find /usr/local/lib /usr/lib -name libambe3k.so 2>/dev/null | head -n1)")
    { [ -n "$MODDIR" ] && [ "$MODDIR" != "." ]; } || MODDIR=/usr/local/lib/codecserver
    mkdir -p "$MODDIR"
    install -m644 "$(find $SRC/codecserver-softmbe/build -name libsoftmbe.so | head -n1)" "$MODDIR/"
    ldconfig
  ) || echo "ATTENZIONE: digiham non installato (vedi i messaggi sopra); per il DMR resta dsd-fme."
fi
if command -v codecserver >/dev/null && command -v dmr_decoder >/dev/null; then
  mkdir -p /usr/local/etc/codecserver
  cat > /usr/local/etc/codecserver/codecserver.conf <<CSCONF
# configurazione scritta da Spectra: voce AMBE in software per digiham
[server:unixdomainsockets]
socket=/tmp/codecserver.sock

[device:softmbe]
driver=softmbe
CSCONF
  cat > /etc/systemd/system/spectra-codecserver.service <<CSUNIT
[Unit]
Description=codecserver per digiham (voce DMR in Spectra)
After=local-fs.target

[Service]
User=$RUN_USER
ExecStartPre=/bin/rm -f /tmp/codecserver.sock
ExecStart=$(command -v codecserver) -c /usr/local/etc/codecserver/codecserver.conf
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
CSUNIT
  systemctl daemon-reload
  systemctl enable spectra-codecserver.service
  systemctl restart spectra-codecserver.service || true
fi

if [ $BUILD_ACARS -eq 1 ] && ! command -v acarsdec >/dev/null; then
  echo "==> Compilazione di acarsdec (decoder ACARS)"
  apt-get install -y cmake make build-essential pkg-config libcjson-dev libsndfile1-dev
  apt-get install -y libacars-dev 2>/dev/null || echo "libacars non disponibile: acarsdec funzionerà senza decodifica ARINC-622"
  SRC=/opt/src; mkdir -p $SRC; cd $SRC
  [ -d acarsdec ] || git clone https://github.com/f00b4r0/acarsdec
  cd acarsdec && mkdir -p build && cd build && cmake .. && make -j"$JOBS" && make install && ldconfig
fi

if ! command -v readsb >/dev/null; then
  echo "==> Compilazione di readsb (ADS-B 1090 MHz, pochi minuti)"
  (
    apt-get install -y build-essential git pkg-config librtlsdr-dev libusb-1.0-0-dev libncurses-dev zlib1g-dev libzstd-dev
    SRC=/opt/src; mkdir -p $SRC; cd $SRC
    [ -d readsb ] || git clone --depth 1 https://github.com/wiedehopf/readsb
    cd readsb && make -j"$JOBS" RTLSDR=yes && install -m755 readsb /usr/local/bin/readsb
  ) || echo "ATTENZIONE: readsb non compilato, ADS-B non disponibile."
fi

if [ $BUILD_DAB -eq 1 ] && ! command -v welle-cli >/dev/null; then
  echo "==> Compilazione di welle-cli (DAB/DAB+, senza interfaccia grafica: diversi minuti)"
  apt-get install -y cmake make build-essential pkg-config libfftw3-dev libfaad-dev libmpg123-dev \
    libmp3lame-dev librtlsdr-dev libusb-1.0-0-dev libairspy-dev libasound2-dev xxd
  SRC=/opt/src; mkdir -p $SRC; cd $SRC
  [ -d welle.io ] || git clone https://github.com/AlbrechtL/welle.io
  # cartella di compilazione sempre pulita: una configurazione fallita in precedenza resterebbe in cache
  cd welle.io && rm -rf build && mkdir build && cd build
  cmake .. -DRTLSDR=1 -DBUILD_WELLE_IO=OFF -DBUILD_WELLE_CLI=ON && make -j"$JOBS" && make install && ldconfig
fi

AUTORX=/opt/radiosonde_auto_rx
if [ $BUILD_SONDE -eq 1 ] && [ ! -x "$AUTORX/auto_rx/rs41mod" ]; then
  echo "==> radiosonde_auto_rx (radiosonde meteo 400-406 MHz)"
  # se qualcosa va storto si avvisa e si prosegue: il resto di Spectra non ne dipende
  (
    set -e
    apt-get install -y build-essential git python3-venv python3-numpy
    [ -d "$AUTORX/.git" ] || git clone --depth 1 https://github.com/projecthorus/radiosonde_auto_rx "$AUTORX"
    # i decoder in C (rs41mod, dfm09mod, m10m20mod...) richiedono solo gcc e la libreria matematica
    cd "$AUTORX/auto_rx" && ./build.sh
    python3 -m venv --system-site-packages "$AUTORX/venv"
    "$AUTORX/venv/bin/pip" install -r "$AUTORX/auto_rx/requirements.txt"
    chown -R "$RUN_USER:$RUN_USER" "$AUTORX"
  ) || echo "ATTENZIONE: radiosonde_auto_rx non installato (vedi i messaggi sopra); il resto di Spectra funziona."
fi

echo "==> Ambiente Python"
cd "$APPDIR"
sudo -u "$RUN_USER" python3 -m venv --system-site-packages venv
sudo -u "$RUN_USER" ./venv/bin/pip install -r requirements.txt
sudo -u "$RUN_USER" mkdir -p data
usermod -aG plugdev "$RUN_USER" || true

echo "==> Chiavetta dati (etichetta SPECTRA, montata su /mnt/spectra)"
mkdir -p /mnt/spectra
if ! grep -q "LABEL=SPECTRA" /etc/fstab; then
  echo "LABEL=SPECTRA /mnt/spectra ext4 noatime,nofail,commit=30,x-systemd.device-timeout=5s 0 2" >> /etc/fstab
fi
# montaggio anche quando la chiavetta viene inserita a sistema acceso
cat > /etc/udev/rules.d/99-spectra-usb.rules <<EOF
ACTION=="add", SUBSYSTEM=="block", ENV{ID_FS_LABEL}=="SPECTRA", ENV{SYSTEMD_WANTS}+="mnt-spectra.mount"
EOF
udevadm control --reload-rules || true
systemctl daemon-reload
if blkid -L SPECTRA >/dev/null 2>&1; then
  systemctl start mnt-spectra.mount || true
  if mountpoint -q /mnt/spectra && ! chown "$RUN_USER:$RUN_USER" /mnt/spectra 2>/dev/null; then
    echo "ATTENZIONE: la chiavetta dati non risponde (errore di lettura/scrittura). Spectra userà la scheda SD."
    echo "            Scollegala e ricollegala, oppure controlla l'alimentatore (vedi 'dmesg | tail')."
  fi
fi
chmod +x "$APPDIR/prepara-chiavetta.sh"

echo "==> Hotspot Wi-Fi automatico (rete Spectra quando il Wi-Fi di casa non c'è)"
install -m 755 "$APPDIR/system/spectra-net" /usr/local/sbin/spectra-net
install -m 755 "$APPDIR/system/spectra-wifi-auto" /usr/local/sbin/spectra-wifi-auto
echo "$RUN_USER ALL=(root) NOPASSWD: /usr/local/sbin/spectra-net" > /etc/sudoers.d/spectra
chmod 440 /etc/sudoers.d/spectra
visudo -cf /etc/sudoers.d/spectra >/dev/null || rm -f /etc/sudoers.d/spectra
HS_NOTE=""
if command -v nmcli >/dev/null && nmcli -t -f DEVICE device | grep -qx wlan0; then
  if ! nmcli -t -f NAME connection show | grep -qx spectra-hotspot; then
    HS_PW=""
    if [ -r /dev/tty ]; then
      read -r -t 120 -p "Password della rete Wi-Fi Spectra (almeno 8 caratteri; Invio per una casuale): " HS_PW < /dev/tty || true
      echo
    fi
    [ ${#HS_PW} -ge 8 ] || HS_PW="spectra-$(python3 -c 'import secrets; print(secrets.token_hex(4))')"
    nmcli connection add type wifi ifname wlan0 con-name spectra-hotspot autoconnect no ssid Spectra \
      802-11-wireless.mode ap 802-11-wireless.band bg 802-11-wireless.channel 6 \
      ipv4.method shared ipv4.addresses 10.42.0.1/24 ipv6.method disabled \
      wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$HS_PW" >/dev/null
    HS_NOTE="Rete Wi-Fi Spectra creata, password: $HS_PW"
  fi
  # apertura automatica sul telefono: ogni nome risolve verso il Raspberry (solo per chi è collegato all'hotspot)
  mkdir -p /etc/NetworkManager/dnsmasq-shared.d
  echo "address=/#/10.42.0.1" > /etc/NetworkManager/dnsmasq-shared.d/spectra.conf
  cat > /etc/systemd/system/spectra-wifi-auto.service <<EOF
[Unit]
Description=Spectra: hotspot Wi-Fi se manca la rete di casa
After=NetworkManager.service
Wants=NetworkManager.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/spectra-wifi-auto
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable spectra-wifi-auto.service
else
  HS_NOTE="Wi-Fi non trovato: hotspot non configurato."
fi

echo "==> Servizio systemd"
# rimuove il servizio della versione precedente, se presente
if [ -f /etc/systemd/system/rtlscanner.service ]; then
  systemctl disable --now rtlscanner.service 2>/dev/null || true
  rm -f /etc/systemd/system/rtlscanner.service
fi
cat > /etc/systemd/system/spectra.service <<EOF
[Unit]
Description=Spectra, ricevitore e scanner RTL-SDR
After=network-online.target mnt-spectra.mount
Wants=network-online.target

[Service]
User=$RUN_USER
Group=plugdev
WorkingDirectory=$APPDIR
ExecStart=$APPDIR/venv/bin/python -m rtlrx --host 0.0.0.0 --port $PORT --port80
AmbientCapabilities=CAP_NET_BIND_SERVICE
Restart=on-failure
RestartSec=5
Nice=-5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable spectra.service
systemctl restart spectra.service   # riavvio: "enable --now" non ricarica un servizio già attivo dopo un aggiornamento

IP=$(hostname -I | awk '{print $1}')
systemctl enable --now avahi-daemon >/dev/null 2>&1 || true
echo
echo "Spectra installato. Apri http://$(hostname).local:$PORT  (oppure http://$IP:$PORT)"
echo "Se la chiavetta era già collegata, scollegala e ricollegala (o riavvia) per applicare l'esclusione del driver DVB-T."
command -v dsd-fme >/dev/null && echo "dsd-fme: $(command -v dsd-fme)" || echo "dsd-fme non installato: disponibili solo FM, AM e rilevamento."
command -v dmr_decoder >/dev/null && echo "digiham: $(command -v dmr_decoder) (codecserver: $(systemctl is-active spectra-codecserver 2>/dev/null || true))" || echo "digiham non installato: per il DMR solo dsd-fme."
command -v acarsdec >/dev/null && echo "acarsdec: $(command -v acarsdec)" || echo "acarsdec non installato: ACARS non disponibile."
command -v readsb >/dev/null && echo "readsb: $(command -v readsb)" || echo "readsb non installato: ADS-B non disponibile."
command -v welle-cli >/dev/null && echo "welle-cli: $(command -v welle-cli)" || echo "welle-cli non installato: DAB non disponibile."
[ -x /opt/radiosonde_auto_rx/auto_rx/rs41mod ] && echo "radiosonde_auto_rx: /opt/radiosonde_auto_rx" || echo "radiosonde_auto_rx non installato: radiosonde non disponibili."
[ -n "$HS_NOTE" ] && echo "$HS_NOTE"
echo "In giro, senza il Wi-Fi di casa: collega il telefono alla rete Spectra e apri http://10.42.0.1"
if mountpoint -q /mnt/spectra; then
  echo "Chiavetta dati: montata su /mnt/spectra."
else
  echo "Chiavetta dati non trovata: inseriscila e lancia  sudo ./prepara-chiavetta.sh  (la formatta)."
fi
__SPECTRA_FINE_FILE__

cat > prepara-chiavetta.sh <<'__SPECTRA_FINE_FILE__'
#!/bin/bash
# Prepara una chiavetta USB per i dati di Spectra.
# ATTENZIONE: la chiavetta viene CANCELLATA e formattata ext4 con etichetta SPECTRA.
# Uso: sudo ./prepara-chiavetta.sh
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Eseguire con sudo"; exit 1; }
RUN_USER="${SUDO_USER:-spectra}"

echo "Dischi USB collegati:"
lsblk -d -o NAME,SIZE,MODEL,TRAN | awk 'NR==1 || $NF=="usb"'
echo
read -rp "Nome del disco da usare (per esempio sda): " DEV
DEV="${DEV#/dev/}"
[[ "$DEV" =~ ^sd[a-z]$ ]] || { echo "Nome non valido: $DEV"; exit 1; }
[ -b "/dev/$DEV" ] || { echo "/dev/$DEV non esiste"; exit 1; }
[ "$(lsblk -dno TRAN "/dev/$DEV")" = "usb" ] || { echo "/dev/$DEV non è un disco USB: mi fermo."; exit 1; }
ROOTSRC=$(findmnt -no SOURCE /)
ROOTDEV=$(lsblk -no PKNAME "$ROOTSRC" 2>/dev/null || true)
[ "$ROOTDEV" != "$DEV" ] || { echo "/dev/$DEV contiene il sistema: mi fermo."; exit 1; }

echo
echo "ATTENZIONE: tutto il contenuto di /dev/$DEV ($(lsblk -dno SIZE,MODEL "/dev/$DEV" | xargs)) verrà cancellato."
read -rp "Scrivi CANCELLA per confermare: " OK
[ "$OK" = "CANCELLA" ] || { echo "Annullato."; exit 1; }

systemctl stop spectra.service 2>/dev/null || true
umount /mnt/spectra 2>/dev/null || true
for p in /dev/${DEV}?*; do [ -b "$p" ] && umount "$p" 2>/dev/null || true; done
wipefs -a "/dev/$DEV"
echo 'type=83' | sfdisk -q "/dev/$DEV"
udevadm settle
sleep 1
mkfs.ext4 -F -q -L SPECTRA -m 0 "/dev/${DEV}1"
udevadm settle
mkdir -p /mnt/spectra
systemctl daemon-reload
systemctl start mnt-spectra.mount 2>/dev/null || mount "/dev/${DEV}1" /mnt/spectra
chown -R "$RUN_USER:$RUN_USER" /mnt/spectra
echo
echo "Chiavetta pronta e montata su /mnt/spectra."
systemctl start spectra.service 2>/dev/null && echo "Spectra riavviato: registro, audio e backup ora vanno sulla chiavetta." || true
__SPECTRA_FINE_FILE__

cat > system/spectra-net <<'__SPECTRA_FINE_FILE__'
#!/bin/bash
# Aiutante di sistema di Spectra: le sole operazioni che il servizio può chiedere come root
# (tramite una regola sudoers limitata a questo file).
#   spectra-net time <secondi-epoch>        imposta l'ora (solo se l'ora non è sincronizzata via Internet)
#   spectra-net hotspot-password <password> cambia la password della rete Spectra
#   spectra-net hotspot-name <nome>         cambia il nome della rete Spectra
#   spectra-net reboot | poweroff            riavvia o spegne il Raspberry
#   spectra-net upgrade                      aggiorna il sistema (apt) in sottofondo
#   spectra-net upgrade-status               stato dell'aggiornamento del sistema
#   spectra-net version                      versione di questo aiutante
set -euo pipefail
CON=spectra-hotspot
UPG_UNIT=spectra-upgrade
UPG_LOG=/var/log/spectra-upgrade.log

case "${1:-}" in
  time)
    [[ "${2:-}" =~ ^[0-9]{10}$ ]] || { echo "ora non valida" >&2; exit 2; }
    if [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = "yes" ]; then
      echo "ora già sincronizzata via Internet"; exit 0
    fi
    date -s "@$2" >/dev/null
    command -v fake-hwclock >/dev/null && fake-hwclock save || true
    echo "ora impostata: $(date '+%Y-%m-%d %H:%M:%S')"
    ;;
  hotspot-password)
    PW="${2:-}"
    [[ ${#PW} -ge 8 && ${#PW} -le 63 && "$PW" =~ ^[[:print:]]+$ && "$PW" != *\"* ]] || { echo "password non valida (8-63 caratteri)" >&2; exit 2; }
    nmcli connection modify "$CON" wifi-sec.psk "$PW"
    if nmcli -t -f NAME connection show --active | grep -qx "$CON"; then nmcli connection up "$CON" >/dev/null; fi
    echo "password aggiornata"
    ;;
  hotspot-name)
    NAME="${2:-}"
    [[ ${#NAME} -ge 1 && ${#NAME} -le 32 && "$NAME" =~ ^[A-Za-z0-9._\ -]+$ ]] || { echo "nome non valido" >&2; exit 2; }
    nmcli connection modify "$CON" 802-11-wireless.ssid "$NAME"
    if nmcli -t -f NAME connection show --active | grep -qx "$CON"; then nmcli connection up "$CON" >/dev/null; fi
    echo "nome aggiornato"
    ;;
  version)
    echo 2
    ;;
  reboot)
    systemd-run --on-active=2 --timer-property=AccuracySec=100ms /bin/systemctl reboot >/dev/null
    echo "riavvio del Raspberry tra 2 secondi"
    ;;
  poweroff)
    systemd-run --on-active=2 --timer-property=AccuracySec=100ms /bin/systemctl poweroff >/dev/null
    echo "spegnimento del Raspberry tra 2 secondi"
    ;;
  upgrade)
    if systemctl is-active -q "$UPG_UNIT"; then echo "aggiornamento già in corso"; exit 0; fi
    systemctl reset-failed "$UPG_UNIT" 2>/dev/null || true
    : > "$UPG_LOG"; chmod 644 "$UPG_LOG"
    systemd-run --unit="$UPG_UNIT" --collect -E DEBIAN_FRONTEND=noninteractive /bin/bash -c \
      "{ echo \"Inizio: \$(date '+%d/%m/%Y %H:%M')\"; apt-get update && apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade && apt-get -y autoremove && apt-get clean; echo \"FINE \$?\"; } >> $UPG_LOG 2>&1" >/dev/null
    echo "aggiornamento del sistema avviato"
    ;;
  upgrade-status)
    if systemctl is-active -q "$UPG_UNIT"; then echo "running"; else echo "idle"; fi
    if [ -f /var/run/reboot-required ]; then echo "reboot-required"; else echo "no-reboot"; fi
    tail -n 15 "$UPG_LOG" 2>/dev/null || true
    ;;
  *)
    echo "uso: spectra-net time|hotspot-password|hotspot-name|reboot|poweroff|upgrade|upgrade-status ..." >&2; exit 2 ;;
esac
__SPECTRA_FINE_FILE__

cat > system/spectra-wifi-auto <<'__SPECTRA_FINE_FILE__'
#!/bin/bash
# All'accensione: se entro 40 secondi il Wi-Fi non si collega a una rete conosciuta (casa),
# accende l'hotspot Spectra. La scelta si rifà a ogni avvio.
CON=spectra-hotspot
nmcli -t -f NAME connection show | grep -qx "$CON" || exit 0
for i in $(seq 1 40); do
  STATE=$(nmcli -t -f GENERAL.STATE device show wlan0 2>/dev/null | cut -d: -f2)
  ACTIVE=$(nmcli -t -f GENERAL.CONNECTION device show wlan0 2>/dev/null | cut -d: -f2-)
  if [[ "$STATE" == 100* && -n "$ACTIVE" && "$ACTIVE" != "$CON" ]]; then
    echo "Wi-Fi collegato a \"$ACTIVE\": hotspot non necessario"
    exit 0
  fi
  sleep 1
done
echo "Nessuna rete Wi-Fi conosciuta: avvio dell'hotspot Spectra"
nmcli connection up "$CON"
__SPECTRA_FINE_FILE__

cat > rtlrx/__init__.py <<'__SPECTRA_FINE_FILE__'
"""Spectra: ricevitore/scanner RTL-SDR via web per Raspberry Pi."""
__version__ = "7.20"
__author__ = "IW0FZP"
__SPECTRA_FINE_FILE__

cat > rtlrx/__main__.py <<'__SPECTRA_FINE_FILE__'
from .app import main

main()
__SPECTRA_FINE_FILE__

cat > rtlrx/config.py <<'__SPECTRA_FINE_FILE__'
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
        "index": 0,
        "gain": "auto",          # "auto" oppure valore in dB (es. 38.6)
        "ppm": 0,                # correzione frequenza del quarzo
        "offset_hz": 60000,      # sintonia spostata per evitare il picco DC
        "level_cal_db": -50.0,   # S-meter: dBm stimati = dBFS - guadagno + questo valore
        "level_calibrated": False,  # True dopo la taratura su un segnale di livello noto
    },
    "scan": {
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
        "afc_max_khz": 7.5,      # correzione massima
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
__SPECTRA_FINE_FILE__

cat > rtlrx/dsp.py <<'__SPECTRA_FINE_FILE__'
"""Elaborazione del segnale: filtri, mixer, demodulatore FM, stima di potenza."""
import numpy as np


def lowpass(cutoff_hz, fs, ntaps):
    """FIR passa-basso a finestra (sinc * Hamming), guadagno unitario in continua."""
    n = np.arange(ntaps) - (ntaps - 1) / 2.0
    h = np.sinc(2.0 * cutoff_hz / fs * n) * np.hamming(ntaps)
    return (h / np.sum(h)).astype(np.float32)


def highpass(cutoff_hz, fs, ntaps):
    """FIR passa-alto per inversione spettrale (ntaps dispari)."""
    h = -lowpass(cutoff_hz, fs, ntaps)
    h[(ntaps - 1) // 2] += 1.0
    return h.astype(np.float32)


def audio_taps(fs=48000, tau=530e-6):
    """Passa-basso 3.4 kHz + de-enfasi NFM, normalizzato a 1 kHz."""
    lp = lowpass(3400, fs, 63)
    a = 1.0 - np.exp(-1.0 / (fs * tau))
    k = int(np.ceil(np.log(0.01) / np.log(1.0 - a)))
    de = a * (1.0 - a) ** np.arange(k)
    h = np.convolve(lp, de)
    n = np.arange(len(h))
    g = abs(np.sum(h * np.exp(-2j * np.pi * 1000.0 * n / fs)))
    return (h / g).astype(np.float32)


class DecimatingFIR:
    """FIR con stato e decimazione, accetta blocchi di lunghezza qualsiasi."""

    def __init__(self, taps, decim, dtype):
        self.taps = taps
        self.D = int(decim)
        self.state = np.zeros(len(taps) - 1, dtype=dtype)
        self.phase = 0

    def process(self, x):
        buf = np.concatenate((self.state, x))
        y = np.convolve(buf, self.taps, mode="valid")
        out = y[self.phase::self.D]
        self.phase = (self.phase - len(y)) % self.D
        self.state = buf[-(len(self.taps) - 1):]
        return out


class PolyDecimator:
    """Filtro passa-basso e decimazione polifase con stato: costa come un FIR alla frequenza d'uscita.
    I blocchi d'ingresso devono essere multipli del fattore di decimazione."""

    def __init__(self, taps, decim):
        D = int(decim)
        L = -(-len(taps) // D) * D
        h = np.zeros(L, np.float32)
        h[:len(taps)] = taps
        self.D, self.L = D, L
        self.phases = [h[p::D].copy() for p in range(D)]
        self.state = np.zeros(L - D, np.complex64)

    def process(self, x):
        D = self.D
        buf = np.concatenate((self.state, x))
        y = None
        for p, hp in enumerate(self.phases):
            z = np.convolve(buf[D - 1 - p::D], hp, mode="valid")
            y = z if y is None else y + z
        self.state = buf[len(buf) - (self.L - D):]
        return y[: len(x) // D].astype(np.complex64)


class Mixer:
    """Traslazione in frequenza con fase continua tra i blocchi."""

    def __init__(self, shift_hz, fs):
        self.fs = fs
        self.w = 2.0 * np.pi * shift_hz / fs
        self.ph = 0.0

    def set_shift(self, shift_hz):
        """Cambia la traslazione senza salti di fase (serve all'AFC)."""
        self.w = 2.0 * np.pi * shift_hz / self.fs

    def process(self, x):
        ph = self.ph + self.w * np.arange(len(x))
        self.ph = (self.ph + self.w * len(x)) % (2.0 * np.pi)
        return x * np.exp(1j * ph).astype(np.complex64)


class FMDemod:
    """Discriminatore di fase (radianti per campione)."""

    def __init__(self):
        self.last = np.complex64(1.0)

    def process(self, x):
        xx = np.concatenate(([self.last], x))
        self.last = x[-1]
        return np.angle(xx[1:] * np.conj(xx[:-1])).astype(np.float32)


class CWDemod:
    """Telegrafia: cerca la portante attorno alla frequenza impostata, la porta su una nota fissa di
    700 Hz e la passa in un filtro stretto (400 Hz). Ingresso complesso a 48 kHz, uscita audio a 16 kHz.
    Trovata la nota resta su quella e ne segue solo la deriva lenta; dopo RELOCK_S di silenzio ricomincia."""
    PITCH = 700.0
    RELOCK_S = 5.0

    def __init__(self, fs, search_hz):
        self.fs, self.search = fs, float(search_hz)
        self.mixer = Mixer(0.0, fs)
        self.dec = DecimatingFIR(lowpass(3000, fs, 63), 3, np.complex64)
        self.narrow = DecimatingFIR(lowpass(200, fs / 3, 255), 1, np.complex64)
        self.bfo = Mixer(self.PITCH, fs / 3)
        self.f = None               # scostamento della nota dalla frequenza impostata (Hz)
        self.fine = False
        self.quiet = 0.0
        self.level = None

    def _steady(self, y):
        """Vero se la nota c'è in tutto il blocco (potenza simile in ogni ottavo)."""
        z = y * np.exp(-2j * np.pi * self.f / self.fs * np.arange(len(y)))
        n = len(z) // 8
        a = np.abs(z[:8 * n].reshape(8, n).mean(axis=1))
        return bool(a.min() > 0.6 * a.max())

    def _peak(self, y, center, width):
        w = np.hanning(len(y)).astype(np.float32)
        X = np.abs(np.fft.fft(y * w))
        fr = np.fft.fftfreq(len(y), 1.0 / self.fs)
        X[np.abs(fr - center) > width] = 0.0
        # a parità di forza vince la nota più vicina alla frequenza impostata (3 dB per kHz)
        return float(fr[np.argmax(X * 10.0 ** (-3.0 * np.abs(fr) / 1000.0 / 20.0))])

    def _coarse(self, y, n=1024):
        """Primo aggancio: spettri di pezzi da 21 ms, tenendo per ogni frequenza il più forte. Un punto
        o una linea che cade sul bordo del blocco (dove la finestra lunga lo cancellerebbe) si vede lo stesso."""
        k = len(y) // n
        if k < 2:
            return self._peak(y, 0.0, self.search)
        w = np.hanning(n).astype(np.float32)
        X = np.abs(np.fft.fft(y[:k * n].reshape(k, n) * w, axis=1)).max(axis=0)
        fr = np.fft.fftfreq(n, 1.0 / self.fs)
        X[np.abs(fr) > self.search] = 0.0
        return float(fr[np.argmax(X * 10.0 ** (-3.0 * np.abs(fr) / 1000.0 / 20.0))])

    def process(self, y, tone):
        if tone:
            self.quiet = 0.0
            if self.f is None:
                self.f = self._coarse(y)
                self.fine = False
            elif self._steady(y):
                # misura buona solo a nota ferma per tutto il blocco: i fronti dei punti la sposterebbero
                k = 0.1 if self.fine else 1.0
                self.f += k * (self._peak(y, self.f, 100.0) - self.f)
                self.fine = True
            self.mixer.set_shift(-self.f)
        else:
            self.quiet += len(y) / self.fs
            if self.quiet > self.RELOCK_S:
                self.f = self.level = None
        z = self.narrow.process(self.dec.process(self.mixer.process(y)))
        self.z = z                  # portante a 0 Hz, filtro stretto: lo legge il decoder Morse
        if tone:
            # il volume segue la nota, non il rumore delle pause: sale subito, scende piano
            pk = float(np.percentile(np.abs(z), 90)) + 1e-9
            self.level = pk if self.level is None or pk > self.level else 0.95 * self.level + 0.05 * pk
        a = self.bfo.process(z).real / (self.level or float(np.abs(z).max()) + 1e-9)
        return np.clip(a, -1.5, 1.5).astype(np.float32)


_windows = {}


def psd(x, nfft):
    """Densità spettrale media (Welch senza sovrapposizione), lineare, centrata."""
    nseg = len(x) // nfft
    if nseg < 1:
        raise ValueError("blocco troppo corto")
    w = _windows.get(nfft)
    if w is None:
        w = np.hanning(nfft).astype(np.float32)
        _windows[nfft] = w
    seg = x[: nseg * nfft].reshape(nseg, nfft) * w
    X = np.fft.fftshift(np.fft.fft(seg, axis=1), axes=1)
    return np.mean(X.real ** 2 + X.imag ** 2, axis=0)


def psd_segments(x, nfft, nseg):
    """Densità spettrale di nseg pezzi consecutivi del blocco (ognuno mediato al suo interno):
    serve a vedere i segnali a burst che la media su tutto il blocco attenua."""
    per = len(x) // nfft // nseg
    if per < 1:
        raise ValueError("blocco troppo corto")
    w = _windows.get(nfft)
    if w is None:
        w = np.hanning(nfft).astype(np.float32)
        _windows[nfft] = w
    seg = x[: nseg * per * nfft].reshape(nseg * per, nfft) * w
    X = np.fft.fftshift(np.fft.fft(seg, axis=1), axes=1)
    P = (X.real ** 2 + X.imag ** 2).reshape(nseg, per, nfft)
    return P.mean(axis=1)


def noise_floor(p, keep=0.8):
    """Rumore di fondo = mediana dei bin centrali (esclude i bordi del filtro)."""
    n = len(p)
    m = int(n * (1 - keep) / 2)
    return float(np.median(p[m:n - m])) + 1e-20


def channels_snr(p, fs, offsets_hz, bw_hz, floor, peak=None):
    """SNR (dB) di più canali: potenza media nell'80% della banda / rumore di fondo.
    Per i canali con peak=True (AM) si usa il bin più forte: nell'AM la potenza sta quasi tutta
    nella portante, e la media sul canale la diluirebbe nel rumore (8-14 dB di sensibilità persa)."""
    nfft = len(p)
    cs = np.concatenate(([0.0], np.cumsum(p)))
    offsets = np.asarray(offsets_hz, dtype=np.float64)
    bw = np.broadcast_to(np.asarray(bw_hz, dtype=np.float64), offsets.shape)
    kc = nfft / 2.0 + offsets / fs * nfft
    half = np.maximum(1.0, 0.4 * bw / fs * nfft)
    lo = np.clip(np.round(kc - half).astype(int), 0, nfft - 1)
    hi = np.clip(np.round(kc + half).astype(int) + 1, lo + 1, nfft)
    mean = (cs[hi] - cs[lo]) / (hi - lo)
    if peak is not None and np.any(peak):
        pk = np.asarray(peak, dtype=bool)
        pk = np.broadcast_to(pk, mean.shape) if pk.ndim == 0 else pk
        mean = mean.copy()
        for w in np.unique((hi - lo)[pk]):
            sel = pk & ((hi - lo) == w)
            if w <= 1:
                mean[sel] = p[lo[sel]]
                continue
            mx = np.lib.stride_tricks.sliding_window_view(p, int(w)).max(axis=1)
            mean[sel] = mx[np.minimum(lo[sel], len(mx) - 1)]
    return 10.0 * np.log10(mean / floor + 1e-20)


def half_snr(p, fs, offset_hz, bw_hz, floor, side):
    """SNR (dB) della sola metà del canale dal lato indicato (side < 0: metà bassa, > 0: metà alta).
    Serve a distinguere un segnale vero dal "trabocco" di un vicino forte: il trabocco cala in fretta
    allontanandosi dal vicino, quindi nella metà lontana resta solo rumore."""
    nfft = len(p)
    kc = nfft / 2.0 + offset_hz / fs * nfft
    w = max(1.0, 0.4 * bw_hz / fs * nfft)
    lo, hi = (kc - w, kc) if side < 0 else (kc, kc + w)
    lo = int(np.clip(round(lo), 0, nfft - 1))
    hi = int(np.clip(round(hi) + 1, lo + 1, nfft))
    return float(10.0 * np.log10(np.mean(p[lo:hi]) / floor + 1e-20))


def valley_snr(p, fs, off_a, off_b, floor):
    """SNR (dB) più basso nel tratto centrale tra due canali. Due segnali distinti lasciano una "valle"
    fra loro; un segnale solo, che trabocca nel canale accanto, scende invece senza risalire."""
    nfft = len(p)
    ka = nfft / 2.0 + off_a / fs * nfft
    kb = nfft / 2.0 + off_b / fs * nfft
    lo, hi = sorted((ka, kb))
    third = (hi - lo) / 3.0
    a, b = int(round(lo + third)), int(round(hi - third)) + 1
    a = int(np.clip(a, 0, nfft - 1))
    b = int(np.clip(max(b, a + 1), a + 1, nfft))
    return float(10.0 * np.log10(np.min(p[a:b]) / floor + 1e-20))


def channel_dbfs(p, fs, offset_hz, bw_hz):
    """Potenza del canale in dBFS (0 dBFS = sinusoide a piena scala), dalla PSD di psd().
    Somma i bin nella banda del canale e toglie il guadagno della finestra di Hann (Parseval)."""
    nfft = len(p)
    w = _windows.get(nfft)
    if w is None:
        w = np.hanning(nfft).astype(np.float32)
        _windows[nfft] = w
    kc = nfft / 2.0 + offset_hz / fs * nfft
    half = max(1.0, 0.5 * bw_hz / fs * nfft)
    lo = int(np.clip(round(kc - half), 0, nfft - 1))
    hi = int(np.clip(round(kc + half) + 1, lo + 1, nfft))
    pw = float(np.sum(p[lo:hi])) / (nfft * float(np.sum(w.astype(np.float64) ** 2)))
    return 10.0 * np.log10(pw + 1e-20)


def s_unit(dbm):
    """S-meter IARU sopra i 30 MHz: S9 = -93 dBm, 6 dB per unità S."""
    if dbm is None:
        return None
    if dbm >= -93.0:
        over = int(round((dbm + 93.0) / 10.0)) * 10
        return "S9" if over <= 0 else f"S9+{over}"
    return f"S{max(0, min(9, int(round(9 + (dbm + 93.0) / 6.0))))}"


def to_dsd_pcm(demod):
    """Scala del discriminatore come rtl_fm (pi -> 2^14), int16 LE a 48 kHz."""
    return np.clip(demod * (16384.0 / np.pi), -32767, 32767).astype("<i2").tobytes()


def spectrum_db(p, points=256):
    """Riduce lo spettro a `points` valori in dB per il grafico."""
    n = len(p) - len(p) % points
    q = p[:n].reshape(points, -1).mean(axis=1)
    return np.round(10.0 * np.log10(q + 1e-20), 1)


def patch_dc(p, half=2):
    """Sostituisce i bin centrali (picco DC della chiavetta) con il livello dei vicini."""
    k = len(p) // 2
    ref = np.concatenate((p[k - 12:k - half - 1], p[k + half + 2:k + 13]))
    p = p.copy()
    p[k - half:k + half + 1] = np.median(ref)
    return p
__SPECTRA_FINE_FILE__

cat > rtlrx/sim.py <<'__SPECTRA_FINE_FILE__'
"""Chiavetta simulata: rumore + portanti FM intermittenti, per provare l'interfaccia
senza hardware (avvio con --sim)."""
import os
import time

import numpy as np

# (frequenza Hz, ampiezza, periodo s, frazione attiva, tono audio Hz); tono negativo = AM
CARRIERS = [
    (119_250_000, 1.0, 18.0, 0.5, -700.0),
    (145_512_500, 0.8, 20.0, 0.5, 800.0),
    (145_600_000, 0.35, 35.0, 0.3, 1200.0),
    (430_975_000, 1.0, 25.0, 0.4, 600.0),
    (433_500_000, 0.6, 15.0, 0.6, 1000.0),
    (446_031_250, 0.9, 30.0, 0.35, 900.0),
    (144_800_000, 0.8, 1e9, 1.0, "APRS"),     # APRS 1200 baud (audio di prova creato con gen_packets)
    (432_420_000, 0.25, 1e9, 1.0, "CW"),       # beacon in telegrafia, 12 parole al minuto, 600 Hz più in alto
]


def _cw_keying(text="VVV DE XX0XX/B XX0XX/B JN61GV", dot=0.1):
    """Manipolazione del beacon simulato, un valore ogni punto: messaggio, 5 s di portante, 10 s di pausa."""
    code = {"X": "-..-", "G": "--.", "1": ".----", "V": "...-", "D": "-..", "E": ".", "I": "..", "W": ".--", "0": "-----", "F": "..-.", "Z": "--..",
            "P": ".--.", "/": "-..-.", "B": "-...", "J": ".---", "N": "-.", "6": "-....", "2": "..---", "K": "-.-", "1": ".----", "G": "--."}
    out = []
    for ch in text:
        if ch == " ":
            out += [0] * 4
            continue
        for e in code[ch]:
            out += [1] * (3 if e == "-" else 1) + [0]
        out += [0] * 2
    return np.array(out + [1] * int(5 / dot) + [0] * int(10 / dot), dtype=np.float32), dot


def _aprs_audio():
    """Audio AFSK di prova a 48 kHz (pacchetti di gen_packets di Dire Wolf intervallati da silenzio)."""
    import shutil
    import subprocess
    import tempfile
    if not shutil.which("gen_packets"):
        return None
    with tempfile.TemporaryDirectory() as d:
        txt, wav = os.path.join(d, "p.txt"), os.path.join(d, "p.wav")
        with open(txt, "w") as f:
            f.write("IW0FZP-9>APDR16,WIDE1-1:=4153.40N/01229.50E>Prova Spectra/A=001300\n"
                    "IR0DGR>APRS,WIDE2-1:!4150.20N/01236.40E#Digi di prova\n"
                    "IZ0AAA-7>T2SP0W,WIDE1-1:`(_fn\"Oj/]=\n"
                    "IZ0BBB>APRS::IW0FZP   :Ciao da Spectra{7\n")
        try:
            subprocess.run(["gen_packets", "-r", "48000", "-o", wav, txt], check=True, capture_output=True, timeout=20)
            raw = open(wav, "rb").read()[44:]
        except (OSError, subprocess.SubprocessError):
            return None
    a = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0
    gap = np.zeros(48000 * 4, dtype=np.float32)
    return np.concatenate([a, gap])


# multiplex DAB simulati: (frequenza Hz, ampiezza)
DAB = [(227_360_000, 2.0)]


class SimSDR:
    valid_gains_db = [0.0, 9.0, 19.7, 29.7, 38.6, 49.6]

    def __init__(self):
        self.sample_rate = 2_048_000
        self.center_freq = 145_000_000
        self.gain = "auto"
        self.freq_correction = 0
        # errore del quarzo simulato (ppm), per provare la calibrazione
        self.ppm_error = float(os.environ.get("SPECTRA_SIM_PPM", "0"))
        self._t = 0.0
        self._wall = None
        self.lost_s = 0.0           # campioni persi tra due letture sincrone (come la chiavetta vera)
        self._async = False
        self._rng = np.random.default_rng()
        self._aprs = None

    def read_samples(self, n):
        fs = float(self.sample_rate)
        # ritmo reale
        now = time.monotonic()
        if self._wall is None:
            self._wall = now
        elif not self._async and now > self._wall + 0.002:
            # lettura sincrona: ciò che arriva mentre il programma elabora va perso
            gap = now - self._wall
            self._t += gap
            self.lost_s += gap
            self._wall = now
        self._wall += n / fs
        if self._wall > now:
            time.sleep(self._wall - now)
        else:
            self._wall = now
        t = self._t + np.arange(n) / fs
        # densità di rumore costante al variare del sample rate, come in una chiavetta reale
        sigma = 0.7071 * np.sqrt(fs / 2_048_000)
        x = (self._rng.standard_normal(n) + 1j * self._rng.standard_normal(n)) * sigma
        wall = time.time()
        for f, amp, period, duty, tone in CARRIERS:
            df = f - self.center_freq + f * (float(self.freq_correction) - self.ppm_error) * 1e-6
            if abs(df) > fs * 0.45:
                continue
            if (wall % period) / period > duty:
                continue
            if tone == "APRS":
                if self._aprs is None:
                    self._aprs = _aprs_audio()
                    self._aprs_ph = 0.0
                if self._aprs is None or len(self._aprs) == 0:
                    continue
                L = len(self._aprs)
                idx = (np.floor(t * 48000).astype(np.int64)) % L
                inst = 2 * np.pi * (df + 3000.0 * self._aprs[idx] / max(1e-6, float(np.abs(self._aprs).max()))) / fs
                ph = self._aprs_ph + np.cumsum(inst)
                self._aprs_ph = float(ph[-1] % (2 * np.pi))
                x += amp * np.exp(1j * ph)
                continue
            if tone == "CW":
                key, dot = _cw_keying()
                x += amp * key[(t / dot).astype(np.int64) % len(key)] * np.exp(2j * np.pi * (df + 600.0) * t)
                continue
            if tone < 0:   # AM al 70%
                x += amp * (1 + 0.7 * np.sin(2 * np.pi * -tone * t)) * np.exp(2j * np.pi * df * t)
                continue
            beta = 2500.0 / tone
            ph = 2 * np.pi * df * t + beta * np.sin(2 * np.pi * tone * t)
            x += amp * np.exp(1j * ph)
        for f, amp in DAB:
            df = f - self.center_freq
            if abs(df) > fs * 0.5 + 768000:
                continue
            X = np.fft.fft(self._rng.standard_normal(n) + 1j * self._rng.standard_normal(n))
            fr = np.fft.fftfreq(n, 1.0 / fs)
            X[np.abs(fr - df) > 768000] = 0
            x += amp * np.sqrt(fs / 1536000.0) * 0.7071 * np.fft.ifft(X)
        self._t += n / fs
        return x.astype(np.complex64)

    def read_bytes(self, nbytes):
        """Come librtlsdr: campioni I/Q interleaved a 8 bit senza segno (cu8)."""
        x = self.read_samples(nbytes // 2) / 3.0
        iq = np.empty(len(x) * 2, dtype=np.float32)
        iq[0::2], iq[1::2] = x.real, x.imag
        return np.clip(iq * 127.5 + 127.5, 0, 255).astype(np.uint8).tobytes()

    def read_bytes_async(self, callback, num_bytes=1024, context=None):
        self._async = True
        self._cancel = False
        self._wall = None
        try:
            while not self._cancel:
                callback(self.read_bytes(num_bytes), context)
        finally:
            self._async = False
            self._wall = None

    def cancel_read_async(self):
        self._cancel = True

    def close(self):
        self._cancel = True
__SPECTRA_FINE_FILE__

cat > rtlrx/store.py <<'__SPECTRA_FINE_FILE__'
"""Registro delle attività (SQLite): ogni segnale rilevato apre o prolunga una sessione."""
import csv
import io
import json
import sqlite3
import threading
import time

SCHEMA = """
CREATE TABLE IF NOT EXISTS sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    freq INTEGER NOT NULL,
    bank TEXT,
    start_ts REAL NOT NULL,
    end_ts REAL NOT NULL,
    max_snr REAL,
    hits INTEGER DEFAULT 1,
    mode TEXT,
    info TEXT,
    listened INTEGER DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_sessions_start ON sessions(start_ts);
CREATE INDEX IF NOT EXISTS idx_sessions_freq ON sessions(freq);
CREATE TABLE IF NOT EXISTS calls (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id INTEGER,
    freq INTEGER NOT NULL,
    start_ts REAL NOT NULL,
    end_ts REAL NOT NULL,
    mode TEXT,
    slot TEXT,
    tg TEXT,
    src TEXT,
    callsign TEXT,
    who TEXT,
    tg_name TEXT,
    enc INTEGER DEFAULT 0,
    audio TEXT
);
CREATE INDEX IF NOT EXISTS idx_calls_start ON calls(start_ts);
CREATE INDEX IF NOT EXISTS idx_calls_session ON calls(session_id);
CREATE TABLE IF NOT EXISTS learned_modes (
    freq INTEGER PRIMARY KEY,
    mode TEXT NOT NULL,
    hits INTEGER DEFAULT 1,
    ts REAL
);
"""
ACARS_SCHEMA = """
CREATE TABLE IF NOT EXISTS acars (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts REAL NOT NULL, freq INTEGER, channel INTEGER, level REAL, error INTEGER,
    mode TEXT, label TEXT, block_id TEXT, ack TEXT, tail TEXT, flight TEXT,
    msgno TEXT, sublabel TEXT, text TEXT, raw TEXT
);
CREATE INDEX IF NOT EXISTS idx_acars_ts ON acars(ts);
CREATE INDEX IF NOT EXISTS idx_acars_tail ON acars(tail);
"""
ACARS_COLS = ("ts", "freq", "channel", "level", "error", "mode", "label", "block_id", "ack",
              "tail", "flight", "msgno", "sublabel", "text", "raw")
CALL_COLS = ("session_id", "freq", "start_ts", "end_ts", "mode", "slot", "tg", "src",
             "callsign", "who", "tg_name", "enc", "audio")


class Store:
    def __init__(self, path):
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.execute("PRAGMA journal_mode=WAL")
        # meno scritture sulla scheda SD: con WAL, synchronous=NORMAL non forza la scrittura fisica a
        # ogni commit (solo ai checkpoint) e resta sicuro contro la corruzione del database; al massimo,
        # se manca la corrente, si perdono gli ultimi secondi di registro.
        self.db.execute("PRAGMA synchronous=NORMAL")
        self.db.execute("PRAGMA temp_store=MEMORY")
        self.db.execute("PRAGMA wal_autocheckpoint=4000")   # checkpoint ogni ~16 MB invece di ~4 MB
        self.db.executescript(SCHEMA)
        self.db.executescript(ACARS_SCHEMA)
        self.db.commit()
        self.lock = threading.Lock()
        self.open = {}          # freq -> dati della sessione aperta
        self._last_commit = time.time()
        self._dirty = False
        # gli aggiornamenti continui (sessione che si allunga, SNR) si raccolgono e si scrivono ogni 20 s
        threading.Thread(target=self._flusher, daemon=True, name="store-flush").start()

    COMMIT_EVERY = 20.0

    def _flusher(self):
        while True:
            time.sleep(5.0)
            with self.lock:
                if self._dirty and time.time() - self._last_commit >= self.COMMIT_EVERY:
                    self._commit()

    def _commit(self):
        try:
            self.db.commit()
        except sqlite3.Error:
            return
        self._last_commit = time.time()
        self._dirty = False

    def drop_learned_digital(self):
        """Toglie i modi "imparati" (funzione eliminata nella v5.0) e le vecchie portanti TETRA
        riconosciute (riconoscimento eliminato nella v5.6)."""
        with self.lock:
            n = self.db.execute("DELETE FROM learned_modes").rowcount
            self._maybe_commit(force=True)
        return n

    def drop_fixed_analog(self):
        """Toglie gli FM/AM fissati a mano (funzione delle v2.9-3.0, eliminata): impedivano
        il riconoscimento dei modi digitali su quelle frequenze."""
        with self.lock:
            n = self.db.execute("DELETE FROM learned_modes WHERE mode IN ('FM', 'AM')").rowcount
            self._maybe_commit(force=True)
        return n

    def _maybe_commit(self, force=False):
        """force: eventi (nuovo segnale, fine chiamata, azioni dalla pagina) scritti subito;
        il resto lo scrive il thread _flusher al massimo ogni 20 secondi."""
        self._dirty = True
        if force:
            self._commit()

    def log_hit(self, freq, bank, snr, now, gap):
        """Restituisce (id_sessione, nuova)."""
        snr = round(float(snr), 1)
        with self.lock:
            o = self.open.get(freq)
            if o and now - o["last"] <= gap:
                o["last"] = now
                o["hits"] += 1
                o["max"] = max(o["max"], snr)
                self.db.execute("UPDATE sessions SET end_ts=?, max_snr=?, hits=? WHERE id=?",
                                (now, o["max"], o["hits"], o["sid"]))
                self._maybe_commit()
                return o["sid"], False
            cur = self.db.execute(
                "INSERT INTO sessions(freq, bank, start_ts, end_ts, max_snr, hits) VALUES (?,?,?,?,?,1)",
                (freq, bank, now, now, snr))
            sid = cur.lastrowid
            self.open[freq] = {"sid": sid, "last": now, "hits": 1, "max": snr}
            self._maybe_commit(force=True)
            return sid, True

    def touch(self, freq, snr, now):
        """Prolunga la sessione aperta durante l'ascolto."""
        with self.lock:
            o = self.open.get(freq)
            if not o:
                return
            o["last"] = now
            o["max"] = max(o["max"], round(float(snr), 1))
            self.db.execute("UPDATE sessions SET end_ts=?, max_snr=? WHERE id=?",
                            (now, o["max"], o["sid"]))
            self._maybe_commit()

    def tag_recent(self, freq, mode, since):
        """Assegna il modo alle sessioni recenti di una frequenza ancora senza modo."""
        with self.lock:
            self.db.execute("UPDATE sessions SET mode=? WHERE freq=? AND mode IS NULL AND start_ts>=?",
                            (mode, int(freq), float(since)))
            self._maybe_commit(force=True)

    def set_info(self, sid, mode=None, info=None, listened=None):
        with self.lock:
            if mode is not None:
                self.db.execute("UPDATE sessions SET mode=? WHERE id=?", (mode, sid))
            if info is not None:
                self.db.execute("UPDATE sessions SET info=? WHERE id=?",
                                (json.dumps(info, ensure_ascii=False), sid))
            if listened is not None:
                self.db.execute("UPDATE sessions SET listened=? WHERE id=?", (int(listened), sid))
            self._maybe_commit(force=True)

    def _where(self, bank=None, freq=None, since=None, min_snr=None, q=None):
        w, a = [], []
        if q:
            # ricerca libera: frequenza, talkgroup, ID, nominativo o nome (anche nelle chiamate della sessione)
            like = f"%{q}%"
            w.append("(printf('%.5f', freq / 1e6) LIKE ? OR info LIKE ? OR mode LIKE ? OR id IN ("
                     "SELECT session_id FROM calls WHERE tg LIKE ? OR src LIKE ? OR callsign LIKE ?"
                     " OR who LIKE ? OR tg_name LIKE ?))")
            a += [like] * 8
        if bank:
            w.append("bank=?"); a.append(bank)
        if freq:
            w.append("freq=?"); a.append(int(freq))
        if since:
            w.append("start_ts>=?"); a.append(float(since))
        if min_snr is not None:
            w.append("max_snr>=?"); a.append(float(min_snr))
        return (" WHERE " + " AND ".join(w)) if w else "", a

    @staticmethod
    def _row(r):
        d = dict(r)
        d["info"] = json.loads(d["info"]) if d.get("info") else {}
        d["duration"] = round(d["end_ts"] - d["start_ts"], 1)
        return d

    def sessions(self, limit=200, offset=0, **flt):
        where, args = self._where(**flt)
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(
                f"SELECT * FROM sessions{where} ORDER BY start_ts DESC LIMIT ? OFFSET ?",
                args + [int(limit), int(offset)]).fetchall()
            total = self.db.execute(f"SELECT COUNT(*) FROM sessions{where}", args).fetchone()[0]
            items = [self._row(r) for r in rows]
            # riassunto delle chiamate digitali di ogni sessione (talkgroup, chi), per l'elenco unico
            ids = [d["id"] for d in items]
            calls = {}
            if ids:
                for c in self.db.execute(
                        f"SELECT session_id, tg, tg_name, src, callsign, who, slot, enc FROM calls"
                        f" WHERE session_id IN ({','.join('?' * len(ids))}) ORDER BY start_ts", ids):
                    calls.setdefault(c["session_id"], []).append(dict(c))
            for d in items:
                seen, out = set(), []
                for c in calls.get(d["id"], []):
                    if not (c["tg"] or c["src"] or c["callsign"] or c["who"]):
                        continue            # chiamate FM/AM: niente da mostrare
                    key = (c["tg"], c["src"], c["callsign"])
                    if key not in seen:
                        seen.add(key)
                        out.append({k: v for k, v in c.items() if k != "session_id" and v not in (None, "", 0)})
                d["calls"] = out[:6]
        return {"total": total, "items": items}

    def grouped(self, limit=300, **flt):
        """Registro raggruppato per frequenza: una riga per frequenza con il numero di passaggi, il primo
        e l'ultimo, la durata totale, l'SNR massimo e chi/talkgroup sentiti, più i dati dell'ultimo passaggio."""
        where, args = self._where(**flt)
        with self.lock:
            self._maybe_commit(force=True)
            agg = self.db.execute(
                f"""SELECT freq, COUNT(*) AS n, MIN(start_ts) AS first_ts, MAX(start_ts) AS last_ts,
                           MAX(end_ts) AS last_end, ROUND(SUM(end_ts-start_ts),1) AS total_s,
                           MAX(max_snr) AS max_snr, MAX(listened) AS listened, MAX(id) AS last_id
                    FROM sessions{where} GROUP BY freq ORDER BY last_ts DESC LIMIT ?""",
                args + [int(limit)]).fetchall()
            total = self.db.execute(f"SELECT COUNT(DISTINCT freq), COUNT(*) FROM sessions{where}", args).fetchone()
            items = [dict(r) for r in agg]
            if items:
                ids = [d["last_id"] for d in items]
                last = {r["id"]: self._row(r) for r in self.db.execute(
                    f"SELECT * FROM sessions WHERE id IN ({','.join('?' * len(ids))})", ids)}
                freqs = [d["freq"] for d in items]
                calls = {}
                for c in self.db.execute(
                        f"""SELECT s.freq AS freq, c.tg, c.tg_name, c.src, c.callsign, c.who, c.slot, c.enc
                            FROM calls c JOIN sessions s ON s.id = c.session_id
                            WHERE c.session_id IN (SELECT id FROM sessions{where})
                              AND s.freq IN ({','.join('?' * len(freqs))})
                            ORDER BY c.start_ts DESC""", args + freqs):
                    if not (c["tg"] or c["src"] or c["callsign"] or c["who"]):
                        continue
                    lst = calls.setdefault(c["freq"], [])
                    key = (c["tg"], c["src"], c["callsign"])
                    if len(lst) < 6 and key not in [(x.get("tg"), x.get("src"), x.get("callsign")) for x in lst]:
                        lst.append({k: v for k, v in dict(c).items() if k != "freq" and v not in (None, "", 0)})
                for d in items:
                    ls = last.get(d["last_id"], {})
                    d.update(bank=ls.get("bank", ""), mode=ls.get("mode", ""), info=ls.get("info", {}),
                             last_duration=ls.get("duration", 0), last_snr=ls.get("max_snr"),
                             calls=calls.get(d["freq"], []))
        return {"freqs": total[0], "total": total[1], "items": items}

    def activity(self, since=None):
        where, args = self._where(since=since)
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(
                f"""SELECT freq, MAX(bank) AS bank, COUNT(*) AS sessions,
                           ROUND(SUM(end_ts-start_ts),1) AS total_s, MAX(max_snr) AS max_snr,
                           MAX(end_ts) AS last_ts, GROUP_CONCAT(DISTINCT mode) AS modes
                    FROM sessions{where} GROUP BY freq ORDER BY sessions DESC LIMIT 100""",
                args).fetchall()
        return [dict(r) for r in rows]

    def csv(self, **flt):
        data = self.sessions(limit=100000, **flt)["items"]
        buf = io.StringIO()
        w = csv.writer(buf, delimiter=";")
        w.writerow(["inizio", "fine", "durata_s", "freq_mhz", "banco", "snr_max_db",
                    "rilevazioni", "modo", "info", "ascoltato"])
        for d in data:
            w.writerow([
                time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(d["start_ts"])),
                time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(d["end_ts"])),
                d["duration"], f"{d['freq'] / 1e6:.5f}", d["bank"] or "", d["max_snr"],
                d["hits"], d["mode"] or "",
                " ".join(f"{k}={v}" for k, v in d["info"].items() if k != "line"),
                "sì" if d["listened"] else "",
            ])
        return buf.getvalue()

    # --- chiamate (registro eventi) --------------------------------------
    def add_call(self, row):
        vals = tuple(row.get(k) for k in CALL_COLS)
        with self.lock:
            cur = self.db.execute(
                f"INSERT INTO calls({', '.join(CALL_COLS)}) VALUES ({', '.join('?' * len(CALL_COLS))})", vals)
            self._maybe_commit(force=True)
            return cur.lastrowid

    def calls(self, limit=300, offset=0, bank=None, freq=None, since=None, min_snr=None, q=None):
        w, a = [], []
        if freq:
            w.append("c.freq=?"); a.append(int(freq))
        if since:
            w.append("c.start_ts>=?"); a.append(float(since))
        if bank:
            w.append("s.bank=?"); a.append(bank)
        if q:
            w.append("(c.tg=? OR c.src=? OR c.callsign LIKE ? OR c.who LIKE ? OR c.tg_name LIKE ?)")
            a += [q, q, f"%{q}%", f"%{q}%", f"%{q}%"]
        where = (" WHERE " + " AND ".join(w)) if w else ""
        sql = f"FROM calls c LEFT JOIN sessions s ON s.id=c.session_id{where}"
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(f"SELECT c.*, s.bank AS bank {sql} ORDER BY c.start_ts DESC LIMIT ? OFFSET ?",
                                   a + [int(limit), int(offset)]).fetchall()
            total = self.db.execute(f"SELECT COUNT(*) {sql}", a).fetchone()[0]
        items = []
        for r in rows:
            d = dict(r)
            d["duration"] = round(d["end_ts"] - d["start_ts"], 1)
            items.append(d)
        return {"total": total, "items": items}

    def calls_csv(self, **flt):
        data = self.calls(limit=200000, **flt)["items"]
        buf = io.StringIO()
        w = csv.writer(buf, delimiter=";")
        w.writerow(["inizio", "durata_s", "freq_mhz", "modo", "slot", "talkgroup", "nome_tg",
                    "id", "nominativo", "chi", "cifrata", "audio"])
        for d in data:
            w.writerow([time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(d["start_ts"])), d["duration"],
                        f"{d['freq'] / 1e6:.5f}", d["mode"] or "", d["slot"] or "", d["tg"] or "",
                        d["tg_name"] or "", d["src"] or "", d["callsign"] or "", d["who"] or "",
                        "sì" if d["enc"] else "", d["audio"] or ""])
        return buf.getvalue()

    # --- ACARS ------------------------------------------------------------------
    def add_acars(self, m):
        with self.lock:
            cur = self.db.execute(
                f"INSERT INTO acars({', '.join(ACARS_COLS)}) VALUES ({', '.join('?' * len(ACARS_COLS))})",
                tuple(m.get(k) for k in ACARS_COLS))
            self._maybe_commit()
            return cur.lastrowid

    def _acars_where(self, since=None, q=None, label=None, freq=None, tail=None):
        w, a = [], []
        if since:
            w.append("ts>=?"); a.append(float(since))
        if label:
            w.append("label=?"); a.append(label)
        if freq:
            w.append("freq=?"); a.append(int(freq))
        if tail:
            w.append("tail=?"); a.append(tail)
        if q:
            w.append("(tail LIKE ? OR flight LIKE ? OR text LIKE ?)"); a += [f"%{q}%"] * 3
        return (" WHERE " + " AND ".join(w)) if w else "", a

    def acars(self, limit=300, offset=0, **flt):
        where, a = self._acars_where(**flt)
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(
                f"SELECT {', '.join(('id',) + ACARS_COLS[:-1])} FROM acars{where} ORDER BY ts DESC LIMIT ? OFFSET ?",
                a + [int(limit), int(offset)]).fetchall()
            total = self.db.execute(f"SELECT COUNT(*) FROM acars{where}", a).fetchone()[0]
        return {"total": total, "items": [dict(r) for r in rows]}

    def acars_aircraft(self, since=None):
        where, a = self._acars_where(since=since)
        cond = (where + " AND " if where else " WHERE ") + "tail IS NOT NULL AND tail<>''"
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute(
                f"""SELECT tail, COUNT(*) AS msgs, MIN(ts) AS first_ts, MAX(ts) AS last_ts,
                           GROUP_CONCAT(DISTINCT flight) AS flights, MAX(level) AS max_level
                    FROM acars{cond} GROUP BY tail ORDER BY last_ts DESC LIMIT 200""", a).fetchall()
        return [dict(r) for r in rows]

    def acars_csv(self, **flt):
        data = self.acars(limit=500000, **flt)["items"]
        buf = io.StringIO()
        w = csv.writer(buf, delimiter=";")
        w.writerow(["data_ora", "freq_mhz", "livello_db", "modo", "label", "blocco", "ack",
                    "marche", "volo", "msg_n", "testo"])
        for d in data:
            w.writerow([time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(d["ts"])),
                        f"{d['freq'] / 1e6:.3f}" if d["freq"] else "", d["level"] if d["level"] is not None else "",
                        d["mode"] or "", d["label"] or "", d["block_id"] or "", d["ack"] or "",
                        d["tail"] or "", d["flight"] or "", d["msgno"] or "",
                        (d["text"] or "").replace("\r", " ").replace("\n", " | ")])
        return buf.getvalue()

    def clear_acars(self):
        with self.lock:
            self.db.execute("DELETE FROM acars")
            self._maybe_commit(force=True)

    # --- memoria del modo per frequenza (come DSDPlus impara le frequenze) --
    def learn_mode(self, freq, mode, now):
        with self.lock:
            row = self.db.execute("SELECT mode, hits FROM learned_modes WHERE freq=?", (freq,)).fetchone()
            if row and row[0] == mode:
                self.db.execute("UPDATE learned_modes SET hits=hits+1, ts=? WHERE freq=?", (now, freq))
            else:
                self.db.execute("INSERT OR REPLACE INTO learned_modes(freq, mode, hits, ts) VALUES (?,?,1,?)",
                                (freq, mode, now))
            self._maybe_commit()

    def learned_mode(self, freq):
        with self.lock:
            row = self.db.execute("SELECT mode FROM learned_modes WHERE freq=?", (freq,)).fetchone()
        return row[0] if row else None

    def forget_mode(self, freq):
        with self.lock:
            self.db.execute("DELETE FROM learned_modes WHERE freq=?", (freq,))
            self._maybe_commit(force=True)

    def learned_list(self):
        with self.lock:
            return [dict(r) for r in self.db.execute(
                "SELECT freq, mode, hits, ts FROM learned_modes ORDER BY freq").fetchall()]

    COLS = ("freq", "bank", "start_ts", "end_ts", "max_snr", "hits", "mode", "info", "listened")

    def export_rows(self):
        with self.lock:
            self._maybe_commit(force=True)
            rows = self.db.execute("SELECT * FROM sessions ORDER BY start_ts").fetchall()
        out = []
        for r in rows:
            d = {k: r[k] for k in self.COLS}
            d["id"] = r["id"]
            d["info"] = json.loads(d["info"]) if d["info"] else {}
            out.append(d)
        return out

    def export_extra(self):
        with self.lock:
            calls = [dict(r) for r in self.db.execute("SELECT * FROM calls ORDER BY start_ts").fetchall()]
            acars = [dict(r) for r in self.db.execute(
                f"SELECT {', '.join(ACARS_COLS)} FROM acars ORDER BY ts").fetchall()]
        return {"calls": calls, "learned_modes": self.learned_list(), "acars": acars}

    def import_rows(self, rows):
        """Sostituisce il registro con le sessioni del backup."""
        data = []
        for d in rows:
            freq = int(d["freq"]); st = float(d["start_ts"]); en = float(d.get("end_ts", st))
            info = d.get("info") or {}
            data.append((freq, str(d.get("bank") or "")[:40], st, en,
                         float(d["max_snr"]) if d.get("max_snr") is not None else None,
                         int(d.get("hits") or 1), (str(d["mode"])[:12] if d.get("mode") else None),
                         json.dumps(info, ensure_ascii=False) if info else None,
                         int(bool(d.get("listened")))))
        old_ids = [d.get("id") for d in rows]
        idmap = {}
        with self.lock:
            self.db.execute("DELETE FROM sessions")
            self.db.execute("DELETE FROM calls")
            for oid, row in zip(old_ids, data):
                cur = self.db.execute(
                    "INSERT INTO sessions(freq, bank, start_ts, end_ts, max_snr, hits, mode, info, listened)"
                    " VALUES (?,?,?,?,?,?,?,?,?)", row)
                if oid is not None:
                    idmap[oid] = cur.lastrowid
            self.open.clear()
            self._maybe_commit(force=True)
        return len(data), idmap

    def import_extra(self, extra, idmap):
        n = 0
        with self.lock:
            for c in extra.get("calls") or []:
                c = dict(c)
                c["session_id"] = idmap.get(c.get("session_id"))
                c["freq"] = int(c["freq"]); c["start_ts"] = float(c["start_ts"])
                c["end_ts"] = float(c.get("end_ts", c["start_ts"]))
                self.db.execute(
                    f"INSERT INTO calls({', '.join(CALL_COLS)}) VALUES ({', '.join('?' * len(CALL_COLS))})",
                    tuple(c.get(k) for k in CALL_COLS))
                n += 1
            if extra.get("acars") is not None:
                self.db.execute("DELETE FROM acars")
                for m in extra["acars"]:
                    self.db.execute(
                        f"INSERT INTO acars({', '.join(ACARS_COLS)}) VALUES ({', '.join('?' * len(ACARS_COLS))})",
                        tuple(m.get(k) for k in ACARS_COLS))
            for m in extra.get("learned_modes") or []:
                self.db.execute("INSERT OR REPLACE INTO learned_modes(freq, mode, hits, ts) VALUES (?,?,?,?)",
                                (int(m["freq"]), str(m["mode"])[:12], int(m.get("hits", 1)), m.get("ts")))
            self._maybe_commit(force=True)
        return n

    def prune(self, keep_days):
        """Cancella sessioni, chiamate e messaggi ACARS più vecchi di keep_days giorni
        (le sessioni ancora aperte restano). Restituisce quante righe ha tolto per tabella."""
        cutoff = time.time() - float(keep_days) * 86400
        with self.lock:
            open_ids = [o["sid"] for o in self.open.values()]
            q = "DELETE FROM sessions WHERE end_ts < ?"
            if open_ids:
                q += f" AND id NOT IN ({','.join('?' * len(open_ids))})"
            n_s = self.db.execute(q, (cutoff, *open_ids)).rowcount
            n_c = self.db.execute("DELETE FROM calls WHERE end_ts < ?", (cutoff,)).rowcount
            n_a = self.db.execute("DELETE FROM acars WHERE ts < ?", (cutoff,)).rowcount
            self._maybe_commit(force=True)
            if n_s + n_c + n_a:
                self.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        return {"sessions": n_s, "calls": n_c, "acars": n_a}

    def clear(self):
        with self.lock:
            self.db.execute("DELETE FROM sessions")
            self.db.execute("DELETE FROM calls")
            self.open.clear()
            self._maybe_commit(force=True)
__SPECTRA_FINE_FILE__

cat > rtlrx/radioid.py <<'__SPECTRA_FINE_FILE__'
"""Database degli ID radioamatoriali DMR (RadioID.net), come i pannelli metadati di
OpenWebRX o i dashboard Pi-Star: dall'ID numerico ricava nominativo, nome e località."""
import csv
import functools
import io
import logging
import os
import sqlite3
import threading
import time
import urllib.request

log = logging.getLogger("rtlrx.radioid")
URL = "https://radioid.net/static/user.csv"


class RadioID:
    def __init__(self, path, events):
        self.path = path
        self.ev = events
        self.lock = threading.Lock()
        self.busy = False
        self.db = None
        self._open()

    def _open(self):
        with self.lock:
            if self.db:
                self.db.close()
                self.db = None
            if os.path.exists(self.path):
                self.db = sqlite3.connect(self.path, check_same_thread=False)
        self.lookup.cache_clear()

    def status(self):
        st = {"busy": self.busy, "count": 0, "updated": None}
        with self.lock:
            if self.db:
                try:
                    st["count"] = self.db.execute("SELECT COUNT(*) FROM users").fetchone()[0]
                    row = self.db.execute("SELECT value FROM meta WHERE key='updated'").fetchone()
                    st["updated"] = float(row[0]) if row else None
                except sqlite3.Error:
                    pass
        return st

    @functools.lru_cache(maxsize=4096)
    def lookup(self, rid):
        try:
            rid = int(rid)
        except (TypeError, ValueError):
            return None
        with self.lock:
            if not self.db:
                return None
            try:
                r = self.db.execute("SELECT callsign, name, city, state, country FROM users WHERE id=?",
                                    (rid,)).fetchone()
            except sqlite3.Error:
                return None
        if not r:
            return None
        loc = ", ".join(x for x in (r[2], r[4]) if x)
        return {"callsign": r[0], "name": r[1], "loc": loc}

    def update_async(self, url=URL):
        if self.busy:
            return False
        self.busy = True
        threading.Thread(target=self._update, args=(url,), daemon=True).start()
        return True

    def _update(self, url):
        tmp = self.path + ".tmp"
        try:
            self.ev.emit({"t": "radioid", "state": "download", "msg": "Scaricamento del database RadioID…"})
            req = urllib.request.Request(url, headers={"User-Agent": "Spectra-SDR/1.0"})
            with urllib.request.urlopen(req, timeout=60) as resp:
                text = io.TextIOWrapper(resp, encoding="utf-8", errors="replace", newline="")
                rd = csv.reader(text)
                header = [h.strip().lower() for h in next(rd)]

                def col(*names, default=None):
                    for n in names:
                        if n in header:
                            return header.index(n)
                    return default
                ci = col("radio_id", "id", "dmrid", default=0)
                cc = col("callsign", default=1)
                cf, cl = col("first_name"), col("last_name")
                cn = col("name")
                cy, cs, co = col("city"), col("state"), col("country")
                if os.path.exists(tmp):
                    os.remove(tmp)
                db = sqlite3.connect(tmp)
                db.execute("CREATE TABLE users (id INTEGER PRIMARY KEY, callsign TEXT, name TEXT, "
                           "city TEXT, state TEXT, country TEXT)")
                db.execute("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)")
                batch, n = [], 0
                g = lambda row, i: row[i].strip() if i is not None and i < len(row) else ""  # noqa: E731
                for row in rd:
                    try:
                        rid = int(g(row, ci))
                    except ValueError:
                        continue
                    name = g(row, cn) if cn is not None else " ".join(
                        x for x in (g(row, cf), g(row, cl)) if x)
                    batch.append((rid, g(row, cc), name, g(row, cy), g(row, cs), g(row, co)))
                    if len(batch) >= 5000:
                        db.executemany("INSERT OR REPLACE INTO users VALUES (?,?,?,?,?,?)", batch)
                        n += len(batch)
                        batch = []
                if batch:
                    db.executemany("INSERT OR REPLACE INTO users VALUES (?,?,?,?,?,?)", batch)
                    n += len(batch)
                db.execute("INSERT INTO meta VALUES ('updated', ?)", (str(time.time()),))
                db.commit()
                db.close()
            if n < 1000:
                raise ValueError(f"solo {n} righe valide: file inatteso")
            with self.lock:
                if self.db:
                    self.db.close()
                    self.db = None
                os.replace(tmp, self.path)
            self._open()
            self.ev.emit({"t": "radioid", "state": "done", "count": n,
                          "msg": f"Database RadioID aggiornato: {n:,} ID".replace(",", ".")})
        except Exception as e:  # noqa: BLE001
            log.warning("aggiornamento RadioID fallito: %s", e)
            self.ev.emit({"t": "radioid", "state": "error",
                          "msg": f"Aggiornamento RadioID non riuscito: {e}"})
            if os.path.exists(tmp):
                try:
                    os.remove(tmp)
                except OSError:
                    pass
        finally:
            self.busy = False

    def maybe_auto_update(self, days, url=URL):
        if not days:
            return
        st = self.status()
        if not st["updated"] or time.time() - st["updated"] > float(days) * 86400:
            self.update_async(url or URL)
__SPECTRA_FINE_FILE__

cat > rtlrx/recorder.py <<'__SPECTRA_FINE_FILE__'
"""Registrazione audio di ogni chiamata in un file WAV, come SDRTrunk e DSDPlus:
il nome del file riporta data, ora, frequenza, modo, slot, talkgroup e ID."""
import logging
import os
import re
import threading
import time
import wave

log = logging.getLogger("rtlrx.recorder")


def _safe(s):
    return re.sub(r"[^A-Za-z0-9.\-]", "", str(s))[:16]


class Recorder:
    def __init__(self, base_dir, config, free_mb=None):
        self.base = base_dir
        self.cfg = config
        self.free_mb = free_mb      # funzione: spazio libero in MB sul supporto
        self.lock = threading.Lock()
        self.open = {}   # uid -> dict(path, wav, rate, frames, start)
        os.makedirs(base_dir, exist_ok=True)
        self.total = self._scan_total()

    def _scan_total(self):
        t = 0
        for root, _, files in os.walk(self.base):
            for f in files:
                try:
                    t += os.path.getsize(os.path.join(root, f))
                except OSError:
                    pass
        return t

    def enabled(self, fm=False):
        r = self.cfg.section("recording")
        return bool(r.get("enabled")) and (not fm or bool(r.get("fm", True)))

    def start(self, uid, start_ts):
        if self.free_mb is not None and self.free_mb() < 300:
            return              # supporto quasi pieno: niente registrazione
        day = time.strftime("%Y%m%d", time.localtime(start_ts))
        d = os.path.join(self.base, day)
        os.makedirs(d, exist_ok=True)
        with self.lock:
            self.open[uid] = {"dir": d, "tmp": os.path.join(d, f".rec_{_safe(uid)}.wav"),
                              "wav": None, "rate": None, "frames": 0, "start": start_ts}

    def write(self, uid, rate, pcm):
        with self.lock:
            r = self.open.get(uid)
            if r is None:
                return
            if r["wav"] is None:
                w = wave.open(r["tmp"], "wb")
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(int(rate))
                r["wav"], r["rate"] = w, int(rate)
            elif int(rate) != r["rate"]:
                return
            r["wav"].writeframes(pcm)
            r["frames"] += len(pcm) // 2

    def end(self, uid, meta, keep=True):
        """Chiude il file; restituisce il percorso relativo o None se scartato."""
        with self.lock:
            r = self.open.pop(uid, None)
        if r is None:
            return None
        if r["wav"] is not None:
            r["wav"].close()
        dur = r["frames"] / r["rate"] if r["rate"] else 0
        min_s = float(self.cfg.section("recording").get("min_s", 1.0))
        if not keep or dur < min_s:
            if os.path.exists(r["tmp"]):
                os.remove(r["tmp"])
            return None
        parts = [time.strftime("%H%M%S", time.localtime(r["start"])),
                 f"{meta['freq'] / 1e6:.5f}", _safe(meta.get("mode") or "FM")]
        if meta.get("slot") in ("1", "2") and meta.get("mode") not in ("FM", "AM"):
            parts.append(("D" if meta.get("mode") == "DMRDM" else "TS") + meta["slot"])
        if meta.get("tg"):
            parts.append("TG" + _safe(meta["tg"]))
        if meta.get("src"):
            parts.append("ID" + _safe(meta["src"]))
        if meta.get("callsign"):
            parts.append(_safe(meta["callsign"]))
        if meta.get("enc"):
            parts.append("ENC")
        name = "_".join(parts) + ".wav"
        final = os.path.join(r["dir"], name)
        n = 1
        while os.path.exists(final):
            final = os.path.join(r["dir"], name[:-4] + f"_{n}.wav")
            n += 1
        os.replace(r["tmp"], final)
        try:
            self.total += os.path.getsize(final)
        except OSError:
            pass
        self._enforce_quota()
        return os.path.relpath(final, self.base).replace(os.sep, "/")

    def _enforce_quota(self):
        max_b = float(self.cfg.section("recording").get("max_mb", 2000)) * 1024 * 1024
        if self.total <= max_b:
            return
        files = []
        for root, _, fs in os.walk(self.base):
            for f in fs:
                if f.endswith(".wav") and not f.startswith(".rec_"):
                    p = os.path.join(root, f)
                    try:
                        files.append((os.path.getmtime(p), os.path.getsize(p), p))
                    except OSError:
                        pass
        files.sort()
        for _, size, p in files:
            if self.total <= max_b * 0.9:
                break
            try:
                os.remove(p)
                self.total -= size
            except OSError:
                pass
        for root, dirs, fs in os.walk(self.base, topdown=False):
            if root != self.base and not os.listdir(root):
                os.rmdir(root)

    def clear_all(self):
        with self.lock:
            busy = {r["tmp"] for r in self.open.values()}
        for root, _, fs in os.walk(self.base, topdown=False):
            for f in fs:
                p = os.path.join(root, f)
                if p not in busy:
                    try:
                        os.remove(p)
                    except OSError:
                        pass
            if root != self.base and not os.listdir(root):
                os.rmdir(root)
        self.total = self._scan_total()

    def usage(self):
        return {"bytes": self.total, "max_mb": self.cfg.section("recording").get("max_mb", 2000)}
__SPECTRA_FINE_FILE__

cat > rtlrx/acars.py <<'__SPECTRA_FINE_FILE__'
"""Decodifica ACARS con acarsdec (github.com/f00b4r0/acarsdec): Spectra libera la chiavetta,
avvia acarsdec sulle frequenze scelte e raccoglie i messaggi JSON nel proprio registro."""
import json
import logging
import shutil
import subprocess
import threading
import time

log = logging.getLogger("rtlrx.acars")


def normalize(d):
    """Riduce un messaggio JSON di acarsdec ai campi registrati da Spectra."""
    def s(k, n=40):
        v = d.get(k)
        return str(v).strip()[:n] if v not in (None, "") else None
    freq = d.get("freq")
    try:
        freq_hz = int(round(float(freq) * 1e6)) if freq is not None else None
    except (TypeError, ValueError):
        freq_hz = None
    ts = d.get("timestamp")
    try:
        ts = float(ts)
    except (TypeError, ValueError):
        ts = time.time()
    tail = s("tail", 12)
    if tail:
        tail = tail.lstrip(".")
    return {
        "ts": ts, "freq": freq_hz, "channel": d.get("channel"),
        "level": round(float(d["level"]), 1) if isinstance(d.get("level"), (int, float)) else None,
        "error": d.get("error"), "mode": s("mode", 4), "label": s("label", 4),
        "block_id": s("block_id", 4), "ack": s("ack", 4), "tail": tail, "flight": s("flight", 12),
        "msgno": s("msgno", 8), "sublabel": s("sublabel", 8),
        "text": (str(d.get("text")) if d.get("text") else None),
        "raw": json.dumps(d, ensure_ascii=False)[:8000],
    }


class AcarsRunner:
    def __init__(self, config, store, events):
        self.cfg = config
        self.store = store
        self.ev = events
        self.proc = None
        self.active = False
        self.started_at = 0.0
        self.count = 0
        self.per_freq = {}
        self.last_msg = None
        self._restart_at = 0.0

    def available(self):
        return bool(shutil.which(self.cfg.section("acars")["binary"]))

    def command(self):
        a = self.cfg.section("acars")
        d = self.cfg.section("device")
        args = [shutil.which(a["binary"]) or a["binary"], "--output", "json:file"]
        if a.get("downlink_only"):
            args.append("-A")
        g = d.get("gain", "auto")
        if str(g).lower() != "auto":
            args += ["-g", str(g)]
        if int(d.get("ppm", 0) or 0):
            args += ["-p", str(int(d["ppm"]))]
        args += list(a.get("extra_args", []))
        args += ["--rtlsdr", str(int(d.get("index", 0)))]
        args += [f"{float(f):.3f}" for f in a["freqs"]]
        return args

    def start(self):
        if self.proc and self.proc.poll() is None:
            return True
        if not self.available():
            self.ev.emit({"t": "error", "msg": "acarsdec non è installato: esegui di nuovo install.sh "
                          "oppure installalo a mano (github.com/f00b4r0/acarsdec)."})
            return False
        args = self.command()
        try:
            self.proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                         stderr=subprocess.PIPE, bufsize=1, text=True)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Avvio di acarsdec fallito: {e}"})
            return False
        self.active = True
        self.started_at = time.time()
        self.ev.emit({"t": "acars_log", "line": "$ " + " ".join(args)})
        threading.Thread(target=self._read, args=(self.proc,), daemon=True).start()
        threading.Thread(target=self._read_err, args=(self.proc,), daemon=True).start()
        return True

    def stop(self):
        self.active = False
        p, self.proc = self.proc, None
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(timeout=2)

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def watchdog(self):
        """Riavvia acarsdec se si è chiuso da solo (funzionamento senza sorveglianza)."""
        if self.active and not self.running():
            now = time.time()
            if self._restart_at == 0.0:
                self._restart_at = now + 10.0
                self.ev.emit({"t": "error", "msg": "acarsdec si è chiuso: nuovo tentativo tra 10 secondi."})
            elif now >= self._restart_at:
                self._restart_at = 0.0
                self.proc = None
                self.start()

    def _read(self, proc):
        for line in proc.stdout:
            line = line.strip()
            if not line.startswith("{"):
                if line:
                    self.ev.emit({"t": "acars_log", "line": line[:200]})
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            m = normalize(d)
            m["id"] = self.store.add_acars(m)
            self.count += 1
            if m["freq"]:
                self.per_freq[m["freq"]] = self.per_freq.get(m["freq"], 0) + 1
            self.last_msg = m["ts"]
            ev = dict(m, t="acars")
            ev.pop("raw", None)
            self.ev.emit(ev)

    def _read_err(self, proc):
        for line in proc.stderr:
            line = line.strip()
            if line:
                self.ev.emit({"t": "acars_log", "line": line[:200]})

    def snapshot(self):
        return {"running": self.running(), "count": self.count,
                "per_freq": {str(k): v for k, v in self.per_freq.items()},
                "last": self.last_msg, "since": self.started_at if self.active else None,
                "freqs": self.cfg.section("acars")["freqs"]}
__SPECTRA_FINE_FILE__

cat > rtlrx/dab.py <<'__SPECTRA_FINE_FILE__'
"""Ricezione DAB/DAB+ con welle-cli (github.com/AlbrechtL/welle.io): Spectra libera la chiavetta,
avvia welle-cli sul canale scelto in modalità server web e ne inoltra al browser elenco dei
servizi, testi (DLS), immagini (slideshow) e audio."""
import json
import logging
import shutil
import subprocess
import threading
import time
import urllib.request

log = logging.getLogger("rtlrx.dab")

# canali della Banda III (MHz)
CHANNELS = {
    "5A": 174.928, "5B": 176.640, "5C": 178.352, "5D": 180.064,
    "6A": 181.936, "6B": 183.648, "6C": 185.360, "6D": 187.072,
    "7A": 188.928, "7B": 190.640, "7C": 192.352, "7D": 194.064,
    "8A": 195.936, "8B": 197.648, "8C": 199.360, "8D": 201.072,
    "9A": 202.928, "9B": 204.640, "9C": 206.352, "9D": 208.064,
    "10A": 209.936, "10N": 210.096, "10B": 211.648, "10C": 213.360, "10D": 215.072,
    "11A": 216.928, "11N": 217.088, "11B": 218.640, "11C": 220.352, "11D": 222.064,
    "12A": 223.936, "12N": 224.096, "12B": 225.648, "12C": 227.360, "12D": 229.072,
    "13A": 230.784, "13B": 232.496, "13C": 234.208, "13D": 235.776, "13E": 237.488, "13F": 239.200,
}


def _text(v):
    """Le etichette di welle-cli possono essere stringhe o oggetti {"label": ...}."""
    if isinstance(v, dict):
        v = v.get("label") or v.get("text") or ""
    return str(v or "").strip()


def _sub(s, group, key):
    """Campo annidato (s["dls"]["label"]) o appiattito (s["dls_label"])."""
    g = s.get(group)
    if isinstance(g, dict) and key in g:
        return g.get(key)
    return s.get(f"{group}_{key}")


def summarize(mux):
    """Riduce il mux.json di welle-cli ai campi mostrati da Spectra."""
    ens = mux.get("ensemble") or {}
    services = []
    for s in mux.get("services") or []:
        comps = s.get("components") or []
        c0 = comps[0] if comps else {}
        tm = c0.get("transportmode")
        services.append({
            "sid": str(s.get("sid", "")),
            "label": _text(s.get("label")),
            "type": c0.get("ascty") or ("dati" if tm not in (None, "audio") else ""),
            "pty": s.get("ptystring") or "",
            "dls": _text(_sub(s, "dls", "label")),
            "has_slide": bool(_sub(s, "mot", "time")),
            "samplerate": s.get("samplerate"), "mode": s.get("mode"),
            "audio": bool(s.get("url_mp3")) or tm in (None, "audio"),
        })
    services.sort(key=lambda x: x["label"].lower())
    return {
        "ensemble": _text(ens.get("label")),
        "ensemble_id": ens.get("id"),
        "snr": mux.get("demodulator_snr"),
        "services": services,
    }


class DabRunner:
    def __init__(self, config, events):
        self.cfg = config
        self.ev = events
        self.proc = None
        self.channel = None
        self.started_at = 0.0

    @property
    def port(self):
        return int(self.cfg.section("dab").get("port", 7979))

    def available(self):
        return bool(shutil.which(self.cfg.section("dab")["binary"]))

    def start(self, channel):
        self.stop()
        if channel not in CHANNELS:
            self.ev.emit({"t": "error", "msg": f"Canale DAB sconosciuto: {channel}"})
            return False
        if not self.available():
            self.ev.emit({"t": "error", "msg": "welle-cli non è installato: esegui di nuovo install.sh "
                          "(compila welle.io senza interfaccia grafica)."})
            return False
        d = self.cfg.section("dab")
        args = [shutil.which(d["binary"]), "-c", channel, "-w", str(self.port)] + list(d.get("extra_args", []))
        try:
            self.proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                         stderr=subprocess.PIPE, text=True, bufsize=1)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Avvio di welle-cli fallito: {e}"})
            return False
        self.channel = channel
        self.started_at = time.time()
        self.ev.emit({"t": "dab_log", "line": "$ " + " ".join(args)})
        threading.Thread(target=self._read_err, args=(self.proc,), daemon=True).start()
        return True

    def _read_err(self, proc):
        for line in proc.stderr:
            line = line.strip()
            if line:
                self.ev.emit({"t": "dab_log", "line": line[:200]})

    def stop(self):
        p, self.proc = self.proc, None
        self.channel = None
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(timeout=2)

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def mux(self, timeout=2.0):
        """mux.json di welle-cli, o None se non ancora disponibile."""
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/mux.json", timeout=timeout) as r:
                return json.loads(r.read().decode("utf-8", "replace"))
        except Exception:  # noqa: BLE001
            return None

    def wait_ensemble(self, seconds, cancel=None):
        """Attende che welle-cli agganci il multiplex e ne legga l'elenco dei servizi."""
        t0, stable, last_n, best = time.time(), 0, -1, None
        while time.time() - t0 < seconds:
            if cancel and cancel():
                return None
            if not self.running():
                return None
            m = self.mux(1.5)
            if m:
                s = summarize(m)
                named = [x for x in s["services"] if x["label"]]
                if s["ensemble"] and named:
                    best = s
                    stable = stable + 1 if len(named) == last_n else 0
                    last_n = len(named)
                    if stable >= 3:
                        return best
            time.sleep(1.0)
        return best

    def snapshot(self):
        return {"running": self.running(), "channel": self.channel,
                "freq": CHANNELS.get(self.channel) if self.channel else None}
__SPECTRA_FINE_FILE__

cat > rtlrx/stream.py <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

cat > rtlrx/storage.py <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

cat > rtlrx/backup.py <<'__SPECTRA_FINE_FILE__'
"""Backup completo automatico: ogni giorno all'ora scelta salva un file
spectra_backup_AAAAMMGG_HHMM.json.gz nella cartella backup (sulla chiavetta), tenendo gli ultimi N."""
import gzip
import json
import logging
import os
import re
import threading
import time

log = logging.getLogger("rtlrx.backup")
NAME_RX = re.compile(r"^spectra_backup_\d{8}_\d{4}(?:_\d+)?\.json\.gz$")


class Backupper:
    def __init__(self, folder, config, events, build):
        self.dir = folder
        self.cfg = config
        self.ev = events
        self.build = build          # funzione che produce il dizionario di backup
        self.lock = threading.Lock()
        self.last_day = None
        self.busy = False
        os.makedirs(folder, exist_ok=True)
        latest = self.list()[:1]
        if latest:
            self.last_day = time.strftime("%Y%m%d", time.localtime(latest[0]["mtime"]))

    def list(self):
        out = []
        for f in os.listdir(self.dir):
            if NAME_RX.match(f):
                p = os.path.join(self.dir, f)
                st = os.stat(p)
                out.append({"name": f, "size": st.st_size, "mtime": st.st_mtime})
        return sorted(out, key=lambda x: x["mtime"], reverse=True)

    def run_now(self, reason="manuale"):
        with self.lock:
            if self.busy:
                return None
            self.busy = True
        try:
            data = self.build(True)
            data["reason"] = reason
            base = time.strftime("spectra_backup_%Y%m%d_%H%M")
            name, n = base + ".json.gz", 1
            while os.path.exists(os.path.join(self.dir, name)):
                name = f"{base}_{n}.json.gz"
                n += 1
            tmp = os.path.join(self.dir, "." + name + ".tmp")
            with gzip.open(tmp, "wt", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False)
            os.replace(tmp, os.path.join(self.dir, name))
            self.last_day = time.strftime("%Y%m%d")
            self._prune()
            size = os.path.getsize(os.path.join(self.dir, name))
            self.ev.emit({"t": "info", "msg": f"Backup {reason} salvato: {name} ({size / 1048576:.1f} MB)"})
            self.ev.emit({"t": "backup", "name": name})
            return name
        except Exception as e:  # noqa: BLE001
            log.exception("backup fallito")
            self.ev.emit({"t": "error", "msg": f"Backup non riuscito: {e}"})
            return None
        finally:
            self.busy = False

    def _prune(self):
        keep = max(1, int(self.cfg.section("backup").get("keep", 14)))
        for b in self.list()[keep:]:
            try:
                os.remove(os.path.join(self.dir, b["name"]))
            except OSError:
                pass

    def due(self):
        b = self.cfg.section("backup")
        if not b.get("auto", True):
            return False
        now = time.localtime()
        return now.tm_hour >= int(b.get("hour", 3)) and self.last_day != time.strftime("%Y%m%d", now)

    def path_of(self, name):
        if not NAME_RX.match(name or ""):
            raise ValueError("nome di backup non valido")
        p = os.path.join(self.dir, name)
        if not os.path.exists(p):
            raise FileNotFoundError(name)
        return p

    def delete(self, name):
        os.remove(self.path_of(name))

    def delete_all(self):
        n = 0
        for b in self.list():
            try:
                os.remove(os.path.join(self.dir, b["name"]))
                n += 1
            except OSError:
                pass
        return n

    def read(self, name):
        with gzip.open(self.path_of(name), "rt", encoding="utf-8") as f:
            return json.load(f)
__SPECTRA_FINE_FILE__

cat > rtlrx/decoder.py <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

cat > rtlrx/engine.py <<'__SPECTRA_FINE_FILE__'
"""Motore del ricevitore: un thread possiede la chiavetta e alterna
ascolto manuale, scansione dei banchi e ascolto in "hold" sui segnali trovati."""
import bisect
import itertools
import json
import logging
import os
import queue
import threading
import time

import numpy as np

from . import dsp
from .acars import AcarsRunner
from .adsb import AdsbRunner
from .dab import CHANNELS as DAB_CHANNELS, DabRunner
from .cw import MorseDecoder, callsign as cw_callsign
from .decoder import Decoder

log = logging.getLogger("rtlrx.engine")

LISTEN_FS = 240_000
# La chiavetta in ascolto lavora a 960 kS/s e Spectra scende a 240 kS/s con un suo filtro. Sotto i 300 kS/s
# il filtro interno dell'RTL2832 lascia passare segnali lontani, che ricompaiono "ripiegati" su altre
# frequenze a passi di 240 kHz
SDR_LISTEN_FS = 960_000
LISTEN_PRE_D = SDR_LISTEN_FS // 240_000
LISTEN_BLOCK = 30_720       # 128 ms
CHAN_FS = LISTEN_FS // 5    # 48 kS/s dopo il filtro di canale
ASYNC_BYTES = 65_536        # lettura continua in ascolto: 32768 campioni (34 ms a 960 kS/s) per blocco
LISTEN_NFFT = 1024
SCAN_BLOCK = 196_608        # 96 ms a 2.048 MS/s: tre volte la pausa di 32,5 ms tra due burst DMR, e il doppio
SCAN_SEGS = 12              # della media di prima (stima del livello più stabile); 12 pezzi da 8 ms
SCAN_SETTLE = 16_384        # campioni scartati dopo ogni cambio di frequenza
SCAN_NFFT = 2048            # 1 kHz per bin
ANALOG = ("FM", "AM", "CW", "APRS")   # APRS: audio FM, i pacchetti li decodifica Dire Wolf
PEAK_MODES = ("AM", "CW")   # la potenza sta nella portante: lo SNR si misura sul bin più forte
CW_BW = 6_000       # in CW la banda è fissa: la nota si cerca fino a 2,4 kHz dalla frequenza impostata
CW_NFFT = 4096      # 59 Hz per bin: circa 6 dB di sensibilità in più rispetto ai 234 Hz degli altri modi
CW_HANG_S = 2.0     # lo squelch resta aperto nelle pause tra i punti, le lettere e le parole
DIGITAL = {"DMR", "DMRDM", "DSTAR", "YSF", "M17", "NXDN48", "NXDN96", "DPMR"}
AUTO_WAIT_S = 6.5   # in AUTO: secondi di segnale senza sincronismo digitale prima di segnare "FM o non riconosciuto"


class Channel:
    __slots__ = ("freq", "bw", "bank", "mute")

    def __init__(self, freq, bw, bank, mute=False):
        self.freq, self.bw, self.bank = freq, bw, bank
        self.mute = mute        # escluso o memorizzato: si misura (per i vicini) ma non si registra né si ascolta


def exact_step(step_khz):
    """Il passo aeronautico "8,33 kHz" è in realtà 25/3 kHz (8,3333...). Scritto come 8,33 i canali
    si sposterebbero di 3,3 Hz a ogni passo: dopo 2000 canali sarebbero fuori di quasi 7 kHz."""
    return 25.0 / 3.0 if 8.3 <= step_khz <= 8.34 else step_khz


def bank_channels(bank):
    out = {}
    bw = bank["bw_khz"] * 1000
    if bank.get("start_mhz") and bank.get("end_mhz"):
        f0 = bank["start_mhz"] * 1e6
        step = exact_step(bank["step_khz"]) * 1000
        n = int(round((bank["end_mhz"] * 1e6 - f0) / step))
        for k in range(n + 1):
            f = int(round(f0 + k * step))
            out[f] = Channel(f, bw, bank)
    for fm in bank.get("freqs", []):
        f = int(round(fm * 1e6))
        out[f] = Channel(f, bw, bank)
    return list(out.values())


def build_windows(channels, fs):
    """Raggruppa i canali in finestre sintonizzabili. Il centro della finestra viene
    spostato di pochi kHz perché il picco DC cada tra due canali e non su uno di essi."""
    usable = fs * 0.375 - 10_000
    dc_guard = 2_500
    chans = sorted(channels, key=lambda c: c.freq)
    windows, i, n = [], 0, len(chans)
    while i < n:
        f0 = chans[i].freq
        best = None
        for shift in range(0, -12_501, -500):
            wc = f0 + usable + shift
            j, near = i, float("inf")
            while j < n and chans[j].freq <= wc + usable:
                near = min(near, abs(chans[j].freq - wc))
                j += 1
            if best is None or near > best[2]:
                best = (wc, j, near)
            if near >= dc_guard:
                break
        wc, j, _ = best
        inside = chans[i:j]
        i = j
        offs = np.array([c.freq - wc for c in inside], dtype=np.float64)
        bws = np.array([c.bw for c in inside], dtype=np.float64)
        windows.append((int(wc), inside, offs, bws))
    return windows


class ListenChain:
    def use_am(self):
        """Catena AM (anche quando l'AM è fissato a mano su un canale in AUTO): un secondo filtro di
        canale stretto e ripido a 48 kHz (il primo, a 240 kHz, lascia passare troppo dei canali a
        8,33 kHz accanto), banda audio della fonia aeronautica 300-2800 Hz e controllo del volume."""
        cut = float(np.clip(self.bw * 0.42, 2800.0, 4500.0))
        self.am_ch = dsp.DecimatingFIR(dsp.lowpass(cut, 48_000, 255), 1, np.complex64)
        self.aud = dsp.DecimatingFIR(dsp.lowpass(2800, 48_000, 101), 3, np.float32)
        self.am_dc = None
        self.am_rms = None

    def __init__(self, freq, mode, bw, offset):
        if mode == "CW":
            bw = CW_BW
        self.freq, self.mode, self.bw, self.offset = freq, mode, bw, offset
        self.cw = dsp.CWDemod(CHAN_FS, 0.4 * bw) if mode == "CW" else None
        self.morse = MorseDecoder(CHAN_FS // 3) if mode == "CW" else None     # testo del CW
        self.cw_open = 0.0          # CW: ultimo istante con la nota sopra lo squelch
        self.lvl = None             # livello del canale in dBFS (S-meter)
        self.tried_legacy = False   # AUTO: già fatta la seconda prova con -fa
        self.tried_ft = False       # AUTO: già fatta la prova con -ft partendo da -fa
        self.mixer = dsp.Mixer(offset, LISTEN_FS)
        self.chan = dsp.DecimatingFIR(dsp.lowpass(max(bw * 0.5, 3000), LISTEN_FS, 81), 5, np.complex64)
        # secondo filtro di canale, stretto e ripido, a 48 kHz (canali fino a 16 kHz, non AM). Il primo, a
        # 240 kHz con 81 coefficienti, lascia entrare il canale accanto: con un DMR vicino 10 dB più forte i
        # simboli sbagliati erano il 3,8%, con 20 dB il 19% (dsd-fme perde il sincronismo); con questo 0,1%
        self.ch2 = None
        if mode not in PEAK_MODES and bw <= 16_000:
            self.ch2 = dsp.DecimatingFIR(dsp.lowpass(float(np.clip(bw * 0.42, 2600.0, 7000.0)), 48_000, 127),
                                         1, np.complex64)
        self.fm = dsp.FMDemod()
        self.aud = dsp.DecimatingFIR(dsp.audio_taps(48_000), 3, np.float32)
        self.hp = dsp.DecimatingFIR(dsp.highpass(300, 16_000, 129), 1, np.float32)
        self.am_dc = None
        self.am_gain = None
        if mode == "AM":
            self.use_am()
        self.open_time = 0.0
        self.eff_mode = mode        # modo effettivo del decoder (può venire dalla memoria)
        # stima del rumore del canale per lo squelch automatico (in dB rispetto al fondo)
        self.noise_mu = 0.0
        self.noise_var = 1.0
        self.sq = None
        self.fm_call = None
        self.afc = 0.0              # correzione AFC in Hz (+ = il segnale arriva più in alto)
        self.afc_n = 0              # blocchi usati per la stima

    def set_afc(self, hz):
        self.afc = hz
        self.mixer.set_shift(self.offset - hz)


class Engine(threading.Thread):
    def __init__(self, config, store, events, sim=False, recorder=None, radioid=None):
        super().__init__(daemon=True, name="engine")
        self.cfg = config
        self.store = store
        self.ev = events
        self.sim = sim
        self.recorder = recorder
        self.radioid = radioid
        self._fm_uid = itertools.count(1)
        self._aliases = {}
        self._load_aliases()
        self.cmds = queue.Queue()
        self.sdr = None
        self.decoder = Decoder(config, events)
        self.acars = AcarsRunner(config, store, events)
        self.adsb = AdsbRunner(config, events)
        self.dab = DabRunner(config, events)
        self.sonde = None           # SondeRunner, impostato da app.py (ha bisogno della cartella dati)
        self.aprs = None            # AprsDecoder (Dire Wolf), impostato da app.py
        self.prio_next = 0.0        # prossimo controllo delle memorie prioritarie
        self._verified = {}
        self.dig_ok = {}            # frequenza -> ultima conferma con sincronismo digitale         # frequenza -> (istante, vera?) della verifica a sintonia spostata
        if recorder is not None:
            self.decoder.audio_sink = recorder.write
        self.state = "idle"
        self.chain = None
        self.hold = None
        self.plan = None
        self.plan_dirty = True
        self.win = 0
        self.sweep = {}
        self.last_sweep_msg = None
        self.mscan = None
        self.sweep_bank = {}
        self.sweep_count = 0
        self.temp_skip = {}
        self.status = {"t": "status", "state": "idle"}
        self._last_status = 0.0
        self._last_spec = 0.0
        self._last_sweep = 0.0
        self._cur_fs = None
        self.iq_dir = None          # cartella delle registrazioni IQ (impostata dal server)
        self.free_mb = None
        self.want_scan = False      # la scansione deve essere attiva (anche dopo errori)
        self.afc_ppm = None         # errore residuo della chiavetta stimato dall'AFC (ppm)
        self._async_thr = None      # lettura continua (asincrona) durante l'ascolto
        self._aq = None
        self._abuf = np.empty(0, np.complex64)
        self.async_drops = 0
        self._next_retry = 0.0
        self._retry_quiet = False

    # --- interfaccia verso il server ---------------------------------------
    def command(self, name, arg=None):
        self.cmds.put((name, arg))

    def _error(self, msg):
        log.warning(msg)
        self.ev.emit({"t": "error", "msg": msg})

    # --- dispositivo ---------------------------------------------------------
    def _open(self, quiet=False):
        if self.sdr is not None:
            return True
        try:
            if self.sim:
                from .sim import SimSDR
                self.sdr = SimSDR()
            else:
                from rtlsdr import RtlSdr
                self.sdr = RtlSdr(device_index=int(self.cfg.section("device")["index"]))
            self._cur_fs = None
            self._applied_ppm = 0
            self._apply_device()
            return True
        except Exception as e:  # noqa: BLE001
            self.sdr = None
            if not quiet:
                self._error(f"Impossibile aprire la chiavetta RTL-SDR: {e}")
            return False

    def _close(self):
        self._async_stop()
        if self.sdr is not None:
            try:
                self.sdr.close()
            except Exception:  # noqa: BLE001
                pass
        self.sdr = None

    def _apply_device(self):
        d = self.cfg.section("device")
        g = d.get("gain", "auto")
        # S-meter: serve un guadagno fisso, con il guadagno automatico il livello non è stimabile
        self._gain_db = None if str(g).lower() == "auto" else float(g)
        self._lvl_cal = float(d.get("level_cal_db", -50.0))
        self._lvl_ok = bool(d.get("level_calibrated", False))
        try:
            self.sdr.gain = "auto" if str(g).lower() == "auto" else float(g)
        except Exception as e:  # noqa: BLE001
            self._error(f"Guadagno non applicabile: {e}")
        ppm = int(d.get("ppm", 0) or 0)
        if ppm != getattr(self, "_applied_ppm", 0):
            try:
                self.sdr.freq_correction = ppm
            except Exception:  # noqa: BLE001
                pass  # librtlsdr rifiuta il valore se è già impostato
            self._applied_ppm = ppm
            self.afc_ppm = None     # la stima dell'AFC valeva per la correzione precedente

    def _set_fs(self, fs):
        if self._cur_fs != fs:
            self._async_stop()
            self.sdr.sample_rate = fs
            self._cur_fs = fs

    # --- lettura continua per l'ascolto ---------------------------------------
    # Con la lettura "sincrona" (read_samples) la chiavetta perde i campioni che arrivano mentre il
    # programma elabora il blocco precedente: in FM non si sente quasi, ma i modi digitali perdono il
    # passo dei simboli e le supertrame vocali DMR (360 ms) si spezzano: voce incomprensibile.
    # In ascolto si usa quindi la lettura asincrona di librtlsdr (come rtl_fm): un thread riceve i
    # blocchi senza interruzioni e li accoda; l'elaborazione li prende dalla coda.
    def _async_start(self):
        if self._async_thr is not None or self.sdr is None:
            return
        q = queue.Queue(maxsize=96)                 # circa 3 s di margine
        self._aq = q
        self._abuf = np.empty(0, np.complex64)
        sdr = self.sdr

        def cb(buf, _ctx):
            try:
                q.put_nowait(bytes(buf))
            except queue.Full:
                self.async_drops += 1

        def run():
            try:
                sdr.read_bytes_async(cb, ASYNC_BYTES)
            except Exception as e:  # noqa: BLE001
                log.warning("lettura continua terminata: %s", e)
            q.put(None)                             # sblocca chi aspetta

        self._async_thr = threading.Thread(target=run, daemon=True, name="rtl-async")
        self._async_thr.start()

    def _async_stop(self):
        t = self._async_thr
        if t is None:
            return
        try:
            self.sdr.cancel_read_async()
        except Exception:  # noqa: BLE001
            pass
        t.join(timeout=3.0)
        self._async_thr = None
        self._aq = None
        self._abuf = np.empty(0, np.complex64)

    def _async_flush(self):
        """Dopo un cambio di frequenza: scarta i campioni ancora in coda."""
        q = self._aq
        if q is None:
            return
        try:
            while True:
                if q.get_nowait() is None:
                    q.put(None)
                    break
        except queue.Empty:
            pass
        self._abuf = np.empty(0, np.complex64)

    def _read_cont(self, n):
        self._async_start()
        while len(self._abuf) < n:
            try:
                b = self._aq.get(timeout=3.0) if self._aq is not None else None
            except queue.Empty:
                b = None
            if b is None:
                self._async_stop()
                self._error("Errore di lettura dalla chiavetta: nessun dato")
                self._go_idle()
                self._close()
                return None
            u = np.frombuffer(b, dtype=np.uint8).astype(np.float32)
            x = ((u[0::2] - 127.5) + 1j * (u[1::2] - 127.5)) * (1.0 / 127.5)
            self._abuf = np.concatenate((self._abuf, x.astype(np.complex64)))
        out, self._abuf = self._abuf[:n], self._abuf[n:]
        return out

    def _new_pre(self):
        return dsp.PolyDecimator(dsp.lowpass(100_000, SDR_LISTEN_FS, 127), LISTEN_PRE_D)

    def _read_listen(self, n):
        """n campioni a 240 kS/s, letti a 960 kS/s e filtrati da Spectra (niente segnali ripiegati)."""
        x = self._read_cont(n * LISTEN_PRE_D)
        if x is None:
            return None
        if getattr(self, "_pre", None) is None:
            self._pre = self._new_pre()
        return self._pre.process(x)

    def _read(self, n):
        self._async_stop()                          # lettura sincrona: scansione, calibrazione
        try:
            return np.asarray(self.sdr.read_samples(n), dtype=np.complex64)
        except Exception as e:  # noqa: BLE001
            self._error(f"Errore di lettura dalla chiavetta: {e}")
            self._go_idle()
            self._close()
            return None

    # --- ciclo principale ---------------------------------------------------
    def run(self):
        if self.cfg.section("acars").get("autostart"):
            log.info("ACARS automatico all'avvio attivo")
            self.command("acars_start")
        elif self.cfg.section("general").get("autoscan"):
            log.info("scansione automatica all'avvio attiva")
            self.want_scan = True
        while True:
            try:
                self._handle_commands()
                if self.state == "dab":
                    # S-meter del DAB: l'SNR lo misura welle-cli (la chiavetta è sua), letto ogni 2 s
                    now = time.time()
                    if now - getattr(self, "_dab_snr_t", 0.0) >= 2.0:
                        self._dab_snr_t = now
                        m = self.dab.mux(timeout=0.5)
                        v = m.get("demodulator_snr") if m else None
                        self._dab_snr = float(v) if isinstance(v, (int, float)) else None
                    snr = getattr(self, "_dab_snr", None)
                    self._emit_status(snr=snr, open_=snr is not None and snr >= 5.0)
                    time.sleep(0.3)
                elif self.state == "adsb":
                    self.adsb.watchdog()
                    self._emit_status()
                    time.sleep(0.3)
                elif self.state == "acars":
                    self.acars.watchdog()
                    self._emit_status()
                    time.sleep(0.2)
                elif self.state == "sonde":
                    self.sonde.watchdog()
                    self._emit_status()
                    time.sleep(0.3)
                elif self.state == "paused":
                    self._emit_status()
                    time.sleep(0.1)
                elif self.state == "idle":
                    if self.want_scan and time.time() >= self._next_retry:
                        self._try_resume_scan()
                    time.sleep(0.1)
                elif self.state in ("listen", "hold"):
                    self._listen_step()
                elif self.state == "memscan":
                    self._listen_step()
                    self._memscan_step()
                elif self.state == "scan":
                    self._scan_step()
            except Exception as e:  # noqa: BLE001
                log.exception("errore nel motore")
                self._error(f"Errore interno: {e}")
                try:
                    self._go_idle()
                except Exception:  # noqa: BLE001
                    log.exception("errore nel ritorno a riposo")
                    self.chain = None
                    self.hold = None
                    self.state = "idle"
                time.sleep(0.5)

    def _try_resume_scan(self):
        """Avvia o riprende la scansione; se la chiavetta manca riprova ogni 10 s."""
        self._next_retry = time.time() + 10.0
        if self._open(quiet=self._retry_quiet):
            self._retry_quiet = False
            self._stop_listen()
            self.plan_dirty = True
            self.state = "scan"
            self.ev.emit({"t": "info", "msg": "Scansione avviata automaticamente."})
        else:
            if not self._retry_quiet:
                self._error("Chiavetta non disponibile: nuovo tentativo ogni 10 secondi.")
            self._retry_quiet = True
        self._emit_status(force=True)

    def _handle_commands(self):
        while True:
            try:
                name, arg = self.cmds.get_nowait()
            except queue.Empty:
                return
            if name in ("listen", "scan") and self.state == "acars":
                self._stop_acars()
            if name in ("listen", "scan", "acars_start", "dab_start", "dab_scan", "sonde_start", "calibrate",
                        "iq_record", "memscan") and self.state == "adsb":
                self._stop_adsb()
            if name in ("listen", "scan", "acars_start", "dab_start", "dab_scan", "calibrate", "iq_record") \
                    and self.state == "sonde":
                self._stop_sonde()
            if name in ("listen", "scan", "acars_start") and self.state == "dab":
                self._stop_dab()
            if name == "calibrate":
                self._calibrate(arg)
            elif name == "iq_record":
                self._iq_record(arg)
            elif name == "dab_start":
                self._start_dab(arg)
            elif name == "dab_stop":
                if self.state == "dab":
                    self._stop_dab()
            elif name == "dab_scan":
                self._dab_scan()
            elif name == "sonde_start":
                self._start_sonde()
            elif name == "sonde_stop":
                if self.state == "sonde":
                    self._stop_sonde()
            elif name == "adsb_start":
                self._start_adsb()
            elif name == "adsb_stop":
                if self.state == "adsb":
                    self._stop_adsb()
            elif name == "acars_start":
                self._start_acars()
            elif name == "acars_stop":
                if self.state == "acars":
                    self._stop_acars()
            elif name == "listen":
                self.want_scan = False
                if self._open():
                    if self.hold:
                        self._end_hold(resume=False)
                    self._setup_listen(arg["freq"], arg["mode"], arg["bw"])
                    self.state = "listen"
            elif name == "scan":
                self.want_scan = True
                self._retry_quiet = False
                self._try_resume_scan()
            elif name == "stop":
                self.want_scan = False
                self._go_idle()
            elif name == "memscan":
                self._start_memscan()
            elif name == "skip":
                if self.state == "hold":
                    self.hold["skip"] = True
                elif self.state == "memscan":
                    self.mscan["skip"] = True
            elif name == "pause":
                # Pausa: sul segnale resta in ascolto senza limiti di tempo; in scansione si ferma dov'è.
                # Riprendi: continua dallo stesso punto (lo Stop invece azzera e chiude tutto).
                now = time.time()
                if self.state == "memscan":
                    self.mscan["paused"] = not self.mscan.get("paused")
                    self.mscan["last_open"] = now
                elif self.state == "hold":
                    h = self.hold
                    h["paused"] = not h.get("paused")
                    if not h["paused"]:
                        h["start"] = h["last"] = now
                elif self.state == "scan":
                    self.state = "paused"
                elif self.state == "paused":
                    self.state = "scan"
                self._emit_status(force=True)
            elif name == "reload":
                self._load_aliases()
                self.plan_dirty = True
                if self.sdr is not None:
                    self._apply_device()
            elif name == "doppler":
                if self.chain is not None and self.state == "listen":
                    self.chain.sat = True
                    self.chain.set_afc(float(arg))
            elif name == "replan":
                self.plan_dirty = True
            elif name == "tempskip_clear":
                self.temp_skip.clear()
            self._emit_status(force=True)

    # --- calibrazione PPM su una portante di frequenza nota ---------------
    def _suspend(self):
        """Sospende ascolto, scansione o ACARS; restituisce la funzione che li fa ripartire."""
        prev = self.state
        prev_listen = (self.chain.freq, self.chain.mode, self.chain.bw) if self.chain else None
        was_acars = prev == "acars"
        was_dab = self.dab.channel if prev == "dab" else None
        if was_acars:
            self._stop_acars()
        if was_dab:
            self._stop_dab()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        resume_scan = self.want_scan or prev in ("scan", "hold", "paused")
        self.want_scan = False

        def finish():
            self.state = "idle"
            if was_acars:
                self._start_acars()
            elif was_dab:
                self._start_dab(was_dab)
            elif prev_listen and prev == "listen" and self._open():
                self._setup_listen(*prev_listen)
                self.state = "listen"
            elif resume_scan:
                self.want_scan = True
                self._next_retry = 0.0
            self._emit_status(force=True)
        return finish

    def _cancel_requested(self, names):
        try:
            name, _ = self.cmds.get_nowait()
            return name in names
        except queue.Empty:
            return False

    # --- registrazione IQ (segnale grezzo, formato SigMF cu8) ----------------
    def _iq_record(self, a):
        finish = self._suspend()
        if not self._open():
            self.ev.emit({"t": "iq", "phase": "error", "msg": "Chiavetta non disponibile."})
            finish()
            return
        f, rate, secs = int(a["freq"]), int(a["rate"]), float(a["seconds"])
        need_mb = rate * 2 * secs / 1048576
        if self.free_mb is not None and self.free_mb() < need_mb + 500:
            self.ev.emit({"t": "iq", "phase": "error",
                          "msg": f"Spazio insufficiente: servono {need_mb:.0f} MB più 500 di margine."})
            finish()
            return
        off = 60000 if rate <= 300000 else 200000      # il picco DC resta lontano dal segnale
        center = f + off
        self._async_stop()
        self._set_fs(rate)
        self.sdr.center_freq = center
        chunk = max(16384, (rate // 2) // 512 * 512)     # circa 0,25 s, multiplo di 512 byte
        bytes(self.sdr.read_bytes(chunk))               # scarta i primi campioni
        d = self.cfg.section("device")
        stamp = time.strftime("%Y%m%d_%H%M%S")
        name = f"iq_{stamp}_{f / 1e6:.5f}MHz_{rate // 1000}k"
        os.makedirs(self.iq_dir, exist_ok=True)
        data_path = os.path.join(self.iq_dir, name + ".sigmf-data")
        total, target, t0, last_ev = 0, int(rate * 2 * secs), time.time(), 0.0
        self.state = "iq"
        self._emit_status(force=True)
        cancelled = failed = False
        try:
            with open(data_path, "wb") as fh:
                while total < target:
                    if self._cancel_requested(("iq_cancel", "stop", "scan", "listen", "acars_start")):
                        cancelled = True
                        break
                    buf = bytes(self.sdr.read_bytes(min(chunk, target - total + 511) // 512 * 512 or 512))
                    fh.write(buf)
                    total += len(buf)
                    if time.time() - last_ev > 0.5:
                        last_ev = time.time()
                        self.ev.emit({"t": "iq", "phase": "rec", "elapsed": round(time.time() - t0, 1),
                                      "seconds": secs, "mb": round(total / 1048576, 1)})
        except Exception as e:  # noqa: BLE001
            failed = True
            self.ev.emit({"t": "iq", "phase": "error", "msg": f"Registrazione interrotta: {e}"})
        n_samples = total // 2
        meta = {
            "global": {"core:datatype": "cu8", "core:sample_rate": rate, "core:version": "1.0.0",
                       "core:hw": "RTL-SDR", "core:recorder": "Spectra",
                       "core:description": f"Segnale a {f / 1e6:.5f} MHz, centro registrazione spostato di "
                                           f"{off / 1000:.0f} kHz",
                       "spectra:signal_frequency": f, "spectra:offset_hz": off,
                       "spectra:ppm": int(d.get("ppm", 0) or 0), "spectra:gain": d.get("gain", "auto")},
            "captures": [{"core:sample_start": 0, "core:frequency": center,
                          "core:datetime": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t0))}],
            "annotations": [{"core:sample_start": 0, "core:sample_count": n_samples,
                             "core:freq_lower_edge": f - 12500, "core:freq_upper_edge": f + 12500,
                             "core:label": a.get("label") or "segnale"}],
        }
        if total > 0:
            with open(os.path.join(self.iq_dir, name + ".sigmf-meta"), "w", encoding="utf-8") as fm:
                json.dump(meta, fm, indent=1)
        if not failed:
            self.ev.emit({"t": "iq", "phase": "done", "name": name, "cancelled": cancelled,
                          "seconds": round(n_samples / rate, 1), "mb": round(total / 1048576, 1)})
        finish()

    def _calibrate(self, a):
        finish = self._suspend()
        if not self._open():
            self.ev.emit({"t": "calib", "phase": "error", "msg": "Chiavetta non disponibile."})
            finish()
            return
        f, bw = int(a["freq"]), float(a.get("bw", 12500))
        timeout = float(a.get("timeout", 60))
        off = 60000
        self._set_fs(SDR_LISTEN_FS)
        self.sdr.center_freq = f + off
        self._read(16384 * LISTEN_PRE_D)
        self.state = "calib"
        self._emit_status(force=True)
        n = 61440                                   # 0,256 s, risoluzione 3,9 Hz
        win = np.hanning(n)
        freqs = np.fft.fftshift(np.fft.fftfreq(n, 1.0 / LISTEN_FS))
        sel = np.abs(freqs + off) <= bw / 2
        vals, snrs, t0 = [], [], time.time()
        cancelled = False
        while time.time() - t0 < timeout and len(vals) < 16:
            try:
                name, _ = self.cmds.get_nowait()
                if name in ("calib_cancel", "stop", "scan", "listen", "acars_start"):
                    cancelled = True
                    break
            except queue.Empty:
                pass
            x = self._read((n + 64) * LISTEN_PRE_D)
            if x is None:
                break
            x = self._new_pre().process(x)[64:]          # senza il transitorio iniziale del filtro
            pc = dsp.psd(x, 1024)
            snr = float(dsp.channels_snr(pc, LISTEN_FS, [-off], bw, dsp.noise_floor(pc))[0])
            if snr >= 12.0:
                X = np.fft.fftshift(np.fft.fft(x * win))
                p = X.real ** 2 + X.imag ** 2
                w = np.clip(p[sel] - 4.0 * np.median(p), 0, None)
                if w.sum() > 0:
                    vals.append(float((freqs[sel] * w).sum() / w.sum() + off))
                    snrs.append(snr)
            self.ev.emit({"t": "calib", "phase": "measure", "elapsed": round(time.time() - t0, 1),
                          "snr": round(snr, 1), "n": len(vals), "need": 16,
                          "last": round(vals[-1], 1) if vals else None})
        cur = int(self.cfg.section("device").get("ppm", 0) or 0)
        if cancelled:
            self.ev.emit({"t": "calib", "phase": "error", "msg": "Calibrazione annullata."})
        elif len(vals) >= 6:
            off_hz = float(np.median(vals))
            spread = float(np.percentile(vals, 75) - np.percentile(vals, 25))
            resid = -off_hz / f * 1e6
            exact = cur + resid
            self.ev.emit({"t": "calib", "phase": "done", "freq": f, "offset_hz": round(off_hz, 1),
                          "spread_hz": round(spread, 1), "resid_ppm": round(resid, 2), "current": cur,
                          "exact": round(exact, 2), "proposed": int(round(exact)),
                          "snr": round(float(np.median(snrs)), 1), "samples": len(vals)})
        else:
            self.ev.emit({"t": "calib", "phase": "error",
                          "msg": f"Portante non abbastanza forte o stabile ({len(vals)} misure valide su 6 "
                                 "necessarie). Scegli un segnale più forte o allunga la durata."})
        finish()

    # --- DAB/DAB+ -----------------------------------------------------------------
    def _start_dab(self, channel):
        self._dab_snr = None
        if self.state == "acars":
            self._stop_acars()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.want_scan = False
        self._close()
        self.state = "dab"
        if not self.dab.start(channel):
            self.state = "idle"
        self._emit_status(force=True)

    def _stop_dab(self):
        self.dab.stop()
        self.state = "idle"
        time.sleep(0.5)

    def _dab_scan(self):
        """Ricerca dei multiplex: misura veloce della potenza su ogni canale della Banda III,
        poi welle-cli sui canali con segnale per leggere nome dell'ensemble e servizi."""
        finish = self._suspend()
        if self.state == "dab":
            self._stop_dab()
        if not self._open():
            self.ev.emit({"t": "dab_scan", "phase": "error", "msg": "Chiavetta non disponibile."})
            finish()
            return
        self.state = "dabscan"
        self._emit_status(force=True)
        names = [c for c in DAB_CHANNELS if not c.endswith("N")]
        self._set_fs(2_048_000)
        levels = {}
        for i, ch in enumerate(names):
            if self._cancel_requested(("dab_cancel", "stop", "scan", "listen", "acars_start")):
                self.ev.emit({"t": "dab_scan", "phase": "error", "msg": "Ricerca annullata."})
                finish()
                return
            self.sdr.center_freq = int(DAB_CHANNELS[ch] * 1e6)
            if self._read(SCAN_SETTLE) is None:
                finish()
                return
            x = self._read(SCAN_BLOCK)
            if x is None:
                finish()
                return
            p = dsp.patch_dc(dsp.psd(x, SCAN_NFFT))
            k = SCAN_NFFT // 2
            half = int(700_000 / (2_048_000 / SCAN_NFFT))
            levels[ch] = float(10 * np.log10(np.mean(p[k - half:k + half])))
            self.ev.emit({"t": "dab_scan", "phase": "power", "channel": ch, "i": i + 1, "n": len(names)})
        floor = float(np.percentile(list(levels.values()), 25))
        cand = [c for c in names if levels[c] - floor >= 5.0]
        # tra due canali adiacenti con segnale, il più forte (canali sovrapposti)
        cand = sorted(cand, key=lambda c: -levels[c])
        self._close()
        found = []
        for j, ch in enumerate(cand):
            if self._cancel_requested(("dab_cancel", "stop", "scan", "listen", "acars_start")):
                break
            self.ev.emit({"t": "dab_scan", "phase": "decode", "channel": ch, "i": j + 1, "n": len(cand),
                          "level": round(levels[ch] - floor, 1)})
            if not self.dab.start(ch):
                break
            res = self.dab.wait_ensemble(25)
            self.dab.stop()
            time.sleep(0.8)
            if res and res["ensemble"]:
                found.append({"channel": ch, "freq": DAB_CHANNELS[ch], "label": res["ensemble"],
                              "level": round(levels[ch] - floor, 1),
                              "services": [{"sid": s["sid"], "label": s["label"], "type": s["type"],
                                            "pty": s["pty"]} for s in res["services"] if s["label"]]})
        found.sort(key=lambda e: DAB_CHANNELS[e["channel"]])
        self.cfg.update("dab", {"ensembles": found})
        self.ev.emit({"t": "dab_scan", "phase": "done", "ensembles": found,
                      "candidates": len(cand), "decoder": self.dab.available()})
        finish()

    def _start_acars(self):
        """L'ACARS usa la chiavetta in esclusiva: si fermano ascolto e scansione."""
        if self.state == "sonde":
            self._stop_sonde()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.want_scan = False
        self._close()
        self.state = "acars"
        if not self.acars.start():
            self.state = "idle"

    def _start_adsb(self):
        """L'ADS-B (readsb) usa la chiavetta in esclusiva, come ACARS, DAB e radiosonde."""
        if self.state == "sonde":
            self._stop_sonde()
        if self.state == "acars":
            self._stop_acars()
        if self.state == "dab":
            self._stop_dab()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.want_scan = False
        self.mscan = None
        self._close()
        self.state = "adsb"
        if not self.adsb.start():
            self.state = "idle"
        self._emit_status(force=True)

    def _stop_adsb(self):
        self.adsb.stop()
        self.state = "idle"
        time.sleep(0.5)   # lascia il tempo al driver USB di liberare la chiavetta

    def _stop_acars(self):
        self.acars.stop()
        self.state = "idle"
        time.sleep(0.5)   # lascia il tempo al driver USB di liberare la chiavetta

    def _start_sonde(self):
        """Le radiosonde (auto_rx) usano la chiavetta in esclusiva, come ACARS e DAB."""
        if self.sonde is None:
            return
        if self.state == "acars":
            self._stop_acars()
        if self.state == "dab":
            self._stop_dab()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.want_scan = False
        self._close()
        self.state = "sonde"
        if not self.sonde.start():
            self.state = "idle"
        self._emit_status(force=True)

    def _stop_sonde(self):
        if self.sonde is not None:
            self.sonde.stop()
        self.state = "idle"
        time.sleep(0.5)   # lascia il tempo al driver USB di liberare la chiavetta

    def _go_idle(self):
        if self.state == "adsb":
            self._stop_adsb()
        if self.state == "sonde":
            self._stop_sonde()
        if self.state == "acars":
            self._stop_acars()
        if self.state == "dab":
            self._stop_dab()
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.state = "idle"
        self._emit_status(force=True)

    # --- ascolto ------------------------------------------------------------
    def _setup_listen(self, freq, mode, bw):
        off = int(self.cfg.section("device").get("offset_hz", 60000))
        self._set_fs(SDR_LISTEN_FS)
        self.sdr.center_freq = freq + off
        self._async_flush()
        self._pre = self._new_pre()
        self.chain = ListenChain(freq, mode, bw, off)
        if self._afc_on(self.chain) and self.afc_ppm is not None:
            # parte già dall'errore stimato sulle frequenze precedenti: aggancio immediato
            lim = min(float(self.cfg.section("listen").get("afc_max_khz", 7.5)) * 1000, 0.35 * self.chain.bw)
            self.chain.set_afc(max(-lim, min(lim, self.afc_ppm * freq * 1e-6)))
        if mode not in ANALOG:
            # dsd-fme ripartito da zero a ogni frequenza: niente audio vecchio di un'altra frequenza nei
            # suoi buffer. L'audio dei primi istanti lo conserva il decoder e glielo passa appena collegato
            self.decoder.stop()
            self.decoder.start(self.chain.eff_mode)
        else:
            self.decoder.stop()
        if self.aprs is not None:
            if mode == "APRS":
                self.aprs.start(freq)
            else:
                self.aprs.stop()
        self._read_listen(8192)                     # scarta l'assestamento del sintetizzatore

    def _stop_listen(self, keep_decoder=False):
        self._async_stop()
        c = self.chain
        if keep_decoder:
            self.decoder.detach()
        else:
            self.decoder.stop()
        if self.aprs is not None and self.aprs.running:
            self.aprs.stop()
        if c is not None:
            self._process_calls(time.time())
            if c.fm_call:
                self._finish_call(c.fm_call, c.freq, fm=True)
                c.fm_call = None
        self.chain = None

    # --- identificazione: alias e database RadioID ------------------------
    def _load_aliases(self):
        self._aliases = {(a["kind"], int(a["number"])): a for a in self.cfg.section("aliases")}

    def _identify(self, call):
        out = {"tg_name": None, "who": None, "callsign": call.get("callsign"), "ignore": False}
        try:
            tg = int(call["tg"]) if call.get("tg") else None
            src = int(call["src"]) if call.get("src") else None
        except ValueError:
            tg = src = None
        if tg is not None:
            a = self._aliases.get(("tg", tg))
            if a:
                out["tg_name"] = a["name"] or None
                out["ignore"] = out["ignore"] or a["ignore"]
        if src is not None:
            a = self._aliases.get(("id", src))
            if a:
                out["who"] = a["name"] or None
                out["ignore"] = out["ignore"] or a["ignore"]
            elif self.radioid is not None and call.get("mode") in ("DMR", "DMRDM", None) and src >= 100000:
                r = self.radioid.lookup(src)
                if r:
                    out["callsign"] = out["callsign"] or r["callsign"]
                    who = " ".join(x for x in (r["callsign"], r["name"]) if x)
                    out["who"] = who + (f" ({r['loc']})" if r["loc"] else "")
        if not out["who"] and out["callsign"]:
            out["who"] = out["callsign"]
        return out

    # --- chiamate -----------------------------------------------------------
    def _process_calls(self, now):
        c = self.chain
        for kind, call in self.decoder.drain(now):
            if kind == "start":
                if self.recorder is not None and self.recorder.enabled():
                    self.recorder.start(call["uid"], call["start"])
            elif c is not None:
                self._finish_call(call, c.freq)

    def _finish_call(self, call, freq, fm=False, discard=False):
        now = time.time()
        dur = call["last"] - call["start"]
        ident = self._identify(call)
        mode = call.get("mode") or ("FM" if fm else None)
        keep = not discard and dur >= 0.3 and not ident["ignore"]
        audio = None
        if self.recorder is not None:
            meta = {"freq": freq, "mode": mode, "slot": call.get("slot"), "tg": call.get("tg"),
                    "src": call.get("src"), "callsign": ident["callsign"], "enc": call.get("enc")}
            audio = self.recorder.end(call["uid"], meta, keep=keep)
        if not keep:
            return
        if self.hold and self.hold.get("pending"):
            self._confirm_hold(now)
        sid = self.hold["sid"] if self.hold else None
        if sid is None and self.state == "memscan" and self.mscan:
            sid = self.mscan.get("sid")
        if sid is None and self.state == "listen":
            sid = self._listen_session(call, freq, mode)
        row = {"session_id": sid, "freq": freq,
               "start_ts": call["start"], "end_ts": call["last"], "mode": mode,
               "slot": call.get("slot") if call.get("slot") in ("1", "2") else None,
               "tg": call.get("tg"), "src": call.get("src"),
               "callsign": ident["callsign"] or (cw_callsign(call["cw_text"]) if call.get("cw_text") else None),
               "who": call.get("cw_text") or ident["who"], "tg_name": ident["tg_name"], "enc": int(bool(call.get("enc"))),
               "audio": audio}
        row["id"] = self.store.add_call(row)
        row["duration"] = round(dur, 1)
        self.ev.emit(dict(row, t="call"))

    def _listen_session(self, call, freq, mode):
        """Ascolto manuale: le chiamate vanno nel registro sotto una sessione «Ascolto», come le soste
        dello scanner (senza sessione la riga non comparirebbe)."""
        c = self.chain
        snr = float(getattr(c, "last_snr", 0.0) or 0.0) if c is not None else 0.0
        gap = float(self.cfg.section("scan").get("session_gap_s", 8.0) or 8.0)
        try:
            sid, new = self.store.log_hit(freq, "Ascolto", snr, call["start"], gap)
            self.store.touch(freq, snr, call["last"])     # la sessione dura quanto la chiamata
            kw = {"listened": True} if new else {}
            if mode and mode not in ("FM", "AUTO", "AUTO2"):
                kw["mode"] = mode
            elif new and mode == "FM":
                kw["mode"] = "FM"
            info = dict(self.decoder.info) if self.decoder.running else {}
            if info:
                kw["info"] = info
            if kw:
                self.store.set_info(sid, **kw)
            return sid
        except Exception:  # noqa: BLE001
            log.exception("sessione di ascolto non registrata")
            return None

    def _active_calls(self, now):
        out = []
        calls = self.decoder.active_calls()
        if self.chain is not None and self.chain.fm_call:
            calls.append(self.chain.fm_call)
        for call in calls:
            ident = self._identify(call)
            out.append({"slot": call.get("slot"), "mode": call.get("mode"), "tg": call.get("tg"),
                        "src": call.get("src"), "tg_name": ident["tg_name"], "who": ident["who"],
                        "enc": bool(call.get("enc")), "ignore": ident["ignore"],
                        "dur": round(now - call["start"], 1), "cc": call.get("cc"), "ran": call.get("ran")})
        return sorted(out, key=lambda x: x["slot"] or "")

    def _afc_on(self, c):
        if getattr(c, "sat", False):
            return False        # satellite: la correzione la fa il Doppler calcolato
        return c.mode not in ANALOG and bool(self.cfg.section("listen").get("afc", True))

    def _afc_update(self, c, d, y=None):
        """AFC dei modi digitali. Nei segnali a 2/4 livelli (DMR, D-STAR, NXDN, YSF, dPMR, M17) i simboli
        sono equilibrati, quindi la media della frequenza istantanea è lo scostamento della portante.
        La si riporta a zero con un anello lento, che segue anche la deriva della chiavetta che si scalda."""
        # media pesata sulla potenza: le pause dei segnali a divisione di tempo (DMR in diretta, 30 ms
        # sì e 30 no) e il rumore tra un simbolo e l'altro non spostano più la stima
        w = np.abs(y[-len(d):]) ** 2 if y is not None and len(y) >= len(d) else None
        if w is not None and float(w.sum()) > 0:
            err = float(np.sum(w * d) / np.sum(w)) * CHAN_FS / (2.0 * np.pi)
        else:
            err = float(np.mean(d)) * CHAN_FS / (2.0 * np.pi)
        # mai oltre un terzo del canale: così non si aggancia al canale accanto più forte
        lim = min(float(self.cfg.section("listen").get("afc_max_khz", 7.5)) * 1000, 0.35 * c.bw)
        k = 0.5 if c.afc_n < 8 else 0.15          # aggancio rapido, poi inseguimento dolce
        c.set_afc(max(-lim, min(lim, c.afc + k * err)))
        c.afc_n += 1
        if c.afc_n >= 16 and abs(err) < 300:
            ppm = c.afc * 1e6 / c.freq
            self.afc_ppm = ppm if self.afc_ppm is None else 0.9 * self.afc_ppm + 0.1 * ppm

    def _listen_step(self):
        c = self.chain
        x = self._read_listen(LISTEN_BLOCK)
        if x is None or c is None:
            return
        now = time.time()
        dt = LISTEN_BLOCK / LISTEN_FS
        p = dsp.psd(x, LISTEN_NFFT)
        floor = dsp.noise_floor(p)
        if c.mode == "CW":
            pc = dsp.psd(x, CW_NFFT)
            snr = float(dsp.channels_snr(pc, LISTEN_FS, [-c.offset], c.bw, dsp.noise_floor(pc), peak=True)[0])
        else:
            snr = float(dsp.channels_snr(p, LISTEN_FS, [-c.offset + c.afc], c.bw, floor, peak=c.mode == "AM")[0])
        lvl = dsp.channel_dbfs(p, LISTEN_FS, -c.offset + c.afc, c.bw)
        c.lvl = lvl if c.lvl is None else 0.7 * c.lvl + 0.3 * lvl     # S-meter un po' smorzato

        y = c.chan.process(c.mixer.process(x))
        if c.ch2 is not None:
            y = c.ch2.process(y)
        d = c.fm.process(y)
        if self._afc_on(c) and snr >= 10.0:
            self._afc_update(c, d, y)
        if self.decoder.running:
            self.decoder.feed(dsp.to_dsd_pcm(d))
        if c.mode == "APRS" and self.aprs is not None and self.aprs.running:
            self.aprs.feed(dsp.to_dsd_pcm(d))      # sempre, anche a squelch chiuso: Dire Wolf ha il suo DCD

        scfg = self.cfg.section("scan")
        lcfg = self.cfg.section("listen")
        if self.state == "memscan" and self.mscan:
            m = self.mscan["cur"]        # scansione memorie: squelch salvato nella memoria
            lcfg.update(squelch_db=float(m.get("squelch_db", 8)), auto_squelch=bool(m.get("auto_squelch")))
        thr = scfg["threshold_db"] if self.state == "hold" else lcfg["squelch_db"]
        if lcfg.get("auto_squelch"):
            # squelch automatico: impara il rumore del canale mentre è chiuso e si tiene
            # "margine" dB sopra la sua media più due deviazioni standard
            margin = float(lcfg.get("auto_margin_db", 5.0))
            sq = min(25.0, max(3.0, c.noise_mu + margin + 2.0 * c.noise_var ** 0.5))
            if snr < sq:
                a = 0.05
                dev = snr - c.noise_mu      # (non usare "d": è il segnale demodulato)
                c.noise_mu += a * dev
                c.noise_var = max(0.05, (1 - a) * (c.noise_var + a * dev * dev))
            c.sq = round(sq, 1)
        else:
            sq = thr
            c.sq = None
        is_open = tone = snr >= sq
        if c.mode == "CW":
            if tone:
                c.cw_open = now
            is_open = now - c.cw_open < CW_HANG_S
        c.is_open = is_open
        if c.mode != "CW" or tone:
            c.last_snr = snr            # in CW resta quello dell'ultima nota, non della pausa
        c.last_detected = None
        c.open_time = c.open_time + dt if is_open else max(0.0, c.open_time - dt)
        digital = self.decoder.recent_sync(1.5)

        # ripieghi del decoder (come fanno OpenWebRX e DSDPlus quando il modo non è quello atteso)
        if c.mode not in ANALOG:
            if (not self.decoder.running and self.decoder.failed_mode == "AUTO"
                    and c.eff_mode == "AUTO" and not c.tried_legacy and self.decoder.available()):
                # versione di dsd-fme senza -ft: si usa direttamente -fa
                self._error("dsd-fme non accetta -ft: in AUTO uso -fa (DMR riconosciuto peggio, conviene aggiornare dsd-fme).")
                c.tried_legacy = True
                self.decoder.start("AUTO2")
            elif (not self.decoder.running and self.decoder.failed_mode == c.eff_mode
                    and c.eff_mode != "AUTO" and self.decoder.available()):
                self._error(f"dsd-fme non accetta le opzioni per {c.eff_mode}: passo al rilevamento automatico.")
                c.eff_mode = "AUTO"
                self.decoder.start("AUTO")
            elif (c.mode == "AUTO" and c.eff_mode == "AUTO" and self.decoder.running
                  and self.decoder.mode == "AUTO" and not c.tried_legacy
                  and c.open_time > 3.0 and not self.decoder.recent_sync(3.0)):
                # -ft (DMR, YSF, P25) non ha agganciato niente: seconda prova con -fa (D-STAR, NXDN...)
                c.tried_legacy = True
                self.ev.emit({"t": "decoder", "line": "# nessun sincronismo DMR/YSF/P25: provo D-STAR/NXDN"})
                self.decoder.start("AUTO2")
            elif (c.mode == "AUTO" and c.eff_mode == "AUTO" and self.decoder.running
                  and self.decoder.mode == "AUTO2" and c.tried_legacy and not c.tried_ft
                  and c.open_time > 3.0 and not self.decoder.recent_sync(3.0)):
                # era rimasto in -fa dalla frequenza precedente e qui non aggancia: prova -ft (DMR, YSF, P25)
                c.tried_ft = True
                self.ev.emit({"t": "decoder", "line": "# nessun sincronismo D-STAR/NXDN: provo DMR/YSF/P25"})
                self.decoder.start("AUTO")
            elif c.eff_mode != c.mode and c.open_time > 3.0 and not self.decoder.recent_sync(3.0):
                self.ev.emit({"t": "decoder", "line": f"# nessun sincronismo {c.eff_mode}: provo AUTO"})
                self.store.forget_mode(c.freq)
                c.eff_mode = "AUTO"
                self.decoder.start("AUTO")

        if c.mode == "AM":
            # demodulazione d'inviluppo con controllo automatico del guadagno
            env = np.abs(c.am_ch.process(y)).astype(np.float32)
            m = float(env.mean()) + 1e-9
            c.am_dc = m if c.am_dc is None else 0.8 * c.am_dc + 0.2 * m
            audio = c.hp.process(c.aud.process(env / c.am_dc - 1.0))
            # volume costante anche con modulazione scarsa (gli aerei modulano spesso al 30%):
            # sale in fretta, scende piano, guadagno tra 1x e 4x rispetto a prima
            r = float(np.sqrt(np.mean(audio * audio))) + 1e-6
            if c.am_rms is None:
                c.am_rms = r
            else:
                c.am_rms = 0.5 * c.am_rms + 0.5 * r if r > c.am_rms else 0.9 * c.am_rms + 0.1 * r
            gain = float(np.clip(11000.0 / c.am_rms, 18000.0, 72000.0))
        elif c.mode == "CW":
            audio = c.cw.process(y, tone)
            c.morse.process(c.cw.z, gate=is_open)
            gain = 14000.0
        else:
            audio = c.hp.process(c.aud.process(d))
            gain = 60000.0
        analog = c.mode in ANALOG or (c.mode == "AUTO" and not digital)
        if is_open and analog:
            a = audio * (gain * float(lcfg.get("audio_gain", 1.0)))
            if c.mode == "AM":
                a = 30000.0 * np.tanh(a / 30000.0)      # limitatore morbido: niente distorsione sui picchi
            pcm = np.clip(a, -32767, 32767).astype("<i2").tobytes()
            self.ev.audio(16000, pcm)
            if c.fm_call is None:
                c.fm_call = {"uid": f"f{next(self._fm_uid)}", "slot": "0", "start": now, "last": now,
                             "mode": c.mode if c.mode in ("AM", "CW", "APRS") else "FM", "enc": False}
                if c.morse is not None:
                    c.fm_call["cw_mark"] = c.morse.total
                if self.recorder is not None and self.recorder.enabled(fm=True):
                    self.recorder.start(c.fm_call["uid"], now)
            c.fm_call["last"] = now
            if self.recorder is not None:
                self.recorder.write(c.fm_call["uid"], 16000, pcm)
        if c.fm_call and c.morse is not None:
            txt = c.morse.since(c.fm_call.get("cw_mark", 0))
            if txt:
                c.fm_call["cw_text"] = txt[-200:]
        if c.fm_call and (digital or now - c.fm_call["last"] > 1.5):
            self._finish_call(c.fm_call, c.freq, fm=True, discard=digital)
            c.fm_call = None

        # chiamate digitali: chiusura, registro, alias da ignorare
        self._process_calls(now)
        active = self._active_calls(now)
        for a in active:
            if a["ignore"] and a["slot"] in ("0", "1", "2") and a["mode"] not in ANALOG:
                self.decoder.muted_slots.add(a["slot"])
        if self.state == "hold" and active and all(a["ignore"] for a in active):
            self.hold["skip"] = True

        if digital:
            detected = self.decoder.detected
        elif c.mode in ANALOG:
            detected = c.mode
        elif c.open_time > AUTO_WAIT_S and c.mode == "AUTO":
            # nessun sincronismo digitale: probabilmente FM, ma non e' una certezza
            detected = "FM?" if is_open else None
        else:
            detected = None

        if self.state == "hold":
            self._hold_step(now, snr, thr, detected)
        c.last_detected = detected

        # in CW, a squelch aperto, l'S-meter non cade a ogni pausa tra punti e linee
        self._emit_status(snr=c.last_snr if c.mode == "CW" and is_open else snr, open_=is_open, detected=detected)
        if now - self._last_spec > 0.25:
            self._last_spec = now
            self.ev.emit({"t": "spectrum", "center": c.freq + c.offset, "span": LISTEN_FS,
                          "freq": c.freq, "bw": c.bw, "db": dsp.spectrum_db(p).tolist(),
                          "floor": round(10 * np.log10(floor), 1)})

    # --- scansione ----------------------------------------------------------
    def _build_plan(self):
        cfg = self.cfg.all()
        lock = set(cfg["lockout"])
        # frequenze memorizzate da saltare (le prioritarie restano controllate a parte)
        mems = sorted(int(round(m["freq_mhz"] * 1e6)) for m in cfg.get("memories", [])) \
            if cfg["scan"].get("skip_memories") else []

        def memorized(f):
            i = bisect.bisect_left(mems, f - 500)
            return i < len(mems) and mems[i] <= f + 500

        chans, seen = [], set()
        for b in cfg["banks"]:
            if b.get("enabled"):
                for c in bank_channels(b):
                    if c.freq not in seen:
                        seen.add(c.freq)
                        # le frequenze escluse e quelle memorizzate saltate restano nella misura: se lì c'è
                        # una portante forte, i canali a 12,5 kHz sopra e sotto vengono riconosciuti come suo
                        # "trabocco". Togliendole del tutto, lo scanner si fermava proprio accanto a loro
                        c.mute = c.freq in lock or bool(mems and memorized(c.freq))
                        chans.append(c)
        # un canale "di guardia" (solo misurato) oltre ciascun estremo dei banchi: una portante forte appena
        # fuori dal banco non fa più fermare lo scanner sul primo o sull'ultimo canale. Si aggiungono dopo
        # tutti i banchi, così non prendono mai il posto di un canale vero di un altro banco
        for b in cfg["banks"]:
            if b.get("enabled") and b.get("start_mhz") and b.get("end_mhz"):
                step = exact_step(b["step_khz"]) * 1000
                for f in (int(round(b["start_mhz"] * 1e6 - step)), int(round(b["end_mhz"] * 1e6 + step))):
                    if f not in seen:
                        seen.add(f)
                        chans.append(Channel(f, b["bw_khz"] * 1000, b, mute=True))
        chans.sort(key=lambda c: c.freq)
        fs = int(cfg["scan"]["sample_rate"])
        self.plan = build_windows(chans, fs)
        self.plan_fs = fs
        self.win = 0
        # tutti i canali dei banchi, già al loro posto nel grafico anche prima di essere misurati
        self.sweep = {c.freq: 0.0 for c in chans if not c.mute}
        self.sweep_bank = {c.freq: c.bank["name"] for c in chans if not c.mute}
        self.plan_dirty = False
        self.ev.emit({"t": "plan", "channels": len(chans), "windows": len(self.plan)})

    def _scan_step(self):
        if self.plan_dirty or self.plan is None:
            self._build_plan()
        if not self.plan:
            self._error("Nessun canale da scansionare: attiva almeno un banco.")
            self._go_idle()
            return
        fs = self.plan_fs
        if self._prio_due(time.time()):
            hit = self._prio_probe(fs)
            if hit:
                self._start_prio_hold(*hit)
                return
        self._set_fs(fs)
        if self.win >= len(self.plan):
            self.win = 0
        wc, chans, offs, bws = self.plan[self.win]
        self.sdr.center_freq = wc
        if self._read(SCAN_SETTLE) is None:
            return
        x = self._read(SCAN_BLOCK)
        if x is None:
            return
        now = time.time()
        segs = dsp.psd_segments(x, SCAN_NFFT, SCAN_SEGS)
        p = dsp.patch_dc(segs.mean(axis=0))
        floor = dsp.noise_floor(p)
        peak = [ch.bank.get("mode") in PEAK_MODES for ch in chans]
        snrs = dsp.channels_snr(p, fs, offs, bws, floor, peak=peak)
        # segnali a burst (DMR in diretta, dPMR a pacchetti): la media sui 48 ms li attenua fino a 10 dB.
        # Si guarda anche il pezzo da 8 ms più forte, con 2 dB di margine contro i picchi di rumore
        burst = np.max([dsp.channels_snr(dsp.patch_dc(sg), fs, offs, bws, floor, peak=peak) for sg in segs], axis=0)
        snrs = np.maximum(snrs, burst - 2.0)
        scfg = self.cfg.section("scan")
        thr = float(scfg["threshold_db"])
        if now - self._last_spec > 0.25:
            # spettro della porzione di banda che lo scanner sta esaminando (grafico classico)
            self._last_spec = now
            self.ev.emit({"t": "spectrum", "center": wc, "span": fs, "freq": None, "bw": None,
                          "thr": thr, "db": dsp.spectrum_db(p).tolist(),
                          "floor": round(10 * np.log10(floor), 1)})
        best = None
        cands = []
        above = snrs >= thr
        for k, (ch, snr) in enumerate(zip(chans, snrs)):
            snr = float(snr)
            if ch.mute:
                continue            # misurato solo per i vicini
            self.sweep[ch.freq] = snr
            self.sweep_bank[ch.freq] = ch.bank["name"]
            if not above[k]:
                continue
            # canali adiacenti: un vicino più forte "trabocca" nel canale e lì vale solo il più forte,
            # salvo che il più debole sia chiaramente un segnale a sé: sopra soglia anche nella metà
            # lontana dal vicino e separato da lui da una "valle" di almeno 6 dB
            masked = False
            # vicini cercati per frequenza (non per posizione nell'elenco): con banchi sovrapposti a griglie
            # diverse (PMR446 a 6,25 kHz dalla griglia UHF, banchi a 5 o 6,25 kHz) lo stesso segnale cade su
            # più canali vicini e va contato una volta sola
            for j in self._near(chans, k):
                if snrs[j] <= snr:
                    continue
                df = abs(chans[j].freq - ch.freq)
                span = max(ch.bw, chans[j].bw)
                if df < 0.75 * span or snrs[j] - snr >= 25.0:
                    masked = True       # più vicino di un canale: è lo stesso segnale; o il vicino è enorme
                    break
                side = -1 if chans[j].freq > ch.freq else 1
                far = dsp.half_snr(p, fs, offs[k], bws[k], floor, side)
                near = dsp.half_snr(p, fs, offs[k], bws[k], floor, -side)
                valley = dsp.valley_snr(p, fs, offs[k], offs[j], floor)
                # un segnale vero e separato: sopra soglia anche lontano dal vicino, piatto sul suo canale
                # e con una "valle" tra i due
                if not (far >= thr and far >= near - 4.0 and snr - valley >= 6.0):
                    masked = True
                    break
            if masked:
                continue
            cands.append((k, ch, snr))

        # verifica: i candidati si rimisurano con la chiavetta sintonizzata altrove (centro spostato di
        # circa un terzo della banda). Un segnale vero resta dov'è; immagini (la "copia speculare" di un
        # segnale forte), spurie del quarzo e prodotti d'intermodulazione si spostano o spariscono.
        # Così non si registrano portanti inesistenti né si ascolta la stessa cosa su due frequenze.
        if cands:
            real = self._verify(wc, fs, offs, bws, chans, cands, thr, now)
            for k, ch, snr in cands:
                if not real.get(k):
                    self.sweep[ch.freq] = min(self.sweep.get(ch.freq, snr), thr - 1.0)
                    continue
                skipped = self.temp_skip.get(ch.freq, 0) > now
                if self._needs_confirm(ch.bank) and now - self.dig_ok.get(ch.freq, 0) > 600:
                    # digitale da confermare: nel registro solo dopo il sincronismo del decoder
                    if ch.bank.get("listen") and not skipped and (best is None or snr > best[0]):
                        best = (snr, ch, None)
                    continue
                sid, new = self.store.log_hit(ch.freq, ch.bank["name"], snr, now, scfg["session_gap_s"])
                if new:
                    self.ev.emit({"t": "hit", "id": sid, "freq": ch.freq, "bank": ch.bank["name"],
                                  "snr": round(snr, 1), "ts": now})
                if ch.bank.get("listen") and not skipped and (best is None or snr > best[0]):
                    best = (snr, ch, sid)

        self.win += 1
        if self.win >= len(self.plan):
            self.win = 0
            self.sweep_count += 1
        # panoramica: anche a passata non finita (ogni ~1,5 s), così il grafico compare subito
        if self.sweep and now - self._last_sweep > 1.5:
            self._last_sweep = now
            self._emit_sweep(thr)
        self._emit_status(scan_freq=wc)
        if best:
            self._start_hold(*best)

    @staticmethod
    def _near(chans, k):
        """Indici dei canali entro la larghezza di canale (la maggiore dei due) da chans[k]."""
        f, out = chans[k].freq, []
        for step in (-1, 1):
            j = k + step
            while 0 <= j < len(chans) and abs(chans[j].freq - f) <= max(chans[k].bw, chans[j].bw):
                out.append(j)
                j += step
        return out

    def _measure(self, fs, offs, bws, peak):
        """Una lettura di scansione: SNR dei canali (media sui 48 ms e pezzo da 8 ms più forte)."""
        if self._read(SCAN_SETTLE) is None:
            return None
        x = self._read(SCAN_BLOCK)
        if x is None:
            return None
        segs = dsp.psd_segments(x, SCAN_NFFT, SCAN_SEGS)
        p = dsp.patch_dc(segs.mean(axis=0))
        floor = dsp.noise_floor(p)
        snrs = dsp.channels_snr(p, fs, offs, bws, floor, peak=peak)
        burst = np.max([dsp.channels_snr(dsp.patch_dc(sg), fs, offs, bws, floor, peak=peak) for sg in segs], axis=0)
        return np.maximum(snrs, burst - 2.0)

    def _verify(self, wc, fs, offs, bws, chans, cands, thr, now):
        """Conferma dei candidati con una seconda lettura a sintonia spostata. Esito in cache per 5 s."""
        cache = self._verified
        for f in [f for f, (t, _ok) in cache.items() if now - t > 5.0]:
            del cache[f]
        res, todo = {}, []
        for k, ch, _snr in cands:
            if ch.freq in cache:
                res[k] = cache[ch.freq][1]
            else:
                todo.append(k)
        usable = fs * 0.375 - 10_000
        for sign in (1, -1):
            group = [k for k in todo if (offs[k] > 0) == (sign > 0) and k not in res]
            if not group:
                continue
            for frac in (0.30, 0.22):
                delta = sign * fs * frac
                o2 = [offs[k] - delta for k in group]
                if all(abs(o) <= usable and abs(o) >= 2 * bws[k] for o, k in zip(o2, group)):
                    break
            self.sdr.center_freq = int(wc + delta)
            snr2 = self._measure(fs, o2, [bws[k] for k in group],
                                 [chans[k].bank.get("mode") in PEAK_MODES for k in group])
            for i, k in enumerate(group):
                ok = snr2 is not None and float(snr2[i]) >= thr - 3.0
                res[k] = ok
                cache[chans[k].freq] = (now, ok)
        return res

    # --- hold: ascolto automatico su un segnale trovato -------------------
    # --- scansione delle memorie -------------------------------------------
    def _memscan_list(self):
        """Memorie da scorrere, in ordine alfabetico, senza quelle escluse dalla scansione."""
        return sorted((m for m in self.cfg.section("memories") if m.get("scan", True)),
                      key=lambda m: (str(m.get("name", "")).casefold(), float(m.get("freq_mhz", 0))))

    def _start_memscan(self):
        mems = self._memscan_list()
        if not mems:
            self._error("Nessuna memoria da scansionare: sono tutte escluse o non ce ne sono.")
            return
        if not self._open():
            return
        self.want_scan = False
        if self.hold:
            self._end_hold(resume=False)
        self._stop_listen()
        self.mscan = {"list": mems, "i": -1, "cur": None, "paused": False, "skip": False}
        self.state = "memscan"
        self._memscan_next(time.time())

    def _memscan_next(self, now):
        ms = self.mscan
        # l'elenco si rilegge a ogni passo: una memoria esclusa o aggiunta conta subito
        cur_id = ms["cur"]["id"] if ms.get("cur") else None
        fresh = self._memscan_list()
        if fresh:
            ids = [m["id"] for m in fresh]
            if cur_id in ids:
                ms["i"] = ids.index(cur_id)
            elif cur_id is not None:
                # la memoria corrente è stata esclusa: riparte dalla prima che la segue in ordine
                key = (str(ms["cur"].get("name", "")).casefold(), float(ms["cur"].get("freq_mhz", 0)))
                after = [i for i, m in enumerate(fresh)
                         if (str(m.get("name", "")).casefold(), float(m.get("freq_mhz", 0))) > key]
                ms["i"] = (after[0] if after else 0) - 1
            ms["list"] = fresh
        ms["i"] = (ms["i"] + 1) % len(ms["list"])
        m = ms["cur"] = ms["list"][ms["i"]]
        ms.update(t0=now, sig_start=None, last_open=None, sid=None, touch=0.0, skip=False, mode=None)
        self._setup_listen(int(round(float(m["freq_mhz"]) * 1e6)), m.get("mode", "FM"),
                           float(m.get("bw_khz", 12.5)) * 1000)

    def _memscan_step(self):
        ms, c = self.mscan, self.chain
        if not ms or c is None:
            return
        now = time.time()
        cfg = self.cfg.section("memscan")
        dwell, resume = float(cfg.get("dwell_s", 30) or 0), float(cfg.get("resume_s", 3) or 0)
        if getattr(c, "is_open", False):
            if ms["sig_start"] is None:
                ms["sig_start"] = now
            ms["last_open"] = now
            if now - ms["touch"] > 1.0:     # nel registro, come le soste dello scanner
                ms["touch"] = now
                sid, _ = self.store.log_hit(c.freq, "Memorie", c.last_snr, now, 8.0)
                if sid != ms["sid"]:
                    ms["sid"] = sid
                    self.store.set_info(sid, listened=True)
            det = getattr(c, "last_detected", None)
            if det and det != ms["mode"] and ms["sid"]:
                ms["mode"] = det
                self.store.set_info(ms["sid"], mode=det)
        if ms["skip"]:
            self._memscan_next(now)
        elif ms["paused"]:
            return
        elif ms["sig_start"] is None:
            # niente segnale: breve ascolto (più lungo nei modi digitali) e si passa oltre
            # (in CW di più: tra una parola e l'altra la portante manca anche per un secondo)
            if now - ms["t0"] > (1.5 if c.mode == "CW" else 0.5 if c.mode in ANALOG else 0.8):
                self._memscan_next(now)
        elif now - ms["last_open"] > resume or (dwell > 0 and now - ms["sig_start"] > dwell):
            self._memscan_next(now)

    def _emit_sweep(self, thr):
        items = sorted(self.sweep.items())
        # tratti del grafico per banco: [nome, primo indice, numero di canali]; se due banchi si
        # sovrappongono (es. Air Mil fino a 400 e UHF da 380) il primo finisce dove inizia il secondo
        first = {}
        for i, (f, _) in enumerate(items):
            first.setdefault(self.sweep_bank.get(f, ""), i)
        starts = sorted((i, name) for name, i in first.items())
        banks = [[name, i, (starts[k + 1][0] if k + 1 < len(starts) else len(items)) - i]
                 for k, (i, name) in enumerate(starts)]
        msg = {"t": "sweep", "freqs": [f for f, _ in items], "banks": banks,
               "snr": [round(v, 1) for _, v in items], "thr": thr,
               "count": max(1, self.sweep_count + (1 if self.win else 0))}
        self.last_sweep_msg = msg       # inviata anche ai browser che si collegano dopo
        self.ev.emit(msg)

    def _needs_confirm(self, bank):
        """Banchi digitali (DMR, NXDN, D-STAR...): un segnale vale solo se il decoder ne trova il
        sincronismo. In AUTO solo con l'opzione «solo digitali confermati»."""
        m = bank.get("mode")
        if m in ANALOG or bank.get("prio"):
            return False
        if m == "AUTO":
            return bool(self.cfg.section("scan").get("digital_only", False))
        return True

    def _confirm_hold(self, now):
        h = self.hold
        if not h or not h.get("pending"):
            return
        ch = h["ch"]
        sid, new = self.store.log_hit(ch.freq, ch.bank["name"], h["snr"], h["start"],
                                      self.cfg.section("scan")["session_gap_s"])
        h["sid"], h["pending"] = sid, False
        self.dig_ok[ch.freq] = now
        self.store.set_info(sid, listened=True)
        if new:
            self.ev.emit({"t": "hit", "id": sid, "freq": ch.freq, "bank": ch.bank["name"],
                          "snr": round(h["snr"], 1), "ts": h["start"]})

    def _start_hold(self, snr, ch, sid):
        now = time.time()
        self.hold = {"ch": ch, "sid": sid, "start": now, "last": now, "skip": False, "snr": snr,
                     "info_ver": -1, "mode": None, "touch": 0.0, "reason": None,
                     "pending": sid is None and self._needs_confirm(ch.bank)}
        self._setup_listen(ch.freq, ch.bank["mode"], ch.bw)
        self.state = "hold"
        if sid is not None:
            self.store.set_info(sid, listened=True)
        self.ev.emit({"t": "hold", "freq": ch.freq, "bank": ch.bank["name"], "snr": round(snr, 1)})

    def _hold_step(self, now, snr, thr, detected):
        h = self.hold
        ch = h["ch"]
        scfg = self.cfg.section("scan")
        if h.get("pending"):
            if self.decoder.recent_sync(1.5) or self.decoder.calls:
                self._confirm_hold(now)             # sincronismo trovato: segnale digitale vero
            elif now - h["start"] > max(8.0, float(scfg.get("confirm_s", 8.0))):
                # nessun sincronismo: immagine, trabocco, spuria o segnale non decodificabile.
                # Non entra nel registro e non si riprova per qualche minuto
                self.temp_skip[ch.freq] = now + float(scfg.get("ghost_skip_s", 180.0))
                self._end_hold()
                return
            else:
                return
        # segnale presente: sopra soglia oppure il decoder sta ancora agganciando un digitale
        # (nelle evanescenze il livello scende ma la chiamata continua: non si salta via a metà)
        if snr >= thr - 3.0 or self.decoder.recent_sync(1.0) or self.decoder.calls:
            h["last"] = now
            if now - h["touch"] > 1.0:
                h["touch"] = now
                self.store.touch(ch.freq, snr, now)
        if detected and detected != h["mode"]:
            h["mode"] = detected
            self.store.set_info(h["sid"], mode=detected)
        if self.decoder.running and self.decoder.info_ver != h["info_ver"]:
            h["info_ver"] = self.decoder.info_ver
            info = dict(self.decoder.info)
            if info:
                self.store.set_info(h["sid"], info=info)
        if (not ch.bank.get("prio") and not h.get("paused") and self._prio_due(now)
                and (scfg.get("priority_in_hold") or now - h["last"] >= 0.8)):
            # a squelch chiuso (tra un passaggio e l'altro) il controllo non si sente
            hit = self._prio_probe(int(scfg["sample_rate"]), exclude=ch.freq)
            if hit:
                self._end_hold()
                self._start_prio_hold(*hit)
                return
            self._listen_retune()
        if h["skip"]:
            self.temp_skip[ch.freq] = now + float(scfg["skip_s"])
            self._end_hold()
        elif h.get("paused"):
            h["last"] = now                 # in pausa: resta su questa frequenza finché non si riprende
        elif now - h["start"] > float(scfg["max_hold_s"]):
            self.temp_skip[ch.freq] = now + float(scfg["skip_s"])
            self._end_hold()
        elif now - h["last"] > float(scfg["hang_s"]):
            self._end_hold()

    # --- memorie prioritarie ---------------------------------------------------
    def _prio_channels(self):
        out = []
        for m in self.cfg.section("memories"):
            if m.get("priority"):
                bank = {"name": "⚑ " + m["name"], "mode": m["mode"], "listen": True, "prio": True,
                        "sq": None if m.get("auto_squelch") else float(m.get("squelch_db", 8.0))}
                out.append(Channel(int(round(m["freq_mhz"] * 1e6)), float(m["bw_khz"]) * 1000, bank))
        return out

    def _prio_due(self, now):
        scfg = self.cfg.section("scan")
        if not scfg.get("priority", True) or now < self.prio_next:
            return False
        self.prio_next = now + max(0.5, float(scfg.get("priority_s", 2.0)))
        return any(m.get("priority") for m in self.cfg.section("memories"))

    def _prio_probe(self, fs, exclude=None):
        """Controlla velocemente le memorie prioritarie. Restituisce (snr, canale) della più forte
        attiva, oppure None. Le frequenze vicine si misurano con una sola sintonia."""
        chans = [c for c in self._prio_channels() if c.freq != exclude
                 and self.temp_skip.get(c.freq, 0) <= time.time()]
        if not chans:
            return None
        self._set_fs(fs)
        thr = float(self.cfg.section("scan")["threshold_db"])
        best = None
        for wc, wch, offs, bws in build_windows(chans, fs):
            self.sdr.center_freq = wc
            if self._read(SCAN_SETTLE) is None:
                return None
            x = self._read(SCAN_BLOCK)
            if x is None:
                return None
            p = dsp.patch_dc(dsp.psd(x, SCAN_NFFT))
            floor = dsp.noise_floor(p)
            snrs = dsp.channels_snr(p, fs, offs, bws, floor, peak=[c.bank["mode"] in PEAK_MODES for c in wch])
            for c, snr in zip(wch, snrs):
                snr = float(snr)
                lim = c.bank["sq"] if c.bank["sq"] is not None else thr
                if snr >= max(lim, 3.0) and (best is None or snr > best[0]):
                    best = (snr, c)
        return best

    def _listen_retune(self):
        """Dopo un controllo delle prioritarie torna alla frequenza che si stava ascoltando."""
        c = self.chain
        if c is None or self.sdr is None:
            return
        self._set_fs(SDR_LISTEN_FS)
        self.sdr.center_freq = c.freq + c.offset
        self._async_flush()

    def _start_prio_hold(self, snr, ch):
        now = time.time()
        sid, _new = self.store.log_hit(ch.freq, ch.bank["name"], snr, now,
                                       self.cfg.section("scan")["session_gap_s"])
        self.ev.emit({"t": "info", "msg": f"Priorità: {ch.bank['name'][2:]} ({ch.freq / 1e6:.4f} MHz) attiva"})
        self._start_hold(snr, ch, sid)

    def _end_hold(self, resume=True):
        self._stop_listen()
        self.hold = None
        if resume:
            self.state = "scan"
            self.ev.emit({"t": "resume"})
        # pulizia dei salti scaduti
        now = time.time()
        self.temp_skip = {f: t for f, t in self.temp_skip.items() if t > now}

    # --- stato verso l'interfaccia ---------------------------------------
    def _emit_status(self, force=False, snr=None, open_=None, detected=None, scan_freq=None):
        now = time.time()
        if not force and now - self._last_status < 0.2:
            return
        self._last_status = now
        s = {"t": "status", "state": self.state, "sweeps": self.sweep_count,
             "device": self.sdr is not None, "sim": self.sim,
             "autoscan": bool(self.cfg.section("general").get("autoscan")),
             "waiting": self.want_scan and self.state == "idle"}
        if self.chain is not None:
            s.update(freq=self.chain.freq, mode=self.chain.mode, bw=self.chain.bw)
        if snr is not None:
            s.update(snr=round(snr, 1), open=bool(open_), detected=detected)
            if self.chain is not None and self.chain.lvl is not None:
                s["dbfs"] = round(self.chain.lvl, 1)
                if getattr(self, "_gain_db", None) is not None:
                    dbm = self.chain.lvl - self._gain_db + self._lvl_cal
                    s.update(dbm=round(dbm), s_unit=dsp.s_unit(dbm), dbm_cal=self._lvl_ok)
        if self.chain is not None:
            s["sq_auto"] = self.chain.sq
            if self._afc_on(self.chain):
                s["afc_hz"] = round(self.chain.afc)
        if self.afc_ppm is not None:
            s["afc_ppm"] = round(self.afc_ppm, 1)
            s["ppm"] = getattr(self, "_applied_ppm", 0)
        if scan_freq is not None:
            s["scan_freq"] = scan_freq
        if self.state == "memscan" and self.mscan and self.mscan.get("cur"):
            ms = self.mscan
            s["memscan"] = {"name": ms["cur"].get("name", ""), "i": ms["i"] + 1, "n": len(ms["list"]),
                            "paused": bool(ms.get("paused"))}
            s["bank"] = "Memorie"
        if self.hold:
            s.update(bank=self.hold["ch"].bank["name"], hold_s=round(now - self.hold["start"], 1),
                     paused=bool(self.hold.get("paused")), confirming=bool(self.hold.get("pending")))
        if self.decoder.running:
            s["decoder"] = self.decoder.snapshot()
        if self.chain is not None:
            s["eff_mode"] = self.chain.eff_mode
            if self.chain.morse is not None:
                s["cw"] = dict(self.chain.morse.snapshot(),
                               tone_hz=None if self.chain.cw.f is None else round(self.chain.cw.f))
            s["calls"] = self._active_calls(now)
        s["skipped"] = sorted(f for f, t in self.temp_skip.items() if t > now)
        if self.sim and self.sdr is not None:
            s["sim_lost_s"] = round(getattr(self.sdr, "lost_s", 0.0), 2)
        if self.async_drops:
            s["async_drops"] = self.async_drops
        if self.state == "acars":
            s["acars"] = self.acars.snapshot()
        if self.state == "adsb":
            s["adsb"] = self.adsb.status()
        if self.state == "sonde" and self.sonde is not None:
            s["sonde"] = {"running": self.sonde.running(), "count": len(self.sonde.sondes)}
        if self.state == "dab":
            s["dab"] = self.dab.snapshot()
        self.status = s
        self.ev.emit(s)
__SPECTRA_FINE_FILE__

cat > rtlrx/auth.py <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

cat > rtlrx/tls.py <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

cat > rtlrx/sonde.py <<'__SPECTRA_FINE_FILE__'
"""Radiosonde meteo con radiosonde_auto_rx (github.com/projecthorus/radiosonde_auto_rx).

Spectra libera la chiavetta e avvia auto_rx, che cerca da solo le sonde in tutta la banda 400-406 MHz
(Vaisala RS41/RS92, Graw DFM, Meteomodem M10/M20, iMet, LMS6, Meisei e altre), le decodifica e manda
ogni pacchetto a Spectra via UDP (messaggi PAYLOAD_SUMMARY, solo sul Raspberry: 127.0.0.1).
Spectra tiene l'elenco delle sonde ricevute, con l'ultima posizione e la quota massima.

auto_rx ha anche una propria pagina con la mappa (porta 5000), raggiungibile dal link nella scheda.
L'invio a SondeHub resta spento, salvo scelta esplicita.
"""
import json
import logging
import math
import os
import signal
import socket
import subprocess
import threading
import time

log = logging.getLogger("rtlrx.sonde")

AUTORX_DIR = os.environ.get("SPECTRA_AUTORX", "/opt/radiosonde_auto_rx/auto_rx")
AUTORX_PY = os.environ.get("SPECTRA_AUTORX_PY", "/opt/radiosonde_auto_rx/venv/bin/python")
UDP_PORT = 55673
WEB_PORT = 5000

# valori che Spectra imposta nel file di configurazione di auto_rx; tutto il resto viene dall'esempio
# station.cfg.example della versione installata, così il file resta sempre compatibile
OVERRIDES = {
    "sdr": {"sdr_type": "RTLSDR", "sdr_quantity": "1"},
    "search_params": {"rx_timeout": "180"},
    "location": {"gpsd_enabled": "False"},
    "aprs": {"aprs_enabled": "False", "station_beacon_enabled": "False"},
    "oziplotter": {"payload_summary_enabled": "True", "payload_summary_host": "127.0.0.1"},
    "email": {"email_enabled": "False"},
    "apprise": {"apprise_enabled": "False"},
    "mqtt": {"mqtt_enabled": "False"},
    "rotator": {"rotator_enabled": "False"},
    "logging": {"per_sonde_log": "False", "save_system_log": "False", "enable_debug_logging": "False"},
    "web": {"web_host": "0.0.0.0", "web_control": "False"},
}


def distance_km(lat1, lon1, lat2, lon2):
    r = 6371.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(min(1.0, a)))


class SondeRunner:
    def __init__(self, config, events, data_dir):
        self.cfg = config
        self.ev = events
        self.dir = os.path.join(data_dir, "radiosonde")
        os.makedirs(self.dir, exist_ok=True)
        self.proc = None
        self.started_at = 0.0
        self.sondes = {}            # numero di serie -> dati
        self.lock = threading.Lock()
        self.last_lines = []
        self._restart_at = 0.0
        self._load()
        threading.Thread(target=self._udp_loop, daemon=True, name="sonde-udp").start()

    # --- archivio delle sonde ricevute (ultime 48 ore) -------------------------
    def _path(self):
        return os.path.join(self.dir, "sonde.json")

    def _load(self):
        try:
            with open(self._path(), encoding="utf-8") as f:
                data = json.load(f)
            cut = time.time() - 48 * 3600
            self.sondes = {k: v for k, v in data.items() if v.get("last", 0) >= cut}
        except (OSError, ValueError):
            self.sondes = {}

    def _save(self):
        try:
            tmp = self._path() + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self.sondes, f)
            os.replace(tmp, self._path())
        except OSError as e:
            log.warning("radiosonde: archivio non salvato: %s", e)

    def clear(self):
        with self.lock:
            self.sondes = {}
            self._save()

    # --- auto_rx ---------------------------------------------------------------
    def available(self):
        return os.path.exists(os.path.join(AUTORX_DIR, "auto_rx.py")) and os.path.exists(AUTORX_PY) \
            and os.path.exists(os.path.join(AUTORX_DIR, "rs41mod"))

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def _write_cfg(self):
        import configparser
        sc = self.cfg.section("sonde")
        d = self.cfg.section("device")
        g = d.get("gain", "auto")
        cp = configparser.RawConfigParser()
        cp.optionxform = str                      # chiavi come nell'originale
        cp.read(os.path.join(AUTORX_DIR, "station.cfg.example"), encoding="utf-8")
        values = {k: dict(v) for k, v in OVERRIDES.items()}
        values.setdefault("sdr_1", {}).update(device_idx=str(int(d.get("index", 0) or 0)),
                                             ppm=str(int(d.get("ppm", 0) or 0)),
                                             gain="-1" if str(g).lower() == "auto" else str(float(g)), bias="False")
        values["search_params"].update(min_freq=str(float(sc.get("min_mhz", 400.05))),
                                       max_freq=str(float(sc.get("max_mhz", 406.0))))
        values["location"].update(station_lat=str(float(sc.get("lat", 0) or 0)),
                                  station_lon=str(float(sc.get("lon", 0) or 0)),
                                  station_alt=str(float(sc.get("alt", 0) or 0)))
        values.setdefault("habitat", {}).update(
            uploader_callsign=(sc.get("callsign") or "").strip() or "SPECTRA",
            upload_listener_position="True" if sc.get("share_position") else "False")
        values.setdefault("sondehub", {})["sondehub_enabled"] = "True" if sc.get("sondehub") else "False"
        values["oziplotter"]["payload_summary_port"] = str(UDP_PORT)
        values["web"]["web_port"] = str(WEB_PORT)
        # con la password "none" auto_rx lascerebbe a chiunque i comandi dalla sua pagina: una password a caso
        # li disattiva, e la mappa resta solo da guardare
        import secrets
        values["web"]["web_password"] = secrets.token_hex(12)
        for sec, kv in values.items():
            if not cp.has_section(sec):
                cp.add_section(sec)
            for k, v in kv.items():
                cp.set(sec, k, v)
        path = os.path.join(self.dir, "station.cfg")
        with open(path, "w", encoding="utf-8") as f:
            f.write("# scritto da Spectra a ogni avvio della ricerca: le modifiche si fanno dalla pagina di Spectra\n")
            cp.write(f)
        os.makedirs(os.path.join(self.dir, "log"), exist_ok=True)
        return path

    def start(self):
        if self.running():
            return True
        if not self.available():
            self.ev.emit({"t": "error", "msg": "radiosonde_auto_rx non è installato: completa da SSH con "
                          "bash ~/install-spectra.sh (installa il decoder delle radiosonde)."})
            return False
        cfgp = self._write_cfg()
        args = [AUTORX_PY, "auto_rx.py", "-c", cfgp, "-l", os.path.join(self.dir, "log")]
        try:
            # nuovo gruppo di processi: auto_rx avvia rtl_power e rtl_fm, che vanno fermati con lui
            self.proc = subprocess.Popen(args, cwd=AUTORX_DIR, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                         stderr=subprocess.STDOUT, text=True, bufsize=1, start_new_session=True)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Radiosonde: avvio non riuscito ({e})"})
            self.proc = None
            return False
        self.started_at = time.time()
        threading.Thread(target=self._read, args=(self.proc,), daemon=True, name="sonde-out").start()
        log.info("radiosonde: auto_rx avviato (%s-%s MHz)", self.cfg.section("sonde").get("min_mhz"),
                 self.cfg.section("sonde").get("max_mhz"))
        return True

    def stop(self):
        p = self.proc
        self.proc = None
        if p is None:
            return
        try:
            os.killpg(p.pid, signal.SIGINT)         # auto_rx si chiude in modo ordinato con Ctrl+C
            p.wait(timeout=8)
        except (OSError, subprocess.TimeoutExpired):
            try:
                os.killpg(p.pid, signal.SIGKILL)
                p.wait(timeout=3)
            except (OSError, subprocess.TimeoutExpired):
                pass
        with self.lock:
            self._save()

    def watchdog(self):
        """Se auto_rx si ferma da solo, riparte dopo 10 s."""
        if self.proc is not None and self.proc.poll() is not None:
            code = self.proc.returncode
            self.proc = None
            self.ev.emit({"t": "error", "msg": f"Radiosonde: auto_rx si è fermato (codice {code}), riparto tra 10 s"})
            self._restart_at = time.time() + 10
        if self.proc is None and self._restart_at and time.time() >= self._restart_at:
            self._restart_at = 0.0
            self.start()

    def _read(self, proc):
        for line in proc.stdout:
            line = line.rstrip()
            if not line:
                continue
            self.last_lines = (self.last_lines + [line])[-40:]
            if "ERROR" in line or "Scanning" in line or "Detected" in line or "Decoder" in line:
                self.ev.emit({"t": "sonde_log", "line": line[-200:]})

    # --- telemetria da auto_rx ---------------------------------------------------
    def _udp_loop(self):
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            sock.bind(("127.0.0.1", UDP_PORT))
        except OSError as e:
            log.warning("radiosonde: porta UDP %s non disponibile: %s", UDP_PORT, e)
            return
        while True:
            try:
                data, _ = sock.recvfrom(65536)
                self.handle(json.loads(data.decode("utf-8", "replace")))
            except (ValueError, OSError):
                continue
            except Exception:  # noqa: BLE001
                log.exception("radiosonde: pacchetto scartato")

    def handle(self, m):
        if m.get("type") != "PAYLOAD_SUMMARY" or not m.get("callsign"):
            return
        now = time.time()
        sid = str(m["callsign"])[:24]

        def num(k):
            v = m.get(k)
            if not isinstance(v, (int, float)) or isinstance(v, bool):
                return None
            if k in ("speed", "heading") and v < 0:      # -1 = non disponibile
                return None
            return round(float(v), 5 if k in ("latitude", "longitude") else 1)
        lat, lon, alt = num("latitude"), num("longitude"), num("altitude")
        freq = m.get("freq")
        try:
            freq = round(float(str(freq).split()[0]), 3)
        except (TypeError, ValueError):
            freq = None
        s = self.cfg.section("sonde")
        with self.lock:
            o = self.sondes.get(sid)
            new = o is None
            if new:
                o = self.sondes[sid] = {"id": sid, "first": now, "max_alt": alt or 0, "track": []}
            o.update(last=now, model=str(m.get("model") or o.get("model") or "")[:16], freq=freq or o.get("freq"),
                     lat=lat, lon=lon, alt=alt, vel_v=num("vel_v"), speed=num("speed"),
                     temp=num("temp"), humidity=num("humidity"), pressure=num("pressure"),
                     sats=m.get("sats"), batt=num("batt"), snr=num("snr"), frame=m.get("frame"),
                     time=str(m.get("time") or "")[:8])
            if alt is not None and alt > (o.get("max_alt") or 0):
                o["max_alt"] = alt
            if lat is not None and lon is not None:
                tr = o["track"]
                if not tr or now - tr[-1][3] >= 30:          # un punto ogni 30 s
                    tr.append([lat, lon, alt, round(now)])
                    del tr[:-400]
                hl, ho = float(s.get("lat", 0) or 0), float(s.get("lon", 0) or 0)
                o["dist_km"] = round(distance_km(hl, ho, lat, lon), 1) if (hl or ho) else None
            if new or now - getattr(self, "_saved_at", 0) > 60:
                self._save()
                self._saved_at = now
            snap = self._public(o)
        if new:
            self.ev.emit({"t": "info", "msg": f"Radiosonda {snap['model']} {sid} su {snap.get('freq') or '?'} MHz"})
        self.ev.emit({"t": "sonde", "sonde": snap})

    @staticmethod
    def _public(o):
        return {k: v for k, v in o.items() if k != "track"}

    def snapshot(self):
        with self.lock:
            lst = sorted((self._public(o) for o in self.sondes.values()), key=lambda x: -x.get("last", 0))
        return {"running": self.running(), "available": self.available(), "since": self.started_at,
                "sondes": lst, "web_port": WEB_PORT, "log": self.last_lines[-8:]}

    def track(self, sid):
        with self.lock:
            o = self.sondes.get(sid)
            return list(o["track"]) if o else []
__SPECTRA_FINE_FILE__

cat > rtlrx/aprs.py <<'__SPECTRA_FINE_FILE__'
"""APRS a 1200 baud: l'audio FM (discriminatore a 48 kHz) va a Dire Wolf, che decodifica
l'AFSK; qui si leggono i pacchetti che stampa, si interpretano (posizioni, Mic-E, oggetti,
messaggi, stato, meteo) e si tiene l'elenco delle stazioni sentite. Solo ricezione:
Dire Wolf non ha uscita audio, quindi non può trasmettere."""
import json
import logging
import math
import os
import queue
import re
import shutil
import subprocess
import threading
import time

log = logging.getLogger("rtlrx.aprs")

KEEP_S = 48 * 3600
MAX_PACKETS = 500

DW_CONF = """# creato da Spectra: solo ricezione, nessuna porta di rete
ACHANNELS 1
ADEVICE null null
CHANNEL 0
MYCALL N0CALL
MODEM 1200
AGWPORT 0
KISSPORT 0
"""

PKT_RX = re.compile(r"^\[\d+[^\]]*\]\s+([A-Z0-9-]{1,9})>([^:]+):(.*)$", re.I)
LEVEL_RX = re.compile(r"audio level = (\d+)")
HEX_RX = re.compile(r"<0x([0-9a-fA-F]{2})>")

TYPES = {"!": "posizione", "=": "posizione", "/": "posizione", "@": "posizione",
         "`": "Mic-E", "'": "Mic-E", "\x1c": "Mic-E", "\x1d": "Mic-E",
         ";": "oggetto", ")": "item", ":": "messaggio", ">": "stato", "_": "meteo",
         "T": "telemetria", "<": "capacità", "?": "richiesta", "$": "GPS grezzo", "}": "terze parti"}


def _b91(s):
    v = 0
    for ch in s:
        v = v * 91 + (ord(ch) - 33)
    return v


def _uncompressed(s):
    """'4153.40N/01229.50E>' -> (lat, lon, simbolo, resto) oppure None."""
    m = re.match(r"(\d{2})([\d ]{2}\.[\d ]{2})([NS])(.)(\d{3})([\d ]{2}\.[\d ]{2})([EW])(.)", s)
    if not m:
        return None
    try:
        lat = int(m.group(1)) + float(m.group(2).replace(" ", "0")) / 60
        lon = int(m.group(5)) + float(m.group(6).replace(" ", "0")) / 60
    except ValueError:
        return None
    if m.group(3) == "S":
        lat = -lat
    if m.group(7) == "W":
        lon = -lon
    return lat, lon, m.group(4) + m.group(8), s[m.end():]


def _compressed(s):
    if len(s) < 13 or not (s[0] in "/\\" or "A" <= s[0] <= "Z" or "a" <= s[0] <= "j"):
        return None
    if any(not 33 <= ord(c) <= 124 for c in s[1:9]):
        return None
    lat = 90 - _b91(s[1:5]) / 380926.0
    lon = -180 + _b91(s[5:9]) / 190463.0
    return lat, lon, s[0] + s[9], s[13:]


def _position(s):
    return _uncompressed(s) or _compressed(s)


def _mic_e(dest, info):
    """Mic-E: latitudine nel campo destinatario, longitudine nei primi byte dell'info."""
    d = dest.split("-")[0]
    if len(d) < 6 or len(info) < 9:
        return None
    digs, north, off, west = [], False, 0, False
    for i, ch in enumerate(d[:6]):
        if "0" <= ch <= "9":
            n = ord(ch) - 48
        elif "A" <= ch <= "J":
            n = ord(ch) - 65
        elif "P" <= ch <= "Y":
            n = ord(ch) - 80
        elif ch in "KLZ":
            n = 0
        else:
            return None
        digs.append(n)
        cust = "P" <= ch <= "Z"
        if i == 3:
            north = cust
        elif i == 4:
            off = 100 if cust else 0
        elif i == 5:
            west = cust
    lat = digs[0] * 10 + digs[1] + (digs[2] * 10 + digs[3] + (digs[4] * 10 + digs[5]) / 100) / 60
    if not north:
        lat = -lat
    b = [ord(c) - 28 for c in info[1:4]]
    deg = b[0] + off
    if 180 <= deg <= 189:
        deg -= 80
    elif 190 <= deg <= 199:
        deg -= 190
    mins = b[1] - 60 if b[1] >= 60 else b[1]
    lon = deg + (mins + b[2] / 100) / 60
    if west:
        lon = -lon
    sp = (ord(info[4]) - 28) * 10 + (ord(info[5]) - 28) // 10
    if sp >= 800:
        sp -= 800
    sym = info[8] + info[7] if len(info) > 8 else ""
    comment = info[9:]
    # il commento Mic-E può iniziare con l'altitudine ("xxx}") o con i caratteri del modello
    m = re.match(r"(.{3})\}", comment)
    alt = None
    if m and all(33 <= ord(c) <= 123 for c in m.group(1)):
        alt = _b91(m.group(1)) - 10000
        comment = comment[4:]
    comment = comment.lstrip(">]`'")
    if comment[-2:] in ("_\"", "_%", "_)", "_(", "_#", "_$", "_ ") or comment.endswith("="):
        comment = comment[:-2] if not comment.endswith("=") else comment[:-1]
    return {"lat": lat, "lon": lon, "sym": sym, "comment": comment.strip(),
            "speed_kmh": round(sp * 1.852) if sp else None, "alt_m": alt}


def parse(src, rest, info):
    """Interpreta un pacchetto APRS. rest = 'DEST,DIGI1,DIGI2*'."""
    parts = rest.split(",")
    dest, path = parts[0], parts[1:]
    p = {"src": src, "dest": dest, "path": ",".join(path), "info": info, "t": time.time()}
    if not info:
        p["type"] = "vuoto"
        return p
    dt = info[0]
    p["type"] = TYPES.get(dt, "altro")
    body = info[1:]
    pos = None
    try:
        if dt in "!=":
            pos = _position(body)
        elif dt in "/@":
            pos = _position(body[7:])
        elif dt in "`'\x1c\x1d":
            m = _mic_e(dest, info)
            if m:
                p.update(m)
        elif dt == ";" and len(body) >= 17:
            p["object"] = body[:9].strip()
            p["killed"] = body[9] == "_"
            pos = _position(body[17:])
        elif dt == ")":
            m = re.match(r"([^!_]{3,9})([!_])(.*)", body)
            if m:
                p["object"] = m.group(1).strip()
                pos = _position(m.group(3))
        elif dt == ":" and len(body) >= 10 and body[9] == ":":
            p["msg_to"] = body[:9].strip()
            text = body[10:]
            m = re.search(r"\{(\w{1,5})\}?$", text)
            if m:
                p["msg_id"] = m.group(1)
                text = text[:m.start()]
            p["text"] = text
            if p["msg_to"].startswith(("BLN", "NWS")):
                p["type"] = "bollettino"
            elif re.match(r"(ack|rej)\w+$", text):
                p["type"] = "conferma"
        elif dt == ">":
            p["comment"] = body
        elif dt == "_":
            p["comment"] = body
        elif dt == "}":
            m = re.match(r"([A-Za-z0-9-]{1,9})>([^:]+):(.*)$", body, re.S)
            if m:
                inner = parse(m.group(1).upper(), m.group(2), m.group(3))
                inner["via_3rd"] = src
                return inner
        else:
            p["comment"] = body
    except (IndexError, ValueError):
        pass
    if pos:
        lat, lon, sym, more = pos
        p.update(lat=lat, lon=lon, sym=sym)
        if sym and sym[1] == "_":
            p["type"] = "meteo"
        m = re.search(r"/A=(-?\d{6})", more)
        if m:
            p["alt_m"] = round(int(m.group(1)) * 0.3048)
            more = more[:m.start()] + more[m.end():]
        cs = re.match(r"(\d{3})/(\d{3})", more)
        if cs and p["type"] != "meteo":
            sp = int(cs.group(2))
            p["speed_kmh"] = round(sp * 1.852) if sp else None
            more = more[7:]
        p["comment"] = more.strip()
    if "lat" in p and not (-90 <= p["lat"] <= 90 and -180 <= p["lon"] <= 180):
        p.pop("lat", None)
        p.pop("lon", None)
    if "lat" in p:
        p["lat"] = round(p["lat"], 5)
        p["lon"] = round(p["lon"], 5)
    return p


def dist_km(lat1, lon1, lat2, lon2):
    r = math.radians
    a = math.sin(r(lat2 - lat1) / 2) ** 2 + math.cos(r(lat1)) * math.cos(r(lat2)) * math.sin(r(lon2 - lon1) / 2) ** 2
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(a)))


class AprsDecoder:
    def __init__(self, config, events, data_dir):
        self.cfg = config
        self.ev = events
        self.dir = data_dir
        self.proc = None
        self.q = None
        self.level = None
        self.lock = threading.Lock()
        self.stations = {}
        self.packets = []
        self.count = 0
        self.freq = None
        self.file = os.path.join(data_dir, "aprs.json")
        self._load()

    # --- archivio -----------------------------------------------------------
    def _load(self):
        try:
            with open(self.file, encoding="utf-8") as f:
                d = json.load(f)
            lim = time.time() - KEEP_S
            self.stations = {k: v for k, v in d.get("stations", {}).items() if v.get("t", 0) > lim}
            self.packets = [p for p in d.get("packets", []) if p.get("t", 0) > lim][-MAX_PACKETS:]
        except (OSError, ValueError):
            pass
        self._dirty = False
        self._saved = time.time()

    def _save(self, force=False):
        if not self._dirty or (not force and time.time() - self._saved < 60):
            return
        try:
            tmp = self.file + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump({"stations": self.stations, "packets": self.packets}, f, ensure_ascii=False)
            os.replace(tmp, self.file)
            self._dirty = False
            self._saved = time.time()
        except OSError as e:
            log.warning("salvataggio APRS non riuscito: %s", e)

    # --- Dire Wolf ------------------------------------------------------------
    @staticmethod
    def available():
        return shutil.which("direwolf") is not None

    @property
    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def start(self, freq=None):
        self.freq = freq
        if self.running:
            return True
        if not self.available():
            self.ev.emit({"t": "error", "msg": "Dire Wolf non è installato: per l'APRS completa l'installazione da SSH."})
            return False
        conf = os.path.join(self.dir, "direwolf.conf")
        try:
            with open(conf, "w") as f:
                f.write(DW_CONF)
            self.proc = subprocess.Popen(
                ["direwolf", "-c", conf, "-r", "48000", "-t", "0", "-q", "d", "-"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                cwd=self.dir, start_new_session=True)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Dire Wolf non si avvia: {e}"})
            self.proc = None
            return False
        self.q = queue.Queue(maxsize=50)
        proc, q = self.proc, self.q
        threading.Thread(target=self._writer, args=(proc, q), daemon=True, name="aprs-in").start()
        threading.Thread(target=self._reader, args=(proc,), daemon=True, name="aprs-out").start()
        self.ev.emit({"t": "aprs_state", "running": True})
        return True

    def stop(self):
        proc, self.proc = self.proc, None
        if self.q is not None:
            try:
                self.q.put_nowait(None)
            except queue.Full:
                pass
            self.q = None
        if proc is not None:
            try:
                proc.terminate()
                proc.wait(timeout=2)
            except (OSError, subprocess.TimeoutExpired):
                try:
                    proc.kill()
                except OSError:
                    pass
            self.ev.emit({"t": "aprs_state", "running": False})
        with self.lock:
            self._save(force=True)

    def feed(self, pcm):
        q = self.q
        if q is None:
            return
        try:
            q.put_nowait(pcm)
        except queue.Full:
            pass        # Dire Wolf in ritardo: meglio perdere un blocco che bloccare la radio

    @staticmethod
    def _writer(proc, q):
        while True:
            b = q.get()
            if b is None or proc.poll() is not None:
                break
            try:
                proc.stdin.write(b)
                proc.stdin.flush()
            except (OSError, ValueError):
                break
        try:
            proc.stdin.close()
        except OSError:
            pass

    def _reader(self, proc):
        for raw in proc.stdout:
            line = raw.decode("latin-1", "replace").rstrip("\r\n")
            m = LEVEL_RX.search(line)
            if m:
                self.level = int(m.group(1))
                continue
            m = PKT_RX.match(line)
            if not m:
                continue
            info = HEX_RX.sub(lambda h: chr(int(h.group(1), 16)), m.group(3)).rstrip("\r\n")
            try:
                self.handle(parse(m.group(1).upper(), m.group(2), info))
            except Exception:  # noqa: BLE001
                log.exception("pacchetto APRS non interpretato: %s", line)

    # --- pacchetti -------------------------------------------------------------
    def handle(self, p):
        p["freq"] = self.freq
        p["level"] = self.level
        home = self.cfg.section("sonde")
        if "lat" in p and (home.get("lat") or home.get("lon")):
            p["dist_km"] = round(dist_km(float(home["lat"]), float(home["lon"]), p["lat"], p["lon"]), 1)
        key = p.get("object") or p["src"]
        with self.lock:
            self.count += 1
            st = self.stations.get(key, {"n": 0, "first": p["t"]})
            st["n"] = st.get("n", 0) + 1
            st.update({k: v for k, v in p.items() if v not in (None, "") and k != "info"})
            st["key"] = key
            st["last_info"] = p["info"]
            if p.get("object"):
                st["by"] = p["src"]
            self.stations[key] = st
            self.packets.append(p)
            del self.packets[:-MAX_PACKETS]
            self._dirty = True
            self._save()
        self.ev.emit({"t": "aprs", "pkt": p, "station": st})

    def snapshot(self):
        lim = time.time() - KEEP_S
        with self.lock:
            st = sorted((s for s in self.stations.values() if s.get("t", 0) > lim), key=lambda s: -s["t"])
            return {"stations": st, "packets": self.packets[-200:], "running": self.running,
                    "available": self.available(), "count": self.count}

    def clear(self):
        with self.lock:
            self.stations, self.packets, self.count = {}, [], 0
            self._dirty = True
            self._save(force=True)
__SPECTRA_FINE_FILE__

cat > rtlrx/health.py <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

cat > rtlrx/sats.py <<'__SPECTRA_FINE_FILE__'
"""Satelliti radioamatoriali: previsione dei passaggi, posizione in cielo e correzione Doppler.

- Elementi orbitali (TLE) del gruppo "amateur" di CelesTrak, aggiornati una volta al giorno.
- Frequenze di discesa dal database SatNOGS (trasmettitori attivi), con un piccolo elenco di riserva.
- Propagazione SGP4 (libreria sgp4), coordinate dalla posizione della stazione (la stessa delle radiosonde).
- Durante l'ascolto la frequenza viene corretta di continuo per l'effetto Doppler (fino a ±10 kHz in UHF).
- Ascolto automatico: all'inizio di un passaggio di un preferito Spectra si sintonizza da solo e, alla fine,
  torna a quello che faceva prima (scansione o fermo).
Solo ricezione."""
import json
import logging
import math
import os
import threading
import time
import urllib.request

import numpy as np

log = logging.getLogger("rtlrx.sats")

# fonte principale: l'elenco curato del progetto Ferrite (satelliti vivi, transponder FM e APRS con salita e
# discesa nelle bande radioamatoriali, toni CTCSS), costruito da CelesTrak e SatNOGS DB, licenza CC BY-SA 4.0
FERRITE_URL = "https://data.ferritefw.dev/satellites/sats.json"
FERRITE_CREDIT = ("Dati dei satelliti: progetto Ferrite (ferritefw.dev), da orbite CelesTrak e transponder "
                  "SatNOGS DB, licenza CC BY-SA 4.0")
TLE_URL = "https://celestrak.org/NORAD/elements/gp.php?GROUP=amateur&FORMAT=tle"
TX_URL = "https://db.satnogs.org/api/transmitters/?format=json"
REFRESH_S = 24 * 3600
C = 299_792_458.0

# riserva se SatNOGS non risponde: satelliti FM ascoltabili con la chiavetta
FALLBACK_TX = {
    25544: [{"f": 145_800_000, "mode": "FM", "desc": "ISS voce e SSTV"},
            {"f": 145_825_000, "mode": "APRS", "desc": "ISS APRS (digipeater)"},
            {"f": 437_800_000, "mode": "FM", "desc": "ISS ripetitore (discesa)"}],
    27607: [{"f": 436_795_000, "mode": "FM", "desc": "SO-50 ripetitore FM"}],
    43678: [{"f": 145_900_000, "mode": "FM", "desc": "PO-101 ripetitore FM"}],
}
DEFAULT_FAVS = [25544, 27607, 43678]

# modi SatNOGS -> modi di Spectra (gli altri si mostrano ma si ascoltano in FM)
MODE_MAP = {"FM": "FM", "AFSK": "APRS", "APRS": "APRS", "AM": "AM"}


def _now():
    return time.time()


def _jd(t):
    """Giorno giuliano (intero + frazione) da tempo Unix, vettoriale."""
    jd = np.asarray(t, dtype=np.float64) / 86400.0 + 2440587.5
    i = np.floor(jd)
    return i, jd - i


def _gmst(jd_i, jd_f):
    """Tempo siderale medio di Greenwich in radianti (IAU 1982)."""
    t = ((jd_i - 2451545.0) + jd_f) / 36525.0
    g = 67310.54841 + (876600.0 * 3600.0 + 8640184.812866) * t + 0.093104 * t * t - 6.2e-6 * t ** 3
    return np.mod(np.radians(g / 240.0), 2 * np.pi)


def _observer_ecef(lat, lon, alt_m):
    a, f = 6378.137, 1 / 298.257223563
    e2 = f * (2 - f)
    la, lo = math.radians(lat), math.radians(lon)
    n = a / math.sqrt(1 - e2 * math.sin(la) ** 2)
    h = alt_m / 1000.0
    return np.array([(n + h) * math.cos(la) * math.cos(lo), (n + h) * math.cos(la) * math.sin(lo),
                     (n * (1 - e2) + h) * math.sin(la)])


def look(sat, t, lat, lon, alt_m):
    """Azimut, elevazione (gradi), distanza (km) e velocità radiale (km/s, + = si allontana)."""
    t = np.atleast_1d(np.asarray(t, dtype=np.float64))
    ji, jf = _jd(t)
    err, r, v = sat.sgp4_array(ji, jf)
    r, v = np.asarray(r), np.asarray(v)
    th = _gmst(ji, jf)
    c, s = np.cos(th), np.sin(th)
    # TEME -> ECEF (rotazione attorno a z, il moto polare si trascura)
    x = c * r[:, 0] + s * r[:, 1]
    y = -s * r[:, 0] + c * r[:, 1]
    z = r[:, 2]
    w = 7.292115e-5
    vx = c * v[:, 0] + s * v[:, 1] + w * y
    vy = -s * v[:, 0] + c * v[:, 1] - w * x
    vz = v[:, 2]
    o = _observer_ecef(lat, lon, alt_m)
    dx, dy, dz = x - o[0], y - o[1], z - o[2]
    la, lo = math.radians(lat), math.radians(lon)
    sl, cl, so, co = math.sin(la), math.cos(la), math.sin(lo), math.cos(lo)
    e = -so * dx + co * dy
    n = -sl * co * dx - sl * so * dy + cl * dz
    u = cl * co * dx + cl * so * dy + sl * dz
    rng = np.sqrt(dx * dx + dy * dy + dz * dz)
    el = np.degrees(np.arcsin(np.clip(u / rng, -1, 1)))
    az = np.mod(np.degrees(np.arctan2(e, n)), 360)
    rr = (dx * vx + dy * vy + dz * vz) / rng
    bad = np.asarray(err) != 0
    el = np.where(bad, -90.0, el)
    return az, el, rng, rr


def ham_band(f):
    return 144_000_000 <= f <= 146_000_000 or 430_000_000 <= f <= 440_000_000


def tx_rank(x):
    """Ordine delle frequenze di un satellite: prima quelle ascoltabili nelle bande radioamatoriali
    (FM, poi APRS), poi le altre ascoltabili (per esempio l'AM in banda aerea), infine le digitali."""
    mode_pref = {"FM": 0, "APRS": 1, "AM": 2}.get(x.get("listen") or "", 9)
    return (not x.get("listen"), not ham_band(x["f"]), mode_pref, x["f"])


def compass(az):
    return ["N", "NE", "E", "SE", "S", "SO", "O", "NO"][int(((az + 22.5) % 360) // 45)]


class SatTracker:
    def __init__(self, config, events, data_dir, engine):
        self.cfg = config
        self.ev = events
        self.eng = engine
        self.dir = data_dir
        self.ferrite_file = os.path.join(data_dir, "sat_ferrite.json")
        self.source = None      # "ferrite" oppure "celestrak" (riserva)
        self.tle_file = os.path.join(data_dir, "sat_tle.txt")
        self.tx_file = os.path.join(data_dir, "sat_tx.json")
        self.lock = threading.Lock()
        self.sats = {}          # norad -> {"name", "l1", "l2", "rec"}
        self.tx = {}            # norad -> [ {f, mode, desc} ]
        self.tle_time = None
        self.tx_time = None
        self.error = None
        self.updating = False
        self.track = None       # {"norad", "f", "mode", "auto", "prev"}
        self._pass_cache = (0.0, None)
        try:
            import sgp4.api  # noqa: F401
            self.lib = True
        except ImportError:
            self.lib = False
        self._load()

    # --- dati ----------------------------------------------------------------------
    def _parse_tle(self, text):
        from sgp4.api import Satrec
        out = {}
        lines = [ln.rstrip() for ln in text.splitlines() if ln.strip()]
        i = 0
        while i + 2 < len(lines):
            name, l1, l2 = lines[i].strip(), lines[i + 1], lines[i + 2]
            if name.startswith("ISS (ZARYA)"):
                name = "ISS"            # CelesTrak la chiama col nome del primo modulo, Zarja
            if l1.startswith("1 ") and l2.startswith("2 "):
                try:
                    norad = int(l1[2:7])
                    out[norad] = {"name": name, "l1": l1, "l2": l2, "rec": Satrec.twoline2rv(l1, l2)}
                except (ValueError, RuntimeError):
                    pass
                i += 3
            else:
                i += 1
        return out

    @staticmethod
    def _hz(v):
        if isinstance(v, (list, tuple)):
            v = v[0] if v else None
        if v is None:
            return None
        v = float(v)
        return int(round(v * 1e6)) if v < 100_000 else int(v)

    def _parse_ferrite(self, data):
        from sgp4.api import Satrec
        sats, tx = {}, {}
        for x in data.get("satellites", []):
            try:
                nid = int(x["id"])
                tle = x["tle"]
                l1, l2 = (tle if isinstance(tle, (list, tuple)) else str(tle).splitlines())[:2]
                name = x.get("short") or x.get("name") or str(nid)
                sats[nid] = {"name": name, "full": x.get("name", ""), "l1": l1, "l2": l2,
                             "rec": Satrec.twoline2rv(l1, l2), "status": x.get("status", "")}
            except (KeyError, ValueError, TypeError, RuntimeError):
                continue
            lst = []
            for t in x.get("transmitters", []):
                down = self._hz(t.get("down"))
                if not down:
                    continue
                mode = str(t.get("mode") or "FM").upper()
                listen = "APRS" if "APRS" in mode or "AFSK" in mode else ("FM" if "FM" in mode else "")
                same = next((y for y in lst if y["f"] == down and y["listen"] == listen), None)
                desc = str(t.get("desc") or "")[:70]
                if same:        # stessa discesa con più salite (per esempio la voce della ISS): una sola voce
                    if desc and desc not in same["desc"]:
                        same["desc"] = (same["desc"] + " / " + desc)[:110]
                    continue
                lst.append({"f": down, "mode": "APRS" if listen == "APRS" else mode, "desc": desc, "listen": listen,
                            "up": self._hz(t.get("up")), "tone": t.get("tone"), "arm_tone": t.get("arm_tone")})
            if lst:
                tx[nid] = lst
        return sats, tx

    def _load(self):
        if not self.lib:
            return
        try:
            with open(self.ferrite_file, encoding="utf-8") as f:
                self.sats, self.tx = self._parse_ferrite(json.load(f))
            if self.sats:
                self.tle_time = self.tx_time = os.path.getmtime(self.ferrite_file)
                self.source = "ferrite"
                return
        except (OSError, ValueError):
            pass
        try:
            with open(self.tle_file, encoding="utf-8") as f:
                self.sats = self._parse_tle(f.read())
            self.tle_time = os.path.getmtime(self.tle_file)
        except OSError:
            pass
        try:
            with open(self.tx_file, encoding="utf-8") as f:
                self.tx = {int(k): v for k, v in json.load(f).items()}
            self.tx_time = os.path.getmtime(self.tx_file)
        except (OSError, ValueError):
            pass

    @staticmethod
    def _get(url, timeout=30):
        req = urllib.request.Request(url, headers={"User-Agent": "Spectra-IW0FZP/1.0 (ricevitore SDR radioamatoriale)"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.read()

    def update(self, force=False):
        """Scarica TLE e frequenze se più vecchi di un giorno (o se richiesto). Da un thread."""
        if not self.lib or self.updating:
            return
        self.updating = True
        try:
            if force or self.source != "ferrite" or not self.tle_time or _now() - self.tle_time > REFRESH_S:
                try:
                    raw = self._get(FERRITE_URL)
                    sats, tx = self._parse_ferrite(json.loads(raw))
                    if len(sats) < 5:
                        raise ValueError("elenco troppo corto")
                    with open(self.ferrite_file + ".tmp", "wb") as f:
                        f.write(raw)
                    os.replace(self.ferrite_file + ".tmp", self.ferrite_file)
                    with self.lock:
                        self.sats, self.tx, self.source = sats, tx, "ferrite"
                        self.tle_time = self.tx_time = _now()
                    self.error = None
                    self._pass_cache = (0.0, None)
                    return
                except Exception as e:  # noqa: BLE001
                    log.warning("satelliti: elenco di Ferrite non disponibile (%s), uso CelesTrak e SatNOGS", e)
            if self.source == "ferrite" and self.tle_time and _now() - self.tle_time < 7 * REFRESH_S:
                return          # l'elenco di Ferrite già scaricato va ancora bene per qualche giorno
            if force or not self.tle_time or _now() - self.tle_time > REFRESH_S:
                text = self._get(TLE_URL).decode("ascii", "replace")
                sats = self._parse_tle(text)
                if len(sats) < 10:
                    raise ValueError("elenco dei satelliti troppo corto, riprovo più tardi")
                with open(self.tle_file + ".tmp", "w", encoding="utf-8") as f:
                    f.write(text)
                os.replace(self.tle_file + ".tmp", self.tle_file)
                with self.lock:
                    self.sats, self.tle_time, self.source = sats, _now(), "celestrak"
            if force or not self.tx_time or _now() - self.tx_time > 7 * REFRESH_S:
                data = json.loads(self._get(TX_URL, timeout=60))
                tx = {}
                for t in data:
                    if not t.get("alive", True) or t.get("status") not in (None, "active"):
                        continue
                    f = t.get("downlink_low")
                    nid = t.get("norad_cat_id")
                    if not f or not nid or not 24_000_000 <= f <= 1_766_000_000:
                        continue
                    mode = (t.get("mode") or "").upper()
                    tx.setdefault(int(nid), []).append({
                        "f": int(f), "mode": mode, "desc": (t.get("description") or "")[:60],
                        "listen": MODE_MAP.get(mode, ""), "baud": t.get("baud")})
                for v in tx.values():
                    v.sort(key=tx_rank)
                with open(self.tx_file + ".tmp", "w", encoding="utf-8") as f:
                    json.dump({str(k): v for k, v in tx.items()}, f)
                os.replace(self.tx_file + ".tmp", self.tx_file)
                with self.lock:
                    self.tx, self.tx_time = tx, _now()
            self.error = None
            self._pass_cache = (0.0, None)
        except Exception as e:  # noqa: BLE001
            msg = str(getattr(e, "reason", "") or e)
            self.error = ("aggiornamento non riuscito: CelesTrak o SatNOGS non raggiungibili, riprovo più tardi"
                          if "urlopen" in str(e) or "timed out" in msg or "Tunnel" in msg or "Name" in msg
                          else f"aggiornamento non riuscito: {msg}")
            log.warning("satelliti: %s", self.error)
        finally:
            self.updating = False

    def transmitters(self, norad):
        lst = self.tx.get(norad)
        if lst and self.source == "ferrite":
            return lst          # ordine di Ferrite: la prima è la principale
        if not lst:
            lst = [dict(x, listen=MODE_MAP.get(x["mode"], "")) for x in FALLBACK_TX.get(norad, [])]
        return sorted(lst, key=tx_rank)

    # --- impostazioni -----------------------------------------------------------------
    def settings(self):
        s = self.cfg.section("sats")
        return {"favs": [int(x) for x in s.get("favs", DEFAULT_FAVS)], "auto": bool(s.get("auto", False)),
                "min_el": float(s.get("min_el", 10.0)), "freq": {str(k): v for k, v in s.get("freq", {}).items()}}

    def home(self):
        h = self.cfg.section("sonde")
        try:
            lat, lon = float(h.get("lat") or 0), float(h.get("lon") or 0)
        except (TypeError, ValueError):
            return None
        if not lat and not lon:
            return None
        return lat, lon, float(h.get("alt") or 0)

    def chosen_tx(self, norad):
        """Frequenza scelta per un satellite (o la prima ascoltabile)."""
        lst = self.transmitters(norad)
        f = self.settings()["freq"].get(str(norad))
        for x in lst:
            if f and x["f"] == int(f):
                return x
        return lst[0] if lst else None       # già in ordine: la prima è la più adatta

    # --- previsioni -----------------------------------------------------------------------
    def passes(self, norad, hours=48, start=None, min_el=0.0):
        home = self.home()
        sat = self.sats.get(norad)
        if not home or not sat:
            return []
        t0 = start or _now()
        t = t0 + np.arange(0, hours * 3600, 30.0)
        az, el, rng, rr = look(sat["rec"], t, *home)
        up = el > 0
        out = []
        i = 0
        n = len(t)
        while i < n:
            if not up[i]:
                i += 1
                continue
            j = i
            while j < n and up[j]:
                j += 1
            # AOS e LOS interpolati sull'orizzonte
            aos = t[i] if i == 0 else t[i - 1] + 30.0 * (-el[i - 1]) / (el[i] - el[i - 1])
            los = t[j - 1] if j >= n else t[j - 1] + 30.0 * el[j - 1] / (el[j - 1] - el[j])
            # massimo raffinato al secondo
            k = i + int(np.argmax(el[i:j]))
            tf = np.arange(t[k] - 30, t[k] + 31, 1.0)
            azf, elf, _r, _v = look(sat["rec"], tf, *home)
            m = int(np.argmax(elf))
            mx = float(elf[m])
            if mx >= min_el:
                a1, _e1, _r1, _v1 = look(sat["rec"], [aos], *home)
                a2, _e2, _r2, _v2 = look(sat["rec"], [los], *home)
                out.append({"norad": norad, "name": sat["name"], "aos": round(float(aos)), "los": round(float(los)),
                            "tca": round(float(tf[m])), "max_el": round(mx, 1),
                            "az_aos": round(float(a1[0])), "az_los": round(float(a2[0])),
                            "az_tca": round(float(azf[m])), "dur": round(float(los - aos))})
            i = j
        return out

    def upcoming(self, hours=48):
        """Passaggi dei preferiti, in ordine di inizio (in cache per un minuto)."""
        t, cached = self._pass_cache
        st = self.settings()
        key = (tuple(st["favs"]), st["min_el"], self.home())
        if cached is not None and _now() - t < 60 and cached[0] == key:
            return cached[1]
        res = []
        for nid in st["favs"]:
            for p in self.passes(nid, hours, start=_now() - 1800, min_el=st["min_el"]):
                if p["los"] > _now():
                    tx = self.chosen_tx(nid)
                    p["f"] = tx["f"] if tx else None
                    p["mode"] = (tx.get("listen") or "FM") if tx else None
                    p["up"] = tx.get("up") if tx else None
                    p["tone"] = tx.get("tone") if tx else None
                    p["arm_tone"] = tx.get("arm_tone") if tx else None
                    res.append(p)
        res.sort(key=lambda p: p["aos"])
        self._pass_cache = (_now(), (key, res))
        return res

    def now_pos(self, norad, t=None):
        home = self.home()
        sat = self.sats.get(norad)
        if not home or not sat:
            return None
        az, el, rng, rr = look(sat["rec"], [t or _now()], *home)
        return {"az": round(float(az[0]), 1), "el": round(float(el[0]), 1), "range_km": round(float(rng[0])),
                "rr": float(rr[0])}

    def doppler(self, norad, f, t=None):
        p = self.now_pos(norad, t)
        if p is None:
            return None
        return -p["rr"] * 1000.0 / C * f     # Hz: positivo quando il satellite si avvicina

    def path(self, norad, aos, los):
        home = self.home()
        sat = self.sats.get(norad)
        if not home or not sat:
            return []
        t = np.linspace(aos, los, 60)
        az, el, _r, _v = look(sat["rec"], t, *home)
        return [[round(float(a), 1), round(float(e), 1)] for a, e in zip(az, el)]

    # --- ascolto con Doppler ---------------------------------------------------------------
    def start_listen(self, norad, f=None, auto=False):
        tx = None
        if f:
            tx = next((x for x in self.transmitters(norad) if x["f"] == int(f)), None) or {"f": int(f), "listen": "FM"}
        else:
            tx = self.chosen_tx(norad)
        if not tx:
            raise ValueError("nessuna frequenza nota per questo satellite")
        mode = tx.get("listen") or "FM"
        bw = 25_000 if mode == "FM" and tx["f"] > 400e6 else 15_000      # margine per il Doppler residuo
        prev = None
        if auto:
            prev = "scan" if self.eng.state in ("scan", "hold") else "idle"
        self.track = {"norad": norad, "f": int(tx["f"]), "mode": mode, "auto": auto, "prev": prev, "t0": _now(),
                      "name": self.sats.get(norad, {}).get("name", str(norad))}
        self.eng.command("listen", {"freq": int(tx["f"]), "mode": mode, "bw": bw})
        self.ev.emit({"t": "info", "msg": f"Satellite {self.track['name']}: ascolto su "
                                          f"{tx['f'] / 1e6:.3f} MHz con correzione Doppler"})

    def stop_listen(self, resume=True):
        tr, self.track = self.track, None
        if tr:
            self.ev.emit({"t": "sat_track", "stop": True})
        if tr and tr.get("auto") and resume and tr.get("prev") == "scan":
            self.eng.command("scan")
        elif tr:
            self.eng.command("stop")

    def tick(self):
        """Ogni secondo: Doppler durante l'ascolto e ascolto automatico dei passaggi."""
        tr = self.track
        if tr:
            c = self.eng.chain
            if self.eng.state != "listen" or c is None or c.freq != tr["f"]:
                if _now() - tr["t0"] > 6:
                    self.track = None       # l'utente ha cambiato frequenza o fermato: si smette di seguire
                    self.ev.emit({"t": "sat_track", "stop": True})
                return
            hz = self.doppler(tr["norad"], tr["f"], _now() + 0.5)
            if hz is not None:
                self.eng.command("doppler", hz)
                pos = self.now_pos(tr["norad"])
                tr["doppler"], tr["az"], tr["el"] = round(hz), pos["az"], pos["el"]
                self.ev.emit({"t": "sat_track", "name": tr["name"], "norad": tr["norad"], "f": tr["f"],
                              "doppler": round(hz), "az": pos["az"], "el": pos["el"], "auto": tr.get("auto")})
                if tr.get("auto") and pos["el"] < 0:
                    self.ev.emit({"t": "info", "msg": f"Fine del passaggio di {tr['name']}"})
                    self.stop_listen(resume=True)
            return
        st = self.settings()
        if not st["auto"] or self.eng.state not in ("idle", "scan"):
            return
        now = _now()
        for p in self.upcoming():
            if p["aos"] <= now < p["los"] - 20 and p["f"]:
                pos = self.now_pos(p["norad"])
                if pos and pos["el"] >= 0:
                    self.start_listen(p["norad"], p["f"], auto=True)
                    self.ev.emit({"t": "info", "msg": f"Inizio del passaggio di {p['name']} "
                                                      f"(massimo {p['max_el']:.0f}°)".replace(".", ",")})
                break

    def snapshot(self):
        st = self.settings()
        home = self.home()
        favs = set(st["favs"])
        lst = []
        now = _now()
        for nid, s in self.sats.items():
            txs = self.transmitters(nid)
            if not txs and nid not in favs:
                continue
            item = {"norad": nid, "name": s["name"], "fav": nid in favs, "tx": txs,
                    "f": (self.chosen_tx(nid) or {}).get("f")}
            if home and nid in favs:
                pos = self.now_pos(nid, now)
                if pos and pos["el"] > 0:
                    item["now"] = {"az": pos["az"], "el": pos["el"], "range_km": pos["range_km"]}
            lst.append(item)
        lst.sort(key=lambda x: (not x["fav"], x["name"].lower()))
        tr = dict(self.track) if self.track else None
        return {"lib": self.lib, "home": bool(home), "tle_time": self.tle_time, "tx_time": self.tx_time,
                "source": self.source, "credit": FERRITE_CREDIT if self.source == "ferrite" else
                "Orbite CelesTrak, frequenze SatNOGS DB (CC BY-SA 4.0)",
                "error": self.error, "updating": self.updating, "settings": st, "sats": lst,
                "passes": self.upcoming() if home else [], "track": tr, "now": now}
__SPECTRA_FINE_FILE__

cat > rtlrx/adsb.py <<'__SPECTRA_FINE_FILE__'
"""ADS-B a 1090 MHz con readsb (github.com/wiedehopf/readsb): Spectra libera la chiavetta, avvia readsb
senza porte di rete e ne legge ogni secondo aircraft.json (scritto in memoria, non sulla scheda SD).
Solo ricezione."""
import json
import logging
import math
import os
import shutil
import subprocess
import threading
import time

log = logging.getLogger("rtlrx.adsb")

JSON_DIR = "/dev/shm/spectra-adsb" if os.path.isdir("/dev/shm") else "/tmp/spectra-adsb"
EMERGENCY = {"7500": "dirottamento", "7600": "radio guasta", "7700": "emergenza"}


def dist_km(lat1, lon1, lat2, lon2):
    r = math.radians
    a = math.sin(r(lat2 - lat1) / 2) ** 2 + math.cos(r(lat1)) * math.cos(r(lat2)) * math.sin(r(lon2 - lon1) / 2) ** 2
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(a)))


def bearing(lat1, lon1, lat2, lon2):
    r = math.radians
    y = math.sin(r(lon2 - lon1)) * math.cos(r(lat2))
    x = math.cos(r(lat1)) * math.sin(r(lat2)) - math.sin(r(lat1)) * math.cos(r(lat2)) * math.cos(r(lon2 - lon1))
    return (math.degrees(math.atan2(y, x)) + 360) % 360


def binary():
    return shutil.which("readsb") or shutil.which("dump1090-fa") or shutil.which("dump1090")


class AdsbRunner:
    def __init__(self, config, events):
        self.cfg = config
        self.ev = events
        self.proc = None
        self.active = False
        self.started_at = 0.0
        self.aircraft = []
        self.messages = 0
        self.lock = threading.Lock()
        self.seen = {}          # hex -> riepilogo delle ultime 24 ore
        self.max_km = 0.0
        self._restart_at = 0.0
        self._stop_ev = threading.Event()

    def available(self):
        return binary() is not None

    def command(self):
        d = self.cfg.section("device")
        home = self.cfg.section("sonde")
        exe = binary()
        args = [exe, "--device-type", "rtlsdr", "--device", str(int(d.get("index", 0))),
                "--write-json", JSON_DIR, "--write-json-every", "1", "--quiet"]
        if os.path.basename(exe).startswith("dump1090"):
            args = [exe, "--device-index", str(int(d.get("index", 0))), "--write-json", JSON_DIR,
                    "--write-json-every", "1", "--quiet"]
        # guadagno: quello automatico di readsb, pensato apposta per i 1090 MHz
        if int(d.get("ppm", 0) or 0):
            args += ["--ppm", str(int(d["ppm"]))]
        try:
            lat, lon = float(home.get("lat") or 0), float(home.get("lon") or 0)
        except (TypeError, ValueError):
            lat = lon = 0.0
        if lat or lon:
            args += ["--lat", f"{lat:.4f}", "--lon", f"{lon:.4f}"]
        return args

    def start(self):
        if self.proc and self.proc.poll() is None:
            return True
        if not self.available():
            self.ev.emit({"t": "error", "msg": "readsb non è installato: per l'ADS-B completa l'installazione da SSH."})
            return False
        os.makedirs(JSON_DIR, exist_ok=True)
        try:
            os.remove(os.path.join(JSON_DIR, "aircraft.json"))
        except OSError:
            pass
        args = self.command()
        try:
            self.proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                         stderr=subprocess.PIPE, text=True, start_new_session=True)
        except OSError as e:
            self.ev.emit({"t": "error", "msg": f"Avvio di readsb fallito: {e}"})
            return False
        self.active = True
        self.started_at = time.time()
        self._stop_ev.clear()
        self.ev.emit({"t": "adsb_log", "line": "$ " + " ".join(args)})
        threading.Thread(target=self._read_err, args=(self.proc,), daemon=True).start()
        threading.Thread(target=self._poll, daemon=True, name="adsb").start()
        return True

    def stop(self):
        self.active = False
        self._stop_ev.set()
        p, self.proc = self.proc, None
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait(timeout=2)
        with self.lock:
            self.aircraft = []

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def watchdog(self):
        if self.active and not self.running():
            now = time.time()
            if self._restart_at == 0.0:
                self._restart_at = now + 10.0
                self.ev.emit({"t": "error", "msg": "readsb si è chiuso: nuovo tentativo tra 10 secondi."})
            elif now >= self._restart_at:
                self._restart_at = 0.0
                self.proc = None
                self.start()

    def _read_err(self, proc):
        for line in proc.stderr:
            line = line.strip()
            if line:
                self.ev.emit({"t": "adsb_log", "line": line[:200]})

    def _poll(self):
        path = os.path.join(JSON_DIR, "aircraft.json")
        while not self._stop_ev.wait(1.0):
            try:
                with open(path, encoding="utf-8") as f:
                    data = json.load(f)
            except (OSError, ValueError):
                continue
            self._update(data)

    def _update(self, data):
        home = self.cfg.section("sonde")
        try:
            hl, ho = float(home.get("lat") or 0), float(home.get("lon") or 0)
        except (TypeError, ValueError):
            hl = ho = 0.0
        now = time.time()
        out = []
        for a in data.get("aircraft", []):
            if a.get("seen", 99) > 60:
                continue
            alt = a.get("alt_baro")
            ground = alt == "ground"
            item = {
                "hex": str(a.get("hex", "")).upper().lstrip("~"),
                "flight": (a.get("flight") or "").strip(),
                "alt_m": None if ground or alt is None else round(float(alt) * 0.3048),
                "ground": ground,
                "speed_kmh": round(float(a["gs"]) * 1.852) if a.get("gs") is not None else None,
                "track": round(float(a["track"])) if a.get("track") is not None else None,
                "vrate": round(float(a.get("baro_rate") or a.get("geom_rate") or 0) * 0.00508, 1)
                if (a.get("baro_rate") is not None or a.get("geom_rate") is not None) else None,
                "squawk": a.get("squawk"),
                "category": a.get("category"),
                "rssi": a.get("rssi"),
                "seen": round(float(a.get("seen", 0)), 1),
                "messages": a.get("messages"),
            }
            if a.get("lat") is not None and a.get("lon") is not None and a.get("seen_pos", 99) < 60:
                item["lat"], item["lon"] = round(float(a["lat"]), 4), round(float(a["lon"]), 4)
                if hl or ho:
                    dk = dist_km(hl, ho, item["lat"], item["lon"])
                    item["dist_km"] = round(dk, 1)
                    item["bearing"] = round(bearing(hl, ho, item["lat"], item["lon"]))
                    self.max_km = max(self.max_km, dk)
            em = EMERGENCY.get(str(item["squawk"] or ""))
            if em or (a.get("emergency") not in (None, "none")):
                item["emergency"] = em or str(a.get("emergency"))
            out.append(item)
            s = self.seen.setdefault(item["hex"], {"hex": item["hex"], "first": now, "flight": ""})
            s["last"] = now
            if item["flight"]:
                s["flight"] = item["flight"]
            if item.get("dist_km") is not None:
                s["max_km"] = max(s.get("max_km", 0), item["dist_km"])
        out.sort(key=lambda x: (x.get("dist_km") is None, x.get("dist_km") or 0))
        if len(self.seen) > 3000 or int(now) % 300 == 0:
            self.seen = {k: v for k, v in self.seen.items() if now - v["last"] < 86400}
        with self.lock:
            self.aircraft = out
            self.messages = data.get("messages", self.messages)

    def snapshot(self):
        with self.lock:
            ac = list(self.aircraft)
        return {"running": self.running(), "available": self.available(), "aircraft": ac,
                "count": len(ac), "with_pos": sum(1 for a in ac if "lat" in a),
                "messages": self.messages, "seen_24h": len(self.seen), "max_km": round(self.max_km, 1),
                "since": self.started_at if self.running() else None}

    def status(self):
        with self.lock:
            return {"running": self.running(), "count": len(self.aircraft),
                    "with_pos": sum(1 for a in self.aircraft if "lat" in a)}
__SPECTRA_FINE_FILE__

cat > rtlrx/cw.py <<'__SPECTRA_FINE_FILE__'
"""Decodifica del CW (Morse) per la riga sotto la frequenza.

Riceve il segnale del demodulatore CW già portato a 0 Hz e filtrato stretto (dsp.CWDemod), ne ricava
l'inviluppo a 200 campioni al secondo (5 ms) e misura le durate di punti, linee e pause, con una soglia
e una velocità che si adattano da sole al segnale (da 4 a 60 parole al minuto).
"""

import re

import numpy as np

from . import dsp

FS_E = 200              # inviluppo: un campione ogni 5 ms

MORSE = {
    ".-": "A", "-...": "B", "-.-.": "C", "-..": "D", ".": "E", "..-.": "F", "--.": "G", "....": "H",
    "..": "I", ".---": "J", "-.-": "K", ".-..": "L", "--": "M", "-.": "N", "---": "O", ".--.": "P",
    "--.-": "Q", ".-.": "R", "...": "S", "-": "T", "..-": "U", "...-": "V", ".--": "W", "-..-": "X",
    "-.--": "Y", "--..": "Z",
    "-----": "0", ".----": "1", "..---": "2", "...--": "3", "....-": "4", ".....": "5", "-....": "6",
    "--...": "7", "---..": "8", "----.": "9",
    ".-.-.-": ".", "--..--": ",", "..--..": "?", "-..-.": "/", "-...-": "=", ".-.-.": "+", "-....-": "-",
    "---...": ":", ".----.": "'", "-.--.": "(", "-.--.-": ")", ".-..-.": '"', ".--.-.": "@",
    "...-.-": "<SK>", "-.-.-": "<KA>", ".-...": "<AS>", "...---...": "<SOS>", "........": "<HH>",
}



class MorseDecoder:
    def __init__(self, fs=16_000):
        fs = int(fs)
        d1 = fs // 1000
        self.s1 = dsp.DecimatingFIR(dsp.lowpass(300, fs, 127), d1, np.complex64)          # -> 1 kS/s
        self.s2 = dsp.DecimatingFIR(dsp.lowpass(90, 1000, 63), 1000 // FS_E, np.complex64)  # -> 200 S/s
        self.sm = dsp.DecimatingFIR(dsp.lowpass(30, FS_E, 15), 1, np.float32)
        self.N = None               # livello del rumore (dB)
        self.M = None               # livello del segno (dB)
        self.pend = 0               # campioni in attesa di conferma di un cambio di stato
        self.key = False
        self.run = 0                # campioni nello stato attuale
        self.dit = 12.0             # durata del punto in campioni (60 ms = 20 parole al minuto)
        self.split = 24.0           # confine tra punto e linea
        self.marks = []             # durate degli ultimi segni, per imparare la velocità
        self.sym = ""
        self.text = ""
        self.total = 0              # caratteri scritti dall'inizio (anche quelli già tolti da text)
        self.word_done = True
        self.active = False         # c'è un segnale CW riconoscibile
        self.gate = True
        self.contrast = 0.0
        self.on_sig = False
        self.hist = np.zeros(0, np.float32)

    def _learn(self):
        """Velocità dalle durate degli ultimi segni: si cerca il confine che separa meglio i due gruppi
        (punti e linee, in scala logaritmica). Con segni tutti uguali resta la stima precedente."""
        m = np.log(np.asarray(self.marks, dtype=np.float64))
        if len(m) >= 4 and m.max() - m.min() > np.log(1.8):
            v = np.sort(m)
            best, cut = -1.0, None
            for i in range(1, len(v)):
                a, b = v[:i], v[i:]
                score = len(a) * len(b) * (b.mean() - a.mean()) ** 2
                if score > best:
                    best, cut = score, (a, b)
            a, b = cut
            dot, dash = float(np.exp(a.mean())), float(np.exp(b.mean()))
            if dash / dot > 1.8:
                self.dit = float(np.clip(0.5 * (dot + dash / 3.0), 4.0, 60.0))
                self.split = float(np.sqrt(dot * dash))
                return
        elif len(m) >= 4:
            # tutti simili: o tutti punti o tutte linee; li confronta con la stima attuale
            d = float(np.exp(m.mean()))
            self.dit = float(np.clip(d if d < self.split else d / 3.0, 4.0, 60.0))
        self.split = 2.0 * self.dit

    def _emit_char(self):
        if self.sym:
            ch = MORSE.get(self.sym, "·")               # sequenza sconosciuta: un puntino
            self.text += ch
            self.total += len(ch)
            self.sym = ""
            self.word_done = False

    def _keying(self, env):
        """Tasto giù / tasto su dall'inviluppo, in dB. Due livelli: quello del segno (si aggiorna solo
        a tasto giù e segue l'evanescenza, fino a 12 dB al secondo) e quello del rumore (solo a tasto
        su). La soglia sta a metà, con isteresi; un cambio vale solo se dura almeno un quarto di punto,
        così un picco di rumore o un buco breve non spezzano una linea né creano una E."""
        e = 20.0 * np.log10(np.maximum(np.asarray(env, dtype=np.float64), 1e-9))
        dt = 1.0 / FS_E
        for v in e:
            if self.N is None:
                if len(self.hist) < 2 * FS_E:
                    continue                    # i primi 2 s servono a conoscere il rumore
                self.N = 20.0 * np.log10(max(float(np.percentile(self.hist, 20)), 1e-9))
                self.M = self.N + 15.0
            if self.key:
                self.M = v if v > self.M else self.M - 12.0 * dt      # segue l'evanescenza
            else:
                # scende subito, sale piano (più in fretta se è molto sotto: es. dopo un cambio di guadagno)
                self.N = v if v < self.N else self.N + min(v - self.N, max(1.5 * dt, 0.01 * (v - self.N)))
                if v > self.M:
                    self.M = v
                else:
                    self.M -= 2.0 * dt
            self.M = max(self.M, self.N + 15.0)     # mai meno di 15 dB sopra il rumore: la soglia
            # resta 7,5 dB sopra il rumore anche dopo una lunga pausa, dove arrivano i suoi picchi
            # soglia a metà ampiezza del segno (6 dB sotto), mai più in basso di metà strada dal rumore:
            # più in basso le code dell'inviluppo allungherebbero i segni e mangerebbero le pause
            thr = max(self.M - 6.0, 0.5 * (self.M + self.N)) + (-1.0 if self.key else 1.0)
            self.active = self.gate
            want = bool(v > thr) and self.active
            # antirimbalzo: il nuovo stato deve durare almeno un quarto di punto (minimo 2 campioni)
            if want != self.key:
                self.pend += 1
                if self.pend < max(2, int(0.25 * self.dit)):
                    want = self.key
            else:
                self.pend = 0
            if want == self.key:
                self.run += 1
                if not self.key:
                    if self.sym and self.run > 2.5 * self.dit:
                        self._emit_char()
                    if not self.word_done and self.run > 6.0 * self.dit:
                        self.text += " "
                        self.total += 1
                        self.word_done = True
                continue
            # cambio di stato (le durate contano anche i campioni dell'antirimbalzo)
            dur = self.run
            self.run = self.pend
            self.pend = 0
            if self.key:                                # fine di un segno
                if dur > max(7.0 * self.dit, 1.25 * FS_E):
                    self._emit_char()                   # portante lunga (es. il tono fisso dei beacon): non è Morse
                    self.key = want
                    continue
                self.marks.append(dur)
                if len(self.marks) > 40:
                    del self.marks[0]
                self._learn()
                self.sym += "." if dur < self.split else "-"
                if len(self.sym) > 9:
                    self.sym = ""                       # troppo lungo: non è Morse
            self.key = want
        if len(self.text) > 400:
            self.text = self.text[-300:]

    def process(self, z, gate=True):
        """z: segnale complesso con la portante a 0 Hz (uscita stretta di dsp.CWDemod).
        gate: c'è una nota (lo squelch del CW è aperto). Senza nota non si decodifica: il rumore da solo,
        con i suoi picchi casuali, verrebbe letto come una fila di E e di T."""
        if z is None or len(z) == 0:
            return
        env = self.sm.process(np.abs(self.s2.process(self.s1.process(z.astype(np.complex64)))).astype(np.float32))
        # contrasto degli ultimi 2 s tra i livelli alti e quelli bassi (95° e 10° percentile): nel rumore
        # resta sotto 2,5, con una manipolazione vera (anche a 8 dB di rapporto segnale/rumore) è molto più alto
        self.hist = np.concatenate((self.hist, env))[-2 * FS_E:]
        if len(self.hist) >= 2 * FS_E:
            lo = float(np.percentile(self.hist, 10)) + 1e-12
            self.contrast = float(np.percentile(self.hist, 95)) / lo
            # isteresi: si accende sopra 3,5, si spegne sotto 2,8 (il rumore da solo resta sotto 2,5)
            self.on_sig = self.contrast >= (2.8 if self.on_sig else 3.5)
        self.gate = bool(gate)
        if not self.gate and self.sym:
            self._emit_char()
        self._keying(env)

    def since(self, mark):
        """Testo scritto dopo il contatore mark (per il registro: il testo di una trasmissione)."""
        n = self.total - mark
        return self.text[-n:].strip() if n > 0 else ""

    def clear(self):
        self.text, self.sym, self.word_done = "", "", True

    def snapshot(self):
        return {"text": self.text[-160:], "total": self.total, "wpm": round(1200.0 / (self.dit * 1000.0 / FS_E)),
                "active": bool(self.active), "key": bool(self.key)}


_CALL = re.compile(r"\b(?:[A-Z0-9]{1,2}/)?[A-Z]{1,2}[0-9]{1,2}[A-Z]{1,4}(?:/[A-Z0-9]{1,3})?\b")


def callsign(text):
    """Nominativo nel testo: quello dopo DE, altrimenti il primo che compare (es. XX0XX/B)."""
    m = re.search(r"\bDE\s+(" + _CALL.pattern[2:-2] + r")", text)
    if m:
        return m.group(1)
    m = _CALL.search(text)
    return m.group(0) if m else None
__SPECTRA_FINE_FILE__

cat > rtlrx/app.py <<'__SPECTRA_FINE_FILE__'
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
                         "auto_squelch", "afc", "level_calibrated", "priority", "priority_in_hold", "skip_memories", "digital_only"):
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
        res = cfg.update(sec, clean)
        engine.command("reload")
        return web.json_response(res)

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
        g = cfg.section("device").get("gain", "auto")
        if str(g).lower() == "auto":
            return bad("imposta prima un guadagno fisso (Impostazioni → Chiavetta): con il guadagno automatico l'S-meter non si può tarare")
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
__SPECTRA_FINE_FILE__

cat > static/index.html <<'__SPECTRA_FINE_FILE__'
<!DOCTYPE html>
<html lang="it">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Spectra</title>
<link rel="icon" type="image/svg+xml" href="/static/icon.svg">
<link rel="icon" type="image/png" sizes="32x32" href="/static/favicon-32.png">
<link rel="apple-touch-icon" href="/static/apple-touch-icon.png">
<link rel="manifest" href="/static/manifest.webmanifest">
<meta name="theme-color" content="#171b1e">
<meta name="apple-mobile-web-app-title" content="Spectra">
<link rel="stylesheet" href="/static/style.css">
</head>
<body>
<header>
  <div class="brand"><img src="/static/icon.svg" alt="" width="46" height="46"><span class="name">Spectra</span><span class="meta"><span id="ver" class="ver">v7.20</span><span class="by">creato da IW0FZP</span></span></div>
  <div class="hbar">
  <div id="badge" class="badge idle">FERMO</div>
  <div id="usbBadge" class="usbicon off" title="Chiavetta dati assente: registro e audio vanno sulla scheda SD" role="img" aria-label="Chiavetta dati"><svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><rect x="7" y="9" width="10" height="13" rx="2" fill="currentColor"/><rect x="8.5" y="2" width="7" height="7.5" rx="1" fill="none" stroke="currentColor" stroke-width="1.6"/><rect x="10.3" y="4" width="1.4" height="2" fill="currentColor"/><rect x="12.3" y="4" width="1.4" height="2" fill="currentColor"/></svg></div>
  <div id="healthBadge" class="badge health" hidden role="button" tabindex="0"><span class="t"></span><span class="s"></span></div>
  <div id="autoBadge" class="badge auto" title="Avvio automatico della scansione attivo" hidden><span class="t">AVVIO AUTOMATICO</span><span class="s">AUTO</span></div>
  <div class="spacer"></div>
  <button id="btnAudio" class="ghost" title="Il browser richiede un clic per attivare l'audio">🔇<span class="t"> Audio spento</span></button>
  <input id="vol" type="range" min="0" max="2" step="0.05" value="1" title="Volume">
  </div>
</header>

<section class="display">
  <div class="disp-main">
    <div id="dFreq" class="freq">---.-----</div>
    <div class="unit">MHz</div>
    <div id="dMemName" class="memname" hidden></div>
  </div>
  <div class="disp-side">
    <div><span class="lbl">Modo</span> <b id="dMode">-</b></div>
    <div><span class="lbl">Rilevato</span> <b id="dDet">-</b></div>
    <div><span class="lbl">Banco</span> <b id="dBank">-</b></div>
    <div class="smeter" title="S-meter">
      <canvas id="sMeter"></canvas>
      <div class="sread"><b id="sVal">-</b><span id="dSnr">SNR -</span></div>
    </div>
  </div>
  <div id="dCalls" class="calls"></div>
  <div id="dCw" class="cwline" hidden><span id="cwMeta" class="cwmeta"></span><span id="cwText" class="cwtext"></span><button id="btnCwClear" class="cwclear" title="Cancella il testo">✕</button></div>
  <div id="dInfo" class="info">&nbsp;</div>
  <div id="afcSug" class="row" hidden><span id="afcSugTxt" class="muted"></span> <button id="btnAfcApply">Applica</button></div>
  <div class="disp-btns">
    <button id="btnPause" disabled title="Pausa: resta sulla frequenza attuale (o ferma la scansione dov'è); Riprendi: continua da lì">⏸ Pausa</button>
    <button id="btnSkip" disabled>⏭ Salta</button>
    <button id="btnLock" disabled title="Escludi questa frequenza dalla scansione">⛔ Escludi</button>
    <button id="btnStop" class="danger">■ Stop</button>
  </div>
</section>

<canvas id="canvas" height="170"></canvas>
<div id="canvasLbl" class="canvas-lbl">&nbsp;</div>

<nav class="tabs" id="mainTabs">
  <button data-tab="tListen" class="active">Ascolto</button>
  <button data-tab="tScan">Scanner</button>
  <button data-tab="tLog">Registro</button>
  <button data-tab="tMem">Memorie</button>
  <button data-tab="tSet" title="Impostazioni"><span class="t">Impostazioni</span><span class="s" aria-hidden="true">⚙</span></button>
  <button id="tabMore" class="more" aria-expanded="false">Altro ▾</button>
</nav>
<nav class="tabs subtabs" id="subTabs" hidden>
  <button data-tab="tAlias">Alias e ID</button>
  <button data-tab="tAcars">ACARS</button>
  <button data-tab="tDab">DAB</button>
  <button data-tab="tAdsb">ADS-B</button>
  <button data-tab="tSat">Satelliti</button>
  <button data-tab="tAprs">APRS</button>
  <button data-tab="tSonde">Radiosonde</button>
  <button data-tab="tDec">Decoder</button>
</nav>

<!-- ASCOLTO -->
<section id="tListen" class="tab active">
  <div class="row">
    <label>Frequenza (MHz)<input id="lFreq" class="fqin" type="text" inputmode="decimal" autocomplete="off" value="145.50000"></label>
    <label>Modo<select id="lMode"></select></label>
    <label>Banda<select id="lBw">
      <option value="6.25">6,25 kHz (NXDN48)</option>
      <option value="8">8 kHz (AM aeronautica)</option>
      <option value="12.5" selected>12,5 kHz</option>
      <option value="25">25 kHz</option>
    </select></label>
    <button id="btnListen" class="primary">▶ Ascolta</button>
    <button id="btnMemSave" title="Salva frequenza, modo, banda, squelch e slot DMR con un nome">★ Memorizza</button>
  </div>
  <div class="row">
    <button class="step" data-step="-25">−25k</button>
    <button class="step" data-step="-12.5">−12,5k</button>
    <button class="step" data-step="12.5">+12,5k</button>
    <button class="step" data-step="25">+25k</button>
    <label class="inline">Squelch <input id="lSq" type="range" min="0" max="30" step="0.5"> <span id="lSqV"></span> dB</label>
    <label class="check" title="La soglia si regola da sola: impara il rumore del canale e si tiene qualche dB sopra"><input id="lSqAuto" type="checkbox"> Automatico</label>
    <label class="inline">Audio DMR <select id="lSlot"><option value="both">entrambi gli slot</option><option value="1">solo TS1 / D1</option><option value="2">solo TS2 / D2</option></select></label>
  </div>
  <p class="hint">DMR: traffico via ripetitore. DMR diretto/DCDM: simplex tra radio, anche con i due slot attivi (Dual Capacity Direct Mode), mostrati come D1 e D2.</p>
  <p class="hint">AM: banda aeronautica civile (118-137 MHz, canali da 8,33 kHz) e militare (225-400 MHz).</p>
  <p class="hint">CW: telegrafia, per esempio i beacon. Spectra trova da sola la nota fino a 2,4 kHz sopra o sotto la frequenza impostata e la porta a 700 Hz; la Banda qui non conta. Il testo decodificato compare nella riga sotto la frequenza (da 4 a 60 parole al minuto; le prime lettere servono a imparare la velocità) e finisce nel Registro.</p>
  <p class="hint">FM: audio analogico demodulato nel Raspberry. DMR, D-STAR, YSF, M17, NXDN, dPMR: audio decodificato da dsd-fme.
  AUTO: riconosce il modo ogni volta dal segnale: prova prima DMR, YSF e P25 (dsd-fme -ft), dopo 3 secondi D-STAR e NXDN (-fa); se non trova sincronismi digitali fa sentire l'FM e dopo circa 6 secondi segna la sessione come «FM o non riconosciuto».</p>
  <h3>Ultime chiamate</h3>
  <ul id="liveCalls" class="live"><li class="muted">nessuna</li></ul>

  <div class="box">
    <h3>Flusso MP3 per altre app</h3>
    <p class="hint">Lo stesso audio che senti qui, come flusso MP3 da aprire in VLC, nelle app radio del telefono, in un lettore di rete o in un altro programma. I lettori che lo supportano mostrano nel titolo frequenza, modo, talkgroup e nominativo. Quando lo squelch è chiuso trasmette silenzio, così la connessione resta aperta. Per il DAB ogni programma ha già il suo flusso MP3 (indirizzo nella scheda DAB).</p>
    <div class="row">
      <code id="stUrl" class="mono" style="font-size:15px;padding:6px 10px">-</code>
      <button id="btnStCopy">Copia indirizzo</button>
      <a class="f" id="stM3u" href="/stream.m3u">Scarica playlist .m3u</a>
    </div>
    <div class="row">
      <label class="check"><input id="stOn" type="checkbox"> Flusso attivo</label>
      <label>Qualità<select id="stBr"><option value="16">16 kbit/s</option><option value="24">24 kbit/s</option><option value="32">32 kbit/s (consigliata)</option><option value="48">48 kbit/s</option><option value="64">64 kbit/s</option></select></label>
      <span id="stStatus" class="muted"></span>
    </div>
  </div>

  <div class="box">
    <h3>Registrazione IQ (segnale grezzo)</h3>
    <p class="hint">Salva il segnale così come arriva dalla chiavetta, per analizzarlo dopo (formato SigMF a 8 bit, leggibile da inspectrum, GNU Radio, SDR++ e strumenti simili) o per mettere a punto nuovi decoder. Durante la registrazione ascolto, scansione o ACARS si fermano e poi riprendono. I file vanno sulla chiavetta dati.</p>
    <div class="row">
      <label>Frequenza (MHz)<input id="iqFreq" class="fqin" type="text" inputmode="decimal" autocomplete="off" style="width:140px"></label>
      <label>Larghezza<select id="iqRate"><option value="240000">240 kHz (0,5 MB/s)</option><option value="1024000">1 MHz (2 MB/s)</option><option value="2048000">2 MHz (4 MB/s)</option></select></label>
      <label>Durata<select id="iqSec"><option value="3">3 s (spettro per l'analisi)</option><option value="5">5 s</option><option value="10">10 s</option><option value="30">30 s</option><option value="60" selected>1 min</option><option value="120">2 min</option><option value="300">5 min</option></select></label>
      <label>Nota<input id="iqLabel" placeholder="ripetitore" maxlength="40"></label>
      <button id="btnIq" class="primary">● Registra</button>
      <button id="btnIqStop">Ferma</button>
    </div>
    <p id="iqStatus" class="mono">&nbsp;</p>
    <div class="tablewrap"><table class="grid" id="iqTable">
      <thead><tr><th>Data</th><th>Frequenza</th><th>Larghezza</th><th>Durata</th><th>Dimensione</th><th>Nota</th><th></th></tr></thead>
      <tbody></tbody>
    </table></div>
  </div>
</section>

<!-- SCANNER -->
<section id="tScan" class="tab">
  <div class="row">
    <button id="btnScan" class="primary">▶ Avvia scansione</button>
    <label class="check toggle" title="Spuntata: la scansione salta le frequenze che hai già nelle memorie (le prioritarie restano controllate). Tolta: le cerca come tutte le altre"><input id="skipMem" type="checkbox"> Escludi le frequenze memorizzate</label>
    <label class="check toggle" title="Spuntata: nei banchi in AUTO conta solo un segnale di cui il decoder trova il sincronismo digitale (DMR, NXDN, D-STAR...); gli analogici si ignorano. Nei banchi con un modo digitale (per esempio DMR) la conferma c'è sempre"><input id="digOnly" type="checkbox"> Solo digitali confermati</label>
    <label class="check toggle" title="Quando il Raspberry si accende o Spectra si riavvia, la scansione parte da sola e registra le frequenze ricevute"><input id="autoScan" type="checkbox"> Avvio automatico</label>
    <label class="inline">Soglia <span class="muted">(consigliata 10-12 dB)</span> <input id="sThr" type="range" min="3" max="30" step="0.5"> <span id="sThrV"></span> dB</label>
    <span id="planInfo" class="muted"></span>
  </div>
  <div class="tablewrap"><table class="grid" id="bankTable">
    <thead><tr><th>Attivo</th><th>Nome</th><th>Intervallo / frequenze</th><th>Passo</th><th>Banda</th><th>Modo</th><th>Ascolta</th><th></th></tr></thead>
    <tbody></tbody>
  </table></div>
  <details id="bankFormBox">
    <summary id="bankFormTitle">＋ Nuovo banco</summary>
    <form id="bankForm" class="form">
      <input type="hidden" name="id">
      <label>Nome<input name="name" required maxlength="40"></label>
      <label>Inizio (MHz)<input name="start_mhz" class="fqin" type="text" inputmode="decimal" autocomplete="off"></label>
      <label>Fine (MHz)<input name="end_mhz" class="fqin" type="text" inputmode="decimal" autocomplete="off"></label>
      <label title="Per la banda aerea scrivi 8.33: Spectra usa il passo esatto di 25/3 kHz (8,3333...)">Passo (kHz)<input name="step_khz" type="number" step="0.001" value="12.5"></label>
      <label>Banda<select name="bw_khz">
        <option value="6.25">6,25 kHz (NXDN48)</option>
        <option value="8">8 kHz (AM aeronautica)</option>
        <option value="12.5" selected>12,5 kHz</option>
        <option value="25">25 kHz</option>
      </select></label>
      <label>Modo<select name="mode"></select></label>
      <label class="wide">Frequenze singole (MHz, separate da virgola, in aggiunta o in alternativa all'intervallo)
        <input name="freqs" placeholder="145.6125, 145.7375, 430.9750"></label>
      <label class="check"><input type="checkbox" name="enabled" checked> Attivo</label>
      <label class="check"><input type="checkbox" name="listen" checked> Fermati ad ascoltare quando trova un segnale</label>
      <div class="wide">
        <button type="submit" class="primary">Salva banco</button>
        <button type="button" id="bankCancel">Annulla</button>
      </div>
    </form>
  </details>
  <div class="cols">
    <div>
      <h3>Ultime rilevazioni</h3>
      <ul id="liveHits" class="live"></ul>
    </div>
    <div>
      <h3>Frequenze escluse <small>(lockout)</small></h3>
      <ul id="lockList" class="live"></ul>
      <div class="row"><input id="lockFreq" class="fqin" type="text" inputmode="decimal" autocomplete="off" placeholder="MHz"><button id="btnLockAdd">Escludi</button></div>
      <h3>In pausa temporanea</h3>
      <ul id="skipList" class="live"></ul>
      <button id="btnClearSkip">Riattiva tutte</button>
    </div>
  </div>
</section>

<!-- REGISTRO -->
<section id="tLog" class="tab">
  <div class="row">
    <label>Cerca<input id="fQ" placeholder="frequenza, TG, ID, nominativo" style="width:210px"></label>
    <label>Banco<select id="fBank"><option value="">tutti</option></select></label>
    <label>Periodo<select id="fHours">
      <option value="1">ultima ora</option><option value="24" selected>24 ore</option>
      <option value="168">7 giorni</option><option value="">tutto</option></select></label>
    <label class="check"><input type="checkbox" id="fGroup"> Raggruppa per frequenza</label>
    <button id="btnRefresh">Aggiorna</button>
  </div>
  <h3>Segnali ricevuti <small id="logTotal"></small></h3>
  <div class="tablewrap"><table class="grid" id="logTable">
    <thead></thead>
    <tbody></tbody>
  </table></div>
  <div class="row" style="margin-top:12px">
    <button id="btnCsv">Esporta CSV</button>
    <button id="btnClear" class="danger">Svuota registro</button>
    <span id="recUsage" class="muted"></span>
  </div>
</section>

<!-- MEMORIE -->
<section id="tMem" class="tab">
  <div class="box">
    <h3>Scansione delle memorie</h3>
    <div class="row">
      <button id="btnMsStart" class="primary">▶ Avvia scansione memorie</button>
      <button id="btnMsStop" class="danger" disabled>■ Ferma</button>
      <label>Sosta massima (s)<input id="msDwell" type="number" min="0" step="5" style="width:90px"></label>
      <label>Ripresa dopo (s)<input id="msResume" type="number" min="0" step="0.5" style="width:90px"></label>
    </div>
    <p class="hint">Scorre le memorie in ordine alfabetico, ognuna con il suo modo, banda e squelch. Quando trova un segnale si ferma: riparte dopo il silenzio indicato in «Ripresa dopo», o al massimo dopo la «Sosta massima» (0 = resta finché il segnale dura). In alto Pausa e Salta funzionano come nello scanner.</p>
    <p id="msStatus" class="mono">&nbsp;</p>
  </div>
  <div class="box">
    <h3>⚑ Memorie prioritarie</h3>
    <div class="row">
      <label class="check"><input type="checkbox" id="prOn"> Durante la scansione controlla le memorie prioritarie</label>
      <label>ogni (s)<input id="prEvery" type="number" min="0.5" max="30" step="0.5" style="width:80px"></label>
      <label class="check"><input type="checkbox" id="prInHold"> anche mentre ascolta un altro segnale</label>
    </div>
    <p class="hint">Segna fino a 5 memorie con ⚑ nella tabella qui sotto. Mentre lo scanner gira, Spectra le controlla di continuo e, se una si attiva, ci salta sopra subito, anche se si era fermato su un altro segnale. Normalmente quel controllo avviene solo nelle pause del segnale che sta ascoltando, quindi non si sente. Con «anche mentre ascolta» è più pronto, ma a ogni controllo l'audio ha un buco di circa un decimo di secondo. Le chiamate prioritarie compaiono nel registro con il banco «⚑ nome della memoria».</p>
    <p id="prStatus" class="mono muted"></p>
  </div>
  <form id="memForm" class="row box" hidden>
    <input type="hidden" name="mid">
    <label>Nome<input name="name" maxlength="40" placeholder="es. Ponte DMR Terminillo" style="width:220px"></label>
    <label>Nota<input name="note" maxlength="80" placeholder="facoltativa" style="width:220px"></label>
    <label class="check" id="memUpdRow" hidden><input type="checkbox" name="upd"> aggiorna anche frequenza e parametri con quelli attuali</label>
    <span id="memParams" class="muted mono"></span>
    <button type="submit" class="primary">Salva</button> <button type="button" id="btnMemCancel">Annulla</button>
  </form>
  <div>
    <h3>Memorie <small id="memTotal"></small></h3>
    <p class="hint">Un clic su ▶ richiama la memoria: frequenza, modo, banda, squelch e slot DMR tornano come li avevi salvati.</p>
    <div class="tablewrap"><table class="grid" id="memTable"><thead><tr><th>Nome</th><th>Frequenza</th><th>Modo</th><th>Banda</th><th>Squelch</th><th>Slot DMR</th><th title="Memoria prioritaria">⚑</th><th title="Inclusa nella scansione delle memorie">Scansione</th><th></th></tr></thead><tbody></tbody></table></div>
  </div>
</section>

<!-- ALIAS E ID -->
<section id="tAlias" class="tab">
  <div class="cols">
    <div>
      <h3>Alias di talkgroup e ID</h3>
      <p class="hint">Dai un nome a talkgroup e ID radio. Con <b>Ignora</b> la chiamata non si ascolta, non si registra e lo scanner passa oltre.</p>
      <form id="aliasForm" class="row">
        <label>Tipo<select name="kind"><option value="tg">Talkgroup</option><option value="id">ID radio</option></select></label>
        <label>Numero<input name="number" type="number" min="0" required style="width:110px"></label>
        <label>Nome<input name="name" maxlength="40" placeholder="Ripetitore locale"></label>
        <label class="check"><input type="checkbox" name="ignore"> Ignora</label>
        <button type="submit" class="primary">Salva</button>
      </form>
      <div class="tablewrap"><table class="grid" id="aliasTable">
        <thead><tr><th>Tipo</th><th>Numero</th><th>Nome</th><th>Ignora</th><th></th></tr></thead>
        <tbody></tbody>
      </table></div>
      <div class="row" style="margin-top:12px">
        <button id="btnAliasCsv">Esporta CSV</button>
        <input id="aliasFile" type="file" accept=".csv,.txt">
        <label>Tipo predefinito<select id="aliasKind"><option value="tg">Talkgroup</option><option value="id">ID radio</option></select></label>
        <label class="check"><input id="aliasReplace" type="checkbox"> Sostituisci tutti</label>
        <button id="btnAliasImport">Importa</button>
      </div>
      <p class="hint">Formato compatibile con il <code>group.csv</code> di dsd-fme/dsd-neo: <code>id,mode,name</code> con mode A (consenti) o B (blocca = ignora); prima riga di intestazione.</p>
    </div>
    <div>
      <h3>Database ID RadioID</h3>
      <p class="hint">Per i DMR radioamatoriali mostra nominativo, nome e località di chi trasmette, come OpenWebRX e i dashboard Pi-Star. Il file viene scaricato dall'indirizzo qui sotto (circa 30 MB) e consultato in locale.</p>
      <label>Indirizzo del database<input id="ridUrl" type="url" style="width:100%"></label>
      <p id="ridStatus" class="mono">-</p>
      <div class="row">
        <button id="btnRidUpdate" class="primary">Scarica / aggiorna</button>
        <label>Aggiorna ogni<select id="ridAuto"><option value="0">manuale</option><option value="7">7 giorni</option><option value="30">30 giorni</option></select></label>
      </div>
      <div class="row">
        <label>Prova un ID<input id="ridTest" type="number" placeholder="2220001" style="width:130px"></label>
        <button id="btnRidTest">Cerca</button>
      </div>
      <p id="ridResult" class="mono"></p>
    </div>
  </div>
</section>

<!-- ACARS -->
<section id="tAdsb" class="tab">
  <div class="row">
    <button id="btnAdsb" class="primary">▶ Avvia ADS-B</button>
    <label class="check"><input type="checkbox" id="adsbTrails" checked> Scie</label>
  </div>
  <p class="hint">Aerei in volo sopra di te, dai loro transponder ADS-B a 1090 MHz (readsb, solo ricezione). Mentre è attivo la chiavetta è occupata: ascolto e scansione si fermano. Per la portata conta l'antenna: un'antenna verticale corta (circa 6,9 cm, un quarto d'onda) all'aperto e in alto fa molta differenza rispetto all'antennina della chiavetta. Per la distanza Spectra usa la posizione della stazione (Altro → Radiosonde → Impostazioni). La mappa usa OpenStreetMap: serve Internet sul telefono o sul computer.</p>
  <p id="adsbStatus" class="mono">-</p>
  <div id="adsbMap"></div>
  <h3>Aerei <small id="adsbCount"></small></h3>
  <div class="tablewrap"><table class="grid" id="adsbTable"><thead><tr><th>Volo</th><th>Codice</th><th>Quota</th><th>Velocità</th><th>Rotta</th><th>Distanza</th><th>Squawk</th><th>Segnale</th><th>Visto</th></tr></thead><tbody></tbody></table></div>
  <details><summary>Console readsb</summary><pre id="adsbLog" style="height:120px"></pre></details>
</section>

<section id="tSat" class="tab">
  <div class="row">
    <button id="btnSatUpd">↻ Aggiorna dati</button>
    <label class="check"><input type="checkbox" id="satAuto"> Ascolto automatico dei passaggi dei preferiti</label>
    <label>Elevazione minima (°)<input id="satMinEl" type="number" min="0" max="80" step="1" style="width:70px"></label>
    <button id="btnSatStop" class="danger" hidden>■ Smetti di seguire</button>
  </div>
  <p class="hint">Previsione dei passaggi dei satelliti radioamatoriali sulla tua posizione, con la correzione automatica dell'effetto Doppler durante l'ascolto. Con «Ascolto automatico», quando inizia un passaggio di un satellite preferito (★) Spectra si sintonizza da solo e alla fine torna a quello che stava facendo (scansione compresa). Elenco dei satelliti attivi, orbite e frequenze dal progetto Ferrite (che li ricava da CelesTrak e SatNOGS), aggiornati da soli ogni giorno. Si ascoltano i satelliti in FM (ripetitori, ISS) e l'APRS; per i transponder SSB e la telemetria digitale servono altri programmi.</p>
  <p id="satStatus" class="mono">-</p>
  <div id="satTrack" class="sattrack" hidden></div>
  <div class="cols">
    <div>
      <h3>Prossimi passaggi dei preferiti</h3>
      <div class="tablewrap"><table class="grid" id="satPasses"><thead><tr><th>Satellite</th><th>Inizio</th><th>Durata</th><th>Elev. max</th><th>Da → a</th><th>Frequenza</th><th></th></tr></thead><tbody></tbody></table></div>
    </div>
    <div>
      <h3 id="satPolarTitle">Traiettoria</h3>
      <canvas id="satPolar" width="320" height="320"></canvas>
      <p class="hint">Cielo visto dall'alto: il centro è lo zenit, il bordo l'orizzonte, il nord in alto. Clic su un passaggio per vederne la traiettoria.</p>
    </div>
  </div>
  <h3>Satelliti <small id="satCount"></small></h3>
  <div class="row"><input id="satFilter" type="search" placeholder="Cerca per nome o numero NORAD" style="min-width:240px"></div>
  <div class="tablewrap"><table class="grid" id="satList"><thead><tr><th>★</th><th>Satellite</th><th>NORAD</th><th>Frequenza di ascolto</th><th>Ora</th><th></th></tr></thead><tbody></tbody></table></div>
  <p id="satCredit" class="hint"></p>
</section>

<section id="tAprs" class="tab">
  <div class="row">
    <button id="btnAprs2m" class="primary">▶ Ascolta 144.800</button>
    <button id="btnAprs70" class="primary">▶ Ascolta 432.500</button>
    <button id="btnAprsStop" class="danger">■ Ferma</button>
    <button id="btnAprsClear">Svuota elenco</button>
  </div>
  <p class="hint">Riceve i pacchetti APRS a 1200 baud con Dire Wolf, solo in ricezione. I pulsanti sintonizzano la frequenza in Ascolto con il modo <b>APRS</b>, che puoi scegliere anche a mano, in una memoria o in un banco. L'audio dei pacchetti si sente come in FM. Per la distanza delle stazioni Spectra usa la posizione inserita in Altro → Radiosonde → Impostazioni.</p>
  <p id="apStatus" class="mono">-</p>
  <div class="tablewrap"><table class="grid" id="apTable"><thead><tr><th>Stazione</th><th>Tipo</th><th>Posizione</th><th>Distanza</th><th>Commento o messaggio</th><th>Via</th><th>Pacchetti</th><th>Ultimo</th></tr></thead><tbody></tbody></table></div>
  <h3>Pacchetti in transito</h3>
  <pre id="apLog" class="syslog aprslog"></pre>
</section>

<section id="tSonde" class="tab">
  <div class="row">
    <button id="btnSonde" class="primary">▶ Avvia ricerca radiosonde</button>
    <a id="sdMap" class="btn" href="#" target="_blank" rel="noopener" hidden>🗺 Mappa di auto_rx</a>
    <button id="btnSdClear">Svuota elenco</button>
  </div>
  <p class="hint">Cerca le radiosonde meteo in tutta la banda <b>400-406 MHz</b> (Vaisala RS41/RS92, Graw DFM, Meteomodem M10/M20, iMet e altre) con radiosonde_auto_rx. I lanci di solito sono verso le <b>00 e le 12 UTC</b> (1:00 e 13:00 in Italia d'inverno, 2:00 e 14:00 d'estate); in quota si sentono anche a centinaia di km. Durante la ricerca la chiavetta è occupata: scansione e ascolto si fermano, e ripartono quando premi Ferma o scegli un'altra funzione.</p>
  <p id="sdStatus" class="mono">-</p>
  <div class="tablewrap"><table class="grid" id="sdTable"><thead><tr><th>Sonda</th><th>MHz</th><th>Quota</th><th>Sale/scende</th><th>Temp.</th><th>Distanza</th><th>Ultimo dato</th><th></th></tr></thead><tbody></tbody></table></div>
  <details class="box sect" id="sdCfgBox">
    <summary>Impostazioni radiosonde</summary>
    <form id="sdCfg">
      <div class="row">
        <label>Da (MHz)<input name="min_mhz" class="fqin" type="text" inputmode="decimal" style="width:100px"></label>
        <label>A (MHz)<input name="max_mhz" class="fqin" type="text" inputmode="decimal" style="width:100px"></label>
      </div>
      <p class="hint">La tua posizione serve a calcolare la distanza delle sonde. Resta sul Raspberry, salvo che attivi l'invio a SondeHub con «condividi la posizione».</p>
      <div class="row">
        <label>Latitudine<input name="lat" class="fqin" type="text" inputmode="decimal" style="width:120px" placeholder="41.90"></label>
        <label>Longitudine<input name="lon" class="fqin" type="text" inputmode="decimal" style="width:120px" placeholder="12.50"></label>
        <label>Quota (m)<input name="alt" class="fqin" type="text" inputmode="decimal" style="width:90px"></label>
        <button type="button" id="btnSdGeo">📍 Usa la posizione di questo dispositivo</button>
      </div>
      <div class="row">
        <label>Nominativo<input name="callsign" maxlength="12" style="width:120px" placeholder="IW0FZP"></label>
        <label class="check"><input type="checkbox" name="sondehub"> Invia i dati a SondeHub (rete mondiale degli appassionati)</label>
        <label class="check"><input type="checkbox" name="share_position"> Condividi la posizione della stazione</label>
      </div>
      <button type="submit" class="primary">Salva</button>
    </form>
  </details>
</section>

<section id="tAcars" class="tab">
  <div class="row">
    <button id="btnAcars" class="primary">▶ Avvia ACARS</button>
    <label>Frequenze (MHz)<input id="acFreqs" style="width:250px"></label>
    <label class="check"><input id="acDown" type="checkbox"> Solo messaggi degli aerei</label>
    <label class="check toggle" title="All'accensione Spectra avvia l'ACARS invece della scansione"><input id="acAuto" type="checkbox"> ACARS automatico all'accensione</label>
  </div>
  <p class="hint">ACARS: messaggi dati tra aerei e terra, in AM a 2400 bit/s. In Europa 131,725 MHz è la principale, 131,525 e 131,825 le secondarie: acarsdec le decodifica insieme. Mentre l'ACARS è attivo la chiavetta è occupata, quindi scansione e ascolto sono sospesi.</p>
  <div id="acStatus" class="mono muted">&nbsp;</div>
  <div class="row">
    <label>Cerca marche, volo o testo<input id="acQ" placeholder="I-ADJA, AZ1234…"></label>
    <label>Label<input id="acLabel" style="width:70px" placeholder="H1"></label>
    <label>Periodo<select id="acHours"><option value="1">ultima ora</option><option value="24" selected>24 ore</option><option value="168">7 giorni</option><option value="">tutto</option></select></label>
    <button id="btnAcRefresh">Aggiorna</button>
    <button id="btnAcCsv">Esporta CSV</button>
    <button id="btnAcClear" class="danger">Svuota</button>
  </div>
  <div class="cols">
    <div>
      <h3>Messaggi <small id="acTotal"></small></h3>
      <div class="tablewrap"><table class="grid" id="acTable">
        <thead><tr><th>Ora</th><th>MHz</th><th>dB</th><th>Marche</th><th>Volo</th><th>Label</th><th>Testo</th></tr></thead>
        <tbody></tbody>
      </table></div>
    </div>
    <div>
      <h3>Aerei</h3>
      <div class="tablewrap"><table class="grid" id="acPlanes">
        <thead><tr><th>Marche</th><th>Voli</th><th>Msg</th><th>Ultimo</th></tr></thead>
        <tbody></tbody>
      </table></div>
      <h3>Console acarsdec</h3>
      <pre id="acLog" style="height:180px"></pre>
    </div>
  </div>
</section>

<!-- DAB -->
<section id="tDab" class="tab">
  <div class="row">
    <button id="btnDabScan" class="primary">🔍 Cerca stazioni</button>
    <button id="btnDabScanStop" hidden>Annulla ricerca</button>
    <button id="btnDabStop" class="danger">■ Ferma DAB</button>
  </div>
  <p class="hint">Radio digitale DAB e DAB+. La prima volta, o quando cambi antenna o posto, premi <b>Cerca stazioni</b>: Spectra prova da solo tutti i canali e trova multiplex e stazioni (uno o due minuti). Poi basta un clic su ▶ accanto alla stazione. Mentre il DAB è attivo la chiavetta è occupata.</p>
  <p id="dabStatus" class="mono">&nbsp;</p>
  <div class="cols">
    <div>
      <h3 id="dabSvcTitle">Stazioni</h3>
      <div class="tablewrap"><table class="grid" id="dabSvc">
        <thead><tr><th></th><th>Stazione</th><th>Multiplex</th><th>Tipo</th><th>Testo</th></tr></thead>
        <tbody></tbody>
      </table></div>
    </div>
    <div>
      <div class="dabplayer">
        <div id="dabNow" class="dabname">Nessuna stazione</div>
        <div id="dabMeta" class="muted"></div>
        <img id="dabSlide" alt="" hidden>
        <div id="dabDls" class="dabdls"></div>
        <audio id="dabAudio" controls preload="none"></audio>
      </div>
      <details class="dabtech">
        <summary>Dettagli tecnici</summary>
        <h3>Multiplex trovati</h3>
        <div class="tablewrap"><table class="grid" id="dabEns">
          <thead><tr><th>Canale</th><th>MHz</th><th>Multiplex</th><th>Stazioni</th><th>Livello</th></tr></thead>
          <tbody></tbody>
        </table></div>
        <h3>Console welle-cli</h3>
        <pre id="dabLog" style="height:150px"></pre>
      </details>
    </div>
  </div>
</section>

<!-- IMPOSTAZIONI -->
<section id="tSet" class="tab">
  <details class="box sect" open>
    <summary>Impostazioni principali</summary>
  <form id="setForm" class="form setform" novalidate>
    <label>Guadagno (dB o "auto")<input name="device.gain"></label>
    <label>Correzione PPM<input name="device.ppm" type="number" step="1"></label>
    <label>Soglia SNR (dB, consigliata 10-12)<input name="scan.threshold_db" type="number" step="0.5"></label>
    <label>Squelch (dB)<input name="listen.squelch_db" type="number" step="0.5"></label>
    <label class="check"><input type="checkbox" name="listen.auto_squelch"> Squelch automatico</label>
    <label class="check"><input type="checkbox" name="recording.enabled"> Registra ogni chiamata (WAV)</label>
    <div class="wide"><button type="submit" class="primary">Salva</button></div>
  </form>
  </details>
  <details class="box sect">
    <summary>Rete Wi-Fi e hotspot</summary>
    <p class="hint">All'accensione il Raspberry cerca per 40 secondi il Wi-Fi di casa; se non lo trova (per esempio in giro) accende la rete <b>Spectra</b>. Collegando il telefono a quella rete, Spectra si apre da solo; altrimenti l'indirizzo è <code>http://10.42.0.1</code>. Per tornare al Wi-Fi di casa basta riavviare il Raspberry quando è in casa.</p>
    <p id="netStatus" class="mono">-</p>
    <div class="row">
      <label>Nome della rete hotspot<input id="hsName" maxlength="32" style="width:180px"></label>
      <label>Nuova password (8-63 caratteri)<input id="hsPw" type="password" minlength="8" maxlength="63" style="width:200px" autocomplete="new-password"></label>
      <button id="btnHs">Salva</button>
    </div>
  </details>
  <details class="box sect" id="tlsBox">
    <summary>Connessione sicura (https)</summary>
    <p class="hint">Togli la scritta «Non sicura» dal browser e dall'app installata sul Mac. Spectra ha un suo certificato: basta dire <b>una volta</b> a ogni computer o telefono di fidarsi, poi aprire Spectra con l'indirizzo <b>https</b>. L'indirizzo http continua a funzionare (serve anche all'hotspot).</p>
    <p id="tlsStatus" class="mono">-</p>
    <div class="row">
      <a id="tlsCa" class="btn primary" href="/spectra-ca.crt" download>⬇ Scarica il certificato di Spectra</a>
      <a id="tlsOpen" class="btn" href="#">Apri Spectra in https</a>
    </div>
    <ol class="hint steps">
      <li><b>Mac</b>: apri il file scaricato (si apre Accesso Portachiavi) → doppio clic su «Spectra IW0FZP (CA locale)» → <i>Fidati</i> → «Quando si usa questo certificato»: <b>Fidati sempre</b> → chiudi e conferma con la password del Mac. Poi apri l'indirizzo https e reinstalla l'app da lì (Safari: File → Aggiungi al Dock).</li>
      <li><b>iPhone e iPad</b>: tocca «Scarica il certificato» in Safari → <i>Consenti</i> → Impostazioni → <i>Profilo scaricato</i> → Installa. Poi Impostazioni → Generali → Info → <i>Impostazioni certificati attendibili</i> → attiva «Spectra IW0FZP».</li>
      <li><b>Android</b>: scarica il certificato → Impostazioni → Sicurezza (o Password e sicurezza) → <i>Crittografia e credenziali</i> → Installa un certificato → <b>Certificato CA</b> → scegli spectra-ca.crt.</li>
    </ol>
    <p id="tlsFp" class="mono muted"></p>
  </details>
  <details class="box sect">
    <summary>Accesso con password</summary>
    <p class="hint">Con la password, chi apre Spectra dal telefono o dal computer deve prima entrare. Senza password chiunque sia sulla tua rete Wi-Fi (o sull'hotspot) può cambiare impostazioni e caricare aggiornamenti. Il flusso MP3 per VLC e app radio continua a funzionare: il suo indirizzo contiene una chiave, che cambia ogni volta che cambi la password. Password dimenticata: dal terminale del Raspberry <code>sudo rm ~/spectra/data/accesso.json && sudo systemctl restart spectra</code>.</p>
    <p id="auStatus" class="mono">-</p>
    <div class="row">
      <label id="auOldL">Password attuale<input id="auOld" type="password" autocomplete="current-password" style="width:180px"></label>
      <label>Nuova password (6-64 caratteri)<input id="auNew" type="password" autocomplete="new-password" maxlength="64" style="width:180px"></label>
      <label>Ripeti la nuova<input id="auNew2" type="password" autocomplete="new-password" maxlength="64" style="width:180px"></label>
    </div>
    <div class="row">
      <button id="btnAuSave" class="primary">Salva password</button>
      <button id="btnAuOff" class="danger">Togli la password</button>
      <button id="btnAuOut">Esci da questo dispositivo</button>
    </div>
  </details>
  <details class="box sect">
    <summary>Backup e ripristino</summary>
    <p class="hint">Un unico file con tutte le impostazioni, i banchi, le frequenze escluse, l'opzione di avvio automatico e, se scelto, l'intero registro delle frequenze ricevute. Serve anche per trasferire Spectra su un altro Raspberry o dopo una reinstallazione.</p>
    <div class="row">
      <label class="check"><input id="bkLog" type="checkbox" checked> Includi il registro</label>
      <button id="btnBackup" class="primary">⬇ Scarica backup completo</button>
    </div>
    <div class="row">
      <input id="rsFile" type="file" accept=".json,application/json">
      <label class="check"><input id="rsLog" type="checkbox" checked> Ripristina anche il registro</label>
      <button id="btnRestore" class="danger">⬆ Ripristina</button>
    </div>
    <p class="hint">Il ripristino sostituisce impostazioni e banchi attuali (e il registro, se spuntato). Conviene scaricare prima un backup della situazione attuale.</p>
    <h3>Backup automatici</h3>
    <div class="row">
      <label class="check"><input id="bkAuto" type="checkbox"> Backup completo ogni giorno</label>
      <label>alle ore<select id="bkHour"></select></label>
      <label>conserva gli ultimi<input id="bkKeep" type="number" min="1" max="365" style="width:70px"></label>
      <button id="btnBkNow">Esegui backup ora</button>
      <button id="btnBkDelAll" class="danger">Elimina tutti</button>
    </div>
    <div class="tablewrap"><table class="grid" id="bkTable">
      <thead><tr><th>Backup</th><th>Data</th><th>Dimensione</th><th></th></tr></thead>
      <tbody></tbody>
    </table></div>
  </details>
  <details class="box sect">
    <summary>Archivio dati e pulizia del registro</summary>
    <p class="hint">Registro, chiamate, messaggi ACARS, database ID, registrazioni e backup vengono salvati sulla chiavetta USB con etichetta <code>SPECTRA</code>, per non consumare la scheda SD. Se la chiavetta manca si usa la SD; inserendola o togliendola Spectra si riavvia da solo e cambia supporto.</p>
    <p id="dataStatus" class="mono">-</p>
    <h3>Pulizia automatica del registro</h3>
    <p class="hint">Sessioni, chiamate e messaggi ACARS più vecchi del periodo scelto vengono cancellati da soli una volta al giorno, così il registro resta veloce e la chiavetta non si riempie. Memorie, banchi, alias e modi fissati non vengono toccati. Le registrazioni audio hanno già il loro limite di spazio.</p>
    <div class="row">
      <label>Conserva il registro per<select id="rgDays">
        <option value="30">30 giorni</option><option value="60">60 giorni</option><option value="90">90 giorni</option>
        <option value="180">6 mesi</option><option value="365">1 anno</option><option value="730">2 anni</option><option value="0">sempre (nessuna pulizia)</option>
      </select></label>
      <button id="btnRgSave">Salva</button>
      <button id="btnRgNow">Pulisci ora</button>
    </div>
    <p id="rgStatus" class="mono muted">&nbsp;</p>
  </details>
  <details class="box sect">
    <summary>Aggiorna Spectra</summary>
    <h3>Da GitHub</h3>
    <p class="hint">Scarica l'ultima versione da <a href="https://github.com/iw0fzp/Spectra" target="_blank" rel="noopener">github.com/iw0fzp/Spectra</a> e riavvia Spectra. Impostazioni, memorie e registro restano; la versione attuale viene conservata in <code>~/spectra.prev</code>.</p>
    <div class="row">
      <button id="btnGhCheck">Controlla</button>
      <button id="btnGhUpd" class="primary" disabled>Aggiorna da GitHub</button>
    </div>
    <p id="ghStatus" class="mono muted"></p>
    <ul id="ghLog" class="muted"></ul>
    <h3>Da file</h3>
    <p class="hint">Scegli il file <code>install-spectra.sh</code> che hai ricevuto (dal computer o dal telefono) e premi Aggiorna: Spectra installa i file nuovi e si riavvia da solo; la pagina si ricarica quando ha finito. Impostazioni, memorie e registro restano. La versione precedente viene conservata in <code>~/spectra.prev</code>.</p>
    <div class="row">
      <input id="updFile" type="file" accept=".sh,.txt,text/plain,application/x-sh">
      <button id="btnUpd" class="primary" disabled>Aggiorna</button>
    </div>
    <p id="updStatus" class="mono muted"></p>
    <div class="row" id="rbRow" hidden>
      <button id="btnRollback">↩ Torna alla versione precedente</button>
      <span id="rbInfo" class="muted"></span>
    </div>
    <p class="hint" id="rbHint" hidden>Rimette i file della versione precedente (impostazioni, memorie e registro restano) e riavvia Spectra. Le parti di sistema installate da SSH non cambiano. Puoi anche ripensarci: dopo il ritorno, lo stesso pulsante riporta alla versione che hai appena lasciato.</p>
  </details>
  <details class="box sect" id="rpiBox">
    <summary>Raspberry</summary>
    <p id="rpiStatus" class="mono">-</p>
    <p id="rpiNeedSsh" class="hint" hidden>Per questi comandi serve una volta l'installazione completa da SSH (<code>cd ~/spectra &amp;&amp; sudo ./install.sh</code>, oppure <code>bash install-spectra.sh</code>). Finché non la fai funziona solo «Riavvia Spectra».</p>
    <div class="row">
      <button id="btnRestart">Riavvia Spectra</button>
      <button id="btnSysUpg" class="rpiCmd">Aggiorna il sistema</button>
      <button id="btnReboot" class="rpiCmd">Riavvia Raspberry</button>
      <button id="btnPoweroff" class="rpiCmd danger">Spegni Raspberry</button>
    </div>
    <p class="hint">«Aggiorna il sistema» scarica e installa gli aggiornamenti di Raspberry Pi OS (apt): può richiedere da pochi minuti a mezz'ora e intanto Spectra continua a funzionare. Dopo lo spegnimento, per riaccendere il Raspberry bisogna staccare e riattaccare l'alimentazione.</p>
    <pre id="upgLog" class="syslog" hidden></pre>
    <h3>Alimentazione e temperatura</h3>
    <p id="hlStatus" class="mono">-</p>
    <div class="tablewrap"><table class="grid" id="hlTable"><thead><tr><th>Quando</th><th>Avviso</th></tr></thead><tbody></tbody></table></div>
    <div class="row"><button id="btnHlClear">Svuota avvisi</button></div>
    <p class="hint">Spectra controlla ogni 5 secondi se l'alimentatore dà abbastanza tensione e la temperatura della CPU (avviso da 75 °C, rallentamento da 80 °C). Un alimentatore debole è la causa più comune della chiavetta che si stacca da sola.</p>
  </details>
  <details class="box sect">
    <summary>Avanzate</summary>
  <p class="hint">Opzioni tecniche: di solito non serve cambiarle.</p>
  <form id="setForm2" class="form setform" novalidate>
    <h3 class="wide">Chiavetta</h3>
    <label>Indice dispositivo<input name="device.index" type="number" step="1" min="0"></label>
    <label>Offset di sintonia (Hz)<input name="device.offset_hz" type="number" step="1000"></label>
    <h3 class="wide">Scansione</h3>
    <label>Attesa a fine segnale (s)<input name="scan.hang_s" type="number" step="0.5"></label>
    <label>Ascolto massimo (s)<input name="scan.max_hold_s" type="number" step="1"></label>
    <label>Pausa canale dopo "Salta" (s)<input name="scan.skip_s" type="number" step="1"></label>
    <label>Nuova sessione dopo silenzio di (s)<input name="scan.session_gap_s" type="number" step="1"></label>
    <label>Sample rate scansione (S/s)<input name="scan.sample_rate" type="number" step="1000"></label>
    <h3 class="wide">Ascolto</h3>
    <label>Margine dello squelch automatico (dB)<input name="listen.auto_margin_db" type="number" step="0.5" min="1" max="15"></label>
    <label>Guadagno audio FM<input name="listen.audio_gain" type="number" step="0.1"></label>
    <label class="check" title="Nei modi digitali misura di quanto il segnale è fuori centro e lo ricentra da solo: utile con le chiavette senza TCXO"><input type="checkbox" name="listen.afc"> AFC: ricentra la frequenza nei modi digitali</label>
    <label>Correzione AFC massima (kHz)<input name="listen.afc_max_khz" type="number" step="0.5" min="1" max="12"></label>
    <h3 class="wide">Decoder DMR</h3>
    <label title="dsd-fme decodifica tutti i modi digitali. digiham è il decoder DMR di OpenWebRX: se scelto, si usa per DMR e DMR diretto; gli altri modi e l'AUTO restano a dsd-fme">Decoder per il DMR<select name="decoder.engine"><option value="dsd-fme">dsd-fme</option><option value="digiham">digiham (OpenWebRX)</option></select></label>
    <p class="wide muted" id="dhState"></p>
    <h3 class="wide">Decoder dsd-fme</h3>
    <label>Eseguibile<input name="decoder.binary"></label>
    <label>Argomenti extra (spazio)<input name="decoder.extra_args"></label>
    <label>Opzioni AUTO (prima prova)<input name="decoder.mode_args.AUTO"></label>
    <label>Opzioni AUTO (seconda prova)<input name="decoder.mode_args.AUTO2"></label>
    <label>Opzioni DMR<input name="decoder.mode_args.DMR"></label>
    <label>Opzioni DMR diretto/DCDM<input name="decoder.mode_args.DMRDM"></label>
    <label>Opzioni D-STAR<input name="decoder.mode_args.DSTAR"></label>
    <label>Opzioni NXDN48<input name="decoder.mode_args.NXDN48"></label>
    <label>Opzioni NXDN96<input name="decoder.mode_args.NXDN96"></label>
    <label>Opzioni YSF<input name="decoder.mode_args.YSF"></label>
    <label>Opzioni M17<input name="decoder.mode_args.M17"></label>
    <label>Opzioni dPMR<input name="decoder.mode_args.DPMR"></label>
    <label class="check"><input type="checkbox" name="decoder.dmr_inverted"> DMR con polarità invertita (-xr)</label>
    <label>Audio DMR da dsd-fme<select name="decoder.dmr_audio"><option value="auto">riconoscimento automatico</option><option value="stereo">stereo (uno slot per canale)</option><option value="mono">mono</option></select></label>
    <h3 class="wide">Registrazione audio</h3>
    <label class="check"><input type="checkbox" name="recording.fm"> Anche le trasmissioni FM</label>
    <label>Durata minima (s)<input name="recording.min_s" type="number" step="0.5" min="0"></label>
    <label>Spazio massimo (MB)<input name="recording.max_mb" type="number" step="50" min="50"></label>
    <div class="wide"><button type="submit" class="primary">Salva</button></div>
  </form>
  </details>
</section>

<!-- DECODER -->
<section id="tDec" class="tab">
  <div class="row"><button id="btnDecClear">Pulisci</button><label class="check"><input id="decPause" type="checkbox"> Pausa</label></div>
  <pre id="decLog"></pre>
</section>

<div id="toast"></div>
<script src="/static/app.js"></script>
</body>
</html>
__SPECTRA_FINE_FILE__

cat > static/login.html <<'__SPECTRA_FINE_FILE__'
<!DOCTYPE html>
<html lang="it">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Spectra · accesso</title>
<link rel="icon" type="image/svg+xml" href="/static/icon.svg">
<link rel="icon" type="image/png" sizes="32x32" href="/static/favicon-32.png">
<link rel="apple-touch-icon" href="/static/apple-touch-icon.png">
<meta name="theme-color" content="#171b1e">
<link rel="stylesheet" href="/static/style.css">
<style>
  body { display: flex; min-height: 100vh; align-items: center; justify-content: center; padding: 16px; }
  .login { width: 100%; max-width: 340px; background: var(--panel); border: 1px solid var(--line); border-radius: 12px; padding: 24px 22px; }
  .login .brand { justify-content: center; margin-bottom: 6px; }
  .login .by { text-align: center; color: var(--muted); font-size: 12px; margin: 0 0 20px; }
  .login input[type=password] { width: 100%; margin: 6px 0 12px; font-size: 17px; padding: 10px 12px; }
  .login button { width: 100%; padding: 10px; font-size: 16px; margin-top: 14px; }
  .login .err { color: var(--red); min-height: 1.3em; margin: 10px 0 0; text-align: center; }
</style>
</head>
<body>
<form class="login" id="f">
  <div class="brand"><img src="/static/icon.svg" alt="" width="46" height="46"><span class="name">Spectra</span></div>
  <p class="by">creato da IW0FZP</p>
  <label for="pw">Password</label>
  <input id="pw" type="password" autocomplete="current-password" autofocus required>
  <label class="check"><input id="rem" type="checkbox" checked> Ricorda questo dispositivo per 90 giorni</label>
  <button type="submit" class="primary">Entra</button>
  <p class="err" id="err"></p>
</form>
<script>
document.getElementById('f').onsubmit = async e => {
  e.preventDefault();
  const err = document.getElementById('err'); err.textContent = '';
  try {
    const r = await fetch('/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ password: document.getElementById('pw').value, remember: document.getElementById('rem').checked }) });
    const j = await r.json().catch(() => ({}));
    if (r.ok) { location.replace('/'); return; }
    err.textContent = j.error || ('Errore ' + r.status);
    document.getElementById('pw').select();
  } catch (_) { err.textContent = 'Spectra non risponde'; }
};
</script>
</body>
</html>
__SPECTRA_FINE_FILE__

cat > static/style.css <<'__SPECTRA_FINE_FILE__'
/* titolo: Orbitron (SIL Open Font License, vedi orbitron-OFL.txt), lo stile dei pannelli degli strumenti */
@font-face { font-family: "Orbitron"; src: url("/static/orbitron.woff2") format("woff2"); font-weight: 700; font-display: swap; }
:root {
  --bg: #0f1214; --panel: #171b1e; --panel2: #1e2327; --line: #2a3036;
  --fg: #d9dee2; --muted: #7d8a94; --acc: #3fd18b; --amber: #ffb547;
  --red: #ef5b5b; --blue: #4aa8ff;
  font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--fg); font-size: 14px; }
header { display: flex; align-items: center; gap: 14px; padding: 10px 18px; background: var(--panel); border-bottom: 1px solid var(--line); position: sticky; top: 0; z-index: 5; }
.brand { display: flex; align-items: center; gap: 9px; }
.brand { gap: 12px; }
.brand img { display: block; border-radius: 11px; }
.brand .name { font-family: "Orbitron", system-ui, sans-serif; font-size: 28px; font-weight: 700; letter-spacing: 2px; line-height: 1; text-transform: uppercase; }
.brand .sub { font-size: 11px; color: var(--muted); border: 1px solid var(--line); border-radius: 4px; padding: 1px 5px; }
.spacer { flex: 1; }
.badge { padding: 3px 10px; border-radius: 12px; font-size: 12px; font-weight: 700; letter-spacing: .5px; background: #333; }
.badge.listen { background: var(--blue); color: #001; }
.badge.scan { background: var(--acc); color: #012; }
.badge.hold { background: var(--amber); color: #210; }
.badge.wait { background: #5a2222; color: #fdd; }
.badge.auto { background: transparent; border: 1px solid var(--acc); color: var(--acc); }
label.toggle { background: var(--panel2); border: 1px solid var(--line); border-radius: 6px; padding: 6px 10px; }
.box { margin-top: 24px; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 4px 16px 10px; }
button, select, input { font: inherit; color: var(--fg); background: var(--panel2); border: 1px solid var(--line); border-radius: 6px; padding: 6px 10px; }
button { cursor: pointer; }
button:hover:not(:disabled) { border-color: var(--muted); }
button:disabled { opacity: .4; cursor: default; }
button.primary { background: #1f6f4a; border-color: #2a8a5d; }
button.danger { background: #5a2222; border-color: #7a2c2c; }
button.ghost { background: transparent; }
input[type=range] { padding: 0; accent-color: var(--acc); }

.display { display: grid; grid-template-columns: auto 1fr; gap: 6px 24px; padding: 16px; background: linear-gradient(#11161a, #0c0f11); border-bottom: 1px solid var(--line); }
.disp-main { display: flex; align-items: baseline; gap: 8px; }
.freq { font-family: "DejaVu Sans Mono", Consolas, monospace; font-size: 44px; color: var(--acc); text-shadow: 0 0 12px rgba(63,209,139,.35); }
.unit { color: var(--muted); }
.disp-side { display: grid; grid-template-columns: repeat(3, auto) 1fr; gap: 4px 18px; align-items: center; }
.lbl { color: var(--muted); font-size: 12px; }
.meter { position: relative; height: 18px; background: #0a0c0d; border: 1px solid var(--line); border-radius: 4px; min-width: 160px; overflow: hidden; }
.meter div { height: 100%; width: 0; background: linear-gradient(90deg, #2a8a5d, var(--acc), var(--amber)); transition: width .15s; }
.meter span { position: absolute; inset: 0; text-align: center; font-size: 12px; line-height: 16px; }
.info { grid-column: 1 / -1; font-family: monospace; color: var(--amber); min-height: 18px; }
.disp-btns { grid-column: 1 / -1; display: flex; flex-wrap: wrap; gap: 8px; }

canvas { display: block; width: 100%; background: #080a0b; border-bottom: 1px solid var(--line); }
.canvas-lbl { font-size: 12px; color: var(--muted); padding: 2px 16px; }

.tabs { display: flex; gap: 2px; padding: 0 12px; background: var(--panel); border-bottom: 1px solid var(--line); overflow-x: auto; }
.tabs button { border: 0; border-radius: 0; background: transparent; padding: 10px 14px; color: var(--muted); border-bottom: 2px solid transparent; }
.tabs button.active { color: var(--fg); border-bottom-color: var(--acc); }
.tab { display: none; padding: 14px 16px 40px; }
.tab.active { display: block; }
.row { display: flex; flex-wrap: wrap; gap: 10px; align-items: flex-end; margin-bottom: 12px; }
label { display: flex; flex-direction: column; gap: 4px; font-size: 12px; color: var(--muted); }
label.inline { flex-direction: row; align-items: center; gap: 8px; }
label.check { flex-direction: row; align-items: center; gap: 6px; color: var(--fg); }
label input, label select { color: var(--fg); font-size: 14px; }
#lFreq { width: 140px; font-family: monospace; }
.hint, .muted { color: var(--muted); font-size: 12px; }
h3 { margin: 18px 0 8px; font-size: 14px; color: var(--fg); }
h3 small { color: var(--muted); font-weight: 400; }

table.grid { width: 100%; border-collapse: collapse; font-size: 13px; }
.grid th { text-align: left; color: var(--muted); font-weight: 500; border-bottom: 1px solid var(--line); padding: 6px; }
.grid td { border-bottom: 1px solid #20262a; padding: 5px 6px; }
.grid tr:hover td { background: #161b1f; }
.grid td.mono, .mono { font-family: monospace; }
.grid button { padding: 2px 8px; font-size: 12px; }
.grid td.nowrap { white-space: nowrap; }
.grid button.mem.saved { color: #f0b429; border-color: #f0b429; }
a.f { color: var(--acc); cursor: pointer; text-decoration: none; font-family: monospace; }

details { margin: 12px 0; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 8px 12px; }
summary { cursor: pointer; color: var(--acc); }
.form { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px 14px; margin-top: 10px; }
.form .wide { grid-column: 1 / -1; }
.form h3 { margin-bottom: 0; }
.cols { display: grid; grid-template-columns: 2fr 1fr; gap: 24px; }
ul.live { list-style: none; padding: 0; margin: 0 0 8px; max-height: 300px; overflow-y: auto; }
ul.live li { display: flex; gap: 10px; align-items: center; padding: 4px 6px; border-bottom: 1px solid #20262a; font-size: 13px; }
ul.live li .t { color: var(--muted); font-family: monospace; }
ul.live li button { margin-left: auto; padding: 1px 7px; font-size: 12px; }
pre#decLog { background: #080a0b; border: 1px solid var(--line); border-radius: 6px; padding: 10px; height: 420px; overflow-y: auto; font-size: 12px; color: #9fd8b5; white-space: pre-wrap; }
#toast { position: fixed; bottom: 16px; right: 16px; display: flex; flex-direction: column; gap: 6px; z-index: 10; }
#toast div { background: #3a1f1f; border: 1px solid var(--red); padding: 8px 12px; border-radius: 6px; max-width: 380px; font-size: 13px; }
#toast div.ok { background: #1c3a2b; border-color: var(--acc); }

@media (max-width: 760px) {
  .display { grid-template-columns: 1fr; }
  .freq { font-size: 34px; }
  .disp-side { grid-template-columns: 1fr 1fr; }
  .meter, .smeter { grid-column: 1 / -1; max-width: none; }
  .cols { grid-template-columns: 1fr; }
  .grid { font-size: 12px; }
}

.calls { grid-column: 1 / -1; display: flex; flex-direction: column; gap: 4px; }
.callrow { display: flex; flex-wrap: wrap; gap: 6px 14px; align-items: center; font-family: monospace; font-size: 14px; background: #12181c; border: 1px solid var(--line); border-radius: 6px; padding: 5px 10px; }
.callrow .slot { background: var(--blue); color: #001; border-radius: 4px; padding: 0 6px; font-weight: 700; }
.callrow .md { color: var(--acc); font-weight: 700; }
.callrow .tg { color: var(--amber); }
.callrow .who { color: var(--fg); }
.callrow .enc { background: #5a2222; color: #fdd; border-radius: 4px; padding: 0 6px; }
.callrow.ign { opacity: .5; text-decoration: line-through; }
audio.mini { height: 28px; width: 210px; vertical-align: middle; }

.badge.acars { background: #7f77dd; color: #120f2e; }
#acTable td.txt { font-family: monospace; font-size: 12px; white-space: pre-wrap; word-break: break-word; max-width: 420px; }
#acTable tr.new td { background: #1c2a22; }
pre#acLog { background: #080a0b; border: 1px solid var(--line); border-radius: 6px; padding: 8px; overflow-y: auto; font-size: 11px; color: #9fd8b5; white-space: pre-wrap; }
#acTable td:first-child { white-space: nowrap; }
.brand .ver { font-size: 12px; font-family: monospace; color: var(--acc); border: 1px solid var(--line); border-radius: 4px; padding: 1px 6px; }
.brand .by { font-size: 12px; color: var(--muted); }
#btnAudio { white-space: nowrap; }
[hidden] { display: none !important; }

.badge.dab, .badge.dabscan { background: #5dcaa5; color: #04342c; }
.dabplayer { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 14px; display: flex; flex-direction: column; gap: 10px; }
.dabname { font-size: 22px; font-weight: 700; color: var(--acc); }
.dabdls { font-family: monospace; color: var(--amber); min-height: 20px; }
#dabSlide { width: 100%; max-width: 320px; border-radius: 6px; background: #000; }
#dabAudio { width: 100%; }
#dabSvc tr.sel td, #dabEns tr.sel td { background: #1c2a22; }
pre#dabLog { background: #080a0b; border: 1px solid var(--line); border-radius: 6px; padding: 8px; overflow-y: auto; font-size: 11px; color: #9fd8b5; white-space: pre-wrap; }

#memTable tr.active td { background: color-mix(in srgb, var(--acc) 18%, transparent); }
#memTable td:last-child { white-space: nowrap; }
#memForm { flex-wrap: wrap; align-items: end; }
.badge.paused { background: #6aa9ff; color: #012; }

/* --- intestazione e adattamento ai telefoni --- */
.brand .meta { display: flex; align-items: center; gap: 9px; }
.hbar { display: flex; align-items: center; gap: 12px; flex: 1; min-width: 0; }
.usbicon { display: inline-flex; align-items: center; justify-content: center; width: 30px; height: 30px; border-radius: 8px; }
.usbicon.off { color: #ff6b6b; background: rgba(255, 80, 80, .14); }
.usbicon.on { color: var(--acc); background: rgba(80, 220, 160, .12); }
.badge.auto .s { display: none; }
.tablewrap { overflow-x: auto; -webkit-overflow-scrolling: touch; max-width: 100%; }
.tablewrap > table { min-width: 100%; }
#vol { width: 110px; }
@media (max-width: 760px) {
  header { flex-wrap: wrap; gap: 6px 10px; padding: 8px 12px; }
  .brand { width: 100%; gap: 10px; }
  .brand img { width: 34px; height: 34px; }
  .brand .name { font-size: 22px; letter-spacing: 1.5px; }
  .brand .meta { flex-direction: column; align-items: flex-start; gap: 2px; }
  .brand .by { display: inline; font-size: 11px; }
  .brand .ver { font-size: 11px; }
  .hbar { width: 100%; gap: 8px; }
  #vol { display: inline-block; width: 90px; flex: 0 1 90px; }
  #btnAudio { padding: 4px 8px; }
  #btnAudio .t { display: none; }
  .badge { font-size: 11px; padding: 3px 8px; }
  .badge.auto .t { display: none; }
  .badge.auto .s { display: inline; }
  main, section, .box { min-width: 0; }
  .row { flex-wrap: wrap; }
  .row input:not([type=checkbox]):not([type=range]), .row select { max-width: 100%; }
  .grid td, .grid th { white-space: nowrap; }
  pre#decLog { height: 300px; font-size: 11px; }
  #toast { left: 12px; right: 12px; }
  #toast div { max-width: none; }
}
.tabs button { white-space: nowrap; }
.disp-btns button { white-space: nowrap; }
@media (max-width: 760px) {
  .disp-btns { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 6px; }
  .disp-btns button { min-width: 0; padding: 8px 4px; font-size: 13px; overflow: hidden; text-overflow: ellipsis; }
  #btnLock .t { display: none; }
}
@media (max-width: 760px) {
  .cols > * { min-width: 0; }
  #stUrl { word-break: break-all; font-size: 13px !important; }
  input[type=file] { max-width: 100%; font-size: 13px; }
}

.bankstrip { display: flex; margin: 0 0 2px; border-top: 1px solid var(--line); }
.bankstrip > div { min-width: 0; padding: 3px 4px; border-left: 1px solid rgba(125,138,148,.55); overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 11px; line-height: 1.25; color: var(--muted); cursor: pointer; }
.bankstrip > div:first-child { border-left: 0; }
.bankstrip > div:nth-child(even) { background: rgba(255,255,255,.045); }
.bankstrip b { display: block; color: var(--fg); font-weight: 600; overflow: hidden; text-overflow: ellipsis; }
.bankstrip span { font-family: monospace; font-size: 10px; }
.bankstrip > div { box-sizing: border-box; flex: none; }
.bankstrip { padding: 0 !important; }

/* Impostazioni: riquadri che si aprono con un clic */
details.sect { padding: 0 16px; }
details.sect > summary { cursor: pointer; list-style: none; font-weight: 600; font-size: 15px; padding: 12px 0; display: flex; align-items: center; gap: 10px; }
details.sect > summary::-webkit-details-marker { display: none; }
details.sect > summary::before { content: '▸'; color: var(--acc); transition: transform .15s; }
details.sect[open] > summary::before { transform: rotate(90deg); }
details.sect[open] { padding-bottom: 12px; }
details.sect + details.sect { margin-top: 10px; }
details.sect h3:first-child { margin-top: 4px; }

.disp-main { flex-wrap: wrap; }
.memname { flex-basis: 100%; margin-top: -4px; font-size: 18px; font-weight: 600; color: #f0b429; letter-spacing: .3px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }

/* S-meter graduato */
.smeter { display: flex; align-items: center; gap: 12px; min-width: 0; max-width: 460px; background: linear-gradient(180deg, #0b1012, #070a0b); border: 1px solid var(--line); border-radius: 8px; padding: 4px 10px 2px 4px; }
.smeter canvas { flex: 1; min-width: 160px; height: 46px; display: block; border: 0; background: transparent; }
.smeter .sread { display: flex; flex-direction: column; align-items: flex-end; min-width: 92px; line-height: 1.15; }
.smeter .sread b { font-family: "DejaVu Sans Mono", Consolas, monospace; font-size: 22px; color: var(--acc); }
.smeter .sread b.open { color: #ffd166; }
.smeter .sread span { font-size: 11px; color: var(--muted); white-space: nowrap; }

.badge.memscan { background: #f0b429; color: #210; }

/* seconda riga di schede sotto «Altro» */
.tabs .more { margin-left: 0; }
.subtabs { background: var(--bg); padding-left: 24px; }
.subtabs button { padding: 7px 12px; font-size: 14px; }
@media (max-width: 760px) { .tabs .more { margin-left: 0; } .subtabs { padding-left: 12px; } }
@media (max-width: 760px) {
  #mainTabs { padding: 0 4px; justify-content: space-between; gap: 0; }
  #mainTabs button { padding: 10px 7px; font-size: 14px; }
}
@media (max-width: 370px) { #mainTabs button { padding: 10px 4px; font-size: 13px; } }
#mainTabs .s { display: none; }
@media (max-width: 480px) { #mainTabs [data-tab=tSet] .t { display: none; } #mainTabs [data-tab=tSet] .s { display: inline; } }
@media (max-width: 480px) { #mainTabs [data-tab=tSet] .s { font-size: 19px; line-height: 1; } }

a.btn { display: inline-block; text-decoration: none; padding: 7px 12px; border: 1px solid var(--line); border-radius: 6px; color: var(--fg); background: #1a2126; }
a.btn.primary { background: var(--acc); color: #04140c; border-color: var(--acc); }
ol.steps { padding-left: 20px; line-height: 1.5; }
ol.steps li { margin: 6px 0; }
#tlsFp { word-break: break-all; font-size: 12px; }
.badge.sonde { background: #4fb3d9; color: #04141c; }
#sdTable td:last-child { white-space: nowrap; }
@media (max-width: 760px) { #subTabs { justify-content: space-between; padding: 0 4px; } #subTabs button { padding: 7px 6px; font-size: 13px; } }
pre.syslog { background: #080a0b; border: 1px solid var(--line); border-radius: 6px; padding: 8px; max-height: 260px; overflow-y: auto; font-size: 11px; color: #9fd8b5; white-space: pre-wrap; }
pre.aprslog { max-height: 340px; }
#apTable td.cm { max-width: 360px; word-break: break-word; }
.badge.health { cursor: pointer; }
.badge.health.warn { background: #e8b13a; color: #1d1400; }
.badge.health.err { background: #e05252; color: #fff; animation: hlpulse 1.6s ease-in-out infinite; }
.badge.health .s { display: none; }
@media (max-width: 600px) { .badge.health .t { display: none; } .badge.health .s { display: inline; } }
@keyframes hlpulse { 50% { opacity: .55; } }
#hlTable td.err { color: #ff8a8a; } #hlTable td.warn { color: #f0c56a; } #hlTable td.ok { color: #8fd6a8; }
button.prio { opacity: .35; padding: 2px 8px; }
button.prio.on { opacity: 1; color: #ffb347; border-color: #ffb347; }
.tag { display: inline-block; font-size: 10px; padding: 1px 6px; border-radius: 9px; margin-left: 4px; font-weight: 600; letter-spacing: .3px; }
.tag.again { background: #2b6cb0; color: #fff; }
.tag.new { background: #2f855a; color: #fff; }
#logTable tr.sub td { background: rgba(255,255,255,.03); font-size: 12px; }
#logTable button.exp { padding: 1px 8px; font-size: 12px; }
#logTable tr.flash td { animation: rowflash 2.5s ease-out; }
@keyframes rowflash { from { background: rgba(66,153,225,.35); } to { background: transparent; } }
button.mscan { padding: 2px 8px; font-size: 12px; color: #8fd6a8; border-color: #2f6b47; }
button.mscan.off { color: #f08a8a; border-color: #7a3333; opacity: .85; }
#memTable tr.mexcl td:nth-child(-n+4) { opacity: .5; }
#satPolar { width: 100%; max-width: 320px; aspect-ratio: 1; background: #080a0b; border: 1px solid var(--line); border-radius: 8px; }
.sattrack { background: #0d2a1f; border: 1px solid #2f855a; border-radius: 8px; padding: 8px 12px; margin: 8px 0; font-family: ui-monospace, monospace; }
#satList button.fav { opacity: .35; padding: 2px 8px; } #satList button.fav.on { opacity: 1; color: #ffd166; border-color: #ffd166; }
#satPasses tr.now td { background: rgba(63,209,139,.12); }
#satPasses tr.selp td { outline: 1px solid rgba(66,153,225,.5); }
#satList select { max-width: 280px; }
#adsbMap { height: 420px; border-radius: 8px; border: 1px solid var(--line); margin: 8px 0; background: #0b0f10; }
@media (max-width: 600px) { #adsbMap { height: 320px; } }
#adsbTable tr.emer td { background: rgba(224,82,82,.25); }
#adsbTable tr.sel td { outline: 1px solid rgba(255,209,102,.6); }
.ac-icon { color: #ffd166; font-size: 20px; line-height: 20px; text-shadow: 0 0 3px #000, 0 0 2px #000; }
.ac-icon.emer { color: #ff5c5c; }
.ac-lbl { background: rgba(8,10,11,.8) !important; color: #e8fff3 !important; border: 0 !important; box-shadow: none !important; font: 11px ui-monospace, monospace; padding: 1px 4px !important; }
.ac-lbl::before { display: none; }
.badge.adsb { background: #b7791f; color: #fff; }
#ghStatus { white-space: pre-wrap; }
#ghLog { margin: 4px 0 8px; padding-left: 18px; font-size: 13px; max-height: 180px; overflow-y: auto; }

.cwline { grid-column: 1 / -1; display: flex; align-items: center; gap: 10px; padding: 6px 10px; border: 1px solid var(--line, #2a2f36);
  border-radius: 8px; background: rgba(0,0,0,.25); font-family: ui-monospace, Menlo, Consolas, monospace; min-width: 0; }
.cwmeta { color: #8a94a0; white-space: nowrap; font-size: 13px; padding-left: 14px; position: relative; }
.cwmeta::before { content: ""; position: absolute; left: 0; top: 50%; width: 8px; height: 8px; margin-top: -4px; border-radius: 50%; background: #3a4048; }
.cwmeta.on::before { background: #ffd166; box-shadow: 0 0 6px #ffd166; }
.cwtext { flex: 1; min-width: 0; display: flex; justify-content: flex-end; overflow: hidden; }
.cwtext span { color: #ffd166; font-size: 18px; letter-spacing: .08em; white-space: pre; }
.cwclear { padding: 2px 8px; font-size: 12px; }
__SPECTRA_FINE_FILE__

cat > static/app.js <<'__SPECTRA_FINE_FILE__'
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
const player = {
  ctx: null, gain: null, next: 0, on: false,
  start() {
    if (!this.ctx) {
      this.ctx = new (window.AudioContext || window.webkitAudioContext)();
      this.gain = this.ctx.createGain(); this.gain.connect(this.ctx.destination);
      this.gain.gain.value = +$('#vol').value;
    }
    this.ctx.resume(); this.on = true;
  },
  stop() { this.on = false; },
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
  info: m => toast(m.msg, true),
  call: m => addLiveCall(m),
  acars: m => addAcars(m),
  calib: m => onCalib(m),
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
  const key = JSON.stringify(calls.map(c => [c.slot, c.tg, c.src, c.who, c.enc, c.ignore, Math.floor(c.dur)]));
  if (key === lastCallsKey) return; lastCallsKey = key;
  $('#dCalls').innerHTML = calls.map(c => `<div class="callrow${c.ignore ? ' ign' : ''}">
    ${c.slot === '1' || c.slot === '2' ? `<span class="slot">${slotLabel(c)}</span>` : ''}
    <span class="md">${esc(MODE_LABEL[c.mode] || c.mode || '')}</span>
    ${c.tg ? `<span class="tg">TG ${esc(c.tg)}${c.tg_name ? ' · ' + esc(c.tg_name) : ''}</span>` : ''}
    ${c.who ? `<span class="who">${esc(c.who)}</span>` : (c.src ? `<span class="who">ID ${esc(c.src)}</span>` : '')}
    ${c.enc ? '<span class="enc">CIFRATA</span>' : ''}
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
  if (m.freq) {
    const x0 = fx(m.freq - m.bw / 2), x1 = fx(m.freq + m.bw / 2);
    g.fillStyle = 'rgba(74,168,255,.13)'; g.fillRect(x0, T, x1 - x0, B - T);
    g.strokeStyle = 'rgba(74,168,255,.75)'; g.setLineDash([2 * dpr, 3 * dpr]);
    g.beginPath(); g.moveTo(Math.round(fx(m.freq)) + .5, T); g.lineTo(Math.round(fx(m.freq)) + .5, B); g.stroke(); g.setLineDash([]);
    const sq = STATUS.sq_auto != null ? STATUS.sq_auto : (STATUS.state === 'hold' ? CFG.scan.threshold_db : CFG.listen.squelch_db);
    thrLine = [x0, x1, m.floor + sq];
  } else if (m.thr != null) thrLine = [L, L + PW, m.floor + m.thr];
  // traccia: riempimento sfumato, picchi trattenuti, linea luminosa
  const px = i => L + i / (n - 1) * PW;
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
  $('#canvasLbl').textContent = `${m.freq ? 'In ascolto' : 'Scansione'} · ${fmtF(m.center - m.span / 2)} – ${fmtF(m.center + m.span / 2)} MHz · fondo ${m.floor} dB · picco ${peakDb.toFixed(1)} dB`;
}
cv.onclick = e => {
  if (!lastSpec || STATUS.state === 'idle') return;
  const pw = cv.clientWidth - AX_L - 4, x = e.offsetX - AX_L; if (x < 0 || x > pw) return;
  const f = lastSpec.center - lastSpec.span / 2 + x / pw * lastSpec.span;
  listenTo(Math.round(f / 1250) * 1250 / 1e6);
};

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
  const ul = $('#lockList'); ul.innerHTML = CFG.lockout.length ? '' : '<li class="muted">nessuna</li>';
  for (const f of CFG.lockout) {
    const li = document.createElement('li');
    li.innerHTML = `<span class="mono">${fmtF(f)}</span><button>Riattiva</button>`;
    $('button', li).onclick = () => lockout(f / 1e6, false);
    ul.appendChild(li);
  }
}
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
    return [esc(who), tg].filter(Boolean).join(' · ') + (c.enc ? ' <span class="muted">cifrata</span>' : '');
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
function fillSettings() {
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
  CFG = st.config; MODES = st.modes;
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
__SPECTRA_FINE_FILE__

cat > static/icon.svg <<'__SPECTRA_FINE_FILE__'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96"><rect width="96" height="96" rx="22" fill="#11161a"/><g fill="none" stroke="#3fd18b" stroke-width="4.5" stroke-linecap="round" stroke-linejoin="round"><path d="M48 34 L36 80 M48 34 L60 80 M40 64 L56 64 M43 50 L53 50"/><path d="M36 22a16 16 0 0 0 0 20" opacity=".8"/><path d="M60 22a16 16 0 0 1 0 20" opacity=".8"/><path d="M27 15a27 27 0 0 0 0 34" opacity=".45"/><path d="M69 15a27 27 0 0 1 0 34" opacity=".45"/></g><circle cx="48" cy="32" r="5" fill="#ffb547"/></svg>
__SPECTRA_FINE_FILE__

cat > static/orbitron-OFL.txt <<'__SPECTRA_FINE_FILE__'
Copyright 2018 The Orbitron Project Authors (https://github.com/theleagueof/orbitron)

This Font Software is licensed under the SIL Open Font License, Version 1.1.
This license is copied below, and is also available with a FAQ at:
http://scripts.sil.org/OFL


-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded,
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining
a copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to
remain under this license does not apply to any document created
using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
__SPECTRA_FINE_FILE__

cat > static/manifest.webmanifest <<'__SPECTRA_FINE_FILE__'
{
  "name": "Spectra",
  "short_name": "Spectra",
  "description": "Ricevitore e scanner RTL-SDR",
  "start_url": "/",
  "display": "standalone",
  "background_color": "#0f1214",
  "theme_color": "#171b1e",
  "icons": [
    {"src": "/static/icon-192.png", "sizes": "192x192", "type": "image/png"},
    {"src": "/static/icon-512.png", "sizes": "512x512", "type": "image/png"},
    {"src": "/static/icon.svg", "sizes": "any", "type": "image/svg+xml"}
  ]
}
__SPECTRA_FINE_FILE__

base64 -d > docs/schermata.jpg <<'__SPECTRA_FINE_FILE__'
/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUDBAQEAwUEBAQFBQUGBwwIBwcHBw8LCwkMEQ8SEhEP
ERETFhwXExQaFRERGCEYGh0dHx8fExciJCIeJBweHx7/2wBDAQUFBQcGBw4ICA4eFBEUHh4eHh4e
Hh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh7/wAARCARlBkADASIA
AhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQA
AAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3
ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWm
p6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEA
AwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSEx
BhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElK
U1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3
uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD5cooo
qyAoopGYKOTQAtFM8weho8wehoEPopnmD0NHmD0NMLj6KZ5g9DTgQRkGkMWiiigAooooAKKKKACi
iigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKK
KACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAoooo
AKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigA
ooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACi
iigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKK
KACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAoooo
AKKKKACiiigAooooAKKKKACiiigAooooAKKKKAEJwM1ATk5qZ/uH6VD3poTNDRdKl1Izt5qwQwIX
klccD0FZ/HqK6G5Y2Xga2SPg3szPIfVR2/QVteOILTQvA+haLFbxG5uk+33M+0F844APXHOPoKnm
szh+stVFG17uy+W7OEqWxhW5vIrdpliWRwpdui57mu+8T/B/xV4e8EL4rvZLBrYIkk1vHIxlhV8Y
J4weozg8ZqvqUFrrHwms9US3ihvNIn+ySNGoHmIT1PvlgfrmsqOLpV481KV1e2nc6sZz4VxjUjbm
0+/ZnHatYTabfyWk/LLyrDow7GqyMQ3sa6DxExu/Duk6i/MuGhdu7Y6fyrnq3TuTQm5wu9yxRRRS
Nwor1/4cfs/eLvGXh2DXzfafpFncjfbC6DtJKn9/ao4U9snnrium/wCGVfE3/Q26J/34m/woA+eq
K+gbn9lfxWkDtb+J9CmlAyqNHKgY+m7BxXhfiDSdQ0HWbzR9WtXtb6ylMU8TdVYfzGOQe4INAFKi
voCz/Zc8SXNnBcr4r0VVmiWQAwS5AZQcdPepf+GVfE3/AENuif8Afib/AAoC589UV79ffss+L4rS
SSz8R6HdTKMpCVlj3n0DEYB+vFeQeG/Cmo6v49s/BspGn6hcXv2J/tCnEMgJB3Ac8EdqAMCivoX/
AIZV8Tf9Dbon/fib/Cj/AIZV8Tf9Dbon/fib/CgD56or2H4mfATW/Avg278TXviHS7yC2eNGhgik
V23uFGC3HGc1xXww+H/iD4h66+l6EkKCGMSXNzOxWKBCcAsQCSSegAyaAOTor6F/4ZV8Tf8AQ26J
/wB+Jv8ACj/hlXxN/wBDbon/AH4m/wAKAufPVFeqfFz4Kax8OfDcGuahrmnX8U12tsI7eKRWBZWb
PzcY+U/nWl8PP2fdd8Z+DtP8TWniLSrSC9VmSGaKQuu1ivJAx2oA8Zor6F/4ZV8Tf9Dbon/fib/C
j/hlXxN/0Nuif9+Jv8KAufPVFdn8X/h9ffDbxBbaNqGo2t/JcWguhJboyqFLsuDu5z8v616fB+yx
4llgjlHizRQJEVwDBNxkZ9KAPn2ivoX/AIZV8Tf9Dbon/fib/Cq+ofss+MIbOSWy8Q6JeTquUg2y
xlz6BiMAn34oA8Coqa+tbmxvZ7K8heC5t5GimicYZHU4KkeoIxXtnhn9mXxpqujW+oX+q6VpDzoH
W1nEjyoCMjftGAcdsnFAHhtFfQv/AAyr4m/6G3RP+/E3+FU9Z/Ze8Z2enTXOn61o+pzxqWW1QSRv
L7KWGM+gOKAueDUU6WOSKV4pUaORGKurDBVgcEEdiDTaACilVSzBVBJPQCpPs8v+x/32P8aYEVFS
/Z5f9j/vtf8AGj7NL/sf9/F/xoAioqX7PL/sf99r/jR9nl/2P++1/wAaAIqKl+zy/wCx/wB/F/xo
+zy/7H/fa/40gIqKV1ZGKupUjsaSgAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiii
gAorY8L+GNb8S3LQ6RZNME/1krHbHH9WPH4da7aL4LeI2jBk1TSo2/u5kbH4ha7KGX4mvHmpwbRy
Vsdh6L5ak0meY0V6h/wpTX/+gzpP5S//ABNH/ClNf/6DOk/lL/8AE1v/AGPjf+fb/Ax/tfB/8/Ee
X0V6h/wpTX/+gzpP5S//ABNH/ClPEH/QZ0n8pf8A4mj+x8b/AM+3+Af2tg/+fi/E8vor1D/hSmv/
APQZ0n8pf/iaP+FKeIP+gzpP5S//ABNH9j43/n2/wD+1sH/z8X4nl9Feof8AClPEH/QZ0n8pf/ia
P+FKeIP+gzpP5S//ABNH9j43/n2/wD+1sH/z8X4nl9FeoH4KeIMZGsaSfwk/+JrnPFPw78T+HrV7
y6tY7m0Tl5rZ94QerDqB74xWdXLMXSjzTpuxpTzLC1ZcsZq5yVFFFcB2hUiwysMiNiPpU+nxBsyM
AccCrpOATUSnZnRTo8yuzL+zzf8APJqPs83/ADyau/bwVJDHEb7xDoVjNJEkvkzzsHVWGRnA9Kxf
EWkXOh6o1hdSQysESRZIW3I6MMqQfcVlHEKTsjsq5XVpR5pppfI5dlKnDAg+9JWpcRCWMg9ex9Ky
62jK559SnyMKKKKozCiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooA
KKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAo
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
CWkj3Tl7dQcgI2cqPpim6zrGra1crc6xql9qM6rtWS6uGlYD0BYnAqttt/8AntJ/37/+vRtt/wDn
tJ/37/8Ar0ARVK//AB6Rf7zf0oC2w5MkhHoEA/rTZZPMIwNqqMKvpQAyiiikAUUUUAFFFFABRRRQ
AVpeHtf1jw/eG70e/ltJWGH2YKuPRlOQR9RWbRQ1fcicIzjyyV0dtqnxT8bahaG2bVEtlZdrNbQL
G7D/AHuo/DFcSSSSSSSeSSetFFJRS2M6GFo4dWpRS9EFFFFM3CiiigAooooAKKKKACiiigAooooA
KY6Z5HBp9FAiHY3pRsb0qaincLEOxvSjY3pU1FFwsQ+W30qREC+5p1FAwooopAFFFFABRRRQAUUU
UAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQ
AUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFAB
RRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFF
FFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUU
UAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQ
AUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFAB
RRRQAUUUUAFFFFABRRRQAUUUUAFFFFAC/aIf+fU/9/T/AIUfaIf+fU/9/T/hVaiqJLP2iH/n1P8A
39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh
/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1
P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4
VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKA
LP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8A
n1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0
/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2
iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P
/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+
FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/
aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n
1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/h
R9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2i
H/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8A
f0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCF
VqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/a
If8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1
P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P
+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH
/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A
39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWo
oAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2
iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9
/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+
FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCf
U/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0
/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWoo
As/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2i
H/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/
AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCF
H2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n
1P8A39P+FVqKALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/
4VWooAs/aIf+fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqK
ALP2iH/n1P8A39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+
fU/9/T/hR9oh/wCfU/8Af0/4VWooAs/aIf8An1P/AH9P+FH2iH/n1P8A39P+FVqKALP2iH/n1P8A
39P+FH2iH/n1P/f0/wCFVqKALP2iH/n1P/f0/wCFH2iH/n1P/f0/4VWooAs/aIf+fU/9/T/hR9oh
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
FFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAU
UUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRR
RQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFF
ABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUA
FOuf+PKD/ff/ANlptOuuLOD/AH3/AKUmNFWikzRmkMSiiigCa1mETMHXdG4ww/qPep/9FPIuiB6N
Gc/pVKgEEZBBpisXf9G/5+x/37aj/Rv+fsf9+2qjvT++v50pIAySAPei4WLv+jf8/Y/79tR/o3/P
2P8Av21UgQRkHNFFwsXf9G/5+x/37aj/AEb/AJ+x/wB+2qlQSB1IH1ouFi7/AKN/z9j/AL9tR/o3
/P2P+/bVSoouFi7/AKN/z9j/AL9tR/o3/P2P+/bVSyM4yMjtQSAQCRz0560XAu/6N/z9j/v21H+j
f8/Y/wC/bVSoouFi7/o3/P2P+/bUf6N/z9j/AL9tVKjI9RRcLF3/AEb/AJ+x/wB+2o/0X/n6H/ft
qpZzyDkUUXCxd/0b/n7H/ftqP9G/5+x/37aqVFFwsXf9G/5+x/37aj/Rv+fsf9+2qlRRcC7/AKN/
z9j/AL9tR/o3/P2P+/bVSoouFi7/AKN/z9j/AL9tR/o3/P0P+/bVSoouFi7/AKN/z9j/AL9tR/o3
/P2P+/bVSoouFi7/AKN/z9j/AL9tR/o3/P2P+/bVSoouFi7/AKN/z9j/AL9tR/o3/P0P+/bVSoou
Fi7/AKN/z9j/AL9tR/o3/P2P+/bVSoouFi7/AKN/z9D/AL9tR/o3/P2P+/bVSoouFi7/AKN/z9j/
AL9tR/o3/P0P+/bVSoouFi7/AKN/z9j/AL9tR/o3/P2P+/bVSoouFi7/AKN/z9j/AL9tR/o3/P2P
+/bVSoouFi7/AKN/z9j/AL9tR/o3/P2P+/bVSoouFi7/AKN/z9j/AL9tR/o3/P0P+/bVSoouFi7/
AKL/AM/Q/wC/bUf6N/z9j/v21UqKLgXf9G/5+x/37aj/AEb/AJ+x/wB+2qlRRcLF3/Rv+fsf9+2o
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
NAC0UmaM0ALRSZozQAtFJmjNAC0UmaM0ALRR2pM0AFFFFABRTo0LtgfialEKd2c/lQBBRVjyY/V/
0o8mP1f9KAK9FWPJj9X/AEo8mP1f9KAK9FWPJj9X/SjyY/V/0oAr0VY8mP1f9KPJj9X/AEoAr0VY
8mP1f9KZJFtUspyB1BoAiooqSKLcNzHA7Y70AR0VY8mP1f8ASjyY/V/0oAr0VY8mP1f9KPJj9X/S
gCvRVjyY/V/0o8mP1f8ASgCvRVjyY/V/0o8mP1f9KAK9FWPJj9X/AEpDCnZmH1oAgopXUoxU06GN
5pVijGWbpQAyitNdPgAw8srH1UAD9aX7Ba/35/8Ax2nYRl0VqfYLX+/P/wCO0fYLX+/P/wCO0WC5
l0VqfYLX+/P/AOO0fYLX+/P/AOO0WC5l0VqfYLX+/P8A+O0fYLX+/P8A+O0WC5l0VqfYLX+/P/47
R9gtf78//jtFguZdFan2C1/vz/8AjtH2C1/vz/8AjtFguZdFan2C1/vz/wDjtV7ux8qMyxOXQfeB
GCP/AK1FguU6KK1tJ0Y3UAubiUxRN9wKMs/v7ColJRV2bUqM60uWCMmiul/sGw/57Xf/AI7/AIUf
2Dp//Pa7/wDHf8Kj20Tq/s2v5fec1RXS/wBg6f8A89rv/wAd/wAKP7B0/wD57Xf/AI7/AIUe2iH9
m1/L7zmqK6X+wdP/AOe13/47/hR/YOn/APPa7/8AHf8ACj20Q/s2v5fec1RXS/2Dp/8Az2u//Hf8
KP7B0/8A57Xf/jv+FHtoh/Ztfy+85qiul/sHT/8Antd/+O/4VR1XRTbQNcW0rSxp99WGGUevHUUK
tFuxM8BXhHmaMiiiitTiCiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAoo
ooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiii
gAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKA
CiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAK
KKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAoo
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
p/i3wVc+H7TXdJsNS07xHeX8SX10IIruCfA3pI3yllK9D/CeK6C31nw1pvi/wZDH4m068ttM8I3l
hcXay4jE5S4ATnkZLALnqCp714dRQA2MYjQHqFH8qV/9TN/1yf8AkaWmykLbzseAI2H5jFAGFXb2
3/Hna/8AXvH/AOgiuIrtbJhJp9o6nKmBR+IGD/KuXEbI9jKX70kWICFnjYnADqSfTmvuEfEn4fYH
/FbaD0/5/Fr4boyfWsqdRw2O/E4SOItd2sfQv7Uvivwz4g8KaPb6Hr+m6lNFfs8iW04dlXyyMkDo
M1434H0/TdRubqO48QjQtSjjEmmTyv5cDSg8o8g5jJHRumetc9k0UpT5pXZdLDqlT9mmen+OdTlX
4eR6X4m8Uad4l14ahHNYva3IupLO3CnzFebHIYlcLk9M1q61qGhzePvE1wfEWlDTvGGkvb2t2k+4
Wj4iIFwoGYwWQqc+ua8boo5w+rrueihLPw14Ll8Pzaxpmpapq2s2c/lafci4jtooSfmZwMbmLYAH
IGc11ut2OmaL8d9U8a3vibSV0+w1GW6lt/tH+mNKqkfZxDjJJbjd02814fDI0UscqYDRuHXI7g5H
8qt69ql5retXmsag6PeXszTTMiBQWPXAHT6Uc+lhOg27333Kkr+ZK8mAu9i2PTJzimSf6ib/AK4y
f+gmlplwwjtLmRuFWF8n6qQP1NRuzd6I4dfuj6UtA6UV6J8iFFFFABRRRQAUUUUAFFFFABRRRQAU
UUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRR
RQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFF
ABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUA
FFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAU
UUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFJmjNADlYqcjrUnnnuin86h
zRmgCf7Qf+ea/maPtB/55r+ZqDNGaAJ/tB/55r+Zo+0H/nmv5moM0ZoAn+0H/nmv5mj7Qf8Anmv5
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
u6o93vRu96B2H5ozTN3vRu96AsPzRmmbvejd70BYfmlzUe73o3e9AWJN3pViC+nhVljkZQylW2kj
IPUH2qnn3oz70hOCe5LJKztkmk3VHn3o3e9MdiTdS729TUW73o3e9AcpL5jf3jSFiepqPd70bvek
HKSofnX6ik3EHg0xD86/UUhbnrTCxPHO6HIJrb0/xZrVjps2nWmqXlvaTHMkMcpVWPuBXO7vejPv
SsZzown8SLk95JJn5jzUImcHO41Dn3oz70y1BItC7kxjNRtKzHlqhz70bvekHIiTdRuqPd70bvem
Ow/NOSRkPytUW73o3e9AWJmmdurGm7qj3e9G73oDlJA2Dmuo8K+NdX8PWGpWmm3JiTUbfyJvUDOc
r6NjIz6E1ye73oyKTSe5nUowqK0lc0k1KVZhIrMCDkEHGK3fGPjvXPFP2Y6rdmUW8QjjUDC5xgsR
3Y9Se9chu96M+9FkS8PCUlJrVErOWOSabmmbvejd70zblJAxz1pZG+dvqaiDc9aVz87fU0C5R+6j
dUe73o3e9IfKS7z60eY3941Fu96N3vQLlJN59aN59aj3e9G73pjsSbvejdUe73o3e9AcpYineM8G
pzqMxiMe9gp6qDwfwqhn3o3e9Il009yVnLHJNJmo93vRu96ZViaOUo2Qa15vEmqTaRBpUt9cPZQE
tFblz5aknJIH1rC3e9G73pESpRluieSd5DliaZu96jz70bvemUopEmaN59aj3e9G73oHYk3e9Odj
uHPYfyqHd705zyOew/lQHKTx3MiDhjSSXDv1Jqvu96N3vSFyok3e9PjndDwag3e9GfemPlJ5J3fq
1MDEdDUefejd70C5USmRj/FSbqj3e9G73oHykiuVOQaebiQjGTUG73oz70C5SQtnvSq5U5BqLd70
bvegfKX/AO0ZvLCM7ELwATkCo3vJG4zVTd70bvekSqcUSs5Y5JpN3vUe73o3e9MrlJM0maZu96N3
vQFiTdSs3C8/w1Fu96c54X/doCw7dRuPrUe73o3e9AcpJuPrS729TUW73o3e9AcpIWz1NG6o93vR
u96AsPzRmmbvejd70BYkzRuqPd70bvegLEm6jefU1Hu96N3vQFh+aXcfWo93vRu96AsPzRmmbvej
d70BYlWRlOQaka5kZcZqtn3oz70C5USFs0pP7sfU1Fu96cT+7H1P9KB2HZo3e9R7vejd70BYmSVk
OQTUOtTvNDal2Ztu9Vyc4GV4H50Z96h1Hm3t/q//ALLQhwj71ynRS0VZ0CUUtFACUVNaW093OsFt
E0srZwqj06n6UXdtPaXDQXMTRSrglW9D0P0oC5bJxbW3/XL/ANmamZoc/wCj23/XL/2Zqj3VJlbU
kzRmo80ZoFYkzRmo80ZoCxJmjNR5pd1AWJWPyp9P603NNY/Kn0/rTc0BYkzRmo80ZoCxJmjNR5oz
QFiTNGajzRmgLEmaM1HmjNAWJM0ZqPNGaAsSZozUeaM0BYkzRmo80ZoCxJmjNR5ozQFiTNGajzRm
gLE2f3f/AAL+lNzTc/u/+Bf0puaAsSZozUeaM0BYkzRmo80ZoCxJmjNR5ozQFiTNGajzRmgLEmaM
1HmjNAWJM0ZqPNGaAsSZq7pZ/wBZ+FZ26r2lnmT8KuHxEzXumhmjNN3Ubq3sc9h2aM03NG6iwWLC
NL9imAA8rzE3H0bDY/8AZqhzT05tJX8wDDoNn97hufw/rUW6m1sJLVjs0Zpm6jdSsOw/NVNTP7tP
qasbqp6o3yR/U1M17rKgveRUzRmo80ZrnOixJmjNR5ozQFiTNGajzRmgLEmaM1HmjNAWJM0ZqPNG
aAsSZozUeaM0BYkzRmo80ZoCxMh4b/dpuaah4b/dpuaAsSZozUeaM0BYkzRmo80ZoCxJmjNR5ozQ
FiTNGajzRmgLEmaM1HmjNAWJM0ZqPNGaAsSZozUeaM0BYkzRmo80ZoCxJmjNR5ozQFiZDyfof5U3
NNjPzH6H+VNzQFiTNGajzRmgLEmaM1HmjNAWJM0ZqPNGaAsSZozUeaM0BYkzRmo80ZoCxJmjNR5o
zQFiTNGajzRmgLEmaM1HmjNAWJM0ZqPNG6gLEyH51+oppPNNjPzr9RSE80BYfmjNR5ozQFiTNGaj
zRmgLEmaM1HmjNAWJM0ZqPNGaAsSZozUeaM0BYkzRmo80ZoCxJmjNR5ozQFiTNGajzRmgLEmaM1H
mjNAWJAeac5+dvqaiB5pZD87fU0BYdmjNR5ozQFiTNGajzRmgLEmaM1HmjNAWJM0ZqPNGaAsSZoz
UeaM0BYkzRmo80ZoCxJmjNR5ozQFiTNGajzRmgLEmaM1HmjNAWJM05zyPoP5VDmnOeR9B/KgLDs0
ZqPNGaAsSZozUeaM0BYkzRmo80ZoCxJmjNR5ozQFiTNGajzRmgLEmaM1HmjNAWJM0ZqPNGaAsSZo
zUeaM0BYkzRmo80ZoCxJmnMeF/3R/Woc05zwv+6KAsOzRmo80ZoCxJmjNR5ozQFiTNGajzRmgLEm
aM1HmjNAWJM0ZqPNGaAsSZozUeaM0BYkzRmo80ZoCxJmjNR5ozQFiTNGajzRmgLEmacT+7X6n+lQ
5pxP7tfqf6UBYdmjNR5ozQFiTNNvv+PaD/ef/wBlpuaLs5tbf/ef/wBloHFalaiiiqNQooooA2/C
Gxrq+tyoeSeydIkL7fMOVJQHsWUEfjR4v2Lc2NuFVJILJElQPu8s7mIQnuVUqKxMe1GPakK2ty2s
1s0MSyeeGRNp2hSDyT3+tG+z9bn/AL5X/GqlFAuVFvfZ+tz/AN8r/jRvs/W5/wC+V/xqpRQHKi3v
s/W5/wC+V/xo8yz/AL1z/wB8r/jVSustNEeHwrfvJpzy3D2iXKzeWSIwXXCqfXblm+oHah6CaSOe
8yz/AL1z/wB8r/jRvs/71z/3yv8AjWtaNFeeGNQMgspZre3DRRR24SWIBgDIXwNwweRyeav65Y2c
dpq1pHHaKLGGJ4diYlQho1JdsfNv3k9+g6Uri0OaMtmQBm54/wBlf8aTzLP+9c/kv+NVlba4YAEq
c4IyPxrotSeN9AttST7DcXKXeHkhthGsQKZEbrgBskEg4xweaY2kY3mWfrc/kv8AjS+ZZf3rn/vl
f8a3Zrq0t5tC/tO2tcn/AEq68u2Ufu24RCoAzwN2P9qs/wARw7orO/ingntp1dUaO1WAqykblZR3
5HPPBpCSKW+z9bn/AL5X/GjfZ+tz/wB8r/jVSimVyot77P1uf++V/wAaN9n63P8A3yv+NVKKA5UW
99n63P8A3yv+NG+z9bn/AL5X/GqlFAcqLe+z9bn/AL5X/GjfZ+tz/wB8r/jVSigOVFvfZ+tz/wB8
r/jRvs/W5/75X/GqlFAcqLe+z9bn/vlf8aN9n63P/fK/41UooDlRb32frc/98r/jRvs/W5/75X/G
qldX4O0YywG6m097sXUU6Q/uyyxhUb5j/tFsAD6n0oYmkkc/5ln/AHrn/vlf8aN9n63P/fK/41r+
ExHc+Zp90tm+EkC2zW486Z9pICyY+Ug+p7Vd06xs3sbGzZLMi60155NyfvmfbKwdWxwF8sDGe5pC
dkc35lntxm565+6v+NG+z9bn/vlf8apg8A98ZrrbrRHs/CN6smnObmMwSvctGfl3Zyqn+6q4yfUn
0pvQbSRz3mWfrc/98r/jRvs/W5/75X/Guq1jTbJv7TsVS0RLKaFIfLTEkYMixtvOPm3Bt3fp2qr4
mtbX7BqZiis0NjfLFCIU2tGhaRDG5/iPyBs89TzSuToc/vs/W5/75X/GjfZ+tz/3yv8AjVSinYvl
Rb32frc/98r/AI0b7P1uf++V/wAaqUUByot77P1uf++V/wAaN9n63P8A3yv+NVKKA5UW99n63P8A
3yv+NG+z9bn/AL5X/GqlFAcqLe+z9bn/AL5X/GjfZ+tz/wB8r/jVSigOVFvfZ+tz/wB8r/jU1rd2
cG7i5bPso/rWdRTWgOCZsf2naf8APO5/8do/tOz/ALlz/wCO1j11PgTSBcXUF7cWLXcMk/kImwso
4yzt7AEAZ7n2qud9yHTijO/tOz/uXH/jtH9p2f8Azzuf/Hat+Egh1QaZerZohm2tbz2wMkzHjyw2
PkOcAZIwTV7QbC0MOk2s0Nr/AKfJKs6ypmVv3hjARsfKUxu7fjS9oxOETIGqWPlsphuSxIIbK8Dn
Ix+I/Km/2nZ/887n/wAdrG6cEg11tnokkXhbUHk015biSzS5WbyiRGC64VT67cs31A7Gh1GhunFG
X/adn/zzuf8Ax2j+07P/AJ53H/jtT+Yknhi4lvrWziV1WLT/AC4QkjSKRubI5KgZyTwSRiptc+ya
hpk9zpUtuILUxebB9jWN0BAXcHHLDdnOcdRR7SQvZxKX9pWf/PO5/wDHahuryzmVRtuVwc9FP9az
aKHJspUoot77P1uf++V/xo32frc/98r/AI1UoqS+VFvfZ+tz/wB8r/jRvs/W5/75X/GqlFAuVFvf
Z+tz/wB8r/jRvs/W5/75X/GqlFAcqLe+z9bn/vlf8aN9n63P/fK/41UooDlRb32frc/98r/jRvs/
W5/75X/GqlFAcqLe+z9bn/vlf8aN9n63P/fK/wCNVK1/DGnPeXEl0bSS6htdpaFFLGRicKpA7dST
6A+tAOKSKXmWX965/wC+V/xpfMs/W5/75X/Gtu+VdO8Y6jaN9jsIGuDhrm08xVTORhcEgHParc9p
a2EmqXCWlnAV1LyUS5TzFWPyy+xevL8AH07ik2TocyJLMZ5ueRj7q/40b7P1uf8Avlf8ak8R2sVj
r+oWcAxFDcuiAnoAeB+HStzwboxmi+1Tae12LmOdIf3ZZYwqN8x/2i2APxPpT0HZJXOe8yy/vXP/
AHyv+NLvs/W5/wC+V/xra0pLa90eHSraSCHUxHN5iS2asZWBLYEh5VtoOKtWdjZtYWtmUtNtxpb3
DZT98ZNkjiQNjhV2BcZ79KQnZHN77P1uf++V/wAaN9n63P8A3yv+NUxyAaWmVyot77P1uf8Avlf8
aN9n63P/AHyv+NVKKA5UW99n63P/AHyv+NG+z9bn/vlf8aqUUByot77P1uf++V/xo32frc/98r/j
VSigOVFvfZ+tz/3yv+NG+z9bn/vlf8aqUUByot77P1uf++V/xo32frc/98r/AI1UooDlRb32frc/
98r/AI0eZZ+tz/3yv+NVK0dA057+6kbyJZoraMzSxxqSzgcBRj1OB7DJoBxSRB5ll/euf++V/wAa
XzLL+9c/98r/AI1ua+v9m+L7iNYbXT4pUQgzWu+NAUUkquD3yOBVq6tLS2utXu4YrKDZ9mEEkse6
ELIpYyKvOA23gdt1K5OhzIkswetz0I+6v+NHmWfrc/8AfK/41Y8VW0Npr1zFbxrFEdjrGOib0Viv
4FjWt4D0j7RdwXtxYNdwvOIETYWQHGWdvYAgDPc+1PQLJK5geZZf3rn8l/xpfMs/W5/75X/Gtbw1
JJb3Vyl3aWxtbGOSedJrZS5I4VMkZGWKj86k0j7Lf6TDplrJbRakyzFlks1YSk5IUSHlTtBxSB2M
TzLP1uf++V/xpd9n63P/AHyv+NUxyARS07FcqLe+z9bn/vlf8aN9n63P/fK/41UooDlRb32frc/9
8r/jRvs/W5/75X/GqlFAcqLe+z9bn/vlf8aN9n63P/fK/wCNVKKA5UW99n63P/fK/wCNG+z9bn/v
lf8AGqlFAcqLe+z9bn/vlf8AGjfZ+tz/AN8r/jVSigOVFvfZ+tz/AN8r/jSeZZ+tz/3yv+NVat6P
YS6lqUNlFkGQnLAZ2qBljjvgA8UByoTzLP8AvXP/AHyv+NLvs/71z/3yv+NbniWEafc6PdQaatij
2uMTwbhkOwy4I+ZtuCattZ2T3kF4I7OZU0qWfzli2wzSq23cU7bcjIIGSvSlcnQ5hZLMMDm545+6
v+NHmWf965/75X/Gr3iqCGJ7CeLyM3FrvkMK7Y3YSOm9R2DBQe1M8N3Wn232v7cyRvJGqwyNaifY
dwJO08dM0x2VrlTfZ/3rn/vlf8aN9n/euv8Avlf8a6BbEaeurXFw2nNcR3EKJLJDmHY8byZCY43B
VA44yelWrqxstNmv5YYLNf8AiYiJUuU3qE8oSGJRzgsWxn26ildE6HKeZZ+tz/3yv+NLvs/W5/75
X/Gn+ILWOy12/tIc+VDcyRpk5wAxAFUadi1FFvfZ+tz/AN8r/jRvs/W5/wC+V/xqpRQHKi3vs/W5
/wC+V/xo32frc/8AfK/41UooDlRb32frc/8AfK/40b7P1uf++V/xqpRQHKi3vs/W5/75X/GjfZ+t
z/3yv+NVKKA5UW99n63P/fK/40b7P1uf++V/xqpRQHKi3vs/W5/75X/GjfZ+tz/3yv8AjVSp9PtJ
r6+gs7cAyzOEXPTJ7n+dAcqJPMs/71z/AN8r/jR5ln2a5/Jf8a3fE1ounWOj3NvppgVGlQtPB/rd
r/KzgjkkZOD2q0lpZXVzpVy0dpeAxXTyyww+VHK8aF1jKccjjPAyCKVyHbc5jzLP+9c/98r/AI0N
LZlic3PJz91f8a0PEsEIsdNvENq0kwlSSS3TZHJsYAMBgY4OOnaq/hu5sba6ne+2hWt2WJjAJtrk
jB2ng8ZoKsrXK/mWf965/wC+V/xo8yz/AL1z/wB8r/jWtLDfW/iDyLOKwvJbyJJIJPsqhPLIyGCn
hOAd2emDVhLzQI9U1QRtBBHK0Qt5fsYmjXH+sKq3RSentQKyMHzLP1uf++V/xo32frc/98r/AI0a
zazWWrXVrcGMyxyEMYxhTnnIHYYI496qUylFFvfZ+tz/AN8r/jRvs/W5/wC+V/xqpRQHKi3vs/W5
/wC+V/xo32frc/8AfK/41UooDlRb32frc/8AfK/40b7P1uf++V/xqpRQHKi3vs/W5/75X/GjfZ+t
z/3yv+NVKKA5UW99n63P/fK/40b7P1uf++V/xqpRQHKi3vs/W5/75X/GjfZ+tz/3yv8AjVShVLEA
Akk4A9aA5UW99n63P/fK/wCNHmWfZrn/AL5X/Guh1jRjp/hR1OnsJ7e7jE1y0Z+bKHcAf7gOF9z9
aSGC31bTLNpfscsr6jBFI1tAITbo+RtbAG7PYjOMHmkToc/5ln/eufyX/Ggy2ZOc3I4A+6v+Nbfi
KC3l0ie5SOzR4L8Qp9nj2bEZX/dtxyV2Dnnr1rG0Ga0g1m1mvlD2yPmQFN4Iwe3fnHFGg0k1cb5l
n/eufyX/ABo8yz/vXP5L/jW4TZ2+pafqd1Lb3GnzwyqjJYqm11BGGjHBIYqevIxUsNlG2oPfySWd
zB/Zr3NtIbYRJkOEy8Y7qSSeucDrQLQ57zLP+9c/98r/AI0b7P1uf++V/wAau+KbeGOaxniEINxa
LI/krtRmDupZR2DbQce9Y9NDUU0W99n63P8A3yv+NG+z9bn/AL5X/GqlFA+VFvfZ+tz/AN8r/jRv
s/W5/wC+V/xqpRQHKi3vs/W5/wC+V/xo32frc/8AfK/41UooDlRb32frc/8AfK/40b7P1uf++V/x
qpRQHKi3vs/W5/75X/GjfZ+tz/3yv+NVKKA5UW99n63P/fK/40b7P1uf++V/xqpSHpmgOVFzzLL+
9c/98r/jR5ln/euf++V/xroZtEe08IXwk06Q3KCCZ7gxk7QxOVU+gXGSO59qrL5N/wCGLmR/sUk8
TQ7VhtxG9spbaWY4G4HIHfkg0rk6GPvs/wC9c/8AfK/40GSzIHNzwMfdX/Guj8S2dmtpq8cUdov9
n3MaQiJNrxrvZCrnHzFtobvXM6XJBFqVrLdANbpMjSjGcqCMjH0oQJJj/Msv71z/AN8r/jR5lnj7
1z+S/wCNauusFS21eyltJ7XzpI1H2FItjDB2svRhtIINWri5srTVdJj1O2tlaK2aS6Mdqv35FJRS
owDtGzg9yaYaGB5ln63P/fK/40b7P1uf++V/xq14jgKyWt2k8E8F1DuieK3EOdrFWDIOhBzWVQhq
KaLe+z9bn/vlf8aN9n63P/fK/wCNVKKB8qLe+z9bn/vlf8aN9n63P/fK/wCNVKKA5UW99n63P/fK
/wCNG+z9bn/vlf8AGqlFAcqLe+z9bn/vlf8AGjfZ+tz/AN8r/jVSigOVFvfZ+tz/AN8r/jRvs/W5
/wC+V/xqpRQHKi3vs/W5/wC+V/xo32frc/8AfK/41Uo/CgOVFvzLP+9c/wDfK/40nmWX965/75X/
ABrofDmisdHubiTTnuZLqymkhfyiwiCj5SD/AH2OfoB71W8PmK7027tZhZytHbSmK2FuBMzAbt4k
x/DycZzgEYpE6GR5ln63P/fK/wCNHmWe0Lm54JP3V/xrpDZWf9nmzCWm0aQLofJ++8zyxJ5m7H3c
nZjP4Vx/twP6U1YaSZc8yz/vXP8A3yv+NG+z9bn/AL5X/Gum8QaZbeZc6fZT2oisZ4Y5o1tgrqrE
Ju8zqxyfmHTnjpU11ptjeXUtqY7REg1aC2QQJtaONpHQxucct8gbPPU0rk3RyfmWf965/wC+V/xq
O6lieOOOLzMIWJL4749PpW74hit5dGe7SOzWSK+8lfs8ewKjIx8tuOSpXrz16mubpoqKW4tFWvMt
v+fJf+/rUeZbf8+S/wDf1qZdirRVrzLb/nyX/v61HmW3/Pkv/f1qAsVaKteZbf8APkv/AH9ajzLb
/nyX/v61A7FWirXmW3/Pkv8A39ajzLb/AJ8l/wC/rUCsVaKteZbf8+S/9/Wo8y1/58l/7+tQFirV
iC8uoLe4t45mEdwgjkHXKggge3IHSneZbf8APkv/AH9ajzLb/nyX/v61AWJW1e8NlJaKttGkqCOV
o4FV5FGOGYDJHA+uOaW61nULmx+xzSxmMhA7CJQ8gT7oZgMtjtmofMtv+fJf+/rUeZbf8+S/9/Wp
aC5RHvbh47SNjGVtARCPLXgFt3PHzc+tSX2p3V5ai1cW8UAfzPLghWNS+Mbjjqcfl2pnmWv/AD5L
/wB/Wo8y2/58l/7+tQOwsuo3M2p/2hP5Us3GQ8SlCANoG3pjAAxSahf3F8Ilm8pY4VKxRxRhEQE5
OAPU9+tHmW3/AD5L/wB/Wo8y2/58l/7+tRoHKVaKteZbf8+S/wDf1qPMtv8AnyX/AL+tTCxVoq15
lt/z5D/v61HmW3/Pkv8A39agLFWirXmW3/Pkv/f1qPMtv+fJf+/rUBYq0Va8y2/58l/7+tR5lt/z
5L/39agdirRVrzLb/nyX/v61HmW3/Pkv/f1qBWKtFWvMtv8AnyX/AL+tR5lt/wA+S/8Af1qAsVas
WN7dWU3nW0pRtrJ6jDAg8H2Jp3mW3/Pkv/f1qPMtv+fIf9/WoC1yWz1e8s4BHbi3R1VlWbyFMqg5
zh8Z7nnrSw6zfw6d9gjkjEQjaJWMSmRUY5ZQ3UA+n19ah8y2/wCfJf8Av61HmW3/AD5L/wB/WpaB
yjPtU/8AZ/2DK+R5vnY2DO7GOvXGO3SljvLlLOezWVvInKmRTznbnHPbrTvMtv8AnyX/AL+tR5lt
/wA+S/8Af1qNA5Se91nULy0+zTyoUJQuyxqryFBhd7DlsDpmk1PWL/UYRDdSRlS/mPsiVTI+MbnI
HzHHc1D5lt/z5L/39ajzLb/nyX/v61GgcpVoq15lt/z5L/39ajzLb/nyX/v61MLFWirXmWv/AD5r
/wB/Wo8y2/58l/7+tQFirRVrzLb/AJ8l/wC/rUeZbf8APkv/AH9agLFWirXmW3/Pkv8A39ajzLb/
AJ8l/wC/rUBYq0Va8y2/58l/7+tR5lt/z5L/AN/WoHYq0Va8y2/58l/7+tR5lt/z5L/39agLFWrF
heXNjdR3VrKUlibcp6gH6dKd5lt/z5L/AN/Wo8y2/wCfJf8Av61ArEthq93YgfZ1tvMVi6SvArSI
T3DEZB/l2p1nrWo2lqbeGVNuXKs0as8ZcYYqx5XI64qDzLb/AJ8l/wC/rUeZbf8APkv/AH9aloHK
Mjupo7GWyUr5MrrI42AnK5xg9R16UsF7dQW9xBFMyx3EYjkXrlQQcD05A6U7zLb/AJ8l/wC/rUeZ
bf8APkv/AH9ajQLFi81u+u7NbWdbRkSJYlYWqB1VegDAZH/66Zd6td3Fo1qVtoYXZWkWCBY/MI6F
sDnFReZbf8+S/wDf1qPMtv8AnyX/AL+tRoHKVaKteZbf8+Q/7+tR5lt/z5L/AN/WpjsVaKteZbf8
+S/9/Wo8y2/58l/7+tQFirRVrzLb/nyX/v61HmW3/Pkv/f1qAsVaKteZbf8APkv/AH9ajzLb/nyX
/v61ArFWirXmW3/Pkv8A39ajzLb/AJ8l/wC/rUBYq0Va8y2/58l/7+tR5lt/z5L/AN/WoCxVp0bv
GwZHZSCDwaseZbf8+S/9/Wo8y2/58l/7+tQFiYaxeG7uLuVLW4luH8xzNbq43eoBHH06U+313U4b
m4uPOjle4kWWTzolcF1+6wBGAR2x9KreZbf8+S/9/Wo8y2/58l/7+tS0FyiRX91G91IJAz3aMkzO
oYsGOT16HPcUlhe3VjOJraUo4Vl9RhgQePoTTvMtv+fJf+/rUeZbf8+S/wDf1qNB2JbbVru2tPs9
uttGdjR+csC+btbqN/XuRnrjilj1nUI9O+wLLH5QjaIN5S+YsbHJQN1Ck9vrUPmW3/Pkv/f1qPMt
v+fJf+/rUaBylWirXmW3/Pkv/f1qPMtv+fJf+/rUwsVaKteZbf8APkv/AH9ajzLb/nyX/v61AWKt
FWvMtv8AnyX/AL+tR5lt/wA+S/8Af1qAsVaKteZbf8+S/wDf1qPMtv8AnyX/AL+tQFirRVrzLb/n
yX/v61HmW3/Pkv8A39agLFWirXmW3/Pkv/f1qPMtv+fJf+/rUBYq0oLDO1iM+hxVnzLb/nyX/v61
HmW3/Pkv/f1qAsTHV7x7yW6nFvcSSqqv50CuuFGBgEcdO1OTXNRF5PcvJFK1wqrKkkKtGyrjaNpG
ABgYx0qv5lt/z5L/AN/Wo8y2/wCfJf8Av61LQXKOXU70ahPfmUPczq6yO6Bshxg8HgcflUVheXNj
dRXNrKUkibch6gH6Hg0/zLb/AJ8l/wC/rUeZbf8APkv/AH9ajQfKMS7uEtJ7VXxFcMrSjAyxXJHP
XGTnFWLXVru1tvIt1tozsZPOEC+btbORv69+vXFReZbf8+S/9/Wo8y2/58l/7+tRoHKVRwKKteZb
f8+S/wDf1qPMtv8AnyX/AL+tTCxVoq15lt/z5L/39ajzLb/nyX/v61AWKtFWvMtv+fJf+/rUeZbf
8+S/9/WoCxVoq15lt/z5L/39ajzLb/nyX/v61AWKtFWvMtv+fJf+/rUeZbf8+S/9/WoCxVoq15lt
/wA+S/8Af1qPMtv+fJf+/rUBYq0AkHKkg+oq15lt/wA+S/8Af1qPMtv+fJf+/rUBYeNTvN9sztHK
LaIxRrLGHXYSSQQevU89alOt6h9shuVkiQwRmKONIVEYQ53LsxjByc+tV/Mtv+fJf+/rUeZbf8+S
/wDf1qWgco+XVL2TUoNQZ4/Og2eUBEoRAv3QFxjA9Kba38tvNNL5NrM0p3MJoFcA5zkA9OtJ5lt/
z5L/AN/Wo8y2/wCfJf8Av61GgWLEOt6jHd3Ny0scz3JBmWaJXRipyp2kYGO2OlFrrmpW888yzRyv
PKJpPOiWQeYCcOARwwyear+Zbf8APkv/AH9ajzLb/nyX/v61GguUryu8sjSyMXd2LMxPJJ5JptWv
Mtv+fJf+/rUeZbf8+S/9/WpjsVaKteZbf8+S/wDf1qPMtv8AnyX/AL+tQFirRVrzLb/nyX/v61Hm
W3/Pkv8A39agLFWirXmW3/Pkv/f1qPMtv+fJf+/rUBYq0Va8y2/58l/7+tR5lt/z5L/39agLFWir
XmW3/Pkv/f1qPMtv+fJf+/rUBYq0DIOQcH1q15lt/wA+S/8Af1qPMtv+fJf+/rUBYcupXgS1jaRZ
EtSxiWRAwG45OQev41K2tah9otZo3ig+yEtAkMSoiE9flHBz3znIqDzLb/nyX/v61HmW3/Pkv/f1
qWguUde6ldXc8E0piX7OAIUjiVUQA54UcdeT60q6lP8Ab572SK1mluCTIJYFZSSckheg/CmeZbf8
+S/9/Wo8y2/58l/7+tRoPlLUWv6nHd3F0JIHkuIhDIHt0ZdgxhQpGAOBwKji1a4juJZ/s2ns8hU4
a0QqpHQqMYH9e9Q+Zbf8+S/9/Wo8y2/58l/7+tRoLlIbqea6uZLm4kaSaVi7u3Uk96jq15lt/wA+
S/8Af1qPMtv+fJf+/rUx2KtFWvMtv+fJf+/rUeZbf8+S/wDf1qAsVaKteZbf8+S/9/Wo8y2/58l/
7+tQFirRVrzLb/nyX/v61HmW3/Pkv/f1qAsVaKteZbf8+S/9/Wo8y2/58l/7+tQFirRVrzLb/nyX
/v61HmW3/Pkv/f1qAsVaKteZbf8APkv/AH9ajzLb/nyX/v61AWEW+ulsjZiYmAyrMVIz8wGAef5V
PdaveT24t/3EEfmCUi3hWLc46McdSM8elQ+Zbf8APkv/AH9ajzLb/nyX/v61LQOUl1TV77UoxHdP
FtDmQiOJU3uRgu2Byx9aZJqNzJfRXkogkkjjWMK0KlCqrtAK4weO/wCNN8y2/wCfJf8Av61HmW3/
AD5L/wB/Wo0CxNLq93LcQyyJassKGOOE26+UqnrhOnvnrS/21qH26O8EkQeOIwogiURiMggps6bT
k8VB5lt/z5L/AN/Wo8y2/wCfJf8Av61Ggco3UL24v7jz7hlLBQihVCqqgYCgDgAVXq15lt/z5L/3
9ajzLb/nyX/v61AWKtFWvMtv+fJf+/rUeZbf8+S/9/WphYq0Va8y2/58l/7+tR5lt/z5L/39agLF
WirXmW3/AD5L/wB/Wo8y2/58l/7+tQFirRVrzLb/AJ8l/wC/rUeZbf8APkv/AH9agLFWirXmW3/P
kv8A39ajzLb/AJ8l/wC/rUBYq0Va8y2/58l/7+tR5lt/z5L/AN/WoCw2O9uo7Oe0WY+TOVMinnO0
kjnt1qe41a8ms5LTFtFFLt83yYFjMmOm4gc+v1qLzLb/AJ8l/wC/rUeZbf8APkv/AH9aloFibUNZ
1C/tvs9xJGVLK7lYlVpWUYBcgZYgetQvf3DyWjv5Tm0RY4gYl27QSQGGPm696PMtv+fJf+/rUeZb
f8+S/wDf1qNAsOvtSubtIY3EEcUBLRxRRBEBOMnA6k4HWkbULl9Tk1GYRTzyszP5sQZWJ6/KePp6
UnmW3/Pkv/f1qPMtv+fJf+/rUaBYTUL64vpI3nKARp5caRoERFznAUcDkk1Wq15lt/z5L/39ajzL
b/nyX/v61PQLFWirXmW3/Pkv/f1qPMtv+fJf+/rUBYq0Va8y2/58l/7+tR5lt/z5L/39agLFWirX
mW3/AD5L/wB/Wo8y2/58l/7+tQFirRVrzLb/AJ8l/wC/rUeZbf8APkv/AH9agLFWirXmW3/Pkv8A
39ajzLb/AJ8l/wC/rUBYq0Va8y2/58l/7+tR5lt/z5L/AN/WoCw2zvbq0Mn2eYp5kTRMOvyt1Ht9
ang1e8gtDbwi2jzEYjKsCiUoeo34zz09ccVF5lt/z5L/AN/Wo8y2/wCfJf8Av61LQOUmOs35077B
5kfleUId3lL5nl5zs39due1VpLqaSxismKmGJ2kQbBnLYzk9T06U/wAy2/58l/7+tR5lt/z5L/39
amHKTXWsX91atbzSIVfZ5jrGqvJs+7uYctj3p1/reo3qKs0yDbIJi0cYRnkAwHYj7zD1NV/Mtv8A
nyX/AL+tR5lt/wA+S/8Af1qWgcpLqmrXupKqXLRbVdpCscSoGdurnHVjjrVCrXmW3/Pkv/f1qPMt
v+fJf+/rUwSsQUUUVJRs+FrG2vTqv2mPf9n0yeeLkja67cH9TVyHwhcypboNU00Xl1aC6trQs/mS
qVLYzt2g4BwCeccVn+HdRg046l56yN9q0+a1TYAcM+3BPtxWpa+IrKLxPomptFcGGws4oJVCjcWR
GUleemSPSmrCZzthb/bLyK3E8EHmHHmTvsRR6sewrX/4Ri4nk08aZfWeoxX9wbaKWLeirIACQwcA
jgg5x0qn4WvbTTdat7u+t/PhjDAgIrlSVIVwrcEqSCAeDiug1TxLYXVlplpPe6zqBtL9rmWdgsD7
CigCLBOwgjP/AOugHcx20B5r60s9L1Kx1OS6lMKiFmQo467g4BAxzuxjAPpS3vh5kaBdN1bTtWaW
4W22WrsGEh6DawBKn+8OK27nxfaR32lXSm61ae0nd5rq6gSCaSJ02eVlSc8EncT1PpWTDe6Fo19Z
X2i/b7u5t7pJw10qxKqL/wAs8KTuJ7txjHAp6C1E1Pwy9nZ3Fzb6rp2o/Y3VL2O2Zi0BLbc/MAGX
PGVyM1ra14a0iI+J5kvorMabcxRwRPvbCtnrhTnd0HPBBzgYqhc6noNnY6ouj/2hLNqYCMLlFVbe
PzA5UEE7zkAZ4GPeptQ17StQufEyz/bIYNVeKWB1jVmVo8kKwz0OcZBOKNA1K8fhG6eFI/7RsF1O
S3+0pppdvOZNu4c42hivIXOcVg2dtcXk6W9pBLPM+dscalmOBk4A9hXVx+ItF/taHxLIl9/a8UCr
9lCL5LTLH5Yk35yFwAduM5HXFclBNNBKJoJpIpRnDoxVhnrgikxoYoZmCqpLE4AAySfSur8Q6Lp2
meEY9il9Wt78W97LvJUM0TOYgOnyYAJ7nNc/ouoS6VqttqMEUMstu4kRZV3JkdMj2rbv/E9td+FZ
9L/sawguZb0T74omCgbCC2SxO/PGfQmhAy/aadpGoaFf3MPh+4tdNtbRmTVpZm8xrhQMKVztIZjj
aBwMHNQWtroNg+h6bqGmG6l1OGKa5uvPZXgErEIIwOPlGCc5ycjimWOr+HNNkuNQ06LU0nmtXg/s
99ptwzptJL5yygncARnOOeKjsdY0SRdJvNUhvmvdKiSJYoVUx3SxtmPcxOUx0OAcgcU9BGOba10/
xC9nqvnPbWty0Vx5GA7BGIO3PGTj9a6DXtKt5PDttqH9g/2Hc3N4kVlGJXcXUTLneQxJ+X5fmGAd
3SshL3SZruLUdSgu7u5mvJJb6EMEjaNuRsYchsk9eOBVy51bSbHQZtM0abUboz3MVxuvI1RYPLJI
2hScsc4LccDpQPU2PEPhy102y1K2OgP5dkmEvY7sPcbwQPMki3fLExz2BAINNXRIU8PWEtn4esNS
nk08XE7tfkT7iWJKxK2SFUL29aq3viDRDeaprlsmoNquqQSRvBKq+TC0gAc785cddowMcelVtA1P
w3plxY6ylvqCalZID9nUKYZ5QCA5cncoOclcH0HWjQWoy3TRtI0LS7zUdKGpTaiZJX3TtH5UKvs+
Tb/GSGOT0wOKuXui6b4e/ti5u7UamtvfrZ2cUsjIhDIZN77cE/LtGMjkk9qz7TUNFvNIsbLXBfo2
nu/lNaojCaN23GM7iNpBzhhng9Knl8Q2mrtqsOtJcW8F7dreRSWqiRoHUFQu1iNylCB1ByAaNAKH
iqxtLa5s7rT4nhtL+zS6jiZ9xiJyGTPUgMpx7EUn/CL+JPL8z+wdS243Z+ztjHXNR+JNSg1G6t0t
IpIrKztktbdZCC5Vcks2OMkknjpnHaqHnz4x583/AH8P+NLQZJpdjcalqMFjaKDNM+1cnAHqxPYA
ZJPoDXQ+KLHw9aTaDLZJcnT54CbiVDmScJKyM6g8AsFyB0GRWP4f1eXRp55YrW1ufPgaB1uELDY2
M4wRjOMfTNa2r+I9N1C30OGXQ7ZYrEEXMUKmLeDIx2I24kKQc+u72p9BdSzrOl2k3hf+018PnRHk
uYo9OPnO/wBrRs53bic4GDuGOuMVLcaZocus6j4WttNMdzaQSiG/M7GSSaJCzbl+7tbawAA445rP
uNU0ax0O+0/RpdTuDfSRvi7RES22NuBUKTuftu44qxceINH+33uv20V6NXvIJEMDKvkQySJteQNn
LcFiFwME9eKAKHgjR01e8u5HtXu47O2M/wBnWTy/NYsFVS38K5bJPYA1rT6BaXXiHR7SbTG0tblZ
JLj7NcCa3lijBYtC+Sc4Ugg9DisvRtS0jTmmth/aBs9Q077Lfthd8blg26MdGUFV4PUZq0niLT9L
l0eDSIbm4tNOlmlla5Co85lG11AUkIu3gcnk5o0B3K93HpWr+HL7UdO0pdNnsJospHO0iyxSEqM7
v4gwHI4IPStfxpo1vp9tfjT/AA9YPa221TeRX5lljGB87IGOATkcjHNYl5qGj2eiXOmaKL6YXs0b
zyXaKm1IySsYCk55OS3HTgVY/tLw5YW+pT6PDqC3OoWrW32aYL5Vur43HeDmTpxkD1NAF+20zQ4t
Z03wvc6aZLi8gh86+89g8c0yBl2r93au5QQRzzzVCODSdE0bT7jU9KXUri+klMm6d4xFFG/l4Xb/
ABEhjk5xxxU9t4g0f7bY67dQ3ratYwxxiFVXyJnjXbHIWzuXAC5XByV4PNU7bUtHv9KtLPXjfrJY
yyNG9qit5ySNvZG3EbTuyQ3PXpxQBn+KNOTSPEN9p0TtJFDLiNm6lCAy598EV0XxA8NW1rrFlHoE
DCK6f7J5W4ttuV25GT/eDq34muZ8Qai+r61d6lJGIjcSbggOQgwAq574AA/CurXxpZpqus3Ytp3W
aRbrTdwGYbkR+WGbnpgk8d1WjQNS7feGNEPinTtM061e4il0m5c4ckzzx+YocfVk6DisSx8J6lba
Nrd7rWi3lstvYeZbyTIUAl3qPxOCeKSw8R2UEulM8dyfsekXFlJhRlpJPMwRz0+cZ/HisrQtRhsN
P1iCZZGe9sfs8W3kBt6tk89MKaNA1LMXh6KbSLvUoNd06RLSJZJU2TKQW4VASgUsTwBnse1Y9rbX
N07pbW8szIjSMI0LFVUZLHHYetdJql/4Zn8PWum2l1q8At4zIYvskZWe4I5d28zOOw44H1NczDNN
CWaGWSIspRijFcqeoOOx9KTGja8BabZat4otLS/miSAtuaN9377AJ2AqOOnfHGec4qzLocOoSTam
+p6JpVhJP5Fs6iVYpXAGQikFwoyMs3c1meFNQh0nxFZ6jcLI0UDMWCAFjlSOM/WrllfaNeaBbaVr
L31ubOaWSGW1jWTekm3chDEYOVBB9+aaBgnhW7RtS+33tlp6abOkFw8zMRlwxUrtB3A7eMeo96P+
EVu11a5s5byyitra3W6kvSzGHyXxscYG47twAGM5qXXPEcGp2WsR/Z5IXvbu2lgXIISKJHQBj64K
9vWrA8Q6XceZZXiXaWVxpVtZyyRqpkjlhwQ4UnDLkYxkHB7UaCuxbzwqJLTQYNOntJ5r1LqWW7WQ
iExIww53DKhVzkEZrI1nRDYWUOoW2o2epWMshiE9tuAWQDO1lYAg45HYitqPxHo1oml2Vrb301lb
213a3bSBUkkWcjLqASAR1wfTrzWXqt/pcWgpoukvd3EbXX2qe4uY1jLMF2qqqCcAAkk55J9qNA1H
eEza3V3baSdAtL+5uJtqzSzyptB9QpAwoyc+mao6/wDYJtful0WAx2Rm2WyAliV6A888nn8al0XU
oNM07UmjSQ6jcxC3hcAbYo2/1rZ67iMKPYms61me2uobmPG+GRZFz0ypBH8qXQfU6y18KQWy6yl5
qFhd3Vhp00kttC777eUY25OAGwcg7ScHrWvZeHLOQ6NCfCUk9jd2EM13qazSL5RZcu+c7fl64x7V
kTa34bS41vULZNTN1q1rNH5LogS3eQgt8wOXGRwcDA9TSprfh5rvRtTkuNbjvNOtbeIwwRRqjtF6
SF8gH/d6U1YWpyXlF7ryLbdOWk2RbV5fnAwPfjilNtMl59jlRoZhIImWQEFGzjBHbBp95dNPqU97
Ggt2knaZVjOBGSxYAfT+lFo8kuqQSSOzyPcIzMxySS4yST1NSM2tV8JXFiuoxLqmnXV7poZrq1gZ
zIiA4LAlQpxkEgHIzz3qS78Oyz6rcKx07S7W1s4J7ibe5iQOi7eoLF2J6DvnHArT8VahouneI/E0
9mL59RumuLTypEUQw72Id9wOW4zgYGM+1UrjxDpd9Pf2t2l3FY3traR+bGimSKWBAA20nDKTuGMg
4OarQWpQi8NTS6hJBHqenPaRW32qS+WUmFIs4yeNwbPG3Gc0ieGpptTitLPUtOuYJIGuDdpKRFHE
v3mcEblxjoRnpjOansdS0C0lvdPjj1D+zL60WCachfO8xXDiUJnAGRjbnp3zSafqWhabfyRW8V/N
YXNlJa3kr7Vlfec70XJC7SFwCecHOM0WGUdb0VtOtre9gvrXULG4ZkjuLfcBvXG5GDAFSAQeRyKs
eH5dJSCOCTRX1jU7i5EawvI6IsfGNmw5Lkk9eBik1m/04aJbaLpTXM0Mdw91LPcIEaSRlCgBQThQ
o9eSateFNS0LTtNu2uJ9SttVnzGlzbW6SeTCR8wTc64ZuQW7DgdaA1NHTtC07+2vENvYWB16axkV
bKzMpxIm4h3JXBfZwMAjOc1ieN7G003XDBbQNanyI5Li1Ll/s0pXLx7j1x/Wp9O1HRbex1LRmn1N
LG6lilju44kE3yA/K6bsFTknAbqM803XNT0jVZ1WUaiIrTTRbWsrbDLPIpJVpewX5iMAkgADNAkd
APDEFnaRW8/h9r0NZCee5S8C3OSm/MMRYbkTIByDnDelcVo2nXOralBp9mEaaY4BZtqgAZLE9gAC
SfauntvEejHUrHxFdLqLavZW6RLbqq+TI8abEYvncFxjK46555rA8Mammk65DfTwmaHDxzIh2syO
pVtp7HB4odhq5sHw/p8PhuW+S/tNTP8AadtbrNbs4Cq27epVgDzhSDj6GtnxF4esoG8QRy+FpNJs
7FZTaaj5smJGVsRqQxIbf7fWsF9T0Gy0B9L01tRuHfUILppp4kT5Y9w27Qx5569yT0xV291/w/Hq
+saxYSaxcT6itwv2aeKOOFfNz94hmLBc5AwOQKNBanGUlA6dc0VJQUUUUAFFFFABRRRQAUUUUAFF
FFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUU
UAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQ
AUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFAB
RRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFF
FFABRRRQAUUUUAFFFFABRRRQAUUUUAWfs6/3mo+zr/eapqKAIfs6/wB5qPs6/wB5qmooAh+zr/ea
j7Ov95qmooAh+zr/AHmo+zr/AHmqaigCH7Ov95qPs6/3mqaigCH7Ov8Aeaj7Ov8AeapqKAIfs6/3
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
exxggDJ5rnPBupaxpGiDWJ9Q1AWEBMdjZJMwS5m6nIH/ACzXOW9TxRYLnMJawnTri4kufLuIpERb
cwtlwc5O7oMY6Hk1W8uTyvN8t/LzjftO3P16V1VncSXvhHXbjUJGaSfVrR7h24Jz5m4+3et/7Zqz
fE6TQnMn9ih2hNnj/RxZ7MhsdMbcNu9e9Fh3PN44ZpGVY4ZHLZ2hUJzjrjFT2VtBNDdvPdfZ3gi3
xoYmbzWyBtyPu9ep4rpbrVb/AErwHo50q9mtd95efvIm2uyqV2jPXHfHetXWdp1TxbKFVWn0KCaT
aMAuxhLHHueaLCued0UGipKCiiigArZ1Hw9dWXh2z1p5YmjuCu6Jc74gwJQt7MFJFU9C06TVtZs9
Mi4a5mWPP90HqfwGTXfvJomt6prWm2Wtif8AtKBYLK1Nm6CN4RmLDk4PCkdOd1UkS2cPDodzPpmn
3sMiOb67e1jjwcqy7eSfT5v0NVNQsbqxvrizuIyJbd2STaCRwcEg+mR1rqtHnmtvDnhiSGWSCQa3
MpZW2kA+WCM/TINX01HUYPEfje7a4lNxbWsywNL8xjUXA2gBuwzx6UWC5wIgnMxhEEplHVAh3fl1
qMgg4IIPvXYjU9Vh8Etqtne3P2261N01C7VyZsBFMas/UKfmPuR7VT8d+ZJ/Y15drt1K505ZLzK4
Zm3MFdh/eZACaVh3OZJA6kUteufCbxFpq+Fb231SK336VGZgzRqWeH05HJB4/EV5drF/Lqeq3OoT
KqPcSFyqgAKD0AA7AYFNrQE9SpRRRUjCiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK
KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooo
oAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig
AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKAC
iiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKMH0NGD6GgC1qOpahqP2b+0L2e6+ywLbW
/muW8qJc7UX0UZPHvVm18Q69arpy2usX8A0t3ew8ucr9lZzljHj7uTycdazMH0NGD6GgDY8S+KvE
niV4H8Qa5f6mbcEQ/aJSwjz12joM9z1qxrPjbxhrWkppGreJtWvrBNuLee5ZkO37uR/FjtnOK5/B
9DRg+hoA6DR/G/jDR9HbR9K8TarZae27/R4bllQbvvY/u574xmsmPUb+PS59LjvJ1sbiVJprcP8A
u5JEBCsw7kAnB9zVXB9DRg+hoA2brxX4muk0tbnX9Sl/sj/kHFpzuten+rPVeg79qd4m8W+J/E4h
XxDr2oaosGTEtxMWVCepA6ZPr1rEwfQ0YPoaACijB9DRg+hoAKKKKAH2801vOk9vK8UqNuR0Yqyn
1BFX9U1/W9UgWDUdVu7qJTuCSSErn1x61m0U7iNG117WrSwNhbateQ2pyPKSUhcHqB6Z9qbpmtav
pkEkGn6lc2sUpy6RPgE4xn647iqFFFwLcmp6jJJNJJfXLvNCIJWaQkvGMYQ+o4H5UyK+vIoYoYrq
ZI4pvPjRWwEk4G8e/A5qvRSGWEvrxLie4S6mWW4V1mcNzIH+8Ce+e9WdN1zWdNt2t9P1S7tYWOSk
UhAz6j0P0rOop3Am+13X2aW2+0S+TNIJJI93DuM4Y+p5PPvUNFFIAooooAKKKKALE1/ey6h/aEt3
M93uDicud+4Ywc+owPyqxZa5rFldT3Vpqd1DNcEtM6SYMhznLep96z6KAsjU0vUY/wC2Tf6vPqMr
sCftEE+J0fs4J649OK0fEGv21xow06zudTvZJLlbme7vyN5KqVRVAJwBknrXNUU7isaFtresW1/N
fwandR3U5zNKJDuk/wB71/GmHVtVOqf2qdRujfA5Fx5h8zpjrVKii4yzd6jfXaOlzdzSo8xnZWbg
yEYL/UjvVmw17W7CzazstVvLe3bOY45SAM9cemfas2ii4WA8nJOaKKKQBRRRQAVYF/eh7VxdzbrQ
BbZt5zEAcgL6ckmq9FAFn7fe7rpvtc267BFyd/MwJ3Hd6881YsNe1qwtGtLLVby3tzk+XHKQBnrj
0z7VnUU7hYl+03P2RrPz5Ps7Sea0W75S+MbseuOM1KNS1AXkN4L2cXMCqkUu/wCZFUYUA9gBxVWi
kBe0rWdW0oyHTdRubXzPviN8Bvcj196i+333nXM32ycyXSsk7lyWlU9Qx7g1Wop3AlS5uI7aW1Se
RYJirSRhvlcr90kd8Z4q4mva2mnf2curXi2e3Z5IlO3b/d+nt0rOooEFFFFIYUUUUAFW5dT1GWS5
klvrh3ukEdwzOSZVGMBvUcD8qqUUATPdXL28Fu88jQwFjChbiMk5OB2yea2dP8SXVrp2q5urv+07
24gmW6D/ADAoW3Fj1yQawKKdxWLWpalqGpXIub+8muZlUKryNkqB0A9B9Kn1DXta1C1W1vtVvLmB
SCI5JSRkdCfX8azqKLgaVtr+t22nnT7fVryK0IK+UspC4PUD0Bqvb6lf21hPYQXk8dpcf66FW+ST
6iqtFFwNaTxL4heGOF9avjHGu1R5x6Y249+CRzSWPiPX7G0jtLLWr+3t4xhIo5iFUZzwPrmsqii4
y1cajf3C3InvZ5RdSCWcM+fNcZwzepGT+dWDr+tnTP7NOrXhs9uzyfNO3b/d+nt0rNoouIlkubiS
1itZJ5Gt4mZo4icqhb7xA7ZwM1NJqeoyNM0l9cM08SwSkvnfGuMKfUDA49hVSilcYUUUUAFFFFAE
1ndXNnP59pPJBKFK742wcEYIz7g4pttPNbXEdxbSvDNEweN0OGUjoQfWo6KAJ5r28mhWGW6meNZW
mCs3Akb7zD3OBzVi71rV7t3e61O6maSAW7l5Mlo852H1GeaoUU7gXNK1XU9KkeTTb6e0Zxh/KfG4
e46GoLu5uLy5e5u55LieQ5eSRizMfcmoqKLisKrsoYKzKGGGweo9D+lJRRSGFFFFABRRRQAUUUUA
FFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAU
UUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRR
RQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFF
ABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAebZ/8
9pf+/f8A9erGmXem22o21xcxvdwRTK8kDJgSqDkoTngEcVkUUxNXVmeof8Jz8PP+iaWX/f8AP+FH
/Cc/Dz/omll/3+P+FeX0Vn7OJ5/9l0P73/gUv8z1D/hOfh5/0TSy/wC/x/wo/wCE5+Hn/RNLL/v8
f8K8voo9nEP7Lof3v/Apf5nqH/Cc/Dz/AKJpZf8Af4/4Uf8ACc/Dz/omll/3+P8AhXl9FHs4h/Zd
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
CigC/wCbZ/8APaX/AL9//Xo82z/57S/9+/8A69UKKAL/AJtn/wA9pf8Av3/9ejzbP/ntL/37/wDr
1QooAv8Am2f/AD2l/wC/f/16PNs/+e0v/fv/AOvVCigC/wCbZ/8APaX/AL9//Xo82z/57S/9+/8A
69UKKACiiikAUVb0rTb/AFW6Nrp1rJczBC5RMZCjqee3NSato+qaSYxqVlLbGXOzfj5sdeh96AKF
FFLQAlFLSUAFFLSUAFFLg+lFACUVZ02yudRvEtLSPzJnDEDIAAUFiSTwAACc0s+n3sGn22oTWsqW
l0WEExHyyFeuD7UAVaKux6XqMlhDfpZzNazT/Z4pQPleX+4D60yPT76TU/7MjtZGvfMMXkgfNvHV
frwaYFWilwfQ1YksrmPT4b9o/wDRppHiRwQfnXBKn0OCDSArUUUUAFFFFABRRRQAUUUHgE+1ABRX
U+NvDtrpNjpd7p7TSR3ECLcBzkpOY1kwPYq4x9DU/ibwiLL+wrHTFmutTvFeO5TcCPOXblV9AMkH
PoadhXRx9FbOp+G9TsUgkH2W8jnm+zpJZXCzr5v/ADzJXo3t3rQfwlNZ6NrV5fy2zyWMKELbXSSe
VKZVUpIB0OCePUHniiwXOWoren8J6zDYPdOlrvjgFxJai5U3CREZ3mPOQMEH1xzWDRYAooopDCii
igAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiikY4Vj6AmgBaK76fw1oR1Y6Otjq8D
fZFm/tFpgYI2MIkywKgbc8fermNK8O6jqVvDLbvZIbhilvFLdIkk7DghFJyeeO2TTsK5kUVt6Z4Z
1PULOK8jayggmmaCN7m6WLdIuMp83fkUyz8N6pcNeBxbWa2UvkTyXk6wosvPyZPVuDwKLBcx6K6X
WvC01trP2C3aKDybC3uLp7q4VEjZ0Ut8x7bjgAZrG1bTrrTLsW90I9zRrIjxyB0kRhlWVhwQaLAU
6KKKQwooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAK
KKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAoo
ooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiii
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
LAVqKs/Ybz/n3k/Sj7Def8+8n6UWArUVZ+w3n/PvJ+lH2G8/595P0osBWoqz9hvP+feT9KPsN5/z
7yfpRYCtRVn7Def8+8n6UfYbz/n3k/SiwFairP2G8/595P0o+w3n/PvJ+lFgK1FWfsN5/wA+8n6U
fYbz/n3k/SiwFairP2G8/wCfeT9KPsN5/wA+8n6UWArUVZ+w3n/PvJ+lH2G8/wCfeT9KAK1FSTQy
wkCWNkJ6ZFR0gCiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKK
ACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooA
KKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAo
oooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACii
igAooooAKKKKACiiigCeytzcSEFtqKMsf8K0Ba2g48lj7mQ/0qHSf9RP/vL/AFq3TQiL7LZ/8+//
AJENH2W0/wCeH/kQ1as7a4vLyGztIXnuJ5FjiiQZZ3Y4CgdySa1x4Q8THxVJ4VGi3R1uIkSWQAMi
4Xcc84wFIOc0xHPfZbT/AJ4f+RDR9ls/+ff/AMiGt/xR4U8R+GDB/b2j3VgtxnyZHAaOTHXa6kqS
O4zUqeCvFj+Gj4kXw9fnSAhk+1CP5dmcb8ddmeN2Me9AHN/ZbP8A59//ACIaPstn/wA+/wD5ENS0
UARfZbP/AJ9//Iho+y2f/Pv/AORDWxqXh7W9N07TNQv9Muba11VC9jI64FwoIGVHXHI/OtXWvh34
40bSn1TVPDGo2tpEoaWRkBMIPQuoJKD/AHgKAOS+y2f/AD7/APkQ0fZbP/n3/wDIhrq/DHw/8ZeJ
tNOpaD4evNQsxK0Jli27Q6gEryRyMj86zV8O643iRvDcelXUmsLMYDZxpuk3jquB6flQBjfZbP8A
59//ACIaPstn/wA+/wD5ENbPibw7rnhq8Sz17S7jT5pE8yMSgYdem5WBIYfQ1b1PwV4t0zQY9d1D
w9qFtpsgUi4kjwAG+6WHVQ3YkDPagDm/stn/AM+//kQ0fZbP/n3/APIhqWigCL7LZ/8APv8A+RDR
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
Zx5+1GcR/wDAioH412XhfxJc+LtB8eprGgaIp0/w9cTWj22mxQNYN5iL5YKgcdhuywK5B5NAHBDw
hqKTWUd3eaXYi90k6rbvdXYjR4RuwuSP9YShATua50cgH1r3K0tra61rwzHdW8M6L8NLiRVkQMAy
pMVYA9weQe1eReC5dMg8UaPPrdlLf6al1E13bRglpYgQWUAdeO3egDLTDsFUgknHWtHxPot94c1+
80TVFiS8s5BHMEcMoOAeG78EV6X8RGn1rwxeappmpeFfEOj2l/CwuLLThZXmmI7FUiaMKuUbgdWA
KjkZzW1448jSfFPxP8YRWNne6rp+oWVpafaoFmjtRMnzTbGypb5AoJBAJoA8R0uyutT1G207T4Gu
bu6lWGCJCMyOxwqjPGSaiuIpLe4lt5kKSwu0cinqrKSCD9CCK9t8HX7X+pfDrxo1lp1prF74ik0e
8eGzjRLyFTEwl8sDarjeVLqAeh4NeW/EHU7rVvGeq3V4YDIl3NCPJgSJdqSMBwgAzjqep70AYNOj
jeR9kaM7YJwqknAGSePQc02uk+G3jDUPA/iu317T4ILhkVopoJkBWaJuHTOMrkdx+oyKAOdiR5XC
RI0jHJCqCScDJ4HsM1Ddf8eM/wDur/6EK+gdR8bfC/wVYXHin4c2Hm+JtdjPlQXK7k0VSMSALjAJ
OcKM5HovB8AvnaS1upHOWbDE4A5LAngcUAYtFFFSUFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFF
FABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUU
AFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAaOk/wCon/3k
/rVus/TJkjd4pGCrJj5j0BHStLypDyFJHqORTQmNrU8Jatb6F4jstXudItNXjtJPNFndMwikYfd3
Y5IBwcdDjms3ypP+ebflR5Un/PNvypiOx8Z+M9G8S/b7qTwTZ22q3z+Y+of2pczSBick7XO08cY6
AdOlXNK+JEFummXWoeDdF1PWtIgSCw1KV5EKiP8A1ZkiUhJWTjBPoM5rgvKk/wCebflR5Un/ADzb
8qAOiPjPVm8P3ems2bq61pNZbUBIRMs6qwyMcdW3Z65qv438RHxTrZ1mbTbWyvZo1+2Nbk7bmYDD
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
RQAUUUUAFFFFAC0UlFAC0UlFAC0UlFAC0UlFABRRRQAUtJRQAtFJRQAtFJRQAtFJRQAUUUUAFFFF
ABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUA
FFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAU
UUUAFFFFABRRRQAUUUUALRSUUALRSUUALRSUUALRSUUALRSUUALRSUUALRSUUALRSUUALRSUUALR
SUUALSUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFF
FFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUU
UAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFAG14S0+x1C7vTqP2g29pYy3RWBgrsU24GSCO9S
3em6Td6NPqmiyXqfZJEW6trvazKrnCurLjIyMEEAjIpPBVzZW93qMd/epZx3WmzWySujModtuMhQ
Tjg9qmmn0rSdAvNOsdRGpXWoPEJpY4XjiiiRt2BvAZmLY7AACqRJL478MR6LrVtaaW81zBdAJCXw
W80NtdDj3x+BFad/4R0ay8S22ntc3c9r/ZU15O6OoZpIt+4KcYC5Qjmp28VaOdX1i6llMotrs6hp
B8s4eYx7CpyOBna/PdKpaZ4hsbW+0m6+2YltdBntndoy2LhvMKggjnJYc9OaegamVd6Zo93oiaxp
M13bRLeJaTpeMrhS6lg4ZByAAcjGRxWV9iD6v/Z9vd284M/lJOH2RuM43ZbGAevNbur+II9b8Oae
up3Dm8sboiSCNRGtxE3O8bRtDrgrk9iPSueuJLb+0XltIpI7bzt0UcjbnVM5AJ7nHepY9Tc1Hwfq
UOv6hpdm9vdLZfPJKbiNVWMttDOS2F56g8jvVWy8MaveKGt47Zt8jxwg3UamdlOCIwTl+fTr2rZ1
zU9Ke68Vz2+oRzrq8McluFjcEN56OY2yOCADnt6GpvB+o+H9PTR7o3Gm2ssEu+/a4s3muGIfjyjg
qF246YIOT6U7IV2UdL8NwyeEZtWnEElzLP5FurajFAsPy53OG5LZx8hxxzU/iXw5Y6bfXVhb2c05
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
2jf8JBp5s9y28cVrbTBLKHPo6jd6nHJOSaBHMUVJcJGlxIkUvnRq5CSbSu8A8HB6Z61HUlBRRRQA
UUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABR
RRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFF
FABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFLSUUAFFFFABRRRQAUUUUAFFFFABUtz
cT3MgkuJpJXCKgZ2yQqjAH0A4FRUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUU
UAFLSUUALSUUUAFFFFABRRRQAUtJRQBLdXE91cPcXM0k00hy8jtlmPqT3qKiigAooooAKKKKACii
igAooooAKcruqMiuwV8bgDw2ORn1ptFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAF
FFFAC0lFFABRRRQAUUUUAFFFFABS0lFABRRRQAVK1xO1sls00hgjcukZb5VY4yQPU4H5VFRQAtJR
RQAVPY3d1Y3KXNlczW06Z2yROVZcjBwR04qCigBXZnYszFmY5JJySaSiigAooooAWikooAKKKKAC
iiigBaSiigB6SSRyCRJHRx0ZWII/GmUUUAFFFFAC0lFFABS0lFABRRRQAUUUUAFFFFABRRRQAUUU
UAFFFFABS0lFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFF
ABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUA
FFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFAD4YpJpo4YkLySMERQOSScAf
ma1de0C60fWotMmmgmaUIY5YiSjbm28H2YEH6Grnw+W1g1qTWb4kWukwm6bbgsz/AHYwoPU7iDj2
rUuW0vUtA0+bTZ7yWXSNQRZTeBFkaKaTdkbTggOD/wB9VSQr6nO+JdAvdC119HnKTzfJ5bxZKyBu
m3Pvx9RVjXfCmqaVq02m7UvJoLQXkpt+VSPGSTn0712d7dWdxqd/rN1JG0/hq/uiiFhmZHdmgA9c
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
hcwfaLewYt5siYJHONoZgMhScmq+laD9r0+O+u9UstNgnmMNubndmVxjdgKDhRkZY8c11MFu9z4u
0jxZG8a6PDDbTT3HmLiExRhXjIzndlcAY5yMVky2N14k8N6UmkxJJJaS3EdxF5iqYRJJvVzkj5ME
gnttp2Qrs5rUbO40+/uLG7j8ue3kMci5zgitDxZ4fvPDmpJY3bxTM8Syo8WSrA9hnuCMGneOru3v
fFeoXFrKJod6osg6SbUVSw+pBNd3qcmn6j4h1I6jLGU8PX5vgCw/e27ICYx6/vVTj/bPvQkFzkL7
wbqNnqcGnzXFt58unvfHBJCKilih4+98pH1rG03TZr+01C5jdEWxtvtMgbOWXeq4Hvlh+RrvbDUH
uNW0XULowzzSeHryWUSHKsxMxIYZ6HPSsfRtWivfD/iSL+x9HsCNLDb7SAxs376L5eWOR3x7UWQX
OTa0u1j8w2lwExncYWC4+uKtazpp042jCUTQ3dqlzDIFxkNkEEeqsCD9K7LULPxVp3gowBtRuvtt
uJbyY3W+K3twMrCoLdSAC2B0wo71i6jZXF9pHhLS4ED3s8MxjRnC/I8zFMk4ABwx59aVh3OXopzq
yOyMMMpIPPcU2kMKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAoo
ooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiii
gAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKA
CiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAK
KKKACiiigAooooAKKKKACiiigA/CjA9KKKADA44HHSgcdKKKAA89eaOPSiigAwPQUUUUAGB6CjA9
BRRQAHnrzRxnOOTRRQAYHoKKKKADA9BRgegoooAO+e9GB1wKKKADA9KMD0FFFABgego4xiiigAwP
SjA64oooAMD0H5UYHoKKKADrUt1cT3cxmupXmkIALOckgAAfkAB+FRUUAFGBnOBRRQAUfhRRQAYA
6AUfSiigAowPQUUUAFBAIwQCPpRRQBYsbuayW5FsVT7TA0Eh28lGxkD0zj+dVzz15oooAPX36+9G
BnOBmiigAwPTp0owPQcUUUAGB6CiiigAAA6AUYHYCiigAIB6gH8KszXs8un29g7DyLdpHjUD+J8b
ifX7oqtRQAAAdAKMD0FFFABRgegoooAKTav91c/SlooAsX15c304mu5TK6xrGpIAwijCgAdAAKrn
B6gUUUAFGB6CiigAwPQUYHoKKKAAcfh0oAA6AflRRQAYHoKKKKAJLiaa4WJZ5WlWFBHGHOdigkhR
7ZJ/OogqgYCqB9KWigBAqjkKB9BSgAdABRRQAUUUUAGB6CggHqAaKKACjA9Bx7UUUAGB6CiiigBC
q/3Vz64qzfXlzfTLLdSmVljWJcgDaijCqAOwFV6KACiiigAooooAKKKKACiiigAooooAKKKKACii
igAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKK
ACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooA
KKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAo
oooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKALelabf6rdG1061kuZgh
comMhR1PPbmrkvhrX4r62sX0q4FzdEiCIYLSEcnGDV/4e/Z/tesC7aVbf+x7nzDEAXC/J0zxmrPg
7+zI/G2nto898yiKcs10iKyt5T4xtJ4p2E2cvBaXU98ljDBI908nlLEB8xfONuPXNNvLea0u5bS5
iaKeFykkbdVYdQa9AjEUWoN46jVVS7tY2t17LeynypB/wHEj/iKx/Gv9pjVPE4hA/sz+1/3/AN3/
AFmW2dfm6bunHrTtYL3OTorofCsCJYXupXKaRHbxvHCLnUEeUI7ZO1I1+8SAeT0x71r+IdI023bx
Kba0iAisLG6hxGVERkaPeVB5UHceD0BxSsF0cPVyy0vULz7P9mtJJBczGCE8APIACVBJ6gEH8a6y
w0uwit9OvZdMinkh8PS35t2U4uJRKwVnA5ICkEjuAKvaP9l1mw8J/atKs4obnXZlliij2wzDy4xu
C546YOOMinYVzzkggkEcg4NJXYWr2ekaPoJTQrDUn1Qu1w9zGXZsSmMRR4I2EDByOcsKytT0lYvH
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
igAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKK
ACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooA
KKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAo
oooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACii
igAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKK
ACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooA
KKKKACiiigAooooAKKKKACiiigAooooAKKKKAPUf2avCWg+MfHOoaZ4ismu7WHRrm6jQStHiRNu0
5Ug8ZPFJ+zV4T0Hxj4q1ax8RWRu4LfRJruJRK0eJV24bKkE9TxUX7NvjHSPBfxKW+1+R4NMvbKaw
nnVS3keYBhyBzgFcH657V6B4Ig+H/wAHYvEPiSL4j6R4nubvTJbHTLDTlJkbf0MnJC9Bk8Dr7CmB
hWHw28P6x8NfhddwJbWGpeINRmh1G8muzGskaM3ygtlVbAwuBy2BWwfhNaeHPjpe+HdI07Q/FNg2
m3M1vY6rqREluFjTLTeWvyyBmJVccrzweaxdS8UeH4fgz8JbMataTXmjaw1xf2sb7preMS7tzL1G
RyPWvQYNc8G6d+07q3jb/hOfDk+ka7pFw0ckd1/qHEcSLHJkYDNtJA9AelAHjvhL4K+LvE2gaRr1
lc6Jb6dqskscMt1eiLYyOU2sCOWZgQoGScVbX4A/EH7Bqs8kWlx3WmiR3sGvlNzLGhIMiIP4Dg7S
cbscVf8AEPiHQ5vgJ8NdHh1iyfUdP12ee8tVmBkt0MzlXdewwcg+9eg2njbwiv7WfivxG3ifSho9
1oLQQXxuR5MsnkxAIrdCchuPUGiwHivgf4V+IvFXh9dfS90XR9Kln+zW11q16LdbmX+5GCMtzxn1
rmfF/h3WPCXiK70DXrQ2l/aMBKm4MCCMhlI4Kkcg1738PfFuiaz8FPDnhyHVfAun6xoUskdzb+K7
USRPEzEiWEnjdg8j2xxxnyr48+I/+En+IVxeJrNjraQW8drHfWlibWKUID0QsSQM43dwOlAGv4d+
BHjnWtHsb1JNFsbjUoTPp2n3t+sV3dpjOUjx3HIz684rZ8HfCeLxD8FtSvFsYLPxTa+ITZS3N9ef
Z4rWFAPMEm47QAcjOM5IAro/Gw8C/E3VPDHjaT4l6b4atrHTIrTUbOR2S/tnjBP7hQPmJJxkdume
lcpPr3htf2ZvEPh2011Z7ybxQJ7a2upALue3BXErJk9cZPvRYB/g/wCFPiLw38adK8Na54d0HxC1
5ZzXNtDc3jLZ3UYQ/OJFGQVPYj+hrmPCXwr17xRZXesJfaBoemR3z2aT6lfiFHmDH93HnJYDpk/4
17Z4W8b+DoPG3wiu7jxRpMcOl+GZ7bUJXuQFtpTGoVJD/C3GAPauV8Bv8P1+H/2+yvPAUPiZdZnl
1ObxNC07LbiRjG1vH0Y7SuMDk570WA4HTvg344vfGGt+ExZ2kOraPaC7mikuAFljJG0xsBht2RjO
PfFax/Z/8crd6ehu/Dv2K9j3LqI1NDao24L5Rfu5JwFXOcHHQ16xq/jvwZL8XvHWqw+KtJayvfBS
2lrcC5ULNPtP7tT3fnpXk9/r2jP+zF4R0FNVszqtp4jkuJ7ISjzYo/mw7L2HPX3osBix/CHxk3j/
AFDwZJDYW97p0P2m7uZ7pY7WODAIlMh/hOfTPXgYNaUPwa1m18YeGNO1TU9Gl0bXZ9sGq2eoK1vK
qcyIr44l25Cgjk4FereI9W+F/iX40+I9RvdW8LalP/wj9rHoc+pzF9ONyAwdZNvBIyvB96yPiX4v
8Mx+Cfhvaprvhi8u9F8Si41C30CIRwQRqSSY4+uwdN38R570WA4z4hfBa/s/i43gzwZNb6jHOrTQ
rJeo0tpEgXc10wAEfJyOOQRXL+PPhnr3hHRrXXJrzSNX0e4mNuL/AEq8FxCkw6xuR0PBx64r3VPF
vgzQf2hfEPiB/F3h++0nxjpjww3URMyWMgCBRcrj7rbTx6dcVxXxf8RCz+Gb+Fl8TfD+7e9vkmfT
vC+mFY1VOkzSggK3AG3aSR3osB4TRRRSAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigA
ooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACi
iigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKK
KACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAoooo
AKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigA
ooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACi
iigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKWkooAWjJpKKAFoyaSi
gAooooAWikooAXJ9aKSigBcn1opKKAFopKKAFzSUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAF
FFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUU
UUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRR
QAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFA
BRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAF
FFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUU
UUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABV7R
9KvNVnkitBD+6TfI80yRIi5xksxA61Rq3pOnXWq38dlZxq8j5JLHCoo5LMTwFA5JoAm1PRNS069g
s7m3XzLkK1u0ciukwJwCrA4Izx1p2u6Dqmhm3GpwJF9oVmj2zLJkKcH7pOCDVrxXqFlNFp+j6bJ5
9jpcTRJORgzuzbncDspPQen1qx4nI/4Q/wAIgEf8etzj/v8AmqsTc5qtrSvDGr6naxXFolrtnJWB
JLuOOSYg4IRGYE88VXa4X/hG1tv7JQMLov8A2htO4jb/AKrPTHf1q54VsLeORdf1VjDpllKrccPc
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
wIW8uL25jtYbdiSArySEAMSCAvXg10HghHjt9P8AHXjG/n/sHw66w6VbtKFkvJkfzEtoM9EDndI/
RQT3IFUdBi17x5qOqw3WrR6fos14+s6zcyHFpakk5mI7t8xVFHLEgDvQBmt4I8VL4xHhD+xpzrTY
K2wZSCpXd5gfO3Zt+bfnGOc0vizwV4h8MfZH1K2t5be9Ypa3NldR3UEzrjcivGSC4yMr15Fa+t+I
9S8U+OYbbwRHfxxNYR6Bp0Ebgzz2qps2yEcZcZZuwBx0FO8Y6rZeGtF0vwP4f1SK8n0nUG1S/wBR
tnBjN9tVQsBHVIwuN/8AE2T0AoAqeIvhp4x0DRptV1LTYFhttv2yKK8ilnstxAXz4lYtFkkD5h1O
DRovwy8Z6xocOr2OmQtFcxtLaQPeRR3N2i53PDCzB5FGDyBzg4zWtqEr+C/DWsf21dmfxj4utfLu
bZ3BeytJHWVnn/6bykLhOqqcnkgU7wVcT6ONN+J3i6/lki0kJD4dtJZcS300P+rRO628ROWbofuj
JJwAc14Q8EeIfFNvdXWl29tHZ2jKk93e3cdrAjt91DJIQN5/ujmszxHouqeHtZuNH1mzezvrcgSR
OQeoBBBGQQQQQQcEGtPS5C1tHqfiy01q78KXF9KZBZXCwxvdlMnazBkD4Izxnb0Nb/x9HmeMdPvo
MJpt7odjNpkDIUkt7QR7I45ASSXGw5bPzZBHBoA88pcHHSkrsYdUkn+H0wktLQwWWpWqxwCLCN8j
li+OWLEZJz+VNIRx3oexpwViMhWP0FdP46vJ9Q0/w3e3JTzZdPctsQIoxcSAAAcAAAAD0FaHhvV7
VdB0vR7XxHfaPeGaXzPKtd0ZkkcBC7ZzjAA4Bxk0WC5w9JV+S0MfiBrDVJxblbsw3Ux5Efz7Xb3x
ya2PGOiWumW0c1rp9/BG0xjjuHuY7iC4TGQwdANrd9vofaiwXOYooopDCiiigAooooAKKKKACiii
gAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKA
CiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAK
KKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAoo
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
aAIaKmxb/wDPSX/vgf40Yt/+ekv/AHwP8aAIaKmxb/8APSX/AL4H+NGLf/npL/3wP8aAIaKmxb/8
9Jf++B/jRi3/AOekv/fA/wAaAIaKmxb/APPSX/vgf40Yt/8AnpL/AN8D/GgCGipsW/8Az0l/74H+
NGLf/npL/wB8D/GgCGipsW//AD0l/wC+B/jTJBGMeWzH13DFADKKKKACiiigAooooAKKKKACiiig
AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKAC
iiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK
KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooo
oAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig
AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKAC
iiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK
KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKfDG8sgjQZJ/S
rYt7VRhmlkPquFH60AUaKv8Ak2f9yf8A77H+FHk2f9yf/vsf4U7AUKKv+TZ/3J/++x/hR5Nn/cn/
AO+x/hRYChRV/wAmz/uT/wDfY/wo8mz/ALk//fY/wosBQoq/5Nn/AHJ/++x/hR5Nn/cn/wC+x/hR
YChRV/ybP+5P/wB9j/CjybP+5P8A99j/AAosBQoq/wCTZ/3J/wDvsf4UeTZ/3J/++x/hRYChRV/y
bP8AuT/99j/CjybP+5P/AN9j/CiwFCir/k2f9yf/AL7H+FHk2f8Acn/77H+FFgKFFX/Js/7k/wD3
2P8ACjybP+5P/wB9j/CiwFCir/k2f9yf/vsf4UeTZ/3J/wDvsf4UWAoUVf8AJs/7k/8A32P8KPJs
/wC5P/32P8KLAUKKv+TZ/wByf/vsf4UeTZ/3J/8Avsf4UWAoUVf8mz/uT/8AfY/wo8mz/uT/APfY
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
UVf8mz/uT/8AfY/wo8mz/uT/APfY/wAKLAUKKv8Ak2f9yf8A77H+FHk2f9yf/vsf4UWAoUVf8mz/
ALk//fY/wo8mz/uT/wDfY/wosBQoq/5Nn/cn/wC+x/hR5Nn/AHJ/++x/hRYChRV/ybP+5P8A99j/
AAo8mz/uT/8AfY/wosBQoq/5Nn/cn/77H+FHk2f9yf8A77H+FFgKFFX/ACbP+5P/AN9j/CjybP8A
uT/99j/CiwFCir/k2f8Acn/77H+FHk2f9yf/AL7H+FFgKFFX/Js/7k//AH2P8KPJs/7k/wD32P8A
CiwFCir/AJNn/cn/AO+x/hR5Nn/cn/77H+FFgKFFX/Js/wC5P/32P8KPJs/7k/8A32P8KLAUKKv+
TZ/3J/8Avsf4UeTZ/wByf/vsf4UWAoUVeNvasMI0sZ9WwR+lVJo3ikMbjDCkAyiiigAooooAuWAx
BO/f5V/A5/wp9Nsf+PSf/fT/ANmp1MAooopAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRR
RQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFF
ABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUA
FFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAU
UUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRR
RQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFF
ABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUA
FFFFABRRRQAUy/GYIH7/ADL+Ax/jT6bff8ekH++//stMClRRRSAKKKKALtj/AMek/wDvp/7NTqbY
/wDHpP8A76f+zU6mAUUV6z4Y8A+Al+EVh498Y694gsku9RlsRHp9rHMAy7iDhsHkKcmkB5NRXrPh
PwF4E8W6r4mHh3W9el03R9BbUI5Lq3jiledS2UZeRswByOeTXnt74Z8QWVno93eaTcww60obTnYD
FyCQPk59WA5x1oAyKK6a3+H/AI1uPFU/haDw1qEmtW6CSe0VAWiUgEMxzhRgjkmoNb8F+LNF1+30
HVPDuo22qXWPs9s0JLzZOBsxndz6UAYFFdN4u+H/AI08JWcV54k8N3+m20rbEmlQFN3XaSCQD7Gp
l+G3j5vDn/CRL4R1c6V5fm/afIOPLxnfj723HOcUAcnRW98O9Dg8TeOtE8P3M8sEGo3iW7yxAF1D
dxnjP1rtfjj8KE8D69olnoF5dapaauGhgkmRQ32lZNjR/Lx3X9aAPLKK95+JPwO0LwovhhLbX9Qu
5dU1uLSrzckYWIlfnKYHUHpmn3Pwc+Hd5461D4faN4z12HxTbBvKjvbBPs0rhA+0Opz0I/XrQB4H
RXpPhLwp8PbLQLnV/iL4subS4jvXs00jSlWS6BQlWkfPRcg4+nuBWf8AGjwJB4C8T2tjY6k+oafq
FlHfWcssflyiN84V17Hj2z6CgDhqK6vQ/hv471y1sLvSPC2pXtvqCPJayxICkiocM2c4AB45xWYv
hbxI/ic+GE0O/bWxIYzYCEmYMBn7v05z0xzQBj0V0fiTwL4w8N6hZWGu+Hr+wuL5glqsqDEzEgbV
YHBOSOM0eJPAnjHw3p0mo694dv8ATrSO6Fo006AL5xUtsHPJwD04oA5yiuj8H+BfGHi+OaXw14ev
tTigbbLJCg2K390sSBn2ro/hj8OBr+r+LNK8Sf2jpN3oOjzX3k+WFfzExhXDD7vPb8KAPOaK9I1j
4PeJdN+FGn+PGjnkFwDLdWYt8G0t8ZWZn3cq3y44/iFYGs/Dvxxo+nXWo6p4X1K0s7TyvPmkjG1P
MxsGQeScjgeooA5aiuq1z4c+O9D0Ea7q/hTVLLTeCZ5YcBAehYZyoOepArA0bS9R1nU4NL0mxuL6
+nbbFBAhZ3PsKAKlFdJ4o8B+MvC89pDr/hy/09rxxHbGVBtlcnG0MCRu9s5q/L8KfiPFb308ngzV
1jsP+PlvJzs43HHPzYByducUAcZRXS+HvAPjPxDp9rqGieG9Q1C0u7hraCaCMMryKCWXrxgA5JwK
y/Eehax4c1aXSdd06406+iALwzrhsHoR2IPYjigDOooooAKKKKACiiigAooooAKKKKACiiigAooo
oAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig
AooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKAC
iiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKK
KKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooo
oAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiig
AooooAKKKKACiiigAooooAKbff8AHpB/vv8A+y06m33/AB6Qf77/APstMClRRRSAKKKKALtj/wAe
k/8Avp/7NTqbY/8AHpP/AL6f+zU6mAV9D+HvE6eFP2VND1BtB0bW/M8Qzw/Z9Th82Nc7zvAz975c
Z9Ca+eKMnGMnHpQB7/8ABDXl8Sa38SNXGk6ZpAm8KOv2Wwj8uFNoIyF9T1Nad54au/Gfwv8AhJrW
jXenfYNBiEeqyz3SR/ZcSRk7geSfkIwOSSuOtfNoJHQn86UMwQoGIUnJXPBPrj1ouB9Z6pdayvx+
+I1hpOm6XrMF9ptql3pU+oG0urpBGP8Aj3cdWGTkZHUVi+ItPl8K/Ej4b3mhapLYaq6zBdB8Tav5
8enKVxs80btgcEgdeQPpXzMGYMGDMGHIbPI/Gh2Z2LOSzN1LHJNFwPpv4oaHY2fgO+17XLLW/CEw
1uCWfRptaF5aasfNUyPHHkn7u4g4GMdOa6+Sy8QyftAQ/EeLXLf/AIV4NN3/AGv+0F+zCHyseXs3
dd/PT8c8V8bPI8m3zHZ9owu5icD2zR5knleVvfy852bjtz646UXA774WTWc/7QOh3Gnp5dlL4g8y
3XGNsZkYqPbjFfRXh7UdH17xL4ntNemjX/hBfFU2twl+9u0bkgfR8/p7V8ajg5FGTzyeevNFwPpv
UNZn8Q/Dj4Y67dn9/f8AjiS5cE9N80hA/AYH4VV+LPxS07wR8XvEr6F4D0f/AISSOTyf7cmnkeQ7
o1ywj+6DggcYzjmvm7J9T+dBJPJJNFwPZPg54U8W3tmfHvgjUvD+t68J5YrzSdQjQyRBzkynedpz
wQRjGTg8UftXR6V/wm2l3UVzBJr9xpyNrkNvdNPFDcDACqSTtHX5R2AOBmvHY3eNt0bsjYxlSQce
nFNHFFwPpV9A8YeJP2dvhtp3gy8MV4sss0kCXot3kVXbDgkjcEJyQM4znBrs/wC3fD0n7Qmuaal1
aXGtS+E49PWVbkQie7Us0kSyj7jlSgyORjHbFfM3iHx1dax8P/DPhA2EVtH4faVorqOZvMl35zkd
Fxnsa5Dvnv1ouI+lvF8t/o3hHwx4a1LwfD4ejl8T2txawXfiH7deRssg3sEIJEZGRndjnpzXA/tX
apqN18atesJ9QuZbO2eFYLcykxRjylPC5wDlmOevJryiR3kcvI7O5/iZiT+ZpCSTkkmgZ9CfCjwy
Ln4M6fqtrFrfiZn1ZzcaXBr/ANgtNN2E/vpADk5ADE+hHpXoesmM/HD4hSKYz5nw/DFlOQ3B5z34
x+FfHKu6hlV2UMMMAcBh7+tG5s53H86Lge6ahaarr37Inh+bSZHuho+oXEmqBbnDQwgMBuBOSPmX
jngjiuk+MviJNN/aM8Fx6zqMq6BaQWM00BkPkISWy7KODhgpJP8Ad9q+ZwzBSoZgG6gHg/WkJJ6k
n60XA+v/ABjNqOgXXjnXZPB0H9l6hZypNqt94qLW1/G4wvlQkMN/ooA9Aea8O/Zl0aLWfiI1vJre
o6bLFp00kSWF2Lae8YAAwiT+EMOuPT615kzuyKjO7Kv3VLEhfoO1ICQQQSCOQQeRRcD6m8Z2JsPg
VptpPoM+hTReMLI/YbrVTfzxbnzl3J+UsOdvYYPeutv9H8WRftNv4vfV4ovCFhabLxmv1EcCiE5i
eItwSxD5IwRzmvjWwvJLXUre+5leGdJsMx+cqwbk/h1re+J/jG68deM7/wASz2cdg96savbxSs6D
YoUcnGemeaLge4wadrXin9nKez8C3Hky3vi69kt4EuhbPcQeY7CNGJHONrbc8hT6VyX7Vtwi33g7
R7y8hvNe0zREh1WWN95EhIIVm7nhjz6571wU/jm6l+E9p8P/AOz4UgtdUfUlvBK3mFmBG3bjAA3d
c5rkWJZizEkk5JJySaACiiikAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUU
UAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQ
AUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFAB
RRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFF
FFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUU
UAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQ
AU2+/wCPSD/ff/2WnU2+/wCPSD/ff/2WmBSooopAFFFFAF2x/wCPSf8A30/9mp1Nsf8Aj0n/AN9P
/ZqdTAKKKOcZ9aQBRRRQAUUUUAFFFFABRRRQAUUUUAFFFLtbBIBIAz07UAJRRRQAUUDk8DNFABRR
RQAUUUUAFFFBB2hsEA9DigAooooAKKACQSAeOvHSigAooooAKKKKACiiljR5HCRozsegUZJ/CgBK
KVgVOGBB9CMUlABRRRQAUUUYOM4OKACigAnsaCCBkggevagAooAJzgE4GTgZ49aKACigDPSigAoo
ooAKKKACc4BOBk4GeKACiiigAoowcZwcdM44ooAKKO2cUYJ6An6CgAoooIIAJBweh7GgAooooAKK
KMH0oAKKKKACiiigAooooAKKKKACilCk4AUkn0FJQAUUUdqACiig0AFFFFABRRTkjkfdsjd9oy21
ScD1PpQA2iiigAooooAKKMHbuwcZxnHFFABRRRQAUUUc+lABRRRQAUUUUAFFFFABRS7WwTtOB14p
KACiiigAooooAKKKUgjqCO/IoASiiigAooooAKKKDwcHigAooooAKKKKACiiigAooooAKKKKACii
igAooo+lABRQBmigAoo/GigAoooIIAJBwehxQAUUUds4oAKKKKACiiigAooooAKKKKACiiigAooo
oAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACijoeaACQSASB1I7UAFFFHJ6CgAooooAKKdJH
JGQJI3QkZAZSMj1ptABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUAE9BQAUUYooAKKKKA
CiiigAooooAKKKKACm33/HpB/vv/AOy06m33/HpB/vv/AOy0wKVFFFIAooooAu2P/HpP/vp/7NTq
bY/8ek/++n/s1OpgFb+pgf8ACDaGQBn7Vec490rArZsteEGkwabc6Ppt/DBI8kbXAk3KXxu+649B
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
/9k=
__SPECTRA_FINE_FILE__

base64 -d > static/orbitron.woff2 <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

base64 -d > static/favicon-32.png <<'__SPECTRA_FINE_FILE__'
iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAMAAABEpIrGAAAAkFBMVEURFhoAAAEkZ0sYOC4+0IoU
KSUzpXAcSDgnd1QQFRkeUT0hWkMvl2cQFRkQFRkrhFw6wYAOExMOFBcQFRk2snj/tUcPFho8MiIt
i2Bcy39yVyyedDTTlz0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAA/VDCYAAAAMHRSTlP+Af/////////R////sG///xMsjv//Rv///////wAA
AAAAAAAAAAAAAAAAAAAAAADWgHhdAAABIUlEQVR42n2TiZKEIAxEWwREBHU8ZnaO///OTcBxkVW6
ygJMGx6SoCL1vsU/tb7nGKrqdhKN8jc23FHQnQy+ZPAV+m1a12lgX/XYAJRoUkMj1Ib6fdOJv894
FDbbTNRQ2sS50WQSx7iitdBbWqV5pXDcE3CU4PH5PCiFCylT2Q7Q9LzX9c25CKo5ZmADZXit6ytC
ZAZm4td4PhFpsy0UMTGbldIGWpVBgv9TZzFIOQSgJjsm7RFSLs4tcanya7EM1UhSmNjzy+ukMbIr
3O7PCIxDwcBBNl2pls4YJ+tLg5BB4tIQj7i4IgIwjNcI4fT2CNGmCHFMIVokVe90HHUC4feyx7Fo
sZd91ZYap6XOmkqGKTTvfBWeQ/OSpvms/eeJY7+1zAg62XQuNwAAAABJRU5ErkJggg==
__SPECTRA_FINE_FILE__

base64 -d > static/apple-touch-icon.png <<'__SPECTRA_FINE_FILE__'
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
gg==
__SPECTRA_FINE_FILE__

base64 -d > static/icon-192.png <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

base64 -d > static/icon-512.png <<'__SPECTRA_FINE_FILE__'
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
__SPECTRA_FINE_FILE__

chmod +x install.sh prepara-chiavetta.sh system/spectra-net system/spectra-wifi-auto
# libreria per i satelliti (sgp4): si installa nell ambiente di Spectra, senza permessi di amministratore
if [ -x venv/bin/pip ]; then timeout 150 venv/bin/pip install -q --disable-pip-version-check "sgp4>=2.20" || echo "ATTENZIONE: sgp4 non installata, i satelliti non funzioneranno finché non si ripete"; fi
# aggiornamento dalla pagina di Spectra: solo i file, il riavvio lo fa Spectra stesso
if [ -n "$SPECTRA_FILES_ONLY" ]; then echo "File di Spectra aggiornati in ~/spectra."; exit 0; fi
echo "File di Spectra creati in ~/spectra. Avvio installazione..."
sudo ./install.sh
if [ -x venv/bin/pip ]; then venv/bin/pip install -q --disable-pip-version-check "sgp4>=2.20" || echo "ATTENZIONE: sgp4 non installata"; fi
