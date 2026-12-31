# ForgeVox — coaching vocale con IA

App nativa per macOS (SwiftUI) che ascolta la tua voce dal microfono, rileva la nota in tempo reale e misura il tuo **profilo vocale**. È il primo mattone di un coach vocale completo: riscaldamento, analisi dei brani con la pronuncia inglese per gli italiani, cover e karaoke.

> Fino a dicembre 2026 si chiamava VoxForge. Al primo avvio dopo il cambio di nome l'app sposta da sola i dati dalla vecchia cartella `VoxForge` alla nuova `ForgeVox`.

![Profilo vocale](docs/screens/welcome.png)

## Cosa fa

### Versione 0.5: cover e karaoke

![Cover e karaoke](docs/screens/karaokerun.png)

- **Separazione di voce e base** da un tuo file audio, con Hybrid Demucs eseguito in locale. Sul Mac di sviluppo un brano di 13 secondi si separa in poco più di 2 secondi.
- **Brano karaoke pronto**: la base senza voce diventa la base del brano, la voce isolata diventa la guida a volume regolabile, e da quella voce si ricava la melodia da seguire. BPM e tonalità come per gli altri brani. Poi lo canti in Analisi brani, con punteggio, resoconto e riascolto.
- **Cambio di tonalità** da -12 a +12 semitoni, in Analisi brani: base, guida e melodia si spostano insieme, e il trasporto consigliato per la tua estensione si applica con un clic.
- L'app lavora solo sui file che scegli tu, non contiene né scarica brani, e tutto resta sul Mac.

Limiti: la separazione non è perfetta (cori e doppie voci possono confondere la melodia) e oltre 4 semitoni la base trasportata può suonare innaturale. Il cambio di tempo non c'è ancora.

### Versione 0.4: pronuncia inglese per italiani

![Pronuncia inglese](docs/screens/pronuncia.png)

- **Il tuo testo**: incolli il testo di un tuo brano o qualunque frase in inglese. Il testo resta sul tuo Mac: l'app non contiene né scarica testi.
- **Punti delicati prima ancora di cantare**: ogni parola con suoni difficili per chi parla italiano è sottolineata. Tocchi la parola e vedi la trascrizione IPA, l'esempio audio (normale e lento, voce inglese del Mac) e cosa curare. Gli errori controllati:
  - TH sordo e sonoro
  - H aspirata
  - vocali brevi e lunghe (ship/sheep, full/fool)
  - vocale neutra /ə/
  - /æ/ (bad/bed) e /ʌ/ (love, but)
  - R inglese
  - vocale aggiunta in fondo ("I'm-a")
  - consonanti finali
  - NG senza G
  - lettere mute (know, light)
  - S sonora
  - finale -ed
- **Leggi o canta una riga**: il riconoscimento vocale del Mac, **solo in locale**, ascolta cosa capirebbe un madrelingua. Ogni parola diventa verde, gialla o rossa. Se una parola esce come un'altra ("think" → "sink"), l'app ti dice quale suono è cambiato e come correggerlo.
- **Come si legge**: sotto ogni riga c'è la pronuncia scritta con suoni vicini all'italiano, con le parole legate e la T morbida americana ("get it" → "ghed‿it"). Viene dal dizionario, non dalla registrazione del brano, e si può nascondere.
- **Ascolto della riga intera**: altoparlante (normale) e tartaruga (lento) accanto al microfono, con la voce inglese del Mac.
- **Dalla canzone vera**: scegli un brano già importato, oppure "Sfoglia…" per prendere un file dal Mac (canzone completa o sola voce). L'app trova ogni parola nella voce separata (Whisper + modello a fonemi, in locale, circa un minuto la prima volta: `Support/pronuncia/align_song.py`) e la fa ascoltare com'è cantata, anche rallentata. "Ascolta tutto" lo fa scorrere di seguito, a tempo come nel brano, con la parola evidenziata e tre velocità. I tempi restano in `parole.json` nella cartella del brano.
- **Parlato o cantato**: nel canto le vocali modificate per stile (ship → sheep, I → Ah) pesano meno.
- **Riepilogo** degli errori più frequenti sul testo.

**Aggiornamento 0.4.1, motore "suono per suono"**: un riconoscitore corregge gli errori da solo (sente "I sink of you" e scrive "I think of you"), quindi da solo trova meno di metà degli errori. Ora due giudici lavorano per ipotesi, chiedendosi per ogni parola delicata "ha detto think o sink?":
- un modello a fonemi (wav2vec2) per TH, H aspirata, R vibrata, G dopo /ŋ/, vocale aggiunta e vocali brevi/lunghe;
- Whisper, corretto dalla sua preferenza linguistica, per gli scambi che danno un'altra parola vera (ship/sheep, bad/bed, cold/coal).

