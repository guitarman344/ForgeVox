import Foundation

// MARK: - Fonemi (alfabeto ARPAbet di CMUdict) e IPA

/// Un fonema dell'inglese americano (ARPAbet), con l'accento per le vocali (0, 1, 2).
public struct Phone: Hashable, Codable, CustomStringConvertible {
    public let symbol: String
    public let stress: Int?
    public init(_ symbol: String, stress: Int? = nil) { self.symbol = symbol; self.stress = stress }

    /// Da "AH0", "TH"…
    public init?(arpabet s: String) {
        guard let f = s.first, f.isLetter else { return nil }
        if let last = s.last, let d = last.wholeNumberValue {
            symbol = String(s.dropLast()); stress = d
        } else { symbol = s; stress = nil }
        guard Phone.ipaMap[symbol] != nil else { return nil }
    }

    public static let vowels: Set<String> = ["AA", "AE", "AH", "AO", "AW", "AY", "EH", "ER", "EY", "IH", "IY", "OW", "OY", "UH", "UW"]
    public var isVowel: Bool { Phone.vowels.contains(symbol) }
    public var description: String { symbol + (stress.map(String.init) ?? "") }

    static let ipaMap: [String: String] = [
        "AA": "ɑː", "AE": "æ", "AH": "ʌ", "AO": "ɔː", "AW": "aʊ", "AY": "aɪ", "EH": "ɛ", "ER": "ɝ", "EY": "eɪ",
        "IH": "ɪ", "IY": "iː", "OW": "oʊ", "OY": "ɔɪ", "UH": "ʊ", "UW": "uː",
        "B": "b", "CH": "tʃ", "D": "d", "DH": "ð", "F": "f", "G": "ɡ", "HH": "h", "JH": "dʒ", "K": "k", "L": "l",
        "M": "m", "N": "n", "NG": "ŋ", "P": "p", "R": "ɹ", "S": "s", "SH": "ʃ", "T": "t", "TH": "θ", "V": "v",
        "W": "w", "Y": "j", "Z": "z", "ZH": "ʒ",
    ]

    public var ipa: String {
        if symbol == "AH" && stress == 0 { return "ə" }
        if symbol == "ER" && stress == 0 { return "ɚ" }
        return Phone.ipaMap[symbol] ?? "?"
    }
}

public struct Pronunciation: Hashable, Codable {
    public let phones: [Phone]
    public init(_ phones: [Phone]) { self.phones = phones }
    public init?(arpabet: String) {
        let p = arpabet.split(separator: " ").compactMap { Phone(arpabet: String($0)) }
        guard !p.isEmpty else { return nil }
        phones = p
    }

    public var vowelCount: Int { phones.filter(\.isVowel).count }

    /// Trascrizione IPA con l'accento principale (ˈ) prima della sillaba accentata.
    public var ipa: String {
        var out = ""
        let stressIdx = vowelCount > 1 ? phones.firstIndex { $0.stress == 1 } : nil
        var mark: Int?
        if let si = stressIdx {
            // l'accento va prima delle consonanti che aprono la sillaba (al massimo due)
            var j = si
            while j > 0, !phones[j - 1].isVowel, si - j < 2 { j -= 1 }
            if j > 0, !phones[j].isVowel, j < si, si - j == 2, !Pronunciation.onsetPair(phones[j].symbol, phones[j + 1].symbol) { j += 1 }
            mark = j
        }
        for (i, p) in phones.enumerated() {
            if i == mark { out += "ˈ" }
            out += p.ipa
        }
        return out
    }

    static func onsetPair(_ a: String, _ b: String) -> Bool {
        let second: Set<String> = ["L", "R", "W", "Y"]
        return (a == "S" && ["P", "T", "K", "M", "N", "L", "W"].contains(b)) || (["P", "B", "T", "D", "K", "G", "F", "TH", "SH"].contains(a) && second.contains(b))
    }
}

// MARK: - Dizionario

/// Dizionario di pronuncia (formato CMUdict: "parola  F1 F2 …", varianti "parola(2) …").
public final class Lexicon: @unchecked Sendable {
    private var map: [String: [Pronunciation]] = [:]
    public var count: Int { map.count }

    public init(text: String) {
        map.reserveCapacity(140_000)
        text.enumerateLines { line, _ in
            guard let f = line.first, f != ";", f != "#" else { return }
            let body = line.split(separator: "#", maxSplits: 1)[0]
            guard let sp = body.firstIndex(of: " ") else { return }
            var word = String(body[..<sp]).lowercased()
            if let par = word.firstIndex(of: "(") { word = String(word[..<par]) }
            guard let p = Pronunciation(arpabet: String(body[sp...]).trimmingCharacters(in: .whitespaces)) else { return }
            self.map[word, default: []].append(p)
        }
    }

