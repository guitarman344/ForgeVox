import AVFoundation
import Foundation
import VoiceCore

/// Stato audio "dal vivo" per l'interfaccia: dispositivo, canale, livello, nota corrente, storico del grafico.
@MainActor
final class LiveAudioModel: ObservableObject {
    @Published private(set) var devices: [AudioInputDevice] = []
    @Published private(set) var selectedUID: String?
    @Published private(set) var channel: Int = 0
    @Published private(set) var channelCount: Int = 0
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var running = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var permissionDenied = false

    @Published private(set) var levelDB: Float = -100
    @Published private(set) var currentMidi: Double?
    @Published private(set) var currentHz: Double?
    /// Ultimi secondi di pitch per il grafico (solo fotogrammi intonati).
    @Published private(set) var history: [PitchSample] = []
    @Published private(set) var now: Double = 0
    @Published private(set) var silentFor: Double = 0

    @Published var gateDB: Float = -50 {
        didSet { input.setGate(gateDB); UserDefaults.standard.set(gateDB, forKey: "gateDB") }
    }

    /// Ascoltatore dei fotogrammi grezzi (usato dal test).
    var frameListener: ((PitchFrame) -> Void)?

    let historySeconds = 10.0
    private let input = AudioInput()
    /// Registratore dei campioni grezzi (canto sui brani e taratura della latenza).
    let recorder = SampleRecorder()
    private var recent: [Double] = []
    private var lastVoiced: Double = -1
    private var lastLoud: Double = 0

    init() {
        if let g = UserDefaults.standard.object(forKey: "gateDB") as? Float { gateDB = g }
        input.recorder = recorder
        input.onConfigurationChange = { [weak self] in
            MainActor.assumeIsolated { self?.reconcile(reason: "configurazione audio cambiata") }
        }
        AudioDeviceList.observeDeviceList { [weak self] in
            MainActor.assumeIsolated { self?.reconcile(reason: "dispositivi cambiati") }
        }
        input.onFrames = { [weak self] frames, peak, all in
            MainActor.assumeIsolated {
                self?.handle(frames, peak: peak)
                self?.trackChannels(all)
            }
        }
    }

    var selectedDevice: AudioInputDevice? { devices.first { $0.uid == selectedUID } }

    /// L'utente vuole l'ascolto attivo (anche se un avvio è fallito: si riprova al prossimo cambio di dispositivi).
    private var wantsRunning = false
    /// Notificata quando l'ascolto riparte (il test in corso va interrotto).
    var onRestart: (() -> Void)?

    /// Scheda scollegata/ricollegata o riconfigurata: torna al dispositivo scelto dall'utente se c'è,
    /// altrimenti usa temporaneamente un altro ingresso SENZA salvarlo come preferito.
    private func reconcile(reason: String) {
        guard wantsRunning, !DemoMode.isActive else { return }
        refreshDevices()
        let saved = UserDefaults.standard.string(forKey: "deviceUID")
        if let saved, devices.contains(where: { $0.uid == saved }) {
            if saved != selectedUID || !running || reason.hasPrefix("configurazione") {
                select(uid: saved, channel: UserDefaults.standard.integer(forKey: "channel"), persist: false)
                fallbackNote = nil
            }
        } else if selectedDevice == nil || selectedUID == saved {
            if let alt = devices.first(where: { $0.isFocusrite }) ?? devices.first {
                select(uid: alt.uid, channel: 0, persist: false)
                fallbackNote = "Il dispositivo scelto non è collegato: uso temporaneamente \(alt.name)."
            } else {
                input.stop(); running = false
                errorMessage = "Nessun ingresso audio collegato."
            }
        }
    }

    @Published private(set) var fallbackNote: String?

