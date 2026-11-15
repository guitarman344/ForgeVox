import Foundation

/// Conversioni tra frequenza, numero MIDI e nomi delle note.
/// Convenzione: ottava scientifica (C4 = Do centrale = MIDI 60, A4 = 440 Hz).
public enum Music {
    public static let namesEN = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    public static let namesIT = ["Do", "Do#", "Re", "Re#", "Mi", "Fa", "Fa#", "Sol", "Sol#", "La", "La#", "Si"]

    public static func midi(fromHz hz: Double) -> Double { 69 + 12 * log2(hz / 440) }
    public static func hz(fromMidi m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }

    static func pitchClass(_ midi: Int) -> Int { ((midi % 12) + 12) % 12 }
    static func octave(_ midi: Int) -> Int { Int(floor(Double(midi) / 12)) - 1 }

    /// "A3"
    public static func name(_ midi: Int) -> String { "\(namesEN[pitchClass(midi)])\(octave(midi))" }
    /// "La"
    public static func italian(_ midi: Int) -> String { namesIT[pitchClass(midi)] }
    /// "A3 (La)"
    public static func label(_ midi: Int) -> String { "\(name(midi)) (\(italian(midi)))" }
    public static func label(_ midi: Double) -> String { label(Int(midi.rounded())) }

    public static func isBlackKey(_ midi: Int) -> Bool { [1, 3, 6, 8, 10].contains(pitchClass(midi)) }

    /// Scarto in cent dalla nota temperata più vicina (-50…+50).
    public static func cents(_ midi: Double) -> Double { (midi - midi.rounded()) * 100 }
}