    public init(entries: [String: [String]]) {
        for (w, ps) in entries { map[w.lowercased()] = ps.compactMap { Pronunciation(arpabet: $0) } }
    }

    /// Pronunce di una parola (già normalizzata con `Lyrics.normalize`). Prova anche le forme "singin'" → "singing".
    public func lookup(_ word: String) -> [Pronunciation] {
        let w = word.lowercased()
        if let p = map[w] { return p }
        if w.hasSuffix("in'"), let p = map[String(w.dropLast()) + "g"] { return p }
        if w.hasSuffix("'s"), let base = map[String(w.dropLast(2))]?.first {
            let last = base.phones.last?.symbol ?? ""
            let add: [Phone] = ["S", "Z", "SH", "ZH", "CH", "JH"].contains(last) ? [Phone("IH", stress: 0), Phone("Z")]
                : ["P", "T", "K", "F", "TH"].contains(last) ? [Phone("S")] : [Phone("Z")]
            return [Pronunciation(base.phones + add)]
        }
        return []
    }
}

// MARK: - Testo

public struct LyricWord: Hashable, Codable {
    /// Come appare nel testo (con la punteggiatura attaccata).
    public let display: String
    /// Forma normalizzata per il dizionario ("" se non è una parola).
    public let key: String
}

public enum Lyrics {
    /// Minuscole, apostrofi dritti, senza punteggiatura ai bordi.
    public static func normalize(_ s: String) -> String {
        var t = s.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
        let edge = CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: "'"))
        t = t.trimmingCharacters(in: edge)
        // apostrofi iniziali ('cause) restano; quelli finali solo per "-in'"
        while t.hasSuffix("'") && !t.hasSuffix("in'") { t.removeLast() }
        while t.hasPrefix("'") && t.count > 1 && !["'cause", "'til", "'em", "'round", "'bout"].contains(t) { t.removeFirst() }
        return t.allSatisfy { $0.isLetter || $0 == "'" || $0 == "-" } ? t : ""
    }

    public static func words(_ line: String) -> [LyricWord] {
        line.split(whereSeparator: { $0.isWhitespace }).flatMap { chunk -> [LyricWord] in
            let s = String(chunk)
            // parole unite da trattino: "heart-shaped" → due parole per il dizionario
            if s.contains("-") && !s.hasPrefix("-") {
                let parts = s.split(separator: "-").map(String.init).filter { !$0.isEmpty }
                if parts.count > 1 { return parts.enumerated().map { LyricWord(display: $0.offset < parts.count - 1 ? $0.element + "-" : $0.element, key: normalize($0.element)) } }
            }
            return [LyricWord(display: s, key: normalize(s))]
        }
    }

    /// Righe non vuote, senza le indicazioni tra parentesi quadre ([Chorus]).
    public static func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !($0.hasPrefix("[") && $0.hasSuffix("]")) }
    }
}

// MARK: - Errori tipici degli italiani

public enum Pitfall: String, Codable, CaseIterable, Hashable {
    case th            // θ ð → t d
    case h             // h muta
    case shortLong     // ship/sheep, full/fool
    case schwa         // vocale neutra letta come scritta
    case ae            // bad/bed
    case strut         // ʌ letto u/o (love, but)
    case r             // r arrotolata
    case addedVowel    // "I'm-a"
    case finalConsonant // consonanti finali cadute (world → worl)
    case ng            // sing-g
    case silent        // lettere mute lette (know, light)
    case voicing       // s sonora finale (is, was)
    case ed            // -ed senza vocale (walked)

    public var title: String {
        switch self {
        case .th: return "TH"
        case .h: return "H aspirata"
        case .shortLong: return "Vocale breve o lunga"
        case .schwa: return "Vocale neutra (schwa)"
        case .ae: return "A aperta /æ/"
        case .strut: return "Vocale /ʌ/"
        case .r: return "R inglese"
        case .addedVowel: return "Vocale aggiunta in fondo"
        case .finalConsonant: return "Consonante finale"
        case .ng: return "NG finale"
        case .silent: return "Lettera muta"
        case .voicing: return "S sonora"
        case .ed: return "Finale -ed"
        }
    }

    /// Peso nell'analisi preventiva (1 = lieve, 3 = forte).
    public var weight: Int {
        switch self {
        case .th, .h, .silent: return 3
        case .shortLong, .addedVowel, .ae, .strut, .schwa, .finalConsonant, .ed: return 2
        case .r, .ng, .voicing: return 1
        }
    }