Sul corpus di prova sintetico gli errori trovati passano dal 43% all'88%. I giudici girano in un aiutante Python locale (`Support/pronuncia/pron_judge.py`), con modelli già scaricati e senza rete. Se l'aiutante non parte, l'app resta sul motore base e lo indica accanto al selettore Parlato/Cantato. Dettagli e misure in [research/pronuncia/README.md](research/pronuncia/README.md).

**0.4.2, dopo la prima prova sulla voce vera**: sulla voce cantata il riconoscitore di base sbagliava spesso parola, ogni volta in modo diverso. Ora ogni sua sostituzione viene verificata da Whisper e conta solo se confermata. Su 30 registrazioni vere le parole segnalate scendono da 106 a 36.

L'audio di ogni prova resta sul Mac in `~/Library/Application Support/ForgeVox/Pronuncia/registrazioni` (le ultime 300), per tarare il motore sulla voce vera.

Limite onesto: le soglie sono tarate su voci sintetiche. Il giudizio è indicativo finché non è verificato sulla voce cantata reale.

![Registrazione di una riga](docs/screens/pronunciarec.png)

### Versione 0.3: analisi dei brani e metronomo

**Aggiornamento 0.3.1**: la voce di ogni tentativo viene registrata e si **riascolta sopra la base** dal resoconto, con volumi separati per voce e base. Toccando il grafico si riparte da quel punto. Ora si può anche **tarare il ritardo audio**: l'app suona 12 clic e misura quando arrivano al microfono, direttamente dalle casse oppure battendo le mani a tempo in cuffia. Il valore misurato si usa per giudicare gli attacchi e per allineare la voce registrata alla base.

![Resoconto di un brano](docs/screens/songreport.png)

- **I tuoi brani**: carichi la **tua** base (MP3, WAV, M4A, AIFF) e la traccia guida con la melodia, cioè un MIDI oppure un audio con la sola voce o lo strumento solista. I file vengono copiati solo nella cartella locale di ForgeVox: l'app non contiene né scarica brani.
- **Analisi automatica**: BPM e primo movimento ricavati dalla base, melodia letta dal MIDI (la traccia giusta viene proposta da sola, ma la puoi cambiare) o ricavata dall'audio della guida, tonalità probabile, durata e frasi.
- **Il brano e la tua voce**: l'estensione della melodia viene confrontata con la tua estensione sicura e, se serve, ti consiglia un trasporto (per esempio "un'ottava sotto e 2 semitoni più giù").
- **Canto in cuffia** sopra la base, con conteggio a tempo sui movimenti veri del brano. La guida è il tuo audio oppure il pianoforte che suona la melodia MIDI, con volumi separati per guida e base. Puoi cantare il brano intero o **una frase alla volta**.
- **Resoconto**: punteggio, intonazione (scarto medio in cent, calante o crescente), tempo (attacchi in anticipo, in tempo entro ±90 ms o in ritardo), note saltate. C'è il grafico di tutto il brano con le note verdi, gialle o rosse, la voce sovrapposta e i segni sugli attacchi fuori tempo, poi il punteggio di ogni frase con il pulsante per ripeterla e i consigli. Ogni tentativo resta in archivio.
- **Riascolto** (0.3.1): voce più base, cursore che scorre sul grafico. La voce si tiene per gli ultimi 15 tentativi di ogni brano (in AAC, circa 1 MB al minuto).
- **Taratura del ritardo** (0.3.1): dalla scheda del brano, link "Taralo". Con le casse la misura è automatica; in cuffia include il tuo tempo di reazione.

![Taratura del ritardo](docs/screens/latency.png)

- **Metronomo**: clic programmati al campione, da 30 a 260 BPM modificabili mentre suona. Battute in 2/4, 3/4, 4/4 e 6/8, suddivisioni in ottavi, terzine e sedicesimi, accento, tap tempo (tasto T), BPM ricavati da un file audio o dai tuoi brani.

![Brani](docs/screens/songs.png)

### Versione 0.2: riscaldamento

![Riscaldamento](docs/screens/warmuprun.png)

