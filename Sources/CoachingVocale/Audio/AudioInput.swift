import Accelerate
import AVFoundation
import CoreAudio
import VoiceCore

enum AudioInputError: LocalizedError {
    case noAudioUnit, setDevice(OSStatus), badFormat
    var errorDescription: String? {
        switch self {
        case .noAudioUnit: return "Impossibile accedere all'unità audio di ingresso."
        case .setDevice(let s): return "Impossibile selezionare il dispositivo (errore \(s))."
        case .badFormat: return "Il dispositivo non fornisce un formato audio valido."
        }
    }
}

/// Cattura audio dal dispositivo scelto (es. Focusrite Scarlett) e calcola il pitch su una coda separata.
/// Il segnale è grezzo: nessuna elaborazione vocale di sistema (eco/rumore/AGC).
final class AudioInput {
    private var engine: AVAudioEngine?
    private let queue = DispatchQueue(label: "voxforge.pitch", qos: .userInteractive)
    private var tracker: PitchTracker?
    /// Campioni passati al rilevatore attuale (stessa numerazione dei PitchFrame).
    private var fed = 0
    /// Registratore facoltativo dei campioni grezzi del canale scelto.
    var recorder: SampleRecorder?

    /// Chiamata sul main thread: fotogrammi di pitch, picco del canale scelto e picchi di tutti i canali (dBFS).
    var onFrames: (([PitchFrame], Float, [Float]) -> Void)?

    /// Chiamata sul main thread quando il motore si ferma per un cambio di configurazione (scheda scollegata, frequenza cambiata…).
    var onConfigurationChange: (() -> Void)?

    /// Ogni avvio/arresto incrementa la generazione: i fotogrammi in coda di un motore vecchio vengono scartati.
    private var generation = 0
    private var configObserver: NSObjectProtocol?
    private var pendingConfigChange: DispatchWorkItem?

    func setGate(_ db: Float) { queue.async { self.tracker?.gateDB = db } }

    struct Info { let sampleRate: Double; let channels: Int }

    @discardableResult
    func start(deviceID: AudioDeviceID, channel: Int, gateDB: Float) throws -> Info {
        stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        guard let unit = input.audioUnit else { throw AudioInputError.noAudioUnit }
        var dev = deviceID
        let st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                      &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard st == noErr else { throw AudioInputError.setDevice(st) }

        // Il tap sta sull'uscita del nodo: usare il suo formato evita l'eccezione "format mismatch".
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioInputError.badFormat }
        generation += 1
        let gen = generation

        let ch = max(0, min(channel, Int(format.channelCount) - 1))
        let tracker = PitchTracker(sampleRate: format.sampleRate)
        tracker.gateDB = gateDB
        queue.sync { self.tracker = tracker; self.fed = 0 }

        let rate = format.sampleRate
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            guard n > 0, ch < Int(buffer.format.channelCount) else { return }
            let copy = Array(UnsafeBufferPointer(start: data[ch], count: n))
            var all: [Float] = []
            for c in 0..<Int(buffer.format.channelCount) {
                var p: Float = 0
                vDSP_maxmgv(data[c], 1, &p, vDSP_Length(n))
                all.append(20 * log10(max(p, 1e-7)))
            }
            self.queue.async {
                guard let tr = self.tracker, tr === tracker else { return }
                self.recorder?.feed(copy, start: self.fed, sampleRate: rate)
                self.fed += n
                let frames = copy.withUnsafeBufferPointer { tr.process($0.baseAddress!, count: n) }
                var peak: Float = 0
                vDSP_maxmgv(copy, 1, &peak, vDSP_Length(n))
                let peakDB = 20 * log10(max(peak, 1e-7))
                DispatchQueue.main.async {
                    guard gen == self.generation else { return }   // motore vecchio: scarta
                    self.onFrames?(frames, peakDB, all)
                }
            }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self, weak engine] _ in
            guard let self, let engine, engine === self.engine, !engine.isRunning else { return }
            // attende che il sistema finisca di riconfigurarsi (più notifiche ravvicinate → un solo riavvio)
            self.pendingConfigChange?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.onConfigurationChange?() }
            self.pendingConfigChange = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
        return Info(sampleRate: format.sampleRate, channels: Int(format.channelCount))
    }

    func stop() {
        generation += 1
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        queue.sync { self.tracker = nil }
    }
}
