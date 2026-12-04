import UIKit

struct Suggestion {
    var title: String         // lo que se ve
    var text: String          // lo que se escribe
    var quoted = false        // la palabra tal cual la has escrito
    var highlighted = false   // la que se aplicará al pulsar espacio
}

/// Predicción, autocorrección y probabilidades de letra para las zonas dinámicas.
final class TextEngine {
    static let shared = TextEngine()

    let lexicon: Lexicon
    let user = UserLexicon()
    private var lm: NeuralLM?
    private let checker = UITextChecker()
    private let lang: String
    private let queue = DispatchQueue(label: "teclado.modelo", qos: .userInitiated)

    private var nextWord: [Float]?
    private var contextIds: [Int] = [-1]
    private var version = 0
    var onUpdate: (() -> Void)?

    private var candPrefix: [UInt32]?
    private var cands: [Int] = []
    private var letterCache: (prefix: String, version: Int, probs: [String: Float])?
    private var userFolded: [String: [UInt32]] = [:]

    var hasModel: Bool { lm != nil }

    private init() {
        lexicon = Lexicon(bundle: Bundle(for: TextEngine.self))
        lang = UITextChecker.availableLanguages.first { $0.hasPrefix("es") } ?? "es_ES"
        let vocabCount = lexicon.words.count
        if let url = Bundle(for: TextEngine.self).url(forResource: "modelo_es", withExtension: "bin") {
            queue.async { [weak self] in
                guard let m = NeuralLM(url: url), m.vocab == vocabCount else { return }
                DispatchQueue.main.async {
                    self?.lm = m
                    self?.contextIds = [-1]
                    self?.onUpdate?()
                }
            }
        }
    }

    // MARK: contexto

    /// Texto anterior al cursor, sin la palabra a medio escribir.
    func setContext(_ before: String) {
        let line = before.components(separatedBy: "\n").last ?? ""
        let ids = Tok.tokenize(String(line.suffix(400))).map { t -> Int in
            if t == "<num>" { return Tok.NUM }
            return lexicon.index[t] ?? Tok.UNK
        }
        if ids == contextIds { return }
        contextIds = ids
        nextWord = nil
        version += 1
        guard let m = lm else { return }
        queue.async { [weak self] in
            let p = m.nextProbs(ids)
            DispatchQueue.main.async {
                guard let self = self, self.contextIds == ids else { return }
                self.nextWord = p
                self.version += 1
                self.onUpdate?()
            }
        }
    }

    private func wordProb(_ i: Int) -> Float {
        let base = nextWord?[i] ?? lexicon.unigram[i]
        let c = user.count(lexicon.words[i])
        return c > 0 ? base * (1 + Float(log1p(Double(c)))) + 1e-5 : base
    }

    private func updateCands(_ pf: [UInt32]) {
        if let cp = candPrefix, pf.starts(with: cp) {
            if pf.count != cp.count { cands = cands.filter { lexicon.folded[$0].starts(with: pf) } }
        } else {
            cands = (Tok.firstWordId..<lexicon.words.count).filter { lexicon.folded[$0].starts(with: pf) }
        }
        candPrefix = pf
    }

    // MARK: zonas dinámicas

    /// Probabilidad de cada letra (sin tilde) como siguiente pulsación.
    func letterProbabilities(prefix: String) -> [String: Float] {
        if let c = letterCache, c.prefix == prefix, c.version == version { return c.probs }
        let pf = Fold.scalars(prefix)
        var acc: [UInt32: Float] = [:]
        if !lexicon.isEmpty {
            updateCands(pf)
            for i in cands {
                let f = lexicon.folded[i]
                if f.count > pf.count { acc[f[pf.count], default: 0] += wordProb(i) }
            }
        }
        for (w, c) in user.counts where c >= 2 {
            let f: [UInt32]
            if let cached = userFolded[w] { f = cached } else { f = Fold.scalars(w); userFolded[w] = f }
            if f.count > pf.count, f.starts(with: pf) { acc[f[pf.count], default: 0] += 0.002 * Float(c) }
        }
        let total = acc.values.reduce(0, +)
        var out: [String: Float] = [:]
        if total > 0 {
            for (k, v) in acc { if let u = Unicode.Scalar(k) { out[String(Character(u))] = v / total } }
        }
        letterCache = (prefix, version, out)
        return out
    }

