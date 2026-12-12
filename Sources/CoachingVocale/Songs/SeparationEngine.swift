import AVFoundation
import Foundation
import VoiceCore

/// Conversioni audio per la separazione: qualunque file → WAV 44,1 kHz stereo; WAV → AAC.
enum AudioTranscoder {
    static func toWav(_ src: URL, _ dst: URL, sampleRate: Double = 44100) throws {
        let inFile = try AVAudioFile(forReading: src)
        let inFmt = inFile.processingFormat
        guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false),
              let conv = AVAudioConverter(from: inFmt, to: outFmt) else { throw CocoaError(.fileReadUnknown) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let outFile = try AVAudioFile(forWriting: dst, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: 32768),
              let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: 32768) else { throw CocoaError(.fileReadUnknown) }
        var ended = false
        while true {
            var err: NSError?
            let status = conv.convert(to: outBuf, error: &err) { _, outStatus in
                if ended { outStatus.pointee = .endOfStream; return nil }
                do { try inFile.read(into: inBuf) } catch { inBuf.frameLength = 0 }
                if inBuf.frameLength == 0 { ended = true; outStatus.pointee = .endOfStream; return nil }
                outStatus.pointee = .haveData
                return inBuf
            }
            if let err { throw err }
            if outBuf.frameLength > 0 { try outFile.write(from: outBuf) }
            if status == .endOfStream || status == .error { break }
        }
    }

    static func toM4A(_ src: URL, _ dst: URL) throws {
        let inFile = try AVAudioFile(forReading: src)
        let fmt = inFile.processingFormat
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: fmt.sampleRate,
                                       AVNumberOfChannelsKey: Int(fmt.channelCount), AVEncoderBitRateKey: 192_000]
        let outFile = try AVAudioFile(forWriting: dst, settings: settings, commonFormat: fmt.commonFormat, interleaved: fmt.isInterleaved)
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 65536) else { throw CocoaError(.fileWriteUnknown) }
        while inFile.framePosition < inFile.length {
            try inFile.read(into: buf)
            if buf.frameLength == 0 { break }
            try outFile.write(from: buf)
        }
    }
}

/// Separazione di voce e base da un file dell'utente (Hybrid Demucs in un aiutante Python locale).
/// Niente viene inviato in rete: l'app lavora solo sul file scelto, e le tracce restano nella cartella di ForgeVox.
@MainActor
final class SeparationEngine: ObservableObject {
    enum State: Equatable {
        case idle
        case preparing
        case separating(Double)
        case saving
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var currentTitle = ""
    private var process: Process?
    private var buffer = Data()
    private var workDir: URL?
    private var note: String?
    var demo = false

    static let weights: URL = PronunciationStore.file.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("modelli/hdemucs_high_trained.pt")

    var busy: Bool { switch state { case .preparing, .separating, .saving: return true; default: return false } }

    /// Motivo per cui la separazione non è disponibile (nil = pronta).
    var unavailable: String? {
        if !FileManager.default.fileExists(atPath: Self.weights.path) { return "Manca il modello di separazione (modelli/hdemucs_high_trained.pt)." }
        if python == nil { return "Python non trovato: indica il percorso in Pronuncia/motore.json." }
        if script == nil { return "Script di separazione mancante." }
        return nil
    }

    private var python: String? {
        let cfg = (try? Data(contentsOf: PronunciationJudge.configURL)).flatMap { try? JSONDecoder().decode(PronunciationJudge.Config.self, from: $0) }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [cfg?.python, "\(home)/ComfyUI/.venv/bin/python"].compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private var script: URL? {
        if let u = Bundle.main.url(forResource: "separate", withExtension: "py") { return u }
        let d = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Support/karaoke/separate.py")
        return FileManager.default.fileExists(atPath: d.path) ? d : nil
    }

    /// Separa `file` e, alla fine, consegna le due tracce (base e voce, in AAC) a `done`.
    func start(file: URL, title: String, done: @escaping (_ base: URL, _ voce: URL, _ title: String) -> Void) {
        guard !busy, !demo else { return }
        if let why = unavailable { state = .failed(why); return }
        guard let python, let script else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("forgevox-separa-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        workDir = dir
        currentTitle = title
        state = .preparing
        buffer = Data(); note = nil
        let wav = dir.appendingPathComponent("ingresso.wav")
        Task.detached(priority: .userInitiated) {
            do { try AudioTranscoder.toWav(file, wav) } catch {
                await MainActor.run { self.fail("Non riesco a leggere il file audio: \(error.localizedDescription)") }
                return
            }
            await MainActor.run { self.launch(python: python, script: script, wav: wav, dir: dir, title: title, done: done) }
        }
    }

    private func launch(python: String, script: URL, wav: URL, dir: URL, title: String, done: @escaping (URL, URL, String) -> Void) {
        guard state == .preparing else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-u", script.path, Self.weights.path, wav.path, dir.path]
        var env = ProcessInfo.processInfo.environment
        env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            Task { @MainActor in self?.receive(d) }
        }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in self?.finished(proc, dir: dir, title: title, done: done) }
        }
        do { try p.run() } catch { fail("Non riesco ad avviare la separazione: \(error.localizedDescription)"); return }
        process = p
        state = .separating(0)
    }

    private struct Line: Decodable { let progress: Double?; let error: String?; let done: Bool? }

    private func receive(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let l = try? JSONDecoder().decode(Line.self, from: line) else { continue }
            if let pr = l.progress, case .separating = state { state = .separating(pr) }
            if let e = l.error { note = e }
        }
    }

    private func finished(_ p: Process, dir: URL, title: String, done: @escaping (URL, URL, String) -> Void) {
        guard p === process else { return }
        process = nil
        let voceWav = dir.appendingPathComponent("voce.wav"), baseWav = dir.appendingPathComponent("base.wav")
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: voceWav.path), FileManager.default.fileExists(atPath: baseWav.path) else {
            fail(note.map { "Separazione non riuscita: \($0)" } ?? "Separazione non riuscita.")
            return
        }
        state = .saving
        Task.detached(priority: .userInitiated) {
            let voce = dir.appendingPathComponent("voce.m4a"), base = dir.appendingPathComponent("base.m4a")
            do {
                try AudioTranscoder.toM4A(voceWav, voce)
                try AudioTranscoder.toM4A(baseWav, base)
            } catch {
                await MainActor.run { self.fail("Non riesco a salvare le tracce: \(error.localizedDescription)") }
                return
            }
            await MainActor.run {
                done(base, voce, title)
                self.state = .idle
                // la cartella temporanea si svuota dopo che la libreria ha copiato i file
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { try? FileManager.default.removeItem(at: dir) }
            }
        }
    }

    private func fail(_ msg: String) {
        state = .failed(msg)
        if let d = workDir { try? FileManager.default.removeItem(at: d) }
        workDir = nil
    }

    func cancel() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
        if let d = workDir { try? FileManager.default.removeItem(at: d) }
        workDir = nil
        state = .idle
    }

    func clearError() { if case .failed = state { state = .idle } }

    func showDemo(progress: Double, title: String) { demo = true; currentTitle = title; state = .separating(progress) }
}
