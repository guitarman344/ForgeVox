import Foundation

/// Cartella dei dati: ~/Library/Application Support/ForgeVox.
/// Al primo avvio dopo il cambio di nome sposta la vecchia cartella ForgeVox, con tutto il contenuto.
enum AppPaths {
    nonisolated static let root: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let new = base.appendingPathComponent("ForgeVox", isDirectory: true)
        let old = base.appendingPathComponent("ForgeVox", isDirectory: true)
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) {
            try? fm.moveItem(at: old, to: new)
        }
        return new
    }()

    /// Python riservato agli aiutanti di ForgeVox, creato da scripts/crea-ambiente-python.sh.
    nonisolated static let python: String = root.appendingPathComponent("python/bin/python").path

    /// Cartella del progetto, ricavata da dove è stato compilato questo file (solo sul Mac di sviluppo).
    nonisolated static let projectRoot: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// File di supporto: prima dentro l'app (build/ForgeVox.app), poi nella cartella del progetto
    /// (lanciata da Xcode o con `swift run`), infine nella cartella corrente.
    nonisolated static func resource(_ name: String, _ ext: String, dev: String) -> URL? {
        if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }
        let fm = FileManager.default
        for base in [projectRoot, URL(fileURLWithPath: fm.currentDirectoryPath)] {
            let d = base.appendingPathComponent(dev)
            if fm.fileExists(atPath: d.path) { return d }
        }
        return nil
    }
}