    /// In modalità canto conta meno (le vocali si modificano per stile e altezza).
    public var relaxedWhenSung: Bool { [.shortLong, .schwa, .ae, .strut, .r, .voicing].contains(self) }
}

/// Un punto delicato in una parola, con il consiglio.
public struct PitfallSpot: Hashable, Codable {
    public let kind: Pitfall
    public let tip: String
}

public enum PitfallAnalyzer {
    static let functionWords: Set<String> = ["a", "an", "the", "of", "to", "and", "for", "from", "at", "as", "but", "can", "was", "were", "your", "you're", "that", "them", "than", "some"]

    /// Punti delicati di una parola per chi parla italiano, dalla pronuncia e dall'ortografia.
    public static func analyze(word: String, pron: Pronunciation) -> [PitfallSpot] {
        let ph = pron.phones
        let sy = ph.map(\.symbol)
        let w = word.lowercased()
        var out: [PitfallSpot] = []
        func add(_ k: Pitfall, _ tip: String) { if !out.contains(where: { $0.kind == k }) { out.append(PitfallSpot(kind: k, tip: tip)) } }

        if sy.contains("TH") { add(.th, "TH sorda /θ/: punta della lingua tra i denti e soffia, senza voce. Non è una T né una S (\"think\" non è \"tink\").") }
        if sy.contains("DH") { add(.th, "TH sonora /ð/: lingua tra i denti, con la voce. Non è una D (\"the\" non è \"de\").") }
        if sy.contains("HH") && !w.hasPrefix("wh") { add(.h, "H aspirata: un soffio udibile prima della vocale, come quando appanni un vetro. Se la salti, \"heart\" diventa \"art\".") }
        if sy.contains("IH") && w != "the" { add(.shortLong, "I breve /ɪ/: rilassata e corta, a metà tra i ed e. Se la allunghi \"ship\" diventa \"sheep\".") }
        if sy.contains("IY") && ph.contains(where: { $0.symbol == "IY" && $0.stress == 1 }) { add(.shortLong, "I lunga /iː/: tesa e lunga, labbra un po' tirate come in un sorriso.") }
        if sy.contains("UH") { add(.shortLong, "U breve /ʊ/: corta e rilassata, labbra poco arrotondate (\"full\", non \"fool\").") }
        if sy.contains("UW") && ph.contains(where: { $0.symbol == "UW" && $0.stress == 1 }) && (w.contains("oo") || w.contains("ue") || w.contains("ew")) {
            add(.shortLong, "U lunga /uː/: piena e lunga, labbra arrotondate (\"fool\", non \"full\").")
        }
        if sy.contains("AE") { add(.ae, "A aperta /æ/: bocca aperta come per la A ma lingua in avanti come per la E. Se la chiudi, \"bad\" diventa \"bed\".") }
        if let i = ph.firstIndex(where: { $0.symbol == "AH" && ($0.stress ?? 0) >= 1 }), i >= 0,
           w.contains("u") || w.contains("o") {
            add(.strut, "Vocale /ʌ/: una a breve e centrale, bocca poco aperta. Non leggere la lettera: \"love\" non è \"lov\" con la o, \"but\" non ha la u.")
        }
        let weak = ph.contains { ($0.symbol == "AH" || $0.symbol == "ER") && $0.stress == 0 }
        if weak && (pron.vowelCount > 1 || functionWords.contains(w)) {
            add(.schwa, "Vocale neutra /ə/ nella sillaba debole: bocca rilassata, suono breve e indistinto. Non leggerla come è scritta.")
        }
        if sy.contains("R") || sy.contains("ER") { add(.r, "R inglese /ɹ/: lingua arretrata che non tocca il palato, nessuna vibrazione. Non arrotolarla.") }
        if let last = ph.last, !last.isVowel {
            let tail = Array(sy.reversed().prefix { !Phone.vowels.contains($0) })
            if ["P", "B", "T", "D", "K", "G", "M", "N", "NG", "CH", "JH", "Z", "V", "DH"].contains(last.symbol) || tail.count >= 2 {
                add(.addedVowel, "Finisce in consonante: chiudi netto, senza aggiungere una vocale (\"I'm\", non \"I'm-a\"; \"big\", non \"bigga\").")
            }
            if tail.count >= 2 { add(.finalConsonant, "Gruppo di consonanti finale (\(tail.reversed().map { Phone($0).ipa }.joined())): pronunciale tutte, l'ultima compresa.") }
        }
        if sy.last == "NG" || (sy.count >= 2 && sy[sy.count - 2] == "NG" && w.hasSuffix("s")) { add(.ng, "NG /ŋ/ in fondo: suono nasale nella gola, senza far sentire la G (\"sing\", non \"sing-g\").") }
        if silentLetter(w) { add(.silent, "C'è una lettera muta: \(silentHint(w)). Leggi la pronuncia, non l'ortografia.") }
        if sy.last == "Z" && w.hasSuffix("s") && pron.vowelCount >= 1 { add(.voicing, "La S finale qui è sonora /z/, come la S di \"rosa\".") }
        if w.hasSuffix("ed") && w.count > 3, let lastV = ph.lastIndex(where: \.isVowel), lastV < ph.count - 1,
           ["T", "D"].contains(sy.last ?? ""), !(sy.count >= 2 && ["IH", "AH"].contains(sy[sy.count - 2])) {
            add(.ed, "Il finale -ed qui non ha vocale: si dice /\(sy.last == "T" ? "t" : "d")/ attaccato alla parola.")
        }
        return out
    }

