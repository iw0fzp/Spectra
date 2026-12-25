# Novità delle versioni

Dalla più recente; le versioni precedenti alla 5.8 non sono elencate.

Cursore di sintonia (v7.37). Portando il cursore su un segnale vicino al centro della banda mostrata, Spectra
doveva risintonizzare la chiavetta per evitare il picco della componente continua delle RTL-SDR e la spostava
di 60 kHz: lo spettro scorreva sotto il dito e, dopo un secondo e mezzo, il cursore saltava lontano da dove
lo si era lasciato, come se tornasse indietro. Ora la chiavetta si sposta solo del minimo indispensabile
(metà canale più 7,5 kHz, dalla parte dov'era) e il cursore segue lo spettro appena il ricevitore è arrivato
sulla frequenza, senza salti. Inoltre il campo Frequenza segue il cursore: prima restava sulla frequenza
iniziale, e i tasti ±12,5k, Ascolta e Memorizza ripartivano da quella (Memorizza salvava la frequenza
sbagliata). Verificato nel browser, con mouse e con tocco su schermo da telefono, con trascinamenti ripetuti
in tutta la banda: frequenza del ricevitore, posizione del cursore e campo sempre allineati.

DMR e altri modi digitali con la chiavetta fuori frequenza (v7.36). Ricerca larga della portante: l'AFC
correggeva al massimo un terzo del canale (4,4 kHz), quindi con una chiavetta senza TCXO e il PPM non regolato
(20 ppm sono 8,7 kHz a 433 MHz) il segnale restava fuori e non si decodificava niente. Ora, finché l'errore della
chiavetta non è noto, se il canale è vuoto ma entro l'errore credibile di una chiavetta (30 ppm, al massimo
18 kHz) c'è un segnale visto in due blocchi di fila, Spectra ne misura il centro sullo spettro e si sposta lì,
con l'AFC che poi lavora attorno al nuovo centro. Salvaguardie: mai dove starebbe il canale accanto (12,5 kHz
± 2,5), ritorno indietro se il decoder non aggancia entro due secondi (quella posizione non si riprova), e da
un salto non si impara l'errore della chiavetta per le altre frequenze. Lo stesso vale quando l'AFC normale è
fermo al suo limite e la portante sta oltre. Ripasso dell'inizio: i modi digitali tengono da parte gli ultimi
0,64 s di segnale; dopo un salto o una forte correzione dell'AFC il decoder riceve di nuovo l'inizio della
trasmissione rifatto alla frequenza giusta, dove ci sono l'intestazione con ID e talkgroup e le prime trame
voce. Misure con la batteria di sensibilità: con 20 ppm di scostamento le trame DMR giuste passano da 0 al 93%
(come con il segnale centrato), con 5 kHz dal 90 al 94%, con 2 ppm dal 92 al 93%; un DMR sul canale accanto con
il canale ascoltato vuoto non viene preso (prova nuova, deve restare a zero). Nel simulatore, con il
programma completo e dsd-fme: segnale 8 kHz fuori, salto dopo mezzo secondo e prima trama voce a 0,5 s
(senza ricerca larga, nessuna trama); un segnale analogico non decodificabile fuori centro provoca un solo
salto, annullato dopo due secondi. Si spegne in Impostazioni → Avanzate → Ascolto. Idee riprese da OnAir SDR.

Toni e selettive delle chiamate FM nel registro (v7.35): per ogni chiamata FM, in ascolto e nelle soste dello
scanner, Spectra riconosce il subtono CTCSS (50 toni standard) o il codice DCS (104 codici, polarità N/I, parola
Golay a 134,4 bit/s), le cifre DTMF e le chiamate selettive a cinque toni CCIR-1, CCIR-2, ZVEI1, ZVEI2, ZVEI3 ed
EEA, con il tono di ripetizione sciolto. Si vedono in diretta accanto alla chiamata e restano nel registro
(nuova colonna, ricercabile, esportata nel CSV; i registri esistenti si aggiornano da soli). Si lavora
sull'uscita del discriminatore, prima del filtro che toglie i subtoni dall'audio. Contro i falsi: il subtono
deve essere una riga sola che porta gran parte dell'energia sotto i 260 Hz e restare per metà della chiamata;
il DCS vale solo se la stessa parola si ripete tre volte esatta a 23 bit di distanza, e quando c'è un DCS il
CTCSS non si cerca (le sue righe spettrali lo ingannerebbero); una cifra DTMF deve avere le due frequenze entro
il 2% (misurate dallo sfasamento, non solo dal filtro) ed essere isolata da silenzio o da altre cifre; una
selettiva deve avere almeno cinque toni di durata coerente. Verificato con circa tre minuti di parlato
sintetico (voci maschili e femminili, velocità diverse) e con suoni musicali: nessun tono falso. Riconoscimento completo fino a circa 7 dB di
rapporto portante/rumore; con evanescenza da mezzo mobile si perde qualche cifra ma non compaiono cifre o
numeri sbagliati. Le prove dei toni sono entrate nella batteria di sensibilità. Si spegne in Impostazioni →
Avanzate → Ascolto. Idea ripresa da OnAir SDR (scritto da zero per Spectra).

