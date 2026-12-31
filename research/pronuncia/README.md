# Motore di pronuncia: ricerca

Obiettivo: capire dove un italiano sbaglia la pronuncia inglese mentre canta. Questa cartella contiene gli esperimenti; l'app usa ancora il motore della v0.4 (motore A qui sotto).

## Cosa abbiamo imparato (16 novembre 2026)

1. **Il microfono non sente la musica.** In ForgeVox si canta in cuffia, quindi la registrazione contiene solo la voce. La condizione "con musica sotto" è il caso peggiore, non quello normale.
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

## Secondo giro: giudice a fonemi (16 novembre 2026)

Modello `facebook/wav2vec2-lv-60-espeak-cv-ft` (1,2 GB, riconosce fonemi IPA, nessun modello linguistico). Per ogni parola si confronta la verosimiglianza CTC della sequenza di fonemi attesa con quella delle varianti: un fonema cambiato, tolto o aggiunto. Le varianti non devono essere parole vere, quindi copre anche "tink", la R vibrata, la G dopo /ŋ/ e la vocale aggiunta. Script: `gop_eval.py`.

| Motore | Errori trovati | Tipo giusto | Falsi sulla parola | Falsi sulle altre |
|---|---|---|---|---|
| D. Whisper giudice corretto (λ=0,5, soglia 1) | 73% | 100% | 2% | 1% |
| E. Fonemi, solo TH/H/vocali brevi-lunghe (soglia 2) | 50% | 96% | 2% | 0% |
| **F. Combinato: fonemi > 2 oppure Whisper > 1** | **84%** | **100%** | **4%** | **1%** |

Motore F per condizione: parlato 94%, cantato simulato 81%, con musica 78%.
Motore F per voce: Samantha 92% trovati e 0% falsi; Daniel 77% e 8%.
Motore F per tipo: vocali brevi/lunghe 24/24, TH 25/30, H 16/18, /æ/ 10/12, consonante finale 6/12.

I due giudici sono complementari:
- **Fonemi**: forte su TH (25/30 contro 15/30 di Whisper) e H (17/18), uguale sulle due voci. Non distingue /æ/ da /ɛ/ (0/12). L'ipotesi "consonante finale caduta" gli va tolta: da sola produce 61 falsi allarmi su 71.
- **Whisper**: forte sulle vocali (24/24, 10/12), debole sul TH.

Prova con accento vero (voce italiana Alice contro Samantha, 8 frasi, soglia 2): Samantha 1 parola segnalata su 45; Alice 27 su 45, cioè 13 TH (θ→t, ð→d), 10 R vibrate, 2 H mute, 2 /ŋ/→/ŋɡ/. Sono gli errori che un italiano fa davvero.

Nota pratica: il modello è in formato pickle e si carica solo con PyTorch 2.6 o successivo. Entrambi i giudici girano nell'ambiente di ForgeVox (`scripts/crea-ambiente-python.sh`); `whisper_eval.py` richiede in più `soundfile`. La cache di Hugging Face sta sul disco esterno Lexar.

## Nell'app (0.4.1)

L'aiutante `Support/pronuncia/pron_judge.py` contiene i due giudici con le soglie qui sopra. L'app lo avvia aprendo la sezione Pronuncia (`PronunciationJudge.swift`), gli passa l'audio e le parole attese e fonde i risultati con quelli del riconoscitore (`PronunciationScorer.merge`). Configurazione in `~/Library/Application Support/ForgeVox/Pronuncia/motore.json` (percorso di Python e cartelle dei modelli).

Misura del percorso completo attraverso l'app (`FORGEVOX_PRONBENCH_JUDGE=1`):

| | Errori trovati | Tipo giusto | Falsi sulla parola | Falsi sulle altre |
|---|---|---|---|---|
| Motore base (A) | 43% | 44% | 2% | 6% |
| **Motore nuovo (G)** | **88%** | **96%** | **5%** | **7%** |

Motore nuovo per condizione: parlato 97%, cantato simulato 81%, con musica 84%.
Per tipo: vocali brevi/lunghe 24/24, TH 25/30, H 17/18, /æ/ 10/12, consonante finale 8/12.
I falsi allarmi sulle altre parole vengono quasi tutti dal riconoscitore di base nella condizione con musica, che nell'uso reale non c'è.

