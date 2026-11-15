import Foundation
import VoiceCore

/// Archivio locale dei profili (per il test mensile e il grafico dei progressi).
/// File: ~/Library/Application Support/VoxForge/profili.json
@MainActor
final class ProfileStore: ObservableObject {
    @Published private(set) var profiles: [VoiceProfileResult] = []

    let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("VoxForge", isDirectory: true).appendingPathComponent("profili.json")
    }()

    init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        profiles = (try? dec.decode([VoiceProfileResult].self, from: data)) ?? []
    }

    private var demo = false
    /// Dati d'esempio in memoria (modalità demo): non vengono salvati.
    func useDemo(_ list: [VoiceProfileResult]) { demo = true; profiles = list }

    func add(_ r: VoiceProfileResult) {
        profiles.append(r)
        save()
    }

    func delete(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        save()
    }

    var lastTestDate: Date? { profiles.map(\.date).max() }

    /// Giorni mancanti al prossimo test mensile (nil se nessun test).
    var daysToNextTest: Int? {
        guard let last = lastTestDate,
              let next = Calendar.current.date(byAdding: .month, value: 1, to: last) else { return nil }
        return max(0, Calendar.current.dateComponents([.day], from: Date(), to: next).day ?? 0)
    }

    private func save() {
        guard !demo else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(profiles).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("VoxForge: salvataggio profili fallito: \(error)")
        }
    }
}