Prove di sensibilità con valori di riferimento (v7.34): nuova cartella tests/sens con una batteria che genera
segnali difficili e li passa nella stessa catena d'ascolto di Spectra (riduzione del campionamento, mixer, filtri
di canale, discriminatore, AFC, squelch del CW), sia per le RTL-SDR (960 kS/s, 8 bit) sia per l'Airspy Mini
(3 MS/s, 12 bit). Misura le trame voce DMR decodificate da dsd-fme con il codice colore giusto e da digiham, il
SINAD dell'audio FM e i caratteri CW giusti, con rumore crescente, scostamento di frequenza, orologio del
trasmettitore sbagliato, evanescenza da mezzo mobile, rumore di fase, canale accanto più forte e segnale forte a
300 kHz. I risultati si confrontano con i valori salvati in baseline.json: oltre la tolleranza (5 punti per il
DMR, 1,5 dB per l'FM, 10 punti per il CW) la prova fallisce e dice quale misura è peggiorata. Due livelli,
rapido (circa 3 minuti) e completo; a codice invariato i numeri escono identici. Verificato allargando e
stringendo apposta il filtro di canale: la batteria se ne accorge in entrambi i casi, proprio nei punti vicini
alla soglia. Le prove DMR richiedono una registrazione del discriminatore indicata dall'utente. Idea ripresa da
OnAir SDR.

Scanner che impara: soglia per canale e spurie escluse da sole (v7.33). Soglia per canale: ogni canale impara
il proprio fondo (la mediana del suo SNR quando non c'è un segnale) e quanto oscilla, solo dalle misure sotto la
soglia, così una portante sempre presente sopra soglia non diventa mai «fondo» e continua a essere rilevata; un
canale con un disturbo locale richiede un segnale più alto, uno più quieto della media della finestra diventa più
sensibile fino a 3 dB. Spurie: una portante stretta, di livello costante e sempre presente (armoniche del quarzo,
alimentatori, computer) viene esclusa da sola, riconosciuta durante una sosta arrivata al tempo massimo (misura
continua: al più 2 kHz di estensione e 3 dB di oscillazione per tutto il tempo) oppure con 30 passate e 2 minuti
consecutivi di scansione; resta misurata e torna normale se si modula o sparisce. Nuovo elenco «Spurie escluse da
Spectra» nella scheda Scanner, con Ripristina ed Escludi per sempre; il fondo imparato e le spurie si conservano
tra un avvio e l'altro. Verificato nel simulatore: un canale con il fondo rialzato che superava la soglia quasi
metà delle volte dava 14 falsi segnali in 4 minuti, ora nessuno, mentre un segnale debole (circa 13 dB) resta
rilevato per tutto il tempo; una spuria in un banco con l'ascolto attivo, che teneva occupate le soste e impediva
di vedere gli altri segnali, viene esclusa alla prima sosta e torna normale appena si modula; un segnale FM
modulato sempre acceso non viene mai scambiato per spuria. Idee riprese da OnAir SDR (scritte da zero per
Spectra).

Intermodulazione evitata da sola (v7.32): un trasmettitore forte può far nascere nello stadio d'ingresso copie
false su altre frequenze anche senza portare il convertitore a fondo scala, e il guadagno automatico, che guardava
solo saturazione e picchi, non le vedeva. Ora, con il guadagno «auto», Spectra fa la prova del gradino: confronta
lo spettro al guadagno attuale con uno preso subito dopo a un guadagno 6 dB più basso. Un segnale vero scende
quanto il gradino (e il rumore che gli si somma lo fa semmai sembrare più alto), un prodotto d'intermodulazione
del terz'ordine scende il triplo: le righe che scendono più del gradino, o che spariscono nel fondo quando
dovrebbero restare visibili, sono copie false. Si guarda a due scale, righe strette e larghezza di canale, perché
i prodotti di segnali FM modulati si allargano. Una riga che cambia più di quanto un ricevitore possa fare indica
che è cambiata la scena (un trasmettitore che si accende o si spegne) e non dà verdetto; ogni verdetto viene
confermato con una terza lettura. In scansione la prova si fa nelle sole finestre con segnali forti, alla prima
visita (prima di cercare segnali), poi ogni due minuti circa e quando il guadagno vorrebbe salire; se le copie
sono confermate il guadagno di quella finestra scende, resta limitato per 15 minuti e la finestra viene riprovata
alla visita successiva finché il confronto non è pulito, così lo scanner non cerca mai segnali in una lettura con
copie. All'avvio dell'ascolto la stessa prova si fa sui campioni grezzi, circa 1 MHz di banda intorno alla
frequenza, e il guadagno verificato diventa il tetto dell'ascolto. Un avviso sotto la frequenza indica le copie
trovate e il guadagno scelto. Si disattiva dalle impostazioni. Verificato con un modello realistico dello stadio
d'ingresso nel simulatore (rumore, guadagno, non linearità del terz'ordine, convertitore a 8 bit): con due
ripetitori forti le copie, che il guadagno automatico precedente lasciava registrare come segnali, non vengono
più registrate, i segnali veri (anche uno debole) sono tutti trovati e la scansione non rallenta; con segnali
forti di ogni tipo ma senza intermodulazione (portante fortissima, trasmettitore intermittente, DMR) nessun falso
verdetto e nessun calo di guadagno. Il simulatore ha ora i 29 passi di guadagno veri del sintonizzatore R820T e,
per le prove, un modello facoltativo dello stadio d'ingresso. Idea della prova del gradino ripresa da OnAir SDR
(scritta da zero per Spectra).

Aggancio del cursore corretto (v7.31): al rilascio l'aggancio cercava il segnale più forte in una finestra larga
due canali, quindi lasciando il cursore su un segnale debole con un vicino più forte a un canale di distanza il
cursore saltava sul vicino. Ora cerca solo dentro il canale dove lo si lascia, sceglie il segnale più vicino e non
il più forte, ed esclude dal calcolo del centro le fasce di un vicino più forte. Senza un segnale chiaro il
cursore resta dove lo si è lasciato.

Cursore di sintonia rifatto (v7.30): il cursore del browser era più corto del grafico (accanto c'era la casella della
frequenza), quindi le sue posizioni non corrispondevano a quelle dello spettro; sul telefono si spostava solo
trascinando il pallino e gli aggiornamenti dello spettro lo riportavano indietro. Ora è un binario disegnato da
Spectra, con la stessa posizione e la stessa larghezza dell'area del grafico: si tocca o si trascina in qualunque
punto, anche col dito, e nessun aggiornamento lo sposta mentre lo si usa. Mentre si trascina una linea sullo
spettro mostra la destinazione; al rilascio si centra sul segnale vicino (baricentro della potenza nel canale,
sul canale da 6,25 kHz esatto se ci cade vicino), e lo stesso vale per il clic sullo spettro. Le richieste di
sintonia partono una alla volta, così l'ultima scelta è sempre quella che resta. Le zone fuori dal filtro
d'ingresso sono tratteggiate. Corretta anche la posizione dei punti dello spettro, che erano spostati fino a mezzo
kHz verso i bordi.

Scelta del ricevitore e profili, cursore di sintonia (v7.29): in cima alle Impostazioni si sceglie il
ricevitore: RTL-SDR generica (V2), RTL-SDR Blog V3 o Airspy Mini. Ogni modello ha il suo profilo (guadagno,
guadagno automatico massimo, correzione PPM, bias-tee, campionamento, offset, taratura dell'S-meter): cambiando
ricevitore il profilo di quello in uso viene salvato e quello del nuovo caricato, con valori iniziali adatti al
modello. V3 e Airspy: comando del bias-tee. Airspy Mini: driver diretto sulla libreria ufficiale libairspy (nessun
modulo da compilare), campionamento a 3 o 6 MS/s, campioni a 12 bit, guadagno sul profilo di linearità del
costruttore gestito dal guadagno automatico di Spectra; dopo ogni cambio di frequenza vengono scartati i campioni
ancora in viaggio sull'USB, così nessun segnale della frequenza precedente viene attribuito a quella nuova. La
scansione e l'ascolto ricavano campionamenti e blocchi dal ricevitore scelto (con le RTL-SDR restano quelli di
prima); in ascolto con l'Airspy un ricampionatore polifase porta i 3 MS/s a 240 kS/s con i ripiegamenti attenuati
di 65 dB. Con l'Airspy la decodifica DMR risulta uguale a quella delle RTL-SDR e a 6 MS/s una passata dello
scanner dura circa la metà. ACARS, DAB, ADS-B, radiosonde e registrazione IQ restano per ora solo con le RTL-SDR.
L'installazione aggiunge libairspy e i permessi USB dell'Airspy. Nuovo cursore di sintonia sotto lo spettro: in
ascolto sposta la frequenza dentro la banda già ricevuta cambiando solo la sintonia digitale, senza risintonizzare
il ricevitore e senza buchi nell'audio; lo stesso vale per il clic sullo spettro. Corretto un blocco dello scanner:
con un segnale tanto forte da saturare la chiavetta anche al guadagno minimo, la stessa finestra veniva rimisurata
all'infinito; ora la scansione prosegue e resta l'avviso di saturazione. Il simulatore riproduce ogni modello di
ricevitore e le letture della RTL-SDR come la chiavetta vera (8 bit, fondo scala).

Tolta l'impronta dei trasmettitori (v7.28): la funzione introdotta nella 7.27 è stata eliminata e il programma
torna come nella 7.26. All'avvio viene cancellato l'archivio dei trasmettitori che la 7.27 aveva creato; il
registro resta intatto.

Guadagno automatico di Spectra (v7.26): «auto» non usa più l'AGC del sintonizzatore, che alzava il guadagno fino a
saturare la chiavetta con i segnali forti. Ora il guadagno lo regola Spectra, sintonia per sintonia: ogni finestra
della scansione, ogni frequenza d'ascolto e ogni memoria prioritaria ha il suo, il più alto che non porta la
chiavetta a fondo scala. Scende subito alla prima saturazione (di più se la saturazione è forte) e risale di un
passo solo dopo un periodo tranquillo con il segnale ad almeno 10 dB dal fondo scala; un segnale forte abbassa il
guadagno solo dove arriva, il resto della banda resta alla massima sensibilità. Le letture saturate della scansione
vengono scartate e ripetute col guadagno più basso, così la saturazione non crea più segnali fantasma. Nuova
impostazione «Guadagno automatico massimo» (40,2 dB di base). In testata si vede il guadagno in uso; l'S-meter e la
sua taratura funzionano anche col guadagno automatico; la Verifica segnale doppio fa la prova dei due guadagni
anche in automatico. Nuovo avviso quando il Raspberry non tiene il passo e perde blocchi di campioni (nei modi
digitali spezza le trame). Analisi della catena DMR su un banco di prova con un segnale DMR reale (rumore,
scostamento di frequenza fino a 2,5 kHz, canali vicini fino a 20 dB più forti): con la chiavetta non saturata dsd-fme
decodifica il 97-99% delle trame voce fino a 12 dB di rapporto segnale/rumore e digiham il 100%; con la chiavetta
saturata nessuno dei due decodifica più niente.

Niente proposta di salvare la password (v7.25): la pagina di accesso e i campi password delle Impostazioni (accesso
e hotspot) non usano più un modulo con campo «password», quindi Safari, Chrome e i gestori di password non
propongono di salvarla nel portachiavi. I caratteri restano nascosti; nei browser che non sanno nasconderli in
questo modo si torna al campo password classico.

Audio su iPhone con il silenzioso (v7.24): Safari trattava l'audio di Spectra come suoni di sottofondo e lo
zittiva con l'interruttore del silenzioso. Ora la pagina si dichiara riproduzione audio, come un'app musicale
(Audio Session API, da iOS 16.4); sui sistemi più vecchi si avvia insieme un audio muto in loop che ottiene lo
stesso effetto. Su computer e Android non cambia niente.

Saturazione della chiavetta (v7.22): un trasmettitore forte e vicino satura la chiavetta, che ha un convertitore a
8 bit, e le fa creare copie false della trasmissione su altre frequenze (intermodulazione). Ora Spectra misura sempre la saturazione (in ascolto e per ogni finestra della scansione)
e, sopra lo 0,1% di campioni a fondo scala, mostra sotto la frequenza l'avviso «⚠ Chiavetta saturata» con il
pulsante per rimediare. Nuova funzione Impostazioni → Trova il guadagno giusto: prova i guadagni dal più alto in giù
sulla frequenza d'ascolto e sulle finestre della scansione con i segnali più forti e propone il più alto senza
saturazione e con margine (picco sotto l'80% della scala); Applica lo imposta. Se nemmeno il più basso basta,
consiglia un attenuatore.

Verifica segnale doppio (v7.21): nuova prova in Ascolto per capire perché una trasmissione si sente su più
frequenze. Misura il segnale grezzo della chiavetta a tre sintonie, nella configurazione dell'ascolto e, con il
guadagno fisso, a due guadagni, e distingue: difetto della chiavetta legato alla sintonia, difetto della
configurazione d'ascolto, intermodulazione per sovraccarico, segnale vero in aria (es. un altro ripetitore con lo
stesso traffico). Indica anche la percentuale di campioni a fondo scala (saturazione). Provata nel simulatore sui
cinque casi: ogni volta il verdetto giusto.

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