## Prima prova sulla voce vera (0.4.2)

30 registrazioni dell'utente (2 righe, parlate e cantate) hanno mostrato quello che il corpus sintetico non prevedeva: sulla voce cantata vera il riconoscitore di base sbaglia spesso parola ("we meet" → "with me", "where should" → "we're sure") e ogni volta in modo diverso. Le diagnosi costruite su quelle parole erano inventate.

Correzioni:
- **Verifica delle sostituzioni.** Ogni parola che il riconoscitore ha capito diversa o saltato viene sottoposta a Whisper: "l'audio sostiene la sua versione o quella attesa?". Sotto 1,0 è un abbaglio e la parola torna buona; tra 1,0 e 3,0 gialla; sopra resta rossa. Cadono anche i "capita con poca sicurezza".
- **Via la H fantasma.** Il dizionario dà anche la pronuncia antica "hwere": ora le varianti partono solo dalla pronuncia principale e non possono essere omofone della parola.
- **Via "vocale lunga uscita corta".** Non è un errore tipico italiano e dava falsi allarmi sulle parole deboli (we, me).

| | Parole segnalate (su 206) | Punteggio medio |
|---|---|---|
| 0.4.1 | 106 | 57% |
| 0.4.2 | 36 | 87% |

Non c'è una risposta nota per queste registrazioni, quindi non si può dire quante delle 36 siano errori veri. Però le segnalazioni rimaste sono coerenti da una prova all'altra: "should" con la U lunga (10 volte), "where" senza R finale nel parlato (3 su 3), "hello" senza H (2 volte).

Sul corpus sintetico la stessa versione: errori trovati 84% (era 88%), falsi allarmi sulle altre parole 1% (era 7%).

Script: `real_eval.py` rigiudica le prove salvate.

## Limiti di questi numeri

- Voci sintetiche, non una persona. Il "cantato" è un parlato rallentato: niente note tenute, vibrato o vocali modificate.
- Gli errori sono parole inglesi vere sostituite, non un accento italiano continuo.
- Corpus piccolo: λ e soglia scelti su una voce e provati sull'altra perdono 20–30 punti. Vanno tarati sulla voce vera.
- Il TH, che è l'errore più importante per un italiano, è il punto debole: Whisper base distingue male /θ/ da /s/ e /t/.

## Progetto del motore

Tre livelli, dal più sicuro al più fine:

1. **Analisi del testo** (fatta, v0.4): punti delicati dal dizionario, senza audio.
2. **Giudice per ipotesi** (motore D): per ogni parola delicata, confronto tra la frase attesa e le varianti con l'errore. Decide "ha detto think o sink?". Il modello è già sul Mac; per portarlo nell'app serve whisper.cpp come libreria.
3. **Giudice a fonemi** (provato, motore E): modello acustico che riconosce fonemi, senza modello linguistico. Decide TH, H, R vibrata, /ŋɡ/, vocale aggiunta e gli errori che non producono una parola vera. Le consonanti finali restano il punto aperto: serve l'allineamento nel tempo (durata del silenzio o della voce a fine parola).

Regola di combinazione: una parola è segnalata se il giudice a fonemi supera la sua soglia su un tipo che gli compete, oppure se Whisper supera la sua.

Più avanti (v0.5, con la separazione delle tracce): confronto con la voce originale del brano, vocale per vocale.

## Come rifare l'esperimento

```bash
PY="$HOME/Library/Application Support/ForgeVox/python/bin/python"
uv pip install --python "$PY" soundfile
"$PY" make_corpus.py /tmp/corpus
"$PY" whisper_eval.py /tmp/corpus ../../Support/cmudict.dict
"$PY" gop_eval.py /tmp/corpus ../../Support/cmudict.dict
open -W --env FORGEVOX_PRONBENCH=/tmp/corpus ../../build/ForgeVox.app
open -W --env FORGEVOX_PRONBENCH=/tmp/corpus --env FORGEVOX_PRONBENCH_MANIFEST=manifest_whisper.json ../../build/ForgeVox.app
python3 report.py /tmp/corpus
```

Le prove fatte nell'app vengono salvate in `~/Library/Application Support/ForgeVox/Pronuncia/registrazioni` (audio più testo atteso): sono il corpus vero su cui tarare.