    static func silentLetter(_ w: String) -> Bool { !silentHint(w).isEmpty }

    static func silentHint(_ w: String) -> String {
        if w.hasPrefix("kn") { return "la K iniziale di \"kn\" non si pronuncia" }
        if w.hasPrefix("wr") { return "la W di \"wr\" non si pronuncia" }
        if w.hasSuffix("mb") { return "la B finale dopo la M non si pronuncia" }
        if w.contains("igh") || w.hasSuffix("ough") || w.contains("aught") || w.contains("eigh") { return "\"gh\" non si pronuncia" }
        if w.contains("alk") || w.contains("olk") || w.hasSuffix("alm") || w.contains("ould") { return "la L non si pronuncia" }
        if w.contains("stle") || w.hasSuffix("sten") { return "la T non si pronuncia" }
        if w.hasPrefix("hour") || w.hasPrefix("honest") || w.hasPrefix("honou") { return "la H iniziale qui è muta" }
        if w.hasSuffix("gn") { return "la G di \"gn\" finale non si pronuncia" }
        return ""
    }
}

// MARK: - Valutazione dopo il riconoscimento

/// Una parola riconosciuta dal riconoscimento vocale.
public struct HeardWord: Hashable, Codable {
    public let text: String
    public let start: Double
    public let duration: Double
    public let confidence: Double
    /// Altre letture possibili del riconoscitore (se le fornisce).
    public let alternatives: [String]
    public init(text: String, start: Double = 0, duration: Double = 0, confidence: Double = 1, alternatives: [String] = []) {
        self.text = text; self.start = start; self.duration = duration; self.confidence = confidence; self.alternatives = alternatives
    }
}

public struct WordResult: Hashable, Codable {
    public enum Grade: String, Codable { case good, unclear, wrong, missed, unknown }
    public let word: LyricWord
    public let grade: Grade
    /// Quello che ha capito il riconoscitore (nil = niente).
    public let heard: String?
    /// Errori riconosciuti con la spiegazione.
    public let issues: [Issue]
    public struct Issue: Hashable, Codable {
        public let kind: Pitfall?
        public let text: String
    }
}

public struct LineReport: Hashable, Codable {
    public let words: [WordResult]
    public let heardText: String
    public let score: Int
    public let sung: Bool
}

public enum PronunciationScorer {
    /// Costo di sostituzione tra due fonemi (0 uguali, 1 molto diversi).
    static func subCost(_ a: Phone, _ b: Phone) -> Double {
        if a.symbol == b.symbol { return 0 }
        let pairs: [Set<String>] = [["IH", "IY"], ["UH", "UW"], ["AE", "EH"], ["AH", "AA"], ["AH", "AO"], ["AH", "UH"], ["AA", "AO"], ["EH", "EY"], ["OW", "AO"],
                                    ["TH", "T"], ["TH", "F"], ["TH", "S"], ["DH", "D"], ["DH", "Z"], ["DH", "V"], ["S", "Z"], ["T", "D"], ["P", "B"], ["K", "G"],
                                    ["F", "V"], ["N", "NG"], ["SH", "ZH"], ["CH", "JH"], ["M", "N"], ["ER", "R"], ["AH", "ER"], ["AH", "IH"]]
        if pairs.contains([a.symbol, b.symbol]) { return 0.35 }
        if a.isVowel == b.isVowel { return a.isVowel ? 0.6 : 0.75 }
        return 1.2
    }

    public enum Op: Equatable { case match(Int, Int), sub(Int, Int), del(Int), ins(Int, Int) }   // ins(dopo indice atteso, indice sentito)

