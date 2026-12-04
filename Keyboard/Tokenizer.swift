import Foundation

/// Réplica exacta del tokenizador de modelo/comun.py.
enum Tok {
    static let specials = ["<pad>", "<unk>", "<eos>", "<num>"]
    static let punct = [".", ",", ";", ":", "?", "!", "¿", "¡", "(", ")", "\""]
    static let PAD = 0, UNK = 1, EOS = 2, NUM = 3
    static let firstWordId = specials.count + punct.count

    static let punctMap: [String: String] = [
        "…": ".", "...": ".", "«": "\"", "»": "\"", "“": "\"", "”": "\"",
    ]

    static let regex: NSRegularExpression = {
        let pattern = #"[^\W\d_]+(?:['’\-][^\W\d_]+)*|\d+(?:[.,:]\d+)*|\.\.\.|…|[.,;:?!¿¡()"«»“”]"#
        return try! NSRegularExpression(pattern: pattern)
    }()

    /// Tokens normalizados (minúsculas, números como <num>, signos unificados).
    static func tokenize(_ text: String) -> [String] {
        let ns = text as NSString
        var out: [String] = []
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let t = ns.substring(with: m.range)
            guard let c = t.first else { continue }
            if c.isNumber {
                out.append("<num>")
            } else if c.isLetter {
                out.append(t.lowercased().replacingOccurrences(of: "’", with: "'"))
            } else {
                out.append(punctMap[t] ?? t)
            }
        }
        return out
    }
}

/// Normalización para comparar letras: minúsculas y sin tildes (la ñ se mantiene).
enum Fold {
    static let map: [UInt32: UInt32] = {
        var m: [UInt32: UInt32] = [:]
        let groups: [(String, Character)] = [
            ("áàâäãå", "a"), ("éèêë", "e"), ("íìîï", "i"), ("óòôöõ", "o"), ("úùûü", "u"), ("ç", "c"),
        ]
        for (chars, base) in groups {
            for s in chars.unicodeScalars { m[s.value] = base.unicodeScalars.first!.value }
        }
        return m
    }()

    static func scalars(_ s: String) -> [UInt32] {
        s.lowercased().precomposedStringWithCanonicalMapping.unicodeScalars.map { map[$0.value] ?? $0.value }
    }

    static func scalar(_ v: UInt32) -> UInt32 { map[v] ?? v }

    /// Como scalars, pero además ñ → n y sin apóstrofos: para encontrar la forma con tilde,
    /// eñe o apóstrofo de una palabra escrita sin ellos («tambien» → «también»,
    /// «anos» → «años», «dont» → «don't»).
    static func loose(_ s: String) -> [UInt32] { scalars(s).filter { $0 != 0x27 }.map(looseScalar) }
    static func looseScalar(_ v: UInt32) -> UInt32 { v == 0xF1 ? 0x6E : v }
    static func looseKey(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for v in loose(s) { if let u = Unicode.Scalar(v) { out.append(u) } }
        return String(out)
    }

    static func string(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for v in scalars(s) { if let u = Unicode.Scalar(v) { out.append(u) } }
        return String(out)
    }
}
