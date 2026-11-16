# Roadmap VoxForge

Ogni tappa produce qualcosa che si prova subito con il proprio microfono. L'ordine segue due criteri: prima ciò che riusa il motore già pronto (rilevamento della nota e profilo), poi le funzioni che richiedono modelli più pesanti (separazione delle tracce, riconoscimento del parlato).

## v0.1 — Profilo vocale ✅

- Accordatore vocale in tempo reale, grafico dell'intonazione, selezione della Focusrite e del canale.
- Test in 4 fasi → estensione, tessitura, passaggio, stabilità e tipo di voce probabile.
- Storico dei test con il grafico dei progressi e il promemoria mensile.

**Da verificare con la voce vera:** soglie di stabilità, rilevamento del passaggio (con voci allenate il salto può essere minimo) e riferimenti della classificazione. Conviene tarare tutto su 5–10 test reali, compresi voci femminili e controtenori.

## v0.2 — Riscaldamento ed esercizi ✅

Fatto: libreria di 7 esercizi, adattamento all'estensione, pianoforte guida (banco GM di macOS al posto di un SoundFont), domanda e risposta senza cuffie, valutazione nota per nota, routine giornaliera, serie di giorni, esercizi mirati. **Manca:** la notifica giornaliera facoltativa (richiede la firma con Xcode) e la taratura delle tolleranze sulla voce vera.

Progetto iniziale:


- **Libreria di esercizi**: trilli labiali, sirene, SOVT (cannuccia, "ng", "u"), scale (5 note, ottava, 1-3-5-8-5-3-1) e arpeggi.
- **Adattati all'estensione** del profilo: l'esercizio parte dalla nota comoda, sale e scende a semitoni senza superare l'estensione misurata meno un margine di sicurezza.
- **Guida**: pianoforte sintetizzato (AVAudioUnitSampler + un SoundFont libero) che suona la nota di riferimento, con la "corsia" da seguire sul grafico. La nota cantata diventa verde quando è entro ±25 cent.
- **Routine giornaliera** di 10 minuti con la serie di giorni consecutivi e una notifica facoltativa.
- **Esercizi mirati agli errori**: per esempio, se tendi a calare sulle note alte la routine aggiunge note tenute in quella zona.

Tecnica: riusa VoiceCore. Va aggiunta solo la sintesi audio e la valutazione nota per nota (percentuale di tempo intonato, attacco, tenuta).

## v0.3 — Analisi dei brani (intonazione e timing) ✅

Fatto: importazione di base e guida (MIDI o audio), BPM e tonalità automatici, canto in cuffia con conteggio a tempo, una frase alla volta, intonazione e attacchi nota per nota (allineamento con programmazione dinamica al posto del DTW puro), resoconto con grafico, frasi e consigli, confronto con la tua estensione e trasporto consigliato, metronomo con tap tempo. Nella 0.3.1: registrazione della voce con riascolto sopra la base, taratura del ritardo audio con 12 clic. **Manca:** provare la taratura sulla Scarlett vera e il canto con basi reali per confermare BPM e attacchi.

Progetto iniziale:


- Carichi la **tua** traccia guida (MIDI o audio della melodia) e la base, poi registri la voce sopra la base in cuffia.
- **Intonazione**: allineamento della voce alla melodia di riferimento, con errori in cent per nota.
- **Timing**: anticipi e ritardi degli attacchi (onset detection più allineamento DTW).
- **Report**: grafico della melodia con la voce sovrapposta e le note colorate (verde, giallo, rosso).
- **Metronomo intelligente**: BPM rilevati in automatico dalla base, conteggio iniziale e tap tempo.

## v0.4 — Pronuncia inglese per italiani ⭐ ✅

Fatto:
- Testo dell'utente.
- Analisi preventiva parola per parola, con 13 errori tipici, IPA da CMUdict ed esempio audio con le voci di sistema.
- Riconoscimento locale con SFSpeechRecognizer (al posto di whisper.cpp: è già nel Mac, senza modelli da scaricare).
- Allineamento di parole e fonemi con diagnosi degli errori, modalità parlato/cantato, riepilogo.
- Prototipo di misura con voci sintetiche: 94% per la voce inglese, 58% per quella italiana.

Nella 0.4.1: motore "suono per suono" con due giudici per ipotesi (modello a fonemi e Whisper) in un aiutante Python locale. Sul corpus sintetico trova l'88% degli errori, contro il 43% del solo riconoscitore.

**Manca:**
- I modelli dentro l'app (Core ML) al posto dell'aiutante Python, per poterla distribuire.
- Le consonanti finali cadute, ancora deboli (8 su 12).
- La prova su 10 frasi cantate dalla voce vera, per tarare tolleranze e modalità canto.
- Il canto della riga sopra la base del brano.

