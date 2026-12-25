# Manuale di Spectra

Guida all'uso di Spectra, ricevitore e scanner VHF/UHF per Raspberry Pi 4 con chiavetta RTL-SDR.
Per l'installazione rapida e i crediti vedi il [README](README.md); per le novità di ogni versione il
[CHANGELOG](CHANGELOG.md).

## In breve

- Ascolto in FM, AM (aeronautica), CW, DMR, D-STAR, YSF, NXDN, M17, dPMR e AUTO, con l'audio nel browser e un
  flusso MP3 per altre app.
- Ricezione e decodifica del CW (telegrafia): la nota viene agganciata da sola e il testo Morse compare sotto la
  frequenza, da 4 a 60 parole al minuto (capitolo 5).
- Scanner a banchi con conferma dei segnali digitali, memorie prioritarie ed esclusioni.
- Registro di tutte le trasmissioni, con talkgroup, ID, nominativi, testo del CW e toni delle chiamate FM
  (CTCSS, DCS, DTMF, selettive a cinque toni; capitolo 7).
- ACARS, DAB e DAB+, ADS-B, satelliti radioamatoriali con correzione Doppler, APRS e radiosonde.
- Tre ricevitori supportati, ognuno con il suo profilo di impostazioni: RTL-SDR generica (V2), RTL-SDR Blog V3,
  Airspy Mini (capitolo 17).
- Cursore di sintonia sotto lo spettro: in ascolto si cambia frequenza dentro la banda mostrata senza buchi
  nell'audio (capitolo 5).
- Strumenti per la qualità della ricezione: avviso di saturazione, ricerca del guadagno giusto, verifica dei
  segnali doppi, intermodulazione evitata, spurie escluse da sole, calibrazione PPM.
- Modi digitali anche con la chiavetta molto fuori frequenza: ricerca larga della portante e ripasso
  dell'inizio della trasmissione dopo l'aggancio (capitolo 17).

## Indice