    // MARK: sugerencias

    func isKnown(_ word: String) -> Bool {
        if lexicon.id(of: word) != nil || user.count(word) >= 2 { return true }
        let ns = word as NSString
        let r = checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: ns.length),
                                              startingAt: 0, wrap: false, language: lang)
        return r.location == NSNotFound
    }

    func matchCase(_ w: String, like typed: String) -> String {
        guard let first = typed.first else { return w }
        if typed.count > 1, typed == typed.uppercased(), typed != typed.lowercased() { return w.uppercased() }
        if first.isUppercase { return w.prefix(1).uppercased() + w.dropFirst() }
        return w
    }

    private func display(_ i: Int) -> String { lexicon.display[i] }

    func suggestions(prefix: String, correction: String?) -> [Suggestion] {
        if prefix.isEmpty {
            guard let nw = nextWord else { return [] }
            var top: [(Float, Int)] = []
            for i in Tok.firstWordId..<min(nw.count, lexicon.words.count) {
                let p = nw[i]
                if top.count < 3 { top.append((p, i)); top.sort { $0.0 > $1.0 } }
                else if p > top[2].0 { top[2] = (p, i); top.sort { $0.0 > $1.0 } }
            }
            return top.map { Suggestion(title: display($0.1), text: display($0.1)) }
        }
        let pf = Fold.scalars(prefix)
        if !lexicon.isEmpty { updateCands(pf) }
        var scored: [(Float, Int)] = cands.map { (wordProb($0), $0) }
        scored.sort { $0.0 > $1.0 }
        var words: [String] = []
        for (_, i) in scored.prefix(6) {
            let w = matchCase(display(i), like: prefix)
            if !words.contains(w) { words.append(w) }
        }
        if words.isEmpty {
            let ns = prefix as NSString
            let comp = checker.completions(forPartialWordRange: NSRange(location: 0, length: ns.length),
                                           in: prefix, language: lang) ?? []
            words = comp.prefix(3).map { matchCase($0, like: prefix) }
        }
        var out: [Suggestion] = [Suggestion(title: "“\(prefix)”", text: prefix, quoted: true)]
        if let c = correction {
            out.append(Suggestion(title: c, text: c, highlighted: true))
        }
        for w in words where w != prefix && w != correction && out.count < 3 {
            out.append(Suggestion(title: w, text: w))
        }
        if correction == nil, out.count > 1, isKnown(prefix) {
            out[0] = Suggestion(title: prefix, text: prefix)
        }
        return out
    }

    // MARK: autocorrección

    /// Devuelve la palabra corregida o nil si la escrita parece correcta.
    /// `touches[j]` es dónde tocaste para la letra j (si se sabe).
    func correction(for typed: String, touches: [CGPoint?], centers: (String) -> [CGPoint], keySize: CGSize) -> String? {
        guard typed.count >= 2, typed.allSatisfy({ $0.isLetter || $0 == "'" }) else { return nil }
        // primero las tildes y la eñe: el vocabulario sale de la web, donde mucha gente
        // escribe sin tildes, así que «tambien» o «anos» están en él y sin esto se daban
        // por buenas
        if let fix = accentFix(typed) { return fix }
        if let fix = nameFix(typed) { return fix }
        if isKnown(typed) { return nil }
        let tf = Fold.scalars(typed)
        let n = tf.count
        let kw = max(keySize.width, 1)
        let typedLetters = tf.map { String(Character(Unicode.Scalar($0) ?? " ")) }
        var cache: [String: CGFloat] = [:]
        func dist(_ letter: String, _ p: CGPoint) -> CGFloat {
            let k = "\(letter)|\(Int(p.x))|\(Int(p.y))"
            if let d = cache[k] { return d }
            let d = centers(letter).map { hypot($0.x - p.x, $0.y - p.y) / kw }.min() ?? 3
            cache[k] = d
            return d
        }
        func subCost(_ j: Int, _ expected: UInt32) -> Float {
            let exp = String(Character(Unicode.Scalar(expected) ?? " "))
            if j < touches.count, let p = touches[j] {
                let de = dist(exp, p), dt = dist(typedLetters[j], p)
                return -0.8 - 1.8 * Float(max(0, de * de - dt * dt))
            }
            return -4
        }

        var best: (Float, String)?
        for i in lexicon.byLength[n] ?? [] {
            let f = lexicon.folded[i]
            var mism = 0
            var s: Float = 0
            for j in 0..<n where f[j] != tf[j] {
                mism += 1
                if mism > 2 { break }
                s += subCost(j, f[j])
            }
            if mism > 2 || (mism == 2 && n < 5) { continue }
            s += log(wordProb(i) + 1e-9)
            if best == nil || s > best!.0 { best = (s, display(i)) }
        }
        // letras de más o de menos: las propone el corrector del sistema
        let ns = typed as NSString
        let guesses = checker.guesses(forWordRange: NSRange(location: 0, length: ns.length), in: typed, language: lang) ?? []
        for g in guesses.prefix(6) {
            let gf = Fold.scalars(g)
            let ed = editDistance(gf, tf)
            guard ed <= 2 else { continue }
            let p: Float = lexicon.id(of: g).map { wordProb($0) } ?? 2e-6
            let s = log(p + 1e-9) - 3.0 * Float(ed) + (gf == tf ? 2.5 : 0)
            if best == nil || s > best!.0 { best = (s, g) }
        }
        guard let b = best else { return nil }
        let typedScore = log(Float(1e-7)) - 2
        guard b.0 > typedScore + 1.5 else { return nil }
        let out = matchCase(b.1, like: typed)
        return out == typed ? nil : out
    }

    // MARK: tildes y eñe

    /// Tildes que la RAE ya no recomienda: nunca se ponen solas.
    private static let neverAccent: Set<String> = [
        "sólo", "éste", "ésta", "éstos", "éstas", "ése", "ésa", "ésos", "ésas",
        "aquél", "aquélla", "aquéllos", "aquéllas",
    ]
    /// Palabras cuya corrección deshizo el usuario (borrando justo después): no se tocan más.
    private var rejected = Set(UserDefaults.standard.stringArray(forKey: "rechazadas") ?? [])

    /// Pone la tilde o la eñe que falta si en esta frase la forma con ellas es claramente más
    /// probable que la escrita. Solo añade marcas, nunca quita las que has puesto.
    ///  - Palabra clara (la forma sin tilde es rara por sí sola: tambien, dia, anos): basta
    ///    con que la otra sea 3 veces más probable aquí.
    ///  - Par ambiguo (las dos son corrientes: esta/está, si/sí, el/él, que/qué): hace falta
    ///    10 veces y que el modelo de idioma haya visto la frase («Juan esta» → «está», pero
    ///    «esta mañana» se queda).
    private func accentFix(_ typed: String) -> String? {
        let low = typed.lowercased()
        guard !rejected.contains(low), let ids = lexicon.byLoose[Fold.looseKey(low)] else { return nil }
        let raw = TextEngine.rawScalars(low)
        let typedId = lexicon.id(of: low)
        var best: (p: Float, i: Int)?
        for i in ids where i != typedId {
            let w = lexicon.words[i]
            if TextEngine.neverAccent.contains(w) { continue }
            guard TextEngine.addsMarks(w, to: raw) else { continue }
            let p = wordProb(i)
            if best == nil || p > best!.p { best = (p, i) }
        }
        guard let b = best else { return nil }
        if let tid = typedId {
            let ambiguous = lexicon.unigram[tid] >= lexicon.unigram[b.i] * 0.5
            if ambiguous && nextWord == nil { return nil }     // sin contexto no se arriesga
            let need: Float = ambiguous ? 10 : 3
            guard b.p > need * wordProb(tid) else { return nil }
        }
        let out = matchCase(display(b.i), like: typed)
        return out == typed ? nil : out
    }

    /// Nombres propios: «garcia» → «García», «adrian» → «Adrián», «madrid» → «Madrid».
    ///  - Tilde: si la forma con tilde, también nombre, es al menos 1,5 veces más frecuente
    ///    (no se mira el contexto: el modelo apenas puede adivinar un nombre). «Oscar» o
    ///    «Angela», que se escriben mucho sin tilde, se quedan como están.
    ///  - Mayúscula: solo si el corrector de Apple da la palabra en minúscula por mal escrita.
    ///    Así «universidad», «internet» o «iglesia», que en las noticias suelen ir con
    ///    mayúscula, no se tocan.
    private func nameFix(_ typed: String) -> String? {
        let low = typed.lowercased()
        guard !rejected.contains(low), let tid = lexicon.id(of: low), isName(tid) else { return nil }
        let raw = TextEngine.rawScalars(low)
        var target = tid
        var bestU: Float = 0
        for i in lexicon.byLoose[Fold.looseKey(low)] ?? [] where i != tid && isName(i) {
            if lexicon.unigram[i] > bestU, TextEngine.addsMarks(lexicon.words[i], to: raw) {
                bestU = lexicon.unigram[i]
                target = i
            }
        }
        if target != tid && bestU < 1.5 * lexicon.unigram[tid] { target = tid }
        if target == tid {
            // solo falta la mayúscula
            guard typed == low else { return nil }
            let ns = low as NSString
            let r = checker.rangeOfMisspelledWord(in: low, range: NSRange(location: 0, length: ns.length),
                                                  startingAt: 0, wrap: false, language: lang)
            guard r.location != NSNotFound else { return nil }
        }
        let out = matchCase(display(target), like: typed)
        return out == typed ? nil : out
    }

    /// Su forma preferida empieza por mayúscula y no es una sigla (PP, ONU...).
    private func isName(_ i: Int) -> Bool {
        let d = display(i)
        return d.first?.isUppercase == true && d != d.uppercased()
    }

    private static func rawScalars(_ s: String) -> [UInt32] {
        s.precomposedStringWithCanonicalMapping.unicodeScalars.map { $0.value }
    }

    /// `variant` es lo escrito con alguna tilde o eñe de más: cada letra es igual, o la
    /// escrita es la base sin marca de la de la variante. Nunca quita una que hayas puesto.
    private static func addsMarks(_ variant: String, to raw: [UInt32]) -> Bool {
        let v = rawScalars(variant)
        guard v.count == raw.count else { return false }
        for j in 0..<v.count where v[j] != raw[j] {
            if Fold.looseScalar(Fold.scalar(v[j])) != raw[j] { return false }
        }
        return true
    }

    private func editDistance(_ a: [UInt32], _ b: [UInt32]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    // MARK: aprendizaje

    func learn(_ word: String) {
        guard word.count >= 2, word.allSatisfy({ $0.isLetter || $0 == "'" }) else { return }
        user.learn(word)
        version += 1
    }

    func learnRejected(_ original: String) {
        user.learn(original, weight: 3)
        UITextChecker.learnWord(original)
        rejected.insert(original.lowercased())
        UserDefaults.standard.set(Array(rejected), forKey: "rechazadas")
        version += 1
    }

    func save() { user.save() }
}