- **7 esercizi**: trillo labiale, "ng" a bocca chiusa, sirena di quinta su "u", scala di 5 note, arpeggio 1-3-5-8, scala d'ottava, note tenute.
- **Adattati alla tua estensione**: ogni esercizio parte 3 semitoni sotto la nota comoda del profilo, sale a semitoni senza mai superare l'acuto in voce piena meno 2 semitoni (e il grave più 1), poi ridiscende. Senza profilo usa un'estensione prudente.
- **Pianoforte guida** con il banco General MIDI incluso in macOS. **Senza cuffie** si fa domanda e risposta: prima ascolti, poi ripeti, e mentre suona la guida il microfono viene ignorato. **Con le cuffie** la guida suona insieme a te. Velocità lenta o normale, volume regolabile.
- **Valutazione nota per nota**: la voce sul grafico diventa verde, gialla o rossa secondo l'intonazione; per ogni ripetizione la percentuale di tempo intonato, con il ritardo della voce compensato in automatico.
- **Routine giornaliera** di circa 8–10 minuti e **serie di giorni consecutivi** con la settimana in vista.
- **Esercizi mirati**: dagli esercizi degli ultimi 30 giorni l'app riconosce se cali o cresci sugli acuti o sui gravi e qual è la zona meno precisa, e aggiunge alla routine note tenute in quella zona.

### Versione 0.1: profilo vocale

- **Accordatore vocale in tempo reale**: nota, nome italiano, Hz e scarto in cent dentro un "orb" animato, più il grafico dell'intonazione degli ultimi 10 secondi con la tastiera come asse.
- **Test del profilo vocale in 4 fasi** (circa 2 minuti):
  1. *Nota comoda*: una nota naturale tenuta per 6 secondi, da cui si misura la stabilità.
  2. *Discesa*: scendi per gradi fino alla nota più grave che riesci a tenere.
  3. *Salita*: sali in voce piena fino a dove non devi ancora spingere.
  4. *Sirena*: un glissato grave → acuto → grave, anche in falsetto, da cui si ricava il passaggio.
- **Risultato**: estensione in voce piena, acuto con falsetto, tessitura stimata, passaggio (rilevato o tipico), stabilità (oscillazione e deriva in cent) e tipo di voce *probabile* (basso, baritono, tenore, controtenore, contralto, mezzosoprano, soprano), con le percentuali.
- **Progressi**: ogni test viene salvato e il grafico mostra estensione e tessitura nel tempo, con il promemoria del test mensile.
- **Pensata per la tua Focusrite**: seleziona da sola la Scarlett, ti fa scegliere il canale, avvisa se non c'è segnale (+48V per l'Aston Origin) e ti propone il canale giusto se sente voce su un altro ingresso.
- Avvisi sulla salute della voce; la classificazione è presentata come indicativa.

## Come provarla

Requisiti: macOS 14 o successivo e i Command Line Tools di Xcode (già installati su questo Mac).

```bash
cd ~/Documents/"Progetti IA"/ForgeVox
```

```bash
./scripts/build-app.sh && open build/ForgeVox.app
```

Al primo avvio macOS chiede il permesso per il microfono: rispondi **Consenti**. L'app è firmata solo localmente (ad-hoc), quindi dopo una ricompilazione macOS potrebbe chiedere di nuovo il permesso. Se invece la barra del livello resta ferma, azzera il permesso e riapri l'app:

```bash
tccutil reset Microphone it.progettiia.forgevox
```

### Con l'Aston Origin e la Scarlett 2i2

1. Accendi il **+48V** sulla Scarlett: l'Aston Origin è un condensatore e senza phantom non suona.
2. Regola il gain finché l'anello dell'ingresso resta verde mentre canti forte, senza diventare rosso.
3. Nel riquadro **Ingresso** in basso a sinistra scegli il canale a cui è collegato il microfono (1 o 2). I canali 3–4 sono il loopback del computer.
4. Se la barra del livello si muove ma l'app rileva rumore, alza la **Soglia**; se non sente la voce, abbassala.

## Struttura

```
Sources/
  VoiceCore/            logica pura, senza interfaccia (riusabile su iOS)
    YinDetector.swift   rilevamento della nota (YIN + vDSP) e PitchTracker
    ProfileAnalysis.swift  estensione, tessitura, passaggio, stabilità, classificazione
    ReadableSpelling.swift pronuncia scritta all'italiana ("come si legge")
    Pronunciation.swift fonemi e IPA (CMUdict), errori tipici degli italiani, confronto testo atteso / riconosciuto
    Latency.swift       taratura del ritardo audio: attacchi dei clic e confronto
    SongAnalysis.swift  MIDI, melodia dall'audio, BPM, tonalità, valutazione dei brani, trasporto, tap tempo, metronomo
    Exercises.swift     esercizi, adattamento all'estensione, valutazione nota per nota, consigli, serie di giorni
    Music.swift         note, MIDI, Hz, cent
  CoachingVocale/       app SwiftUI per macOS
    Audio/              Core Audio (dispositivi), AVAudioEngine (cattura), modello live, pianoforte guida, riproduzione dei brani, metronomo
    Pronunciation/      archivio dei testi, riconoscimento vocale locale, aiutante dei giudici, sessione di registrazione, esempi audio
    Songs/SeparationEngine.swift  separazione voce/base (aiutante Python) e conversioni audio
    Songs/              archivio dei brani, importazione e analisi, sessione di canto
    Test/               test in 4 fasi, sessione di riscaldamento, archivi di profili ed esercizi
    Views/              tema, barra laterale, orb, grafico, schede, risultati, progressi
    Debug/DemoMode.swift  modalità demo e istantanee senza microfono
  VoiceCoreSelfTest/    test con voci sintetiche
scripts/
  build-app.sh          compila e crea build/ForgeVox.app
  snapshots.sh          screenshot di tutte le schermate in modalità demo (docs/screens)
  make-icon.swift       genera l'icona
```