Progetto iniziale:


- **Testo del brano** fornito dall'utente: l'app non distribuisce testi protetti.
- **Allineamento** di parole e fonemi sulla voce cantata, con un riconoscimento vocale locale (whisper.cpp o WhisperKit sul Mac, quindi senza cloud) più un allineamento forzato a livello di fonema.
- **Errori tipici degli italiani**, controllati uno per uno:
  - TH → /t/ o /d/
  - H muta ("ouse" invece di "house")
  - vocali brevi e lunghe (ship/sheep, full/fool)
  - schwa assente
  - /æ/ resa come /e/ (bad/bed)
  - R arrotolata
  - vocale aggiunta in fondo ("I'm-a")
  - consonanti finali cadute
- **Report colorato sul testo**: ogni parola è verde, gialla o rossa; con un clic vedi il suggerimento, la trascrizione IPA e un esempio audio.
- **Modalità canto**: tollera le vocali allungate e le modifiche stilistiche tipiche (per esempio "I" → "Ah").

Tecnica: è il pezzo più rischioso. Prima di costruire l'interfaccia conviene un prototipo da riga di comando che misuri l'accuratezza su 10 frasi cantate.

## v0.5 — Cover, karaoke e inediti ✅ (questa versione)

Fatto: separazione di voce e base con Hybrid Demucs in locale, brano karaoke con base, guida e melodia ricavata dalla voce, cambio di tonalità di base, guida e melodia con il trasporto consigliato applicabile in un clic.

**Manca:**
- Il cambio di tempo.
- La prova con brani veri: qualità della separazione, melodia ricavata da voci con cori, ritardo del cambio di tonalità.
- Per gli inediti: testo e accordi dentro il brano.
- I modelli dentro l'app (Core ML) al posto dell'aiutante Python.

Progetto iniziale:


- **Separazione delle tracce** dal tuo file audio con Demucs (htdemucs), eseguito in locale. Le strade possibili sono un helper Python incluso nell'app o una conversione in CoreML.
- **Melodia di riferimento** ricavata dalla voce separata (pYIN o CREPE), poi quantizzata in note.
- **Base karaoke** con la voce rimossa e volume della guida regolabile.
- **Cambio di tonalità e di tempo** (AVAudioUnitTimePitch o Rubber Band), con la melodia di riferimento e la correzione che si spostano di conseguenza.
- **Tonalità consigliata**: il trasporto che fa cadere la melodia il più possibile dentro la tua tessitura.
- **Inediti**: tonalità, testo, accordi e traccia guida o MIDI opzionale.

## v0.6 — Condivisione e rifinitura

- **Clip brevi** (15–60 s) in verticale per i social: voce più base, con la forma d'onda o il grafico dell'intonazione animato (AVAssetWriter).
- Esportazione PDF del profilo e del report di pronuncia.
- Onboarding, impostazioni e localizzazione in inglese.

## Piattaforme

- **Mac** (adesso): sviluppo e test con la Focusrite.
- **iPhone e iPad**: VoiceCore è Swift puro e funziona anche su iOS. L'app iOS richiede un nuovo strato di interfaccia e AVAudioSession al posto di Core Audio. Ha senso dalla v0.2, quando ci sono esercizi da fare ogni giorno anche lontano dalla scrivania.
- **Xcode**: per distribuire l'app (firma, notarizzazione, App Store, iOS) serve installarlo. Oggi si compila con i soli Command Line Tools.

## Posizionamento rispetto ai concorrenti

| | Profilo vocale | Esercizi adattivi | Analisi brani | Pronuncia EN per italiani | Separazione tracce |
|---|---|---|---|---|---|
| Vanido | parziale | ✅ | — | — | — |
| Singing Carrots | ✅ estensione | ✅ | parziale | — | — |
| Yousician / Simply Sing | parziale | parziale | ✅ (catalogo loro) | — | — |
| Smule | — | — | punteggio | — | — |
| Moises | — | — | — | — | ✅ |
| **VoxForge** | ✅ | ✅ (v0.2) | ✅ sui tuoi file (v0.3) | ✅ (v0.4) | ✅ (v0.5) |

## Nome

Provvisorio: **VoxForge**, gemello di ToneForge (stessa "forgia", stesso arancio). Alternative:

- **VocalForge**: più esplicito, meno elegante.
- **SingForge**: chiaro anche per chi non sa il latino.
- **Voxa**: corto, da app mobile.
- **Tessitura**: termine tecnico italiano, molto "da intenditori".
- **Passaggio**: idem, ed evoca la crescita.
- **Cantoria**: italiano, caldo, meno internazionale.

Prima di sceglierlo serve una verifica di marchi e domini.