    /// Allineamento dei fonemi (programmazione dinamica).
    public static func align(_ a: [Phone], _ b: [Phone]) -> (cost: Double, ops: [Op]) {
        let n = a.count, m = b.count
        func del(_ p: Phone) -> Double { p.symbol == "HH" ? 0.45 : (p.isVowel ? 0.7 : 0.8) }
        func ins(_ p: Phone) -> Double { p.symbol == "AH" || p.symbol == "G" ? 0.5 : (p.isVowel ? 0.7 : 0.8) }
        var d = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1)
        for i in 1...max(1, n) where i <= n { d[i][0] = d[i - 1][0] + del(a[i - 1]) }
        for j in 1...max(1, m) where j <= m { d[0][j] = d[0][j - 1] + ins(b[j - 1]) }
        if n > 0 && m > 0 {
            for i in 1...n { for j in 1...m {
                d[i][j] = min(d[i - 1][j - 1] + subCost(a[i - 1], b[j - 1]), d[i - 1][j] + del(a[i - 1]), d[i][j - 1] + ins(b[j - 1]))
            } }
        }
        var ops: [Op] = []
        var i = n, j = m
        while i > 0 || j > 0 {
            if i > 0 && j > 0 && abs(d[i][j] - (d[i - 1][j - 1] + subCost(a[i - 1], b[j - 1]))) < 1e-9 {
                ops.append(a[i - 1].symbol == b[j - 1].symbol ? .match(i - 1, j - 1) : .sub(i - 1, j - 1)); i -= 1; j -= 1
            } else if i > 0 && abs(d[i][j] - (d[i - 1][j] + del(a[i - 1]))) < 1e-9 {
                ops.append(.del(i - 1)); i -= 1
            } else {
                ops.append(.ins(i - 1, j - 1)); j -= 1
            }
        }
        return (d[n][m], ops.reversed())
    }

    /// Cosa è cambiato tra la parola attesa e quella sentita, in termini di errori tipici.
    public static func diagnose(expected e: Pronunciation, heard h: Pronunciation, heardWord: String, sung: Bool) -> [WordResult.Issue] {
        let (_, ops) = align(e.phones, h.phones)
        var out: [WordResult.Issue] = []
        func add(_ k: Pitfall?, _ t: String) { if !out.contains(where: { $0.kind == k && k != nil }) { out.append(.init(kind: k, text: t)) } }
        let a = e.phones, b = h.phones
        let lastCons = a.lastIndex { !$0.isVowel }
        for op in ops {
            switch op {
            case .sub(let i, let j):
                let x = a[i].symbol, y = b[j].symbol
                switch (x, y) {
                case ("TH", _): add(.th, "Il TH /θ/ è uscito come /\(b[j].ipa)/: lingua tra i denti e soffia.")
                case ("DH", _): add(.th, "Il TH /ð/ è uscito come /\(b[j].ipa)/: lingua tra i denti, con la voce.")
                case ("IH", "IY"): add(.shortLong, "La /ɪ/ è diventata lunga /iː/: tienila corta e rilassata.")
                case ("IY", "IH"): add(.shortLong, "La /iː/ è diventata corta /ɪ/: allungala e tendila.")
                case ("UH", "UW"): add(.shortLong, "La /ʊ/ è diventata lunga /uː/: più corta e rilassata.")
                case ("UW", "UH"): add(.shortLong, "La /uː/ è diventata corta /ʊ/: più lunga e arrotondata.")
                case ("AE", "EH"), ("AE", "EY"): add(.ae, "La /æ/ è uscita come /ɛ/: apri di più la bocca.")
                case ("AH", _) where (a[i].stress ?? 0) >= 1 && ["UW", "UH", "AO", "OW"].contains(y):
                    add(.strut, "La /ʌ/ è uscita come /\(b[j].ipa)/: è una a breve e centrale, non leggere la lettera.")
                case ("AH", _) where a[i].stress == 0: add(.schwa, "La vocale debole è uscita piena /\(b[j].ipa)/: rilassala in /ə/.")
                case ("Z", "S") where i == a.count - 1: add(.voicing, "La S finale è uscita sorda: qui è sonora /z/.")
                default: add(nil, "Si sente /\(b[j].ipa)/ al posto di /\(a[i].ipa)/.")
                }
            case .del(let i):
                let x = a[i].symbol
                if x == "HH" { add(.h, "Manca la H aspirata: soffia prima della vocale.") }
                else if x == "TH" || x == "DH" { add(.th, "Il TH è sparito: lingua tra i denti.") }
                else if let lc = lastCons, i >= lc - 1, !a[i].isVowel, i > (a.lastIndex(where: \.isVowel) ?? 0) {
                    add(.finalConsonant, "Si perde la consonante finale /\(a[i].ipa)/: chiudila bene.")
                } else { add(nil, "Manca il suono /\(a[i].ipa)/.") }
            case .ins(let i, let j):
                if i == a.count - 1, b[j].isVowel, !(a.last?.isVowel ?? true) { add(.addedVowel, "Hai aggiunto una vocale dopo l'ultima consonante: chiudi netto.") }
                else if b[j].symbol == "G", i >= 0, a[i].symbol == "NG" { add(.ng, "Si sente la G dopo /ŋ/: resta sul suono nasale.") }
                else if b[j].symbol == "HH" { add(.h, "C'è una H aspirata in più.") }
                else { add(nil, "C'è un suono in più: /\(b[j].ipa)/.") }
            case .match: break
            }
        }
        if out.isEmpty { add(nil, "È stata capita come \"\(heardWord)\".") }
        if sung { out = out.filter { !($0.kind?.relaxedWhenSung ?? false) } + out.filter { $0.kind?.relaxedWhenSung ?? false } }
        return out
    }

    /// Parola sentita troppo diversa per una diagnosi suono per suono: una consonante scambiata con una
    /// non imparentata (heart → but) o una distanza complessiva molto grande.
    static func unrelated(_ e: Pronunciation, _ h: Pronunciation) -> Bool {
        let (cost, ops) = align(e.phones, h.phones)
        if cost / Double(max(e.phones.count, h.phones.count)) > 0.75 { return true }
        return ops.contains {
            if case .sub(let i, let j) = $0 { return !e.phones[i].isVowel && !h.phones[j].isVowel && subCost(e.phones[i], h.phones[j]) >= 0.75 }
            return false
        }
    }

    static let fillers: Set<String> = ["a", "uh", "ah", "eh", "huh", "er", "um", "oh"]

    /// Confronta il testo atteso con quello riconosciuto.
    /// `sung`: in canto le vocali modificate per stile (ship→sheep, I→Ah) pesano meno.
    public static func score(expected: [LyricWord], heard: [HeardWord], lexicon: Lexicon, sung: Bool) -> LineReport {
        let exp = expected.filter { !$0.key.isEmpty }
        let hw = heard.map { HeardWord(text: Lyrics.normalize($0.text), start: $0.start, duration: $0.duration, confidence: $0.confidence, alternatives: $0.alternatives.map(Lyrics.normalize)) }
            .filter { !$0.text.isEmpty }
        func pron(_ w: String) -> Pronunciation? { lexicon.lookup(w).first }
        func wordCost(_ e: String, _ h: String) -> Double {
            if e == h { return 0 }
            let pe = lexicon.lookup(e), ph = lexicon.lookup(h)
            if pe.isEmpty || ph.isEmpty { return 1.2 }
            var best = Double.infinity
            for x in pe { for y in ph {
                let c = align(x.phones, y.phones).cost / Double(max(x.phones.count, y.phones.count))
                best = min(best, c)
            } }
            return min(1.6, best * 1.6)
        }
        // allineamento delle parole
        let n = exp.count, m = hw.count
        let skipE = 1.0, skipH = 0.7
        var d = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1)
        var cost = [[Double]](repeating: [Double](repeating: 0, count: m), count: n)
        for i in 0..<n { for j in 0..<m { cost[i][j] = wordCost(exp[i].key, hw[j].text) } }
        for i in 0...n { d[i][0] = Double(i) * skipE }
        for j in 0...m { d[0][j] = Double(j) * skipH }
        if n > 0 && m > 0 {
            for i in 1...n { for j in 1...m {
                d[i][j] = min(d[i - 1][j - 1] + cost[i - 1][j - 1], d[i - 1][j] + skipE, d[i][j - 1] + skipH)
            } }
        }
        var match = [Int?](repeating: nil, count: n)
        var extra: [Int: [Int]] = [:]          // parole sentite in più dopo la parola attesa i
        var i = n, j = m
        while i > 0 || j > 0 {
            if i > 0 && j > 0 && abs(d[i][j] - (d[i - 1][j - 1] + cost[i - 1][j - 1])) < 1e-9 { match[i - 1] = j - 1; i -= 1; j -= 1 }
            else if i > 0 && abs(d[i][j] - (d[i - 1][j] + skipE)) < 1e-9 { i -= 1 }
            else { extra[i - 1, default: []].append(j - 1); j -= 1 }
        }

        var results: [WordResult] = []
        for (k, e) in exp.enumerated() {
            guard let pe = pron(e.key) else {
                results.append(WordResult(word: e, grade: match[k] == nil ? .missed : .unknown, heard: match[k].map { hw[$0].text }, issues: []))
                continue
            }
            var issues: [WordResult.Issue] = []
            var grade: WordResult.Grade
            var heardText: String?
            if let jj = match[k] {
                let h = hw[jj]
                heardText = h.text
                if h.text == e.key || lexicon.lookup(h.text).contains(where: { $0.phones.map(\.symbol) == pe.phones.map(\.symbol) }) {
                    grade = h.confidence < 0.4 ? .unclear : .good
                    if grade == .unclear { issues.append(.init(kind: nil, text: "Capita, ma con poca sicurezza: articola un po' di più.")) }
                } else if h.alternatives.contains(e.key) {
                    grade = .unclear
                    issues = [.init(kind: nil, text: "Capita a metà: il riconoscitore esitava tra \"\(h.text)\" e \"\(e.key)\".")]
                } else if let ph = lexicon.lookup(h.text).min(by: { align(pe.phones, $0.phones).cost < align(pe.phones, $1.phones).cost }),
                          unrelated(pe, ph) {
                    // parola molto diversa: nessuna diagnosi suono per suono, sarebbe inventata
                    grade = .wrong
                    issues = [.init(kind: nil, text: "È stata capita come \"\(h.text)\", una parola molto diversa: ripetila lentamente, sillaba per sillaba, poi a tempo.")]
                } else if let ph = lexicon.lookup(h.text).min(by: { align(pe.phones, $0.phones).cost < align(pe.phones, $1.phones).cost }) {
                    issues = diagnose(expected: pe, heard: ph, heardWord: h.text, sung: sung)
                    let strong = issues.contains { ($0.kind?.weight ?? 2) >= 2 && !(sung && ($0.kind?.relaxedWhenSung ?? false)) }
                    grade = strong ? .wrong : .unclear
                    if sung && !strong { issues.insert(.init(kind: nil, text: "In canto questa variante si accetta."), at: 0) }
                } else {
                    grade = .wrong
                    issues = [.init(kind: nil, text: "È stata capita come \"\(h.text)\".")]
                }
            } else {
                grade = .missed
                issues = [.init(kind: nil, text: "Non è stata riconosciuta: forse è stata inghiottita o coperta.")]
            }
            // parole in più subito dopo: vocale aggiunta ("I'm a") se la parola finisce in consonante
            if let ex = extra[k], ex.contains(where: { fillers.contains(hw[$0].text) }), let last = pe.phones.last, !last.isVowel {
                issues.append(.init(kind: .addedVowel, text: "Dopo \"\(e.display)\" si sente una vocale in più: chiudi sulla consonante."))
                if grade == .good { grade = .unclear }
            }
            results.append(WordResult(word: e, grade: grade, heard: heardText, issues: issues))
        }
        let scored = results.filter { $0.grade != .unknown }
        let pts = scored.reduce(0.0) { acc, r in acc + (r.grade == .good ? 1 : r.grade == .unclear ? 0.6 : 0) }
        let score = scored.isEmpty ? 0 : Int((100 * pts / Double(scored.count)).rounded())
        return LineReport(words: results, heardText: hw.map(\.text).joined(separator: " "), score: score, sung: sung)
    }

    /// Errori più frequenti su più righe, dal più comune.
    public static func summary(_ reports: [LineReport]) -> [(kind: Pitfall, count: Int)] {
        var c: [Pitfall: Int] = [:]
        for r in reports { for w in r.words { for k in Set(w.issues.compactMap(\.kind)) { c[k, default: 0] += 1 } } }
        return c.map { ($0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.kind.weight > $1.kind.weight }
    }
}

