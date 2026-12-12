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
}
