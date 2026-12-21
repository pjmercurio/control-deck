import Foundation

/// Which on-screen instrument the computer keyboard plays when more than one is showing (the
/// Drum Set and Piano share letters). The one shown or clicked most recently gets the keys.
enum InstrumentKeys {
    enum Instrument { case drums, piano }

    private static var shown: [Instrument] = []

    static func appeared(_ instrument: Instrument) {
        shown.removeAll { $0 == instrument }
        shown.append(instrument)
    }

    static func disappeared(_ instrument: Instrument) {
        shown.removeAll { $0 == instrument }
    }

    /// Clicking an instrument makes it the one the keys play.
    static func used(_ instrument: Instrument) { appeared(instrument) }

    static func owns(_ instrument: Instrument) -> Bool { shown.last == instrument }
}