// MARK: - Giudizio suono per suono (aiutante esterno)

/// Un errore trovato dai giudici per ipotesi (modello a fonemi e Whisper): vedi Support/pronuncia/pron_judge.py.
public struct JudgeFinding: Hashable, Codable {
    /// Indice tra le parole valutate della riga.
    public let index: Int
    public let kind: String
    public let desc: String
    public let score: Double
    public let strong: Bool
    public let source: String
    public let heardAs: String?
    public init(index: Int, kind: String, desc: String, score: Double, strong: Bool, source: String, heardAs: String? = nil) {
        self.index = index; self.kind = kind; self.desc = desc; self.score = score; self.strong = strong; self.source = source; self.heardAs = heardAs
    }

    /// Spiegazione in italiano.
    public func text(_ k: Pitfall) -> String {
        let pre = heardAs.map { "È suonata come \"\($0)\". " } ?? ""
        let parts = desc.components(separatedBy: "→")
        switch k {
        case .th:
            if parts.count == 2, heardAs == nil { return "Il TH /\(parts[0])/ è uscito come /\(parts[1])/: punta della lingua tra i denti." }
            return pre + "Il TH va con la lingua tra i denti, non come T, D o S."
        case .h: return pre + "Manca la H aspirata: soffia prima della vocale."
        case .shortLong:
            if desc.hasSuffix("→iː") || desc.hasSuffix("→uː") { return "La vocale breve è uscita lunga (\(desc)): tienila corta e rilassata." }
            if desc.hasSuffix("→ɪ") || desc.hasSuffix("→ʊ") { return "La vocale lunga è uscita corta (\(desc)): allungala e tendila." }
            return pre + "Attenzione alla lunghezza della vocale: breve e rilassata oppure lunga e tesa."
        case .ae: return pre + "La /æ/ è uscita chiusa, come /ɛ/: apri di più la bocca."
        case .strut: return pre + "La /ʌ/ è uscita come un'altra vocale: è una a breve e centrale, non leggere la lettera."
        case .r: return "R \(desc.contains("battuta") ? "battuta" : "vibrata") all'italiana: tieni la lingua arretrata, senza farla toccare il palato."
        case .ng: return "Si sente una G dopo /ŋ/: resta sul suono nasale."
        case .addedVowel: return "C'è una vocale in più dopo l'ultima consonante: chiudi netto."
        case .finalConsonant: return pre + "La consonante finale si perde: chiudila bene."
        default: return pre + k.title + "."
        }
    }
}

