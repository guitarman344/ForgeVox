import Foundation
import VoiceCore

/// Aiutante Python con i due giudici suono per suono (Support/pronuncia/pron_judge.py).
/// Parte una volta, carica i modelli e risponde a una riga JSON per registrazione.
/// Se non parte (Python o modelli mancanti, disco esterno scollegato) l'app resta sul motore base.
@MainActor
final class PronunciationJudge {
    enum Status: Equatable {
        case off, loading
        case ready(phone: Bool, whisper: Bool)
        case unavailable(String)
    }

    /// Configurazione facoltativa: ~/Library/Application Support/ForgeVox/Pronuncia/motore.json
    struct Config: Codable {
        var python: String?
        /// Cartelle "hub" di Hugging Face dove cercare i modelli (oltre a quella predefinita).
        var caches: [String]?
    }

    private(set) var status: Status = .off { didSet { if status != oldValue { onStatus?(status) } } }
    var onStatus: ((Status) -> Void)?

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var pending: [String: CheckedContinuation<Verdict, Never>] = [:]

    static let configURL = PronunciationStore.file.deletingLastPathComponent().appendingPathComponent("motore.json")

    var isReady: Bool { if case .ready = status { return true }; return false }

    private static func resource(_ name: String, _ ext: String, dev: String) -> URL? {
        if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }
        let d = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(dev)
        return FileManager.default.fileExists(atPath: d.path) ? d : nil
    }

    func start() {
        guard status == .off || { if case .unavailable = status { return true }; return false }() else { return }
        let cfg = (try? Data(contentsOf: Self.configURL)).flatMap { try? JSONDecoder().decode(Config.self, from: $0) } ?? Config()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let pythons = [cfg.python, "\(home)/ComfyUI/.venv/bin/python", "/opt/homebrew/bin/python3"].compactMap { $0 }
        guard let python = pythons.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            status = .unavailable("Python non trovato: indica il percorso in motore.json."); return
        }
        guard let script = Self.resource("pron_judge", "py", dev: "Support/pronuncia/pron_judge.py"),
              let dict = PronunciationStore.dictionaryURL else {
            status = .unavailable("Script dell'aiutante mancante."); return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-u", script.path, dict.path]
        var env = ProcessInfo.processInfo.environment
        env["FORGEVOX_HF_CACHES"] = (cfg.caches ?? []).joined(separator: "\n")
        env["TOKENIZERS_PARALLELISM"] = "false"
        env["HF_HUB_OFFLINE"] = "1"                    // mai in rete: solo modelli già scaricati
        p.environment = env
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            Task { @MainActor in self?.receive(d) }
        }
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.ended(p) }
        }
        do { try p.run() } catch {
            status = .unavailable("Non riesco ad avviare l'aiutante: \(error.localizedDescription)"); return
        }
        process = p
        input = inPipe.fileHandleForWriting
        status = .loading
    }

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil; input = nil
        for (_, c) in pending { c.resume(returning: Verdict()) }
        pending.removeAll()
        status = .off
    }

    private func ended(_ p: Process) {
        guard p === process else { return }
        process = nil; input = nil
        for (_, c) in pending { c.resume(returning: Verdict()) }
        pending.removeAll()
        if case .unavailable = status { return }
        status = .unavailable("L'aiutante si è chiuso (modelli non trovati? disco esterno scollegato?).")
    }

    private struct Reply: Decodable {
        let ready: Bool?; let phone: Bool?; let whisper: Bool?; let error: String?
        let id: String?; let findings: [JudgeFinding]?
        struct V: Decodable { let index: Int; let score: Double }
        let verify: [V]?
    }

    /// Risposta dei giudici: errori trovati e verifica delle parole capite diverse dal riconoscitore (nil = Whisper assente).
    struct Verdict { var findings: [JudgeFinding] = []; var verify: [Int: Double]? }

    private func receive(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let r = try? JSONDecoder().decode(Reply.self, from: line) else { continue }
            if let ready = r.ready {
                status = ready ? .ready(phone: r.phone ?? false, whisper: r.whisper ?? false) : .unavailable(r.error ?? "Aiutante non disponibile.")
            } else if let id = r.id, let c = pending.removeValue(forKey: id) {
                c.resume(returning: Verdict(findings: r.findings ?? [], verify: r.verify.map { Dictionary($0.map { ($0.index, $0.score) }, uniquingKeysWith: { a, _ in a }) }))
            }
        }
    }

    /// Errori trovati suono per suono nella registrazione (lista vuota se l'aiutante non c'è o non risponde in 40 s).
    func judge(wav: URL, report: LineReport) async -> Verdict {
        guard isReady, let input else { return Verdict() }
        let id = UUID().uuidString
        struct Request: Encodable { let id: String; let wav: String; let words: [String]; let heard: [String: String?] }
        // parole che il riconoscitore ha capito diverse (o saltato): da far verificare
        var heard: [String: String?] = [:]
        for (i, w) in report.words.enumerated() where w.grade != .good && w.grade != .unknown {
            if w.grade == .missed { heard[String(i)] = .some(nil) }
            else if let h = w.heard, h != w.word.key { heard[String(i)] = h }
        }
        guard var data = try? JSONEncoder().encode(Request(id: id, wav: wav.path, words: report.words.map(\.word.key), heard: heard)) else { return Verdict() }
        data.append(0x0A)
        return await withCheckedContinuation { c in
            pending[id] = c
            do { try input.write(contentsOf: data) } catch {
                pending.removeValue(forKey: id)?.resume(returning: Verdict())
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 40_000_000_000)
                self?.pending.removeValue(forKey: id)?.resume(returning: Verdict())
            }
        }
    }
}
