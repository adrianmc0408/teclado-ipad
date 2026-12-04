import Foundation

/// Vocabulario de un modelo (vocab_es.tsv, vocab_en.tsv): id, palabra, forma preferida, frecuencia.
final class Lexicon {
    let words: [String]
    let display: [String]
    let unigram: [Float]          // probabilidad a priori de cada palabra
    let folded: [[UInt32]]
    let index: [String: Int]
    let byLength: [Int: [Int]]    // longitud (plegada) -> ids de palabras
    let byLoose: [String: [Int]]  // forma sin tildes, eñe ni apóstrofo -> ids (para poner los que faltan)
    /// Los emojis van al final del vocabulario (desde aquí): no son palabras para sugerir,
    /// corregir ni para las zonas; el modelo los predice como palabra siguiente.
    let firstEmojiId: Int
    var isEmpty: Bool { words.count <= Tok.firstWordId }

    init(bundle: Bundle, name: String) {
        var w: [String] = [], d: [String] = [], f: [Float] = []
        if let url = bundle.url(forResource: name, withExtension: "tsv"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            var first = true
            text.enumerateLines { line, _ in
                if first { first = false; return }
                let parts = line.components(separatedBy: "\t")
                guard parts.count >= 4 else { return }
                w.append(parts[1])
                d.append(parts[2])
                f.append(Float(parts[3]) ?? 0)
            }
        }
        if w.isEmpty {
            w = Tok.specials + Tok.punct
            d = w
            f = Array(repeating: 0, count: w.count)
        }
        let total = max(f.reduce(0, +), 1)
        words = w
        display = d
        unigram = f.map { $0 / total }
        folded = w.map { Fold.scalars($0) }
        var idx: [String: Int] = [:]
        var lens: [Int: [Int]] = [:]
        var loose: [String: [Int]] = [:]
        let fe = (Tok.firstWordId..<w.count).first(where: { i in !(w[i].first?.isLetter ?? false) }) ?? w.count
        firstEmojiId = fe
        for (i, word) in w.enumerated() {
            idx[word] = i
            if i >= Tok.firstWordId && i < fe {
                lens[folded[i].count, default: []].append(i)
                loose[Fold.looseKey(word), default: []].append(i)
            }
        }
        index = idx
        byLength = lens
        byLoose = loose
    }

    func id(of word: String) -> Int? {
        guard let i = index[word.lowercased()], i >= Tok.firstWordId else { return nil }
        return i
    }
}

/// Palabras que escribe el usuario: se guardan en el iPad y pesan en las sugerencias.
final class UserLexicon {
    private(set) var counts: [String: Int]
    /// Cómo la escribes: la forma con mayúscula si nunca la has escrito en minúscula
    /// («Wiloc», «Adrián»); "" si alguna vez la escribiste en minúscula.
    private var forms: [String: String]
    private let key = "palabrasUsuario"
    private let formsKey = "formasUsuario"
    /// Lo que escribes detrás de cada palabra («nos» → «vemos»: 12 veces).
    private(set) var pairs: [String: [String: Int]]
    private let pairsKey = "parejasUsuario"
    private var dirty = 0

    init() {
        counts = [:]
        forms = [:]
        pairs = [:]
        load()
    }

    /// Lee lo guardado (también tras restaurar una copia de seguridad).
    func load() {
        counts = Store.defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
        forms = Store.defaults.dictionary(forKey: formsKey) as? [String: String] ?? [:]
        pairs = Store.defaults.dictionary(forKey: pairsKey) as? [String: [String: Int]] ?? [:]
        dirty = 0
    }

    func learnPair(_ a: String, _ b: String) {
        let a = a.lowercased(), b = b.lowercased()
        guard (1...30).contains(a.count), (2...30).contains(b.count) else { return }
        pairs[a, default: [:]][b, default: 0] += 1
        dirty += 1
        if dirty >= 10 { save() }
    }

    func followers(_ a: String) -> [String: Int] { pairs[a] ?? [:] }

    func count(_ word: String) -> Int { counts[word.lowercased()] ?? 0 }

    /// Forma en que la sueles escribir (en minúscula si no tiene una con mayúscula).
    func form(_ word: String) -> String {
        let w = word.lowercased()
        if let f = forms[w], !f.isEmpty { return f }
        return w
    }

    func learn(_ word: String, weight: Int = 1) {
        let w = word.lowercased()
        guard w.count >= 2, w.count <= 30 else { return }
        counts[w, default: 0] += weight
        if word == w {
            forms[w] = ""
        } else if forms[w] == nil, word != word.uppercased() {
            forms[w] = word     // primera vez y con mayúscula (no en siglas ni con bloqueo)
        }
        dirty += 1
        if dirty >= 10 { save() }
    }

    /// Quita la palabra y lo que sabía de ella (también detrás de qué la escribes).
    func forget(_ word: String) {
        let w = word.lowercased()
        counts[w] = nil
        forms[w] = nil
        pairs[w] = nil
        for k in Array(pairs.keys) where pairs[k]?[w] != nil {
            pairs[k]?[w] = nil
            if pairs[k]?.isEmpty == true { pairs[k] = nil }
        }
        save()
    }

    /// Le quita un punto (como hace Android al deshacer una corrección: la palabra que puso
    /// pierde lo que había ganado al ponerla).
    func unlearn(_ word: String) {
        let w = word.lowercased()
        guard let c = counts[w] else { return }
        counts[w] = c > 1 ? c - 1 : nil
        dirty += 1
        if dirty >= 10 { save() }
    }

    func save() {
        if counts.count > 20000 {   // conserva las más usadas
            let keep = counts.sorted { $0.value > $1.value }.prefix(15000)
            counts = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            forms = forms.filter { counts[$0.key] != nil }
        }
        Store.defaults.set(counts, forKey: key)
        Store.defaults.set(forms, forKey: formsKey)
        let nPairs = pairs.values.reduce(0) { $0 + $1.count }
        if nPairs > 30000 {   // conserva las parejas más usadas
            let keep = pairs.flatMap { a, f in f.map { (a, $0.key, $0.value) } }
                .sorted { $0.2 > $1.2 }.prefix(20000)
            var np: [String: [String: Int]] = [:]
            for (a, b, c) in keep { np[a, default: [:]][b] = c }
            pairs = np
        }
        Store.defaults.set(pairs, forKey: pairsKey)
        dirty = 0
    }
}