extension PronunciationScorer {
    /// Aggiunge al resoconto gli errori trovati suono per suono. Un errore forte rende la parola rossa,
    /// uno debole (o un tipo tollerato nel canto) gialla; non migliora mai un giudizio già peggiore.
    ///
    /// `verify` (se il giudice Whisper è attivo): per le parole che il riconoscitore ha capito diverse o saltato,
    /// quanto l'audio sostiene la sua versione rispetto a quella attesa. Sotto `confirm` la sua versione è un
    /// abbaglio e la parola torna buona; sopra `strongConfirm` resta rossa; in mezzo diventa gialla.
    /// Con la verifica attiva cadono anche i "capita con poca sicurezza", troppo rumorosi sulla voce cantata.
    public static func merge(_ r: LineReport, findings: [JudgeFinding], verify: [Int: Double]? = nil,
                             confirm: Double = 1.0, strongConfirm: Double = 3.0) -> LineReport {
        var words = r.words
        func rank(_ g: WordResult.Grade) -> Int { g == .good ? 0 : g == .unclear ? 1 : 2 }
        if let verify {
            for (i, w) in words.enumerated() where w.grade != .good && w.grade != .unknown {
                let sameWord = w.heard == w.word.key
                guard let v = verify[i] else {
                    // nessuna sostituzione da verificare: era solo poca sicurezza del riconoscitore
                    if w.grade == .unclear && sameWord { words[i] = WordResult(word: w.word, grade: .good, heard: w.heard, issues: []) }
                    continue
                }
                if v < confirm {
                    words[i] = WordResult(word: w.word, grade: .good, heard: w.word.key, issues: [])
                } else if v < strongConfirm && w.grade != .missed {
                    let txt = w.heard.map { "Forse è suonata come \"\($0)\": ripetila scandendo bene." } ?? "Poco chiara: ripetila scandendo bene."
                    words[i] = WordResult(word: w.word, grade: .unclear, heard: w.heard, issues: [.init(kind: nil, text: txt)])
                }
            }
        }
        for f in findings {
            guard words.indices.contains(f.index), let kind = Pitfall(rawValue: f.kind) else { continue }
            let w = words[f.index]
            guard w.grade != .unknown else { continue }
            let relaxed = r.sung && kind.relaxedWhenSung
            let g: WordResult.Grade = f.strong && !relaxed ? .wrong : .unclear
            var issues = w.issues.filter { $0.kind != kind && !($0.kind == nil && w.grade != .missed && w.grade != .wrong) }
            issues.insert(.init(kind: kind, text: f.text(kind) + (relaxed ? " Nel canto si tollera." : "")), at: 0)
            words[f.index] = WordResult(word: w.word, grade: rank(g) > rank(w.grade) ? g : w.grade, heard: w.heard ?? f.heardAs, issues: issues)
        }
        let scored = words.filter { $0.grade != .unknown }
        let pts = scored.reduce(0.0) { $0 + ($1.grade == .good ? 1 : $1.grade == .unclear ? 0.6 : 0) }
        return LineReport(words: words, heardText: r.heardText, score: scored.isEmpty ? 0 : Int((100 * pts / Double(scored.count)).rounded()), sung: r.sung)
    }
}