## Aprire il progetto in Xcode

Si apre la cartella (o `Package.swift`) e si sceglie lo schema **CoachingVocale**, destinazione "My Mac". Lanciata da Xcode, l'app è il programma nudo, senza il pacchetto `.app`: per questo l'Info.plist è incorporato nell'eseguibile (permessi di microfono e riconoscimento vocale), e dizionario e script Python vengono cercati anche nella cartella del progetto. Per l'uso di tutti i giorni resta consigliato `scripts/build-app.sh`, che crea `build/ForgeVox.app`.

## Comandi utili

Test del motore con voci sintetiche (note da E2 a C6, profili di baritono e soprano):

```bash
swift run -c release VoiceCoreSelfTest
```

Interfaccia in modalità demo con voce sintetica, senza microfono (scenari: `welcome`, `comfortable`, `phase`, `result`, `history`, `karaoke`, `karaokerun`, `warmup`, `warmuprun`, `warmupdone`, `songsempty`, `songs`, `songrun`, `songreport`, `latency`, `metronome`, `pronunciaempty`, `pronuncia`, `pronunciarec`):

```bash
FORGEVOX_DEMO=result build/ForgeVox.app/Contents/MacOS/CoachingVocale
```

Analizza una registrazione vera, per esempio un memo vocale o un bounce da Logic (note tenute, estensione, cent, BPM, tonalità):

```bash
swift run -c release AnalyzeFile ~/Desktop/voce.wav 1
```

Rigenera gli screenshot in `docs/screens`:

```bash
./scripts/snapshots.sh
```

I profili salvati si trovano in `~/Library/Application Support/ForgeVox/profili.json`, gli esercizi di riscaldamento in `riscaldamento.json` nella stessa cartella e i brani in `Brani/` (una cartella per brano con le copie dei file e i tentativi).

## Note tecniche

- **Rilevamento della nota**: YIN (de Cheveigné e Kawahara, 2002) su finestre di circa 43 ms con salto di 512 campioni (circa 94 analisi al secondo), soglia RMS regolabile e correzione degli errori d'ottava a posteriori. Il segnale è grezzo, senza cancellazione dell'eco né controllo automatico del guadagno.
- **Voce soffiata**: quando YIN non trova un minimo netto, sceglie la prima regione vicina al minimo invece del minimo globale. Così evita le subarmoniche (una o più ottave sotto).
- **Note tenute**: un tratto conta come nota solo se la sua intonazione media (su circa 200 ms, quindi senza vibrato) resta entro ±0,5 semitoni per almeno 0,3 s.
- **Note estreme**: un segmento isolato a più di 5 semitoni dal successivo, o a distanza d'ottava, viene scartato. Così vocal fry, raddoppi di periodo e artefatti non falsano l'estensione.
- **Stabilità e vibrato**: si misurano separatamente. Il vibrato (oscillazione di 4–7 Hz) è riportato a parte e non abbassa il punteggio; l'ondeggiamento lento e la deriva sì.
- **Scheda audio**: se la Scarlett viene scollegata o riconfigurata, l'app riparte da sola e torna alla Scarlett appena la ricolleghi, senza salvare come preferito l'ingresso usato temporaneamente. La fase in registrazione viene interrotta e va ripetuta.
- **Passaggio**: un salto brusco nella sirena (≥ 1,2 semitoni in ≤ 0,12 s) con intonazione stabile prima e dopo. Se le sirene sono più d'una, vince la zona in cui il salto si ripete. Se non c'è salto, si mostra il valore tipico del tipo di voce e lo si dichiara.
- **Classificazione**: confronto con estensioni e zone comode di riferimento per cantanti non professionisti, convertito in probabilità. È indicativa per scelta.
- La convenzione delle ottave è quella scientifica: C4 = Do centrale, A4 = 440 Hz.

