# Prove di sensibilità

`sens.py` misura quanto bene la catena d'ascolto di Spectra riceve segnali difficili e confronta i numeri con i valori di riferimento in `baseline.json`. Serve a chi modifica il codice: dopo un cambiamento nei filtri, nel guadagno, nell'AFC o nei decodificatori si lancia la batteria, e se una misura peggiora oltre la tolleranza la prova fallisce (codice d'uscita 1) e dice quale.

Non serve la chiavetta: i segnali sono generati al computer e passano nella stessa catena che Spectra usa in ascolto, cioè la riduzione da 960 kS/s (RTL-SDR) o 3 MS/s (Airspy Mini) a 240 kS/s, il mixer, i filtri di canale, il discriminatore, l'AFC dei modi digitali e lo squelch del CW. La quantizzazione è quella del convertitore: 8 bit per le RTL-SDR, 12 per l'Airspy.

## Cosa misura

| Modo | Segnale | Misura |
|---|---|---|
| DMR | registrazione vera del discriminatore (vedi sotto) | trame voce decodificate da dsd-fme con il codice colore giusto, e trame consegnate da digiham, rispetto al campione pulito (media di tre realizzazioni del rumore) |
| FM | tono di 1 kHz con 1,5 kHz di deviazione | SINAD dell'audio in dB |
| CW | «VVV DE IW0XXX TEST» a 18 parole al minuto | caratteri giusti, esclusa la prima ripetizione |
| Toni | CTCSS 123,0 Hz, DCS 244, dodici cifre DTMF da 60 ms, selettive CCIR-1, ZVEI1 ed EEA | frazione riconosciuta esattamente (per il DTMF, cifre giuste al loro posto) |

Condizioni: rumore (CNR, potenza della portante sul rumore misurato in 12,5 kHz), scostamento di frequenza (2 e 20 ppm a 433 MHz, 5 kHz), orologio di campionamento del trasmettitore sbagliato di 50 ppm, evanescenza da mezzo mobile (Rayleigh, 40 e 100 Hz di Doppler) e QSB lento per il CW, rumore di fase, canale accanto 10 e 20 dB più forte, segnale forte a 300 kHz (40 e 50 dB sopra).

Tolleranze: 5 punti percentuali per il DMR, 1,5 dB di SINAD per l'FM, 10 punti per il CW e per i toni. Le prove sono deterministiche: a codice invariato i numeri escono identici.

## Uso

```
cd ~/spectra
venv/bin/python tests/sens/sens.py                  # livello rapido, circa 3 minuti
venv/bin/python tests/sens/sens.py --tier full      # tutte le prove, circa 15 minuti
venv/bin/python tests/sens/sens.py --only fm        # solo un modo: dmr, fm, cw, toni
venv/bin/python tests/sens/sens.py --chain airspy   # solo una catena: rtl, airspy
venv/bin/python tests/sens/sens.py --update         # riscrive i valori di riferimento
```

`--update` va usato solo dopo un miglioramento voluto e verificato: i nuovi numeri diventano il riferimento per le prove successive. Conviene fermare Spectra prima di lanciare la batteria sul Raspberry, perché le prove sull'Airspy usano qualche centinaio di MB di memoria.

## Il campione DMR

Le prove DMR hanno bisogno di una registrazione dell'uscita del discriminatore di un segnale DMR vero (interi a 16 bit, 48 kHz, mono, senza intestazione), lunga almeno 8 secondi e con traffico voce. Non è nel repository: si indica con `--dmr percorso` o con la variabile `SPECTRA_DMR_SAMPLE`. Servono anche dsd-fme e, per la seconda misura, digiham. Senza campione le prove DMR si saltano e le altre vanno avanti.

I valori di riferimento DMR in `baseline.json` valgono per il campione con cui sono stati creati: con un campione diverso si rifanno con `--update --only dmr`.

## Cosa dicono i numeri attuali

- Le scale di CNR mostrano dove cede ciascun modo: il DMR scende sotto l'80% di trame giuste tra 10 e 8 dB e alla metà intorno a 6 dB, l'FM ha circa 10 dB di SINAD a 5 dB di CNR, il CW regge fino a circa -10 dB (il filtro stretto guadagna quasi 20 dB rispetto ai 12,5 kHz).
- Con 20 ppm di scostamento (8,7 kHz a 433 MHz) il DMR riceve come con il segnale centrato (93% di trame giuste) grazie alla ricerca larga della portante; prima della 7.36 non riceveva niente. L'FM e il CW non hanno AFC: per loro lo scostamento si toglie con la correzione PPM della chiavetta.
- «idle_adj12k5» deve restare a zero: con il canale ascoltato vuoto, un DMR sul canale accanto non viene preso.
- Toni: riconoscimento completo fino a circa 7 dB di CNR; con evanescenza da mezzo mobile si perde qualche cifra ma non compaiono valori sbagliati.
- Il segnale forte a 300 kHz toglie circa 3 dB di SINAD in FM con gli 8 bit delle RTL-SDR e quasi niente con i 12 bit dell'Airspy.
