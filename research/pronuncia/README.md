# Motore di pronuncia: ricerca

Obiettivo: capire dove un italiano sbaglia la pronuncia inglese mentre canta. Questa cartella contiene gli esperimenti; l'app usa ancora il motore della v0.4 (motore A qui sotto).

## Cosa abbiamo imparato (16 novembre 2026)

1. **Il microfono non sente la musica.** In VoxForge si canta in cuffia, quindi la registrazione contiene solo la voce. La condizione "con musica sotto" è il caso peggiore, non quello normale.
2. **Un riconoscitore corregge gli errori da solo.** Sente "I sink of you" e scrive "I think of you", perché è la frase più probabile. Tutti gli approcci che passano dalla trascrizione si fermano intorno al 45% di errori trovati, anche nel parlato pulito.
3. **Funziona chiedere, non trascrivere.** Per ogni parola delicata si generano le varianti "all'italiana" (think → sink, heart → art, ship → sheep) e si chiede al modello quale frase è più probabile dato l'audio. Dal punteggio si sottrae la preferenza linguistica del modello, misurata senza audio. Così resta il giudizio sul suono.

## Risultati sul corpus sintetico

Corpus: 16 frasi, ciascuna letta giusta e con un errore tipico, da 2 voci di sistema (Samantha, Daniel), in 3 condizioni. In tutto 192 file con risposta nota. Dettaglio in `risultati-2026-11-16.txt`.

| Motore | Errori trovati | Tipo giusto | Falsi allarmi sulla parola | Falsi allarmi sulle altre |
|---|---|---|---|---|
| A. Riconoscitore del Mac, trascrizione (v0.4) | 43% | 44% | 2% | 6% |
| B. Whisper base, trascrizione | 47% | 67% | 6% | 1% |
| C. Whisper base giudice, senza correzione | 35–49% | 100% | 3–4% | 0% |
| **D. Whisper base giudice, con correzione (λ=0,5, soglia 1)** | **73%** | **100%** | **2%** | **1%** |

Motore D per voce: Samantha 88% trovati e 0% falsi; Daniel 58% trovati e 4% falsi.
Motore D per tipo di errore: vocali brevi/lunghe 24/24, H 15/18, /æ/ 10/12, TH 15/30, consonante finale 6/12.

Il "cantato" simulato (rallentato a 0,55×) peggiora poco il motore D: 84% contro 84% del parlato a soglia 0.

## Limiti di questi numeri

- Voci sintetiche, non una persona. Il "cantato" è un parlato rallentato: niente note tenute, vibrato o vocali modificate.
- Gli errori sono parole inglesi vere sostituite, non un accento italiano continuo.
- Corpus piccolo: λ e soglia scelti su una voce e provati sull'altra perdono 20–30 punti. Vanno tarati sulla voce vera.
- Il TH, che è l'errore più importante per un italiano, è il punto debole: Whisper base distingue male /θ/ da /s/ e /t/.

## Progetto del motore

Tre livelli, dal più sicuro al più fine:

1. **Analisi del testo** (fatta, v0.4): punti delicati dal dizionario, senza audio.
2. **Giudice per ipotesi** (motore D): per ogni parola delicata, confronto tra la frase attesa e le varianti con l'errore. Decide "ha detto think o sink?". Il modello è già sul Mac; per portarlo nell'app serve whisper.cpp come libreria.
3. **Giudizio a livello di fonema** (da provare): un modello acustico che riconosce fonemi, senza modello linguistico, con allineamento forzato. Serve per TH, consonanti finali, vocale aggiunta in fondo (durata della voce dopo l'ultima consonante) e per gli errori che non producono una parola vera. Richiede di scaricare un modello.

Più avanti (v0.5, con la separazione delle tracce): confronto con la voce originale del brano, vocale per vocale.

## Come rifare l'esperimento

```bash
PY=~/Documents/ComfyUI/.venv/bin/python
$PY make_corpus.py /tmp/corpus
$PY whisper_eval.py /tmp/corpus ../../Support/cmudict.dict
open -W --env VOXFORGE_PRONBENCH=/tmp/corpus ../../build/VoxForge.app
open -W --env VOXFORGE_PRONBENCH=/tmp/corpus --env VOXFORGE_PRONBENCH_MANIFEST=manifest_whisper.json ../../build/VoxForge.app
python3 report.py /tmp/corpus
```

Le prove fatte nell'app vengono salvate in `~/Library/Application Support/VoxForge/Pronuncia/registrazioni` (audio più testo atteso): sono il corpus vero su cui tarare.
