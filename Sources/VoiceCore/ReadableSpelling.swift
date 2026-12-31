import Foundation

/// "Come si legge": la pronuncia scritta con suoni vicini all'italiano, parola per parola o per riga.
/// Nella riga valgono le regole dell'inglese parlato e cantato: parole legate (‿), forme deboli (to → tə),
/// T morbida americana tra vocali (matter → mædər). Viene dal dizionario, non dalla registrazione del brano.
public enum ReadableSpelling {
    public static let legend = "ə vocale neutra · æ tra A ed E · th lingua tra i denti · dh come th ma con voce · z come in \"rosa\" · c dolce, k dura · ii, uu lunghe · ‿ parole legate"

    /// Parole che nella frase si riducono: davanti a consonante e davanti a vocale.
    private static let weak: [String: (cons: String, vowel: String)] = [
        "the": ("DH AH0", "DH IY0"), "a": ("AH0", "AH0"), "to": ("T AH0", "T UH0"), "and": ("AH0 N", "AH0 N"),
        "of": ("AH0 V", "AH0 V"), "for": ("F ER0", "F ER0"), "on": ("AO1 N", "AO1 N"),
    ]

    public static func word(_ key: String, lexicon: Lexicon) -> String? {
        lexicon.lookup(key).first.map { render($0.phones, next: nil) }
    }

    /// nil se meno di metà delle parole è nel dizionario (riga non inglese); le parole sconosciute restano scritte come sono.
    public static func line(_ line: String, lexicon: Lexicon) -> String? {
        let words = Lyrics.words(line).filter { !$0.key.isEmpty }
        var phones = words.map { lexicon.lookup($0.key).first?.phones }
        guard !words.isEmpty, phones.filter({ $0 != nil }).count * 2 >= words.count else { return nil }
        // pausa dopo la parola: punteggiatura in fondo o parentesi che si apre subito dopo
        func pause(after i: Int) -> Bool {
            guard i + 1 < words.count else { return true }
            return words[i].display.last.map { ",.;:!?)…—".contains($0) } == true || words[i + 1].display.hasPrefix("(")
        }
        for (i, w) in words.enumerated() where !pause(after: i) {
            guard let f = weak[w.key], let next = phones[i + 1]?.first else { continue }
            phones[i] = Pronunciation(arpabet: next.isVowel ? f.vowel : f.cons)?.phones
        }
        var out = ""
        for (i, w) in words.enumerated() {
            let next = pause(after: i) ? nil : phones[i + 1]?.first
            out += phones[i].map { render($0, next: next) } ?? w.key
            guard i + 1 < words.count else { break }
            if let last = phones[i]?.last, !last.isVowel, next?.isVowel == true { out += "‿" }
            else { out += pause(after: i) ? ", " : " " }
        }
        return out
    }

    static func render(_ p: [Phone], next: Phone?) -> String {
        let accent = p.filter(\.isVowel).count > 1
        var out = ""
        for (i, x) in p.enumerated() {
            let following = i + 1 < p.count ? p[i + 1] : next
            if x.isVowel { out += vowel(x, accent: accent && x.stress == 1, last: i == p.count - 1); continue }
            let soft = following.map { ["EH", "EY", "IH", "IY"].contains($0.symbol) } ?? false   // suono scritto con E o I
            switch x.symbol {
            case "T":
                let prev = i > 0 ? p[i - 1] : nil
                let within = i + 1 < p.count
                let flap = prev.map { $0.isVowel || $0.symbol == "R" } == true && following?.isVowel == true
                    && (within ? following?.stress == 0 : true)
                out += flap ? "d" : "t"
            case "CH": out += soft ? "c" : following?.isVowel == true ? "ci" : "c'"
            case "JH": out += soft ? "g" : following?.isVowel == true ? "gi" : "g'"
            case "G": out += soft ? "gh" : "g"
            case "HH": out += "h"
            case "NG": out += ["K", "G"].contains(following?.symbol) ? "n" : "ng"
            case "ZH": out += "j"
            default: out += x.symbol.lowercased()   // B D DH F K L M N P R S SH TH V W Y Z
            }
        }
        return out
    }

    private static func vowel(_ v: Phone, accent: Bool, last: Bool) -> String {
        let s: String
        switch v.symbol {
        case "AA": s = "a"
        case "AE": s = "æ"
        case "AH": s = v.stress == 0 ? "ə" : "a"
        case "AO": s = "o"
        case "AW": s = "au"
        case "AY": s = "ai"
        case "EH": s = "e"
        case "ER": s = "ər"
        case "EY": s = "ei"
        case "IH": s = "i"
        case "IY": s = v.stress == 0 ? "i" : "ii"
        case "OW": s = "ou"
        case "OY": s = "oi"
        case "UH": s = "u"
        default: s = "uu"
        }
        guard accent, let f = s.first else { return s }
        let marked: [Character: String] = ["a": "à", "e": "è", "i": "ì", "o": "ò", "u": "ù", "æ": "ǽ", "ə": "ə\u{301}"]
        return (marked[f] ?? String(f)) + s.dropFirst()
    }
}