- **Valutazione degli esercizi**: per ogni nota si ignorano attacco (20%) e coda (10%); conta la quota di fotogrammi entro la tolleranza (25–50 cent secondo l'esercizio), con gli errori d'ottava ripiegati. Il ritardo della voce (tra -0,15 e +0,45 s) si stima cercando quello che rende la ripetizione più intonata.

- **BPM**: flusso spettrale logaritmico (FFT da 1024 punti, 100 valori al secondo), autocorrelazione pesata verso i tempi più comuni, poi affinamento di periodo e fase su tutto il brano. I casi a metà o doppio tempo restano ambigui: per questo ci sono i pulsanti ½× e 2×.
- **Melodia dall'audio**: si apre una nota nuova quando la voce si sposta di oltre 0,7 semitoni per almeno 3 fotogrammi, così il vibrato non spezza le note.
- **Valutazione dei brani**: per l'intonazione si cerca il ritardo della voce (tra -0,1 e +0,4 s) che rende il brano più intonato. Per il tempo le note cantate vengono allineate a quelle del brano con la programmazione dinamica, ammettendo note saltate o in più, e lo scarto d'attacco si misura al netto della latenza della catena audio: quella misurata con la taratura oppure, se non è stata fatta, una stima (metà della finestra di analisi più 4 ms). Senza taratura il tempo resta indicativo.
- **Taratura**: 12 clic a 100 BPM. Gli attacchi si cercano nell'energia del segnale a blocchi da 1 ms (salita di almeno 8 dB rispetto ai 25 ms precedenti); per ogni clic si prende l'attacco più vicino alla mediana, e il ritardo è la mediana degli scarti. La misura è affidabile con almeno metà dei clic sentiti e una dispersione entro ±25 ms. I campioni grezzi usano la stessa scala di tempo dei fotogrammi di nota, quindi il valore corregge esattamente lo sfasamento della valutazione.

- **Pronuncia**: il dizionario è CMUdict (Carnegie Mellon University, licenza BSD, `Support/CMUDICT-LICENSE`), circa 126.000 parole con la pronuncia in ARPAbet, convertita in IPA. Il riconoscimento usa `SFSpeechRecognizer` in inglese (Stati Uniti) con `requiresOnDeviceRecognition`, quindi l'audio non lascia il Mac. Il testo atteso e quello riconosciuto si allineano parola per parola con la programmazione dinamica, usando come costo la distanza fonetica. Per ogni parola sbagliata si allineano i fonemi, e le differenze vengono tradotte negli errori tipici: TH → T/D/S/F, H caduta, IY ↔ IH, AE → EH, vocale aggiunta e così via. Se la parola capita è troppo diversa, l'app non inventa una diagnosi.
- **Prototipo di misura** (`FORGEVOX_PRONTEST=report.txt`, vedi [docs/prototipo-pronuncia.txt](docs/prototipo-pronuncia.txt)): le stesse 10 frasi lette dalla voce inglese Samantha ottengono una media del 94%; lette dalla voce italiana Alice ottengono il 58%. Il riconoscitore ha colto per esempio "three" → "to" (TH) e "love" → "flow" (/ʌ/). Sono voci sintetiche: la taratura vera va fatta sulla voce cantata reale.

- **Separazione**: `Support/karaoke/separate.py` usa l'architettura Hybrid Demucs inclusa in torchaudio con i pesi `hdemucs_high_trained.pt` (319 MB, in `~/Library/Application Support/ForgeVox/modelli`). Lavora a blocchi di 10 s con 1 s di sovrapposizione, sulla GPU del Mac quando disponibile. L'app converte il file in WAV, lancia lo script, poi salva le due tracce in AAC e crea il brano.
- **Ambiente Python**: pronuncia e separazione usano un ambiente riservato a ForgeVox in `~/Library/Application Support/ForgeVox/python`, creato da `scripts/crea-ambiente-python.sh` (serve `uv`) con le librerie di `Support/python/requirements.txt`. Per usarne un altro si indica `python` in `Pronuncia/motore.json`.
- **Cambio di tonalità**: `AVAudioUnitTimePitch` su base e guida. L'unità introduce un ritardo (circa 93 ms): clic, pianoforte e voce registrata vengono spostati di altrettanto.

## Avvertenze

ForgeVox è uno strumento di allenamento: non fa diagnosi e non sostituisce un insegnante di canto, un foniatra o un logopedista. L'app non distribuisce basi né testi protetti: lavora solo sui file caricati dall'utente, copiati in locale.