    func bootstrap() async {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            let ok = await AVCaptureDevice.requestAccess(for: .audio)
            if !ok { permissionDenied = true; return }
        default:
            permissionDenied = true
            return
        }
        permissionDenied = false
        refreshDevices()
        let saved = UserDefaults.standard.string(forKey: "deviceUID")
        let pick = devices.first { $0.uid == saved }
            ?? devices.first { $0.isFocusrite }
            ?? devices.first { $0.id == AudioDeviceList.defaultInputID() }
            ?? devices.first
        channel = UserDefaults.standard.integer(forKey: "channel")
        wantsRunning = true
        if let pick {
            let isSaved = saved == nil || saved == pick.uid
            select(uid: pick.uid, channel: channel, persist: isSaved)
            if !isSaved { fallbackNote = "Il dispositivo scelto l'ultima volta non è collegato: uso temporaneamente \(pick.name)." }
        } else {
            errorMessage = "Nessun ingresso audio collegato."
        }
    }

    func refreshDevices() {
        devices = AudioDeviceList.inputDevices()
    }

    func select(uid: String, channel ch: Int? = nil, persist: Bool = true) {
        guard let dev = devices.first(where: { $0.uid == uid }) else { return }
        selectedUID = uid
        channel = min(ch ?? channel, max(0, dev.inputChannels - 1))
        if persist {
            UserDefaults.standard.set(uid, forKey: "deviceUID")
            UserDefaults.standard.set(channel, forKey: "channel")
            fallbackNote = nil
        }
        wantsRunning = true
        restart()
    }

    func select(channel ch: Int) {
        channel = ch
        suggestedChannel = nil
        channelLoudSince = [:]
        UserDefaults.standard.set(ch, forKey: "channel")
        restart()
    }

    func restart() {
        guard let dev = selectedDevice else { return }
        onRestart?()
        do {
            let info = try input.start(deviceID: dev.id, channel: channel, gateDB: gateDB)
            sampleRate = info.sampleRate
            channelCount = info.channels
            running = true
            errorMessage = nil
        } catch {
            running = false
            errorMessage = error.localizedDescription
        }
        history.removeAll()
        recent.removeAll()
        currentMidi = nil
        currentHz = nil
        lastVoiced = -1
        lastLoud = 0
        now = 0
    }

    func stop() {
        input.stop()
        demoTimer?.invalidate()
        running = false
    }

    // MARK: Demo (voce sintetica, nessun microfono)
    private var demoTimer: Timer?
    private var demoT = 0.0

    func startDemo() {
        devices = [AudioInputDevice(id: 0, uid: "demo", name: "Scarlett 2i2 4th Gen", inputChannels: 4)]
        selectedUID = "demo"
        channelCount = 4
        sampleRate = 48000
        running = true
        demoTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.demoTick() }
        }
    }

    private func demoTick() {
        let hop = 512.0 / 48000
        var frames: [PitchFrame] = []
        var voiced = false
        for _ in 0..<2 {
            demoT += hop
            let m = DemoMode.demoMidi(at: demoT)
            voiced = m != nil
            frames.append(PitchFrame(time: demoT, hz: m.map { Music.hz(fromMidi: $0) }, confidence: m == nil ? 0 : 0.95, rmsDB: m == nil ? -72 : -22))
        }
        handle(frames, peak: voiced ? Float(-14 + 3 * sin(demoT * 7)) : -66)
    }

    /// Canale con voce quando quello scelto è muto (es. microfono collegato all'ingresso 2).
    @Published private(set) var suggestedChannel: Int?
    private var channelLoudSince: [Int: Date] = [:]

    private func trackChannels(_ peaks: [Float]) {
        let selectedQuiet = (peaks.indices.contains(channel) ? peaks[channel] : -100) < -50
        var candidate: Int?
        let loopback = selectedDevice?.isFocusrite == true && peaks.count == 4
        for (c, p) in peaks.enumerated() where c != channel && !(loopback && c >= 2) {
            if p > -40 && selectedQuiet {
                if channelLoudSince[c] == nil { channelLoudSince[c] = Date() }
                if Date().timeIntervalSince(channelLoudSince[c]!) > 0.6 { candidate = c }
            } else {
                channelLoudSince[c] = nil
            }
        }
        if candidate != suggestedChannel { suggestedChannel = candidate }
    }

    /// Nome leggibile del canale (Scarlett: 3–4 sono il loopback del computer).
    func channelName(_ c: Int) -> String {
        if selectedDevice?.isFocusrite == true, channelCount == 4, c >= 2 { return "Canale \(c + 1) · loopback" }
        return "Canale \(c + 1)"
    }

    private func handle(_ frames: [PitchFrame], peak: Float) {
        levelDB = peak
        for f in frames {
            now = f.time
            if f.rmsDB > -60 { lastLoud = f.time }
            if let m = f.midi {
                recent.append(m)
                if recent.count > 5 { recent.removeFirst() }
                lastVoiced = f.time
                let smoothed = recent.sorted()[recent.count / 2]
                currentMidi = smoothed
                currentHz = Music.hz(fromMidi: smoothed)
                history.append(PitchSample(t: f.time, midi: smoothed, confidence: f.confidence))
            } else if f.time - lastVoiced > 0.15 {
                recent.removeAll()
                currentMidi = nil
                currentHz = nil
            }
            frameListener?(f)
        }
        silentFor = now - lastLoud
        if let first = history.first, now - first.t > historySeconds {
            history.removeAll { now - $0.t > historySeconds }
        }
    }
}