1. [Prima di cominciare](#1-prima-di-cominciare)
2. [Installazione](#2-installazione)
3. [Il primo avvio](#3-il-primo-avvio)
4. [La pagina di Spectra](#4-la-pagina-di-spectra)
5. [Ascolto](#5-ascolto) (anche CW e testo Morse)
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
- Un ricevitore tra questi (si sceglie in Impostazioni, capitolo 17):
  - **RTL-SDR generica (V2)**, con sintonizzatore R820T: funziona, ma va calibrata con la correzione PPM;
  - **RTL-SDR Blog V3**: oscillatore stabile (TCXO), nessuna correzione di frequenza, bias-tee per un
    preamplificatore d'antenna;
  - **Airspy Mini**: convertitore a 12 bit (molta più dinamica prima della saturazione), oscillatore stabile,
    campionamento a 3 o 6 MS/s. Con l'Airspy non sono disponibili ACARS, DAB, ADS-B, radiosonde e la
    registrazione IQ, che usano programmi o formati delle sole RTL-SDR.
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
- **Cursore di sintonia**: sotto lo spettro, sopra la riga «In ascolto · … MHz · fondo · picco», c'è un binario
  lungo esattamente quanto il grafico: ogni punto del binario è la frequenza che sta sopra nello spettro. Tocca o
  trascina in qualunque punto (anche col dito sul telefono); mentre trascini una linea verde sullo spettro mostra
  dove stai andando e l'ascolto segue. Al rilascio il cursore si centra da solo sul segnale che sta nel canale sotto il cursore (sul
  canale da 6,25 kHz esatto, se il segnale ci sta sopra); un vicino più forte a un canale di distanza non lo
  sposta. In una zona senza segnali, o se la stazione ha appena smesso di trasmettere, resta dove l'hai lasciato. Il ricevitore
  resta fermo: cambia solo la sintonia digitale, quindi l'audio non si interrompe. Le zone tratteggiate ai lati
  sono fuori dal filtro d'ingresso (oltre 100 kHz dal centro) e non si raggiungono. Con la tastiera: frecce ← →
  passi di 1,25 kHz, Pagina su/giù 12,5 kHz. Con le RTL-SDR, se il canale finirebbe sul centro della banda
  (dove la chiavetta ha un disturbo fisso), Spectra sposta la chiavetta del minimo indispensabile (circa 14 kHz
  con canali da 12,5): la banda mostrata scorre di poco e il cursore la segue restando sul segnale. Anche un
  clic sullo spettro, dentro la banda, sintonizza e aggancia allo stesso modo. Il campo Frequenza segue il
  cursore, quindi i tasti ±12,5k, Ascolta e Memorizza partono dalla frequenza su cui sei davvero.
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

**Ultime chiamate**: le trasmissioni ascoltate dall'inizio alla fine, una riga quando ciascuna finisce: ora,
frequenza, modo, durata e, secondo il modo, slot, talkgroup, ID, nominativo (dal database RadioID o dagli alias),
testo del CW, toni FM e audio registrato. Comprende sia l'ascolto manuale sia le soste dello scanner e della
scansione delle memorie. Mostra quello che è successo da quando hai aperto la pagina; lo storico completo è nel
Registro (le trasmissioni ascoltate da qui stanno sotto il banco «Ascolto»). Un tocco sulla frequenza ti mette
in ascolto lì.

**Flusso MP3 per altre app.** Lo stesso audio che senti nel browser, come flusso MP3 da aprire in VLC, nelle
app radio del telefono o in un lettore di rete. **Copia indirizzo** o **Scarica playlist .m3u**; scegli la
qualità. Quando lo squelch è chiuso trasmette silenzio, così la connessione non cade. Con la password attiva
l'indirizzo contiene una chiave che cambia quando cambi la password.

**Verifica segnale doppio.** Se una trasmissione si sente anche su un'altra frequenza, scrivi la frequenza
principale e quella della copia e premi **Verifica** mentre la principale trasmette. Spectra misura il segnale grezzo
della chiavetta a tre sintonie diverse, nella configurazione dell'ascolto e a due guadagni,
e dice quale delle cause è:
- **difetto della chiavetta legato alla sintonia** (immagine o ripiegamento): la copia cambia o sparisce spostando
  la sintonia;
- **difetto della configurazione d'ascolto**: la copia c'è solo come in ascolto (va segnalato);
- **intermodulazione**: la chiavetta è sovraccaricata, la copia cala molto più del segnale vero abbassando il
  guadagno; il rimedio è un guadagno più basso;
- **segnale vero in aria**: la copia è stabile a ogni sintonia e cala come il segnale principale; di solito è un
  altro ripetitore della stessa rete che porta lo stesso traffico.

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

**Ultime rilevazioni**: i segnali trovati dallo scanner, una riga nel momento in cui un canale supera la soglia:
ora, frequenza, banco e rapporto segnale/rumore. Dice solo che lì c'era qualcosa, non cosa si è sentito: se il
banco ha «Ascolta» attivo, lo scanner si ferma e alla fine della trasmissione la chiamata compare in **Ultime
chiamate** (scheda Ascolto); con «Ascolta» spento resta solo la rilevazione. **⛔** esclude subito quella
frequenza. Anche questo elenco parte da quando hai aperto la pagina. Un clic su una barra del grafico di
scansione sintonizza quel canale.

**Frequenze escluse (lockout)**: quelle tolte con ⛔, più quelle che aggiungi a mano. Si riattivano da qui.

**Spurie escluse da Spectra**: le portanti fisse non modulate («birdie» della chiavetta, armoniche del quarzo,
alimentatori, computer) Spectra le riconosce da sola: una portante stretta, di livello costante e sempre presente.
Basta una sosta arrivata al tempo massimo con la portante rimasta stretta (al più 2 kHz) e costante per tutto il
tempo, oppure, senza soste, 30 passate e 2 minuti consecutivi. Da quel momento non entra nel Registro e non ferma
lo scanner, ma resta misurata: se si modula (qualcuno parla su quella frequenza) o sparisce per 20 passate torna
normale da sola. Qui le trovi elencate: **Ripristina** la rimette subito normale, **Escludi per sempre** la
sposta tra le frequenze escluse. Una portante FM senza parlato ma con il solo tono subaudio, ferma per un
minuto, viene trattata come una portante fissa finché non si modula.

**Soglia imparata per canale**: ogni canale impara il proprio fondo e quanto oscilla, solo dalle misure senza
segnale. Un canale con un disturbo locale (un rumore che lo tiene vicino alla soglia e la supera ogni tanto)
richiede un segnale più alto, così non dà falsi segnali; uno più quieto della media della finestra (ai bordi il
filtro della chiavetta attenua il rumore) diventa un po' più sensibile, fino a 3 dB. Una portante sempre
presente sopra soglia non viene mai imparata come fondo, quindi continua a essere rilevata. Il fondo si impara in
poche passate e si conserva tra un avvio e l'altro; cambiando ricevitore si reimpara. Entrambe le funzioni si
disattivano dalle Impostazioni.

**In pausa temporanea**: i canali saltati con ⏭ o considerati fantasmi. **Riattiva tutte** li rimette subito
in scansione.

## 7. Registro

Tutti i segnali ricevuti: soste dello scanner, scansione delle memorie e ascolto manuale.

- **Cerca**: per talkgroup, ID, nominativo, nome o tono (per esempio «88.5», «DCS 023», «DTMF»).
- **Banco** e **Periodo** per filtrare.
- **Raggruppa per frequenza**: una riga per frequenza con numero di passaggi, primo e ultimo, durata
  dell'ultimo e totale, SNR massimo e chi è stato sentito. L'etichetta «di nuovo» (o «nuovo») resta 10 minuti
  dopo l'ultimo passaggio; **×N ▾** apre i singoli passaggi. La scelta viene ricordata dal browser.
- Ogni riga ha **▶** per ascoltare la frequenza e **☆ Memorizza** per salvarla.
- Con la registrazione audio attiva (Impostazioni) le chiamate hanno il loro file da riascoltare.
- **Esporta CSV** (separatore `;`, si apre in Excel e LibreOffice) e **Svuota registro**.

«solo rilevato» indica un segnale registrato senza fermarsi ad ascoltarlo (banco con Ascolta spento).

**Toni delle chiamate FM.** In ascolto e nelle soste dello scanner, per ogni chiamata FM Spectra riconosce e
scrive nel registro (in azzurro accanto alla chiamata, anche in diretta sotto la frequenza):

- il **subtono CTCSS** (i 50 toni standard da 67,0 a 254,1 Hz) oppure il **codice DCS** (i 104 codici, con la
  lettera N o I della polarità). Un codice DCS e quello inverso equivalente sono lo stesso segnale (023N e 047I,
  per esempio): Spectra mostra la forma N. Il subtono va confermato per almeno un secondo e mezzo e per metà
  della chiamata, quindi nelle trasmissioni molto brevi può mancare;
- le cifre **DTMF** (0-9, *, #, A-D), anche brevi (40 ms); una cifra conta solo se è isolata da silenzio o da
  altre cifre, così la voce non viene scambiata per un tasto;
- le **chiamate selettive a cinque toni** CCIR-1 (100 ms per tono), CCIR-2 (70 ms), ZVEI1, ZVEI2, ZVEI3
  (70 ms) ed EEA (40 ms), con il tono di ripetizione già sciolto («CCIR-1 11223»). Senza il tono di ripetizione
  ZVEI1 e ZVEI2 hanno le stesse frequenze e compaiono come «ZVEI». Le sequenze con meno di cinque toni si
  scartano: meglio niente che un numero sbagliato a cui un'evanescenza ha mangiato un tono.

Si spegne in Impostazioni → Avanzate → Ascolto.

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

**Ricevitore.** In cima alle Impostazioni si sceglie il ricevitore collegato: **RTL-SDR generica (V2)**,
**RTL-SDR Blog V3** o **Airspy Mini**. Sotto compare una breve descrizione del modello. Ogni ricevitore ha il suo
**profilo**: guadagno, guadagno automatico massimo, correzione PPM, bias-tee, campionamento, offset di sintonia e
taratura dell'S-meter. Cambiando ricevitore Spectra salva il profilo di quello in uso e carica quello del nuovo
(la prima volta con valori adatti al modello: per esempio PPM 0 per V3 e Airspy, che hanno l'oscillatore
compensato); ascolto e scansione si fermano e il ricevitore viene riaperto. Tornando a un modello si ritrovano
le sue impostazioni.

- **Bias-tee** (V3 e Airspy): manda tensione sul cavo d'antenna per alimentare un preamplificatore. Attivalo
  solo se il preamplificatore c'è.
- **Campionamento in scansione** (Airspy): 3 MS/s o 6 MS/s. A 6 MS/s ogni sintonia copre circa 4,5 MHz invece di
  2,2 e una passata dello scanner dura circa la metà, ma il Raspberry lavora di più. Con le RTL-SDR il
  campionamento si regola nelle impostazioni avanzate (2,048 MS/s di base).

**Impostazioni principali**

- **Guadagno**: «auto» (consigliato) oppure un valore fisso in dB. Con «auto» il guadagno lo regola Spectra,
  sintonia per sintonia: il più alto che non porta la chiavetta a fondo scala (capitolo 21). **Guadagno automatico
  massimo** ne fissa il tetto (40,2 dB di base con le RTL-SDR). Con l'Airspy il guadagno segue il profilo di
  linearità consigliato dal costruttore (LNA, mixer e VGA insieme, 22 passi): è espresso in dB approssimati, 2 per
  passo, con 34 (passo 17) come tetto di base; in testata compare il passo in uso. Con un guadagno fisso, **Trova il guadagno giusto** prova i
  guadagni dal più alto in giù sulla frequenza d'ascolto e sulle finestre della scansione con i segnali più forti,
  e propone il più alto senza saturazione; **Applica** lo imposta.
- **Evita l'intermodulazione** (con il guadagno «auto», attivo di base): un trasmettitore forte vicino può far
  nascere nello stadio d'ingresso della chiavetta copie false su altre frequenze anche senza portarla a fondo
  scala, e lo scanner le scambierebbe per segnali. Spectra lo controlla da sola: nelle finestre con segnali
  forti (alla prima visita, poi ogni due minuti circa, e ogni volta che il guadagno vorrebbe salire) prova un
  gradino di guadagno 6 dB più basso. Un segnale vero scende di 6 dB, una copia falsa di 12-18: se ne trova,
  ripete la prova per conferma (così un trasmettitore che si accende o si spegne nel frattempo non la inganna),
  abbassa il guadagno solo in quella zona e lo tiene lì per 15 minuti, e in quella lettura non cerca segnali.
  La stessa prova si fa all'avvio dell'ascolto, su circa 1 MHz di banda intorno alla frequenza. Quando succede,
  sotto la frequenza compare per due minuti un avviso con le frequenze delle copie e il guadagno scelto.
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
  digitali) e sua correzione massima, **Ricerca larga della portante** (vedi sotto), **Riconosci toni e selettive
  nelle chiamate FM** (capitolo 7).
- **Ricerca larga della portante** (modi digitali a 12,5 kHz). L'AFC normale corregge al massimo un terzo del
  canale; con una chiavetta senza TCXO e il PPM non regolato, a 433 MHz il segnale può arrivare 8-10 kHz più in
  là e restare fuori. Finché l'errore della chiavetta non è noto, se il canale è vuoto ma vicino c'è un segnale
  (visto in due blocchi di fila), Spectra si sposta lì. Si cerca fino all'errore credibile di una chiavetta, 30
  ppm (circa 13 kHz a 433 MHz, al massimo 18 kHz), e mai dove starebbe il canale accanto (12,5 kHz ± 2,5).
  Se il decoder non aggancia entro due secondi si torna indietro e quella posizione si scarta; se aggancia
  compare un avviso con l'errore stimato, da correggere con il PPM. Da un salto non si impara l'errore
  della chiavetta, che resta compito dell'AFC su un segnale già centrato: così un eventuale scambio con un
  canale vicino non si estende alle altre frequenze. Dopo ogni aggancio (salto o forte correzione dell'AFC)
  Spectra ripassa al decoder l'inizio della trasmissione, fino a 0,64 s, rifatto alla frequenza giusta: lì
  c'è l'intestazione con ID e talkgroup, che altrimenti andrebbe persa.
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

- **Saturazione.** Con un trasmettitore forte vicino (per esempio un ripetitore a pochi metri) la chiavetta
  satura: il suo convertitore è a 8 bit e, oltre il fondo scala, crea copie false della trasmissione su altre
  frequenze (intermodulazione) e i segnali digitali non si decodificano più. Con il guadagno su «auto» Spectra
  abbassa il guadagno solo nelle sintonie dove arriva il segnale forte e scarta le letture saturate; con un
  guadagno fisso segnala sotto la frequenza «⚠ Chiavetta saturata» con la percentuale di campioni a fondo scala e
  il pulsante per la ricerca del guadagno giusto. Se la chiavetta satura anche al guadagno più basso serve un
  attenuatore da 10-20 dB sull'antenna. Per capire se una copia è falsa c'è la Verifica
  segnale doppio (capitolo 5).
- **Guadagno.** Lascia «auto»: ogni finestra della scansione e ogni frequenza d'ascolto ha il suo guadagno, che
  scende subito alla prima saturazione e risale piano quando il segnale lascia margine. In testata, accanto allo
  stato, si vede quello in uso. Se ricevi disturbi da stazioni forti fuori dalla banda che ascolti (radio FM, TV),
  che la chiavetta non vede come saturazione, abbassa il **Guadagno automatico massimo** (per esempio a 30 dB).
- **Correzione PPM.** Con le RTL-SDR Blog V3/V4 lascia 0. Con una chiavetta senza TCXO, se le stazioni
  compaiono spostate di qualche kHz, prova valori tra -60 e +60 finché il segnale non cade al centro del
  canale. Nei modi digitali l'AFC corregge da solo i piccoli scostamenti e la ricerca larga anche quelli grandi
  (capitolo 17), ma un PPM giusto resta la soluzione migliore.
- **Soglia dello scanner.** 10-12 dB. Se registra troppi disturbi alzala; se perde segnali deboli abbassala di
  poco.
- **Birdie.** Le portanti spurie fisse della chiavetta vanno escluse con ⛔.
- **NXDN48 e dPMR** usano canali da 6,25 kHz: crea il banco con passo e banda 6,25.
- **DMR**: se dsd-fme fatica, prova digiham (Impostazioni → Avanzate → Decoder DMR) e confronta.
- **Prove di sensibilità.** Chi modifica il codice di Spectra trova in `tests/sens/` una batteria che misura la
  ricezione di DMR, FM e CW in condizioni difficili (rumore, scostamento di frequenza, evanescenza, canale accanto,
  segnale forte vicino) per le RTL-SDR e per l'Airspy Mini, senza chiavetta, e segnala se qualcosa è peggiorato
  rispetto ai valori di riferimento. Istruzioni nel README della cartella.

## 22. Problemi frequenti

| Problema | Cosa fare |
|---|---|
| «usb_claim_interface error -6» o chiavetta occupata | È attivo il driver della TV digitale o un altro programma usa la chiavetta (rtl_tcp, OpenWebRX). Scollega e ricollega la chiavetta, o riavvia. |
| La stessa trasmissione si sente su più frequenze | Quasi sempre è intermodulazione o saturazione da un trasmettitore vicino: metti il guadagno su «auto» con «Evita l'intermodulazione» attivo (o usa Trova il guadagno giusto) e controlla con la Verifica segnale doppio. |
| La chiavetta si stacca da sola | Quasi sempre è l'alimentatore: guarda Impostazioni → Raspberry → Alimentazione e temperatura e usa quello ufficiale da 3 A. |
| Audio a scatti | Wi-Fi debole tra telefono e Raspberry: avvicinati o usa il cavo di rete. |
| Nessun audio | Premi 🔇 Audio spento in alto; controlla lo squelch. Su iPhone l'audio di Spectra si sente anche con il silenzioso attivo (da iOS 16.4); su sistemi più vecchi, se resta muto, togli il silenzioso. |
| Il digitale non decodifica | Controlla che non ci sia l'avviso di saturazione o di campioni persi, il PPM, scegli il modo esatto invece di AUTO, guarda la scheda Decoder. Per il DMR prova anche digiham. |
| Lo scanner si ferma su canali vuoti | Metti il guadagno su «auto», alza la soglia, escludi i birdie; nei banchi AUTO attiva «Solo digitali confermati». |
| «Non sicura» nel browser | Installa il certificato (Impostazioni → Connessione sicura). |
| Password dimenticata | Da SSH: `sudo rm ~/spectra/data/accesso.json && sudo systemctl restart spectra` |
| Airspy: «libreria dell'Airspy non installata» o «Airspy non trovato» | Se hai aggiornato con il pulsante, da SSH: `sudo apt install libairspy0 airspy`, poi `sudo systemctl restart spectra`. Con `airspy_info` controlli che il Raspberry lo veda; se lo vede solo da root, rifai l'installazione (aggiunge i permessi USB). |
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
