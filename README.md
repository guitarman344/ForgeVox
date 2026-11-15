# VoxForge — coaching vocale con IA

App nativa per macOS (SwiftUI) che ascolta la tua voce dal microfono, rileva la nota in tempo reale e misura il tuo **profilo vocale**. È il primo mattone di un coach vocale completo: riscaldamento, analisi dei brani con la pronuncia inglese per gli italiani, cover e karaoke.

> Nome provvisorio, scelto per fare coppia con ToneForge. Le alternative sono in [docs/ROADMAP.md](docs/ROADMAP.md#nome).

![Profilo vocale](docs/screens/welcome.png)

## Cosa fa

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
cd ~/Documents/"Progetti IA"/coaching-vocale
```

```bash
./scripts/build-app.sh && open build/VoxForge.app
```

Al primo avvio macOS chiede il permesso per il microfono: rispondi **Consenti**. L'app è firmata solo localmente (ad-hoc), quindi dopo una ricompilazione macOS potrebbe chiedere di nuovo il permesso. Se invece la barra del livello resta ferma, azzera il permesso e riapri l'app:

```bash
tccutil reset Microphone it.progettiia.voxforge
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
    Exercises.swift     esercizi, adattamento all'estensione, valutazione nota per nota, consigli, serie di giorni
    Music.swift         note, MIDI, Hz, cent
  CoachingVocale/       app SwiftUI per macOS
    Audio/              Core Audio (dispositivi), AVAudioEngine (cattura), modello live, pianoforte guida
    Test/               test in 4 fasi, sessione di riscaldamento, archivi di profili ed esercizi
    Views/              tema, barra laterale, orb, grafico, schede, risultati, progressi
    Debug/DemoMode.swift  modalità demo e istantanee senza microfono
  VoiceCoreSelfTest/    test con voci sintetiche
scripts/
  build-app.sh          compila e crea build/VoxForge.app
  snapshots.sh          screenshot di tutte le schermate in modalità demo (docs/screens)
  make-icon.swift       genera l'icona
```

## Comandi utili

Test del motore con voci sintetiche (note da E2 a C6, profili di baritono e soprano):

```bash
swift run -c release VoiceCoreSelfTest
```

Interfaccia in modalità demo con voce sintetica, senza microfono (scenari: `welcome`, `comfortable`, `phase`, `result`, `history`, `soon`, `warmup`, `warmuprun`, `warmupdone`):

```bash
VOXFORGE_DEMO=result build/VoxForge.app/Contents/MacOS/CoachingVocale
```

Analizza una registrazione vera, per esempio un memo vocale o un bounce da Logic (note tenute, estensione, cent):

```bash
swift run -c release AnalyzeFile ~/Desktop/voce.wav 1
```

Rigenera gli screenshot in `docs/screens`:

```bash
./scripts/snapshots.sh
```

I profili salvati si trovano in `~/Library/Application Support/VoxForge/profili.json`, gli esercizi di riscaldamento in `riscaldamento.json` nella stessa cartella.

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

## Avvertenze

VoxForge è uno strumento di allenamento: non fa diagnosi e non sostituisce un insegnante di canto, un foniatra o un logopedista. L'app non distribuisce basi né testi protetti: in futuro lavorerà solo su file caricati dall'utente.
