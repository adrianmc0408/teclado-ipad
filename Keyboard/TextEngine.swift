import UIKit

struct Suggestion {
    var title: String         // lo que se ve
    var text: String          // lo que se escribe
    var quoted = false        // la palabra tal cual la has escrito
    var highlighted = false   // la que se aplicará al pulsar espacio
    var action: Backup.Action? = nil   // botón de la copia de seguridad, no una palabra
    var emoji = false         // un emoji que va con la palabra («gracias» → 🙏)
}

/// Un idioma: su vocabulario, su modelo neuronal y el corrector del sistema para él.
final class Language {
    let code: String
    let lexicon: Lexicon
    let checkerLang: String
    var lm: NeuralLM?
    /// Lo probable que es que estés escribiendo en este idioma (los de todos suman 1).
    var weight: Float
    var nextWord: [Float]?
    /// Lo probable que es cada palabra sin contexto (para ordenar los emojis del modelo).
    var emojiPrior: [Float]?
    var contextIds: [Int] = [-1]
    var candPrefix: [UInt32]?
    var cands: [Int] = []

    init?(code: String, bundle: Bundle, weight: Float) {
        let lex = Lexicon(bundle: bundle, name: "vocab_\(code)")
        guard !lex.isEmpty || code == "es" else { return nil }
        self.code = code
        lexicon = lex
        self.weight = weight
        checkerLang = UITextChecker.availableLanguages.first { $0.hasPrefix(code) }
            ?? (code == "es" ? "es_ES" : "en_US")
    }
}

/// Predicción, autocorrección y probabilidades de letra para las zonas dinámicas.
///
/// Escribe en español y en inglés sin cambiar de idioma, como el teclado de Apple: con
/// las últimas palabras se calcula en qué idioma vas (`Language.weight`) y cada
/// sugerencia o corrección se pesa por él. Si falta el inglés en el paquete, funciona
/// solo en español, igual que antes.
final class TextEngine {
    static let shared = TextEngine()

    let langs: [Language]
    let user = UserLexicon()
    private let checker = UITextChecker()
    private let queue = DispatchQueue(label: "teclado.modelo", qos: .userInitiated)

    private var version = 0
    var onUpdate: (() -> Void)?

    private var letterCache: (prefix: String, version: Int, probs: [String: Float])?
    private var userFolded: [String: [UInt32]] = [:]

    /// Por debajo de este peso un idioma no calcula su modelo neuronal (ahorra batería).
    private static let minLMWeight: Float = 0.1

    private init() {
        let bundle = Bundle(for: TextEngine.self)
        let saved = Store.defaults.array(forKey: "pesoIdiomas") as? [Double]
        var ls: [Language] = []
        for (n, code) in ["es", "en"].enumerated() {
            let w = saved.flatMap { n < $0.count ? Float($0[n]) : nil } ?? (n == 0 ? 0.8 : 0.2)
            if let l = Language(code: code, bundle: bundle, weight: w) { ls.append(l) }
        }
        langs = ls
        normalizeWeights()
        forgetOldRejections()
        for l in langs {
            let vocabCount = l.lexicon.words.count
            guard let url = bundle.url(forResource: "modelo_\(l.code)", withExtension: "bin") else { continue }
            let hasEmojis = l.lexicon.firstEmojiId < vocabCount
            queue.async { [weak self] in
                guard let m = NeuralLM(url: url), m.vocab == vocabCount else { return }
                let prior = hasEmojis ? m.nextProbs([]) : nil
                DispatchQueue.main.async {
                    l.emojiPrior = prior
                    l.lm = m
                    l.contextIds = [-1]
                    self?.onUpdate?()
                }
            }
        }
    }

    /// El idioma en el que parece que escribes ahora.
    private var dominant: Language { langs.max { $0.weight < $1.weight } ?? langs[0] }

    private func normalizeWeights() {
        let t = langs.reduce(0) { $0 + $1.weight }
        guard t > 0 else { return }
        for l in langs { l.weight /= t }
    }

    // MARK: contexto

    /// Texto anterior al cursor, sin la palabra a medio escribir.
    func setContext(_ before: String) {
        let changed = detectLanguage(before)
        let toks = TextEngine.contextTokens(before)
        recentTokens = Array(toks.filter { !Tok.isEmoji($0) }.suffix(6))
        for l in langs {
            let ids = TextEngine.ids(toks, l)
            guard let m = l.lm, l.weight >= TextEngine.minLMWeight else {
                if l.nextWord != nil || l.contextIds != [-1] {
                    l.nextWord = nil
                    l.contextIds = [-1]
                    version += 1
                }
                continue
            }
            if ids == l.contextIds { continue }
            l.contextIds = ids
            l.nextWord = nil
            version += 1
            queue.async { [weak self] in
                let p = m.nextProbs(ids)
                DispatchQueue.main.async {
                    guard let self = self, l.contextIds == ids else { return }
                    l.nextWord = p
                    self.version += 1
                    self.onUpdate?()
                }
            }
        }
        if changed { version += 1 }
    }

    /// Lo que ve el modelo: la línea actual, hasta 400 caracteres.
    private static func contextTokens(_ before: String) -> [String] {
        let line = before.components(separatedBy: "\n").last ?? ""
        return Tok.tokenize(String(line.suffix(400)))
    }

    private static func ids(_ toks: [String], _ l: Language) -> [Int] {
        toks.compactMap { t -> Int? in
            if t == "<num>" { return Tok.NUM }
            // un emoji que el modelo no conoce se quita, como al entrenarlo
            if Tok.isEmoji(t) { return l.lexicon.index[t] }
            return l.lexicon.index[t] ?? Tok.UNK
        }
    }

    /// Calcula en qué idioma vas con las últimas palabras escritas: cada una vota según lo
    /// frecuente que es en cada idioma («the» o «you» votan inglés; «de» o «que», español;
    /// «a» o «me» casi no deciden). Las más recientes pesan más. Sin palabras (mensaje
    /// nuevo) se mantiene el idioma de antes.
    @discardableResult
    private func detectLanguage(_ before: String) -> Bool {
        guard langs.count > 1 else { return false }
        let words = Tok.tokenize(String(before.suffix(300))).filter { $0.first?.isLetter == true }.suffix(12)
        guard !words.isEmpty else { return false }
        var score = [Float](repeating: 0, count: langs.count)
        for (k, w) in words.enumerated() {
            let recency = 0.5 + 0.5 * Float(k + 1) / Float(words.count)
            for (j, l) in langs.enumerated() {
                let p = l.lexicon.id(of: w).map { l.lexicon.unigram[$0] } ?? 0
                score[j] += recency * log(max(p, 2e-7))
            }
        }
        let mx = score.max() ?? 0
        var w = score.map { exp(max($0 - mx, -30)) }
        let t = w.reduce(0, +)
        w = w.map { min(max($0 / t, 0.02), 0.98) }
        let t2 = w.reduce(0, +)
        var changed = false
        for (j, l) in langs.enumerated() {
            let nw = w[j] / t2
            if abs(nw - l.weight) > 0.01 { changed = true }
            l.weight = nw
        }
        if changed {
            Store.defaults.set(langs.map { Double($0.weight) }, forKey: "pesoIdiomas")
        }
        return changed
    }

    private func wordProb(_ l: Language, _ i: Int) -> Float {
        let base = l.nextWord?[i] ?? l.lexicon.unigram[i]
        let c = user.count(l.lexicon.words[i])
        return c > 0 ? base * (1 + Float(log1p(Double(c)))) + 1e-5 : base
    }

    private func updateCands(_ l: Language, _ pf: [UInt32]) {
        if let cp = l.candPrefix, pf.starts(with: cp) {
            if pf.count != cp.count { l.cands = l.cands.filter { l.lexicon.folded[$0].starts(with: pf) } }
        } else {
            l.cands = (Tok.firstWordId..<l.lexicon.firstEmojiId).filter { l.lexicon.folded[$0].starts(with: pf) }
        }
        l.candPrefix = pf
    }

    // MARK: zonas dinámicas

    /// Probabilidad de cada letra (sin tilde) como siguiente pulsación.
    func letterProbabilities(prefix: String) -> [String: Float] {
        if let c = letterCache, c.prefix == prefix, c.version == version { return c.probs }
        let pf = Fold.scalars(prefix)
        var acc: [UInt32: Float] = [:]
        for l in langs where !l.lexicon.isEmpty {
            updateCands(l, pf)
            for i in l.cands {
                let f = l.lexicon.folded[i]
                if f.count > pf.count { acc[f[pf.count], default: 0] += l.weight * wordProb(l, i) }
            }
        }
        for (w, c) in user.counts where c >= 2 {
            let f: [UInt32]
            if let cached = userFolded[w] { f = cached } else { f = Fold.scalars(w); userFolded[w] = f }
            if f.count > pf.count, f.starts(with: pf) { acc[f[pf.count], default: 0] += 0.002 * Float(c) }
        }
        // lo que sueles escribir detrás de la palabra anterior («nos v» → «vemos»)
        if let pn = personalNext() {
            for (w, c) in pn.follow where c >= 2 {
                let f = foldedUser(w)
                if f.count > pf.count, f.starts(with: pf) { acc[f[pf.count], default: 0] += pn.mix * Float(c) / Float(pn.n) }
            }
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

    private func checkerKnows(_ word: String, _ l: Language) -> Bool {
        let ns = word as NSString
        let r = checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: ns.length),
                                              startingAt: 0, wrap: false, language: l.checkerLang)
        return r.location == NSNotFound
    }

    /// Buena en cualquiera de los idiomas: no se corrige (como en el teclado de Apple, una
    /// palabra inglesa en medio de una frase en español se respeta).
    func isKnown(_ word: String) -> Bool {
        if user.count(word) >= 2 || contactNames[word.lowercased()] != nil { return true }
        if langs.contains(where: { $0.lexicon.id(of: word) != nil }) { return true }
        return langs.contains { checkerKnows(word, $0) }
    }

    func matchCase(_ w: String, like typed: String) -> String {
        guard let first = typed.first else { return w }
        if typed.count > 1, typed == typed.uppercased(), typed != typed.lowercased() { return w.uppercased() }
        if first.isUppercase { return w.prefix(1).uppercased() + w.dropFirst() }
        return w
    }

    func suggestions(prefix: String, correction: String?) -> [Suggestion] {
        if prefix.isEmpty {
            var top: [(Float, String)] = []
            for l in langs {
                guard let nw = l.nextWord else { continue }
                for i in Tok.firstWordId..<min(nw.count, l.lexicon.firstEmojiId) {
                    let p = nw[i] * l.weight
                    if top.count >= 3 && p <= top[2].0 { continue }
                    let d = l.lexicon.display[i]
                    if let k = top.firstIndex(where: { $0.1 == d }) {
                        top[k].0 += p
                    } else if top.count < 3 {
                        top.append((p, d))
                    } else {
                        top[2] = (p, d)
                    }
                    top.sort { $0.0 > $1.0 }
                }
            }
            if let pn = personalNext() {
                for k in top.indices { top[k].0 *= 1 - pn.mix }
                for (w, c) in pn.follow where c >= 2 {
                    let d = displayFor(w)
                    let p = pn.mix * Float(c) / Float(pn.n)
                    if let k = top.firstIndex(where: { $0.1 == d }) { top[k].0 += p } else { top.append((p, d)) }
                }
                top.sort { $0.0 > $1.0 }
                top = Array(top.prefix(3))
            }
            return top.map { Suggestion(title: $0.1, text: $0.1) }
        }
        let pf = Fold.scalars(prefix)
        var scored: [(Float, String)] = []
        for l in langs where !l.lexicon.isEmpty {
            updateCands(l, pf)
            var mine = l.cands.map { (l.weight * wordProb(l, $0), $0) }
            mine.sort { $0.0 > $1.0 }
            scored += mine.prefix(6).map { ($0.0, l.lexicon.display[$0.1]) }
        }
        scored += personalCandidates(pf)
        if let pn = personalNext() {
            for (w, c) in pn.follow where c >= 2 {
                let f = foldedUser(w)
                guard f.count > pf.count, f.starts(with: pf) else { continue }
                scored.append((pn.mix * Float(c) / Float(pn.n), displayFor(w)))
            }
        }
        scored.sort { $0.0 > $1.0 }
        var words: [String] = []
        for (_, d) in scored.prefix(8) {
            let w = matchCase(d, like: prefix)
            if !words.contains(w) { words.append(w) }
        }
        if words.isEmpty {
            let ns = prefix as NSString
            let comp = checker.completions(forPartialWordRange: NSRange(location: 0, length: ns.length),
                                           in: prefix, language: dominant.checkerLang) ?? []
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
        // sustitución de texto del iPad («qtal» → «¿Qué tal?»), como el teclado de Apple
        if let s = shortcuts[typed.lowercased()], !rejected.contains(typed.lowercased()) { return s }
        // «i» sola en inglés es «I»
        if typed == "i", let en = langs.first(where: { $0.code == "en" }), en.weight >= 0.5,
           !rejected.contains("i") {
            return "I"
        }
        guard typed.count >= 2, typed.allSatisfy({ $0.isLetter || $0 == "'" }) else { return nil }
        // primero tildes, eñes y apóstrofos: el vocabulario sale de la web, donde mucha
        // gente escribe sin ellos, así que «tambien», «anos» o «dont» están en él y sin esto
        // se daban por buenas. Solo en el idioma en que vas, para no convertir «papa» en
        // «papá» en una frase en inglés.
        let dom = dominant
        if spanishActive, let fix = TextEngine.estasRule(typed, recentTokens), !rejected.contains(typed.lowercased()) {
            return matchCase(fix, like: typed)
        }
        if dom.weight >= 0.5, let fix = accentFix(typed, dom) { return fix }
        // nombres solo de los idiomas en que puedes ir: «rosa» o «luna» son nombres en el
        // vocabulario inglés y no deben ponerse en mayúscula en una frase en español
        for l in langs.sorted(by: { $0.weight > $1.weight }) where l.weight >= 0.3 {
            if let fix = nameFix(typed, l) { return fix }
        }
        // nombre de tus contactos que no está en el vocabulario: con su mayúscula y tildes
        if let f = contactForm(typed) { return f }
        if user.count(typed) >= 2 || contactNames[typed.lowercased()] != nil { return nil }
        // buena en un idioma en que puedes ir: se respeta
        for l in langs where l.weight >= 0.3 {
            if l.lexicon.id(of: typed) != nil || checkerKnows(typed, l) { return nil }
        }
        // buena solo en el otro idioma («meeting» en una frase en español): compite con las
        // correcciones con ventaja, pero pesando lo poco probable que es ese idioma aquí. Así
        // «meeting» o «time» se respetan y «com» en español pasa a «con».
        var typedScore = log(Float(1e-7)) - 2 + 1.5
        for l in langs where l.weight < 0.3 {
            if let i = l.lexicon.id(of: typed) {
                typedScore = max(typedScore, log(l.weight * wordProb(l, i) + 1e-12) + 3)
            }
        }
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
        for l in langs where l.weight >= 0.05 {
            let lw = log(l.weight)
            for i in l.lexicon.byLength[n] ?? [] {
                let f = l.lexicon.folded[i]
                var mism = 0
                var s: Float = 0
                for j in 0..<n where f[j] != tf[j] {
                    mism += 1
                    if mism > 2 { break }
                    s += subCost(j, f[j])
                }
                if mism > 2 || (mism == 2 && n < 5) { continue }
                s += log(wordProb(l, i) + 1e-9) + lw
                if best == nil || s > best!.0 { best = (s, l.lexicon.display[i]) }
            }
        }
        // letras de más, de menos o cambiadas de orden («caasa», «csa», «csaa» → «casa»),
        // buscadas en el vocabulario propio y puntuadas con el modelo como las demás
        for l in langs where l.weight >= 0.05 {
            let lw = log(l.weight)
            for (key, cost) in TextEngine.editKeys(Fold.loose(typed)) {
                for i in l.lexicon.byLoose[key] ?? [] {
                    let s = cost + log(wordProb(l, i) + 1e-9) + lw
                    if best == nil || s > best!.0 { best = (s, l.lexicon.display[i]) }
                }
            }
        }
        // y lo que proponga el corrector del sistema (del idioma en que vas)
        let ns = typed as NSString
        let guesses = checker.guesses(forWordRange: NSRange(location: 0, length: ns.length), in: typed,
                                      language: dom.checkerLang) ?? []
        for g in guesses.prefix(6) {
            let gf = Fold.scalars(g)
            let ed = editDistance(gf, tf)
            guard ed <= 2 else { continue }
            let p: Float = dom.lexicon.id(of: g).map { wordProb(dom, $0) } ?? 2e-6
            let s = log(p + 1e-9) + log(dom.weight) - 3.0 * Float(ed) + (gf == tf ? 2.5 : 0)
            if best == nil || s > best!.0 { best = (s, g) }
        }
        guard let b = best, b.0 > typedScore else { return nil }
        let out = matchCase(b.1, like: typed)
        return out == typed ? nil : out
    }

    // MARK: reglas fijas de tildes (español)
    //
    // El modelo aprendió de la web, donde «hola que tal», «hola como estas» o «que haces?»
    // van casi siempre sin tilde (en el corpus, «hola que» sale 5 veces más que «hola
    // qué»), así que por mucho que se mire el contexto no las pone. Para saludos y
    // preguntas basta la gramática: estas reglas van antes que el modelo.

    /// Últimos tokens antes de la palabra que escribes (de `setContext`).
    private var recentTokens: [String] = []

    private var spanishActive: Bool { dominant.code == "es" && dominant.weight >= 0.5 }
    /// Si parece que escribes en inglés (para los emojis por nombre en inglés).
    var englishActive: Bool { dominant.code == "en" && dominant.weight >= 0.5 }

    private static let greetings: Set<String> = [
        "hola", "holaa", "holaaa", "holi", "ola", "buenas", "buenos", "dias", "días", "tardes", "noches",
        "ey", "eh", "hey", "oye", "oiga", "hello", "hi", "bueno", "venga", "jaja", "jajaja", "jeje",
    ]
    private static let sentenceEnds: Set<String> = [".", "!", "?", "¡", "¿", ":", ";", "…", "..."]

    /// Empieza frase: no hay nada antes o lo anterior es un fin de frase.
    private static func isStart(_ h: [String]) -> Bool {
        guard let last = h.last else { return true }
        return sentenceEnds.contains(last)
    }

    /// Lo anterior es un saludo, quizá con un nombre detrás: «hola», «hola,», «hola juan»,
    /// «buenas tardes, ana,».
    private static func afterGreeting(_ h: [String]) -> Bool {
        var t = h
        if t.last == "," { t.removeLast() }
        guard let last = t.last else { return false }
        if greetings.contains(last) { return true }
        t.removeLast()
        if t.last == "," { t.removeLast() }
        guard let prev = t.last, greetings.contains(prev) else { return false }
        return last.first?.isLetter == true
    }

    /// Verbos que van tras «cómo» en un saludo: «hola, como estas» → «cómo».
    private static let howVerbs: Set<String> = [
        "estas", "estás", "estais", "estáis", "esta", "está", "estan", "están", "estamos",
        "andas", "andais", "andáis", "anda", "vas", "va", "vais", "sigues", "sigue", "llevas",
        "lleváis", "te", "os", "fue", "ha", "has", "habéis",
    ]

    /// Tilde en la palabra anterior por regla: «que tal» al empezar o tras un saludo,
    /// «como estás» tras un saludo (al empezar frase, solo con verbos que no pueden ser
    /// otra cosa: «Como estas cosas…» se queda).
    private static func greetingRule(_ prev: String, _ cur: String, _ h: [String]) -> String? {
        let start = isStart(h), greet = afterGreeting(h)
        if prev == "que", cur == "tal", start || greet { return "qué" }
        if prev == "como" {
            if greet, howVerbs.contains(cur) { return "cómo" }
            if start, ["estás", "estáis", "andas", "andáis", "sigues", "llevas"].contains(cur) { return "cómo" }
        }
        return nil
    }

    /// «estas» o «esta» detrás de «qué tal», «cómo» o «dónde» es el verbo: «estás», «está».
    private static func estasRule(_ typed: String, _ h: [String]) -> String? {
        let low = typed.lowercased()
        guard let last = h.last else { return nil }
        let before = Array(h.dropLast())
        let howWhere = ["cómo", "dónde", "adónde"].contains(last)
            || (["como", "donde"].contains(last) && (isStart(before) || afterGreeting(before)))
        let whatsUp = last == "tal" && ["qué", "que"].contains(before.last ?? "")
            && (before.last == "qué" || isStart(Array(before.dropLast())) || afterGreeting(Array(before.dropLast())))
        switch low {
        case "estas", "estais": return howWhere || whatsUp ? (low == "estas" ? "estás" : "estáis") : nil
        case "esta", "estan": return howWhere ? (low == "esta" ? "está" : "están") : nil
        default: return nil
        }
    }

    private static let interrogatives: [String: String] = [
        "que": "qué", "como": "cómo", "donde": "dónde", "adonde": "adónde", "cuando": "cuándo",
        "quien": "quién", "quienes": "quiénes", "cual": "cuál", "cuales": "cuáles",
        "cuanto": "cuánto", "cuanta": "cuánta", "cuantos": "cuántos", "cuantas": "cuántas",
    ]
    private static let wordRegex = try! NSRegularExpression(pattern: "[\\p{L}']+")

    /// Al cerrar una pregunta con «?», la palabra que la abre lleva tilde: «que haces?» →
    /// «qué haces?», «hola, como vas?» → «cómo», «por que no vienes?» → «por qué».
    /// `sentence` es la pregunta sin el «?» (desde el último fin de frase o «¿»). Devuelve la
    /// palabra tal como está, la corregida y lo que va detrás de ella.
    func questionFix(_ sentence: String) -> (word: String, fixed: String, after: String)? {
        guard spanishActive else { return nil }
        let ns = sentence as NSString
        let ms = TextEngine.wordRegex.matches(in: sentence, range: NSRange(location: 0, length: ns.length))
        guard !ms.isEmpty else { return nil }
        func w(_ i: Int) -> String { ns.substring(with: ms[i].range).lowercased() }
        func commaAfter(_ i: Int) -> Bool {
            guard i + 1 < ms.count else { return false }
            let end = ms[i].range.location + ms[i].range.length
            return ns.substring(with: NSRange(location: end, length: ms[i + 1].range.location - end)).contains(",")
        }
        // antes de la pregunta solo puede haber texto que no sean palabras («¿», espacios)
        let lead = ns.substring(to: ms[0].range.location)
        guard lead.allSatisfy({ $0.isWhitespace || $0 == "¿" || $0 == "¡" }) else { return nil }
        var k = 0
        if TextEngine.greetings.contains(w(0)) {
            k = 1
            // un nombre tras el saludo: «hola juan, que tal?»
            if k + 1 < ms.count, commaAfter(k), TextEngine.interrogatives[w(k)] == nil { k += 1 }
        }
        guard k < ms.count else { return nil }
        if w(k) == "por", k + 1 < ms.count, w(k + 1) == "que" { k += 1 }
        let low = w(k)
        guard let fix = TextEngine.interrogatives[low], !rejected.contains(low) else { return nil }
        // «que si vienes?», «que sí?»: es el «que» de repetir lo dicho
        if low == "que", k + 1 < ms.count, ["si", "sí"].contains(w(k + 1)) { return nil }
        let word = ns.substring(with: ms[k].range)
        let after = ns.substring(from: ms[k].range.location + ms[k].range.length)
        return (word, matchCase(fix, like: word), after)
    }

    // MARK: tildes, eñe, apóstrofos y nombres

    /// Tildes que la RAE ya no recomienda: nunca se ponen solas.
    private static let neverAccent: Set<String> = [
        "sólo", "éste", "ésta", "éstos", "éstas", "ése", "ésa", "ésos", "ésas",
        "aquél", "aquélla", "aquéllos", "aquéllas",
    ]
    /// Palabras que ya no se corrigen: las elegiste tal cual en la barra o deshiciste su
    /// corrección dos veces.
    private var rejected = Set(Store.defaults.stringArray(forKey: "rechazadas") ?? [])
    /// Correcciones deshechas una vez (borrando justo después) y cuándo: puede ser sin querer
    /// o probando, así que hasta la segunda no cuentan, y una suelta caduca a los 30 días.
    private var undone = Store.defaults.dictionary(forKey: "deshechas2") as? [String: Double] ?? [:]
    private static let undoExpiry: Double = 30 * 24 * 3600

    /// Pone la tilde, la eñe o el apóstrofo que falta si en esta frase la forma con ellos es
    /// claramente más probable que la escrita. Solo añade, nunca quita lo que has puesto.
    ///  - Palabra clara (la forma sin marca es rara por sí sola: tambien, dia, anos, dont):
    ///    basta con que la otra sea 3 veces más probable aquí.
    ///  - Par ambiguo (las dos son corrientes: esta/está, si/sí, el/él, its/it's): hace
    ///    falta 10 veces y que el modelo de idioma haya visto la frase («Juan esta» →
    ///    «está», pero «esta mañana» se queda).
    private func accentFix(_ typed: String, _ l: Language) -> String? {
        let low = typed.lowercased()
        guard !rejected.contains(low), let ids = l.lexicon.byLoose[Fold.looseKey(low)] else { return nil }
        let raw = TextEngine.rawScalars(low)
        let typedId = l.lexicon.id(of: low)
        var best: (p: Float, i: Int)?
        for i in ids where i != typedId {
            let w = l.lexicon.words[i]
            if TextEngine.neverAccent.contains(w) { continue }
            guard TextEngine.addsMarks(w, to: raw) else { continue }
            let p = wordProb(l, i)
            if best == nil || p > best!.p { best = (p, i) }
        }
        guard let b = best else { return nil }
        // si Apple dice que sin tilde no existe («mio», «tambien», «dont»), se pone siempre: el
        // modelo aprendió de la web, donde se escribe mucho así, y no es de fiar para esto
        if let tid = typedId, user.count(low) >= 2 || checkerKnows(low, l) {
            let ambiguous = l.lexicon.unigram[tid] >= l.lexicon.unigram[b.i] * 0.5
            if ambiguous && l.nextWord == nil { return nil }     // sin contexto no se arriesga
            let need: Float = ambiguous ? 10 : 3
            guard b.p > need * wordProb(l, tid) else { return nil }
        } else if typedId == nil, langs.contains(where: { $0 !== l && $0.lexicon.id(of: low) != nil }) {
            return nil      // es una palabra del otro idioma
        }
        let out = matchCase(l.lexicon.display[b.i], like: typed)
        return out == typed ? nil : out
    }

    /// Tilde en la palabra anterior ahora que se sabe la siguiente: «que» sola no se puede
    /// decidir, pero «que tal» sí es «qué tal». Compara P(variante | antes) · P(siguiente |
    /// antes, variante) con lo mismo sin tilde y la pone si es 5 veces más probable. Medido
    /// con modelo/probar_tildes.py en frases de gente que pone tildes: arregla el 79 % de
    /// las que faltan (solo con lo anterior, el 62 %) y estropea el 0,43 % de las que iban
    /// sin tilde (antes el 0,34 %). `head` es el texto antes de `prev`. Solo llama a
    /// `completion` (en el hilo principal) si hay que cambiarla.
    func previousAccentFix(head: String, prev: String, cur: String, completion: @escaping (String) -> Void) {
        let l = dominant
        let low = prev.lowercased()
        let h = TextEngine.contextTokens(head)
        // saludos y preguntas: el modelo los aprendió de la web, casi siempre sin tilde
        if spanishActive, !rejected.contains(low),
           let r = TextEngine.greetingRule(low, cur.lowercased(), h) ?? TextEngine.conjunctionRule(low, cur.lowercased(), h) {
            completion(matchCase(r, like: prev))
            return
        }
        guard l.weight >= 0.5, let m = l.lm, !rejected.contains(low),
              let tid = l.lexicon.id(of: low), let cid = l.lexicon.id(of: cur.lowercased()) else { return }
        let raw = TextEngine.rawScalars(low)
        let vars = (l.lexicon.byLoose[Fold.looseKey(low)] ?? []).filter { i in
            let w = l.lexicon.words[i]
            return i != tid && !TextEngine.neverAccent.contains(w) && TextEngine.addsMarks(w, to: raw)
        }
        // erratas que dan otra palabra que existe («la cada es» → «casa»): solo en español,
        // que es donde está medido (modelo/probar_erratas.py)
        let typos = spanishActive ? typoVariants(low, l).filter { $0 != tid } : []
        guard !vars.isEmpty || !typos.isEmpty else { return }
        let ctx = TextEngine.ids(h, l)
        queue.async { [weak self] in
            let a = m.nextProbs(ctx)
            func score(_ i: Int) -> Float { log(a[i] + 1e-12) + log(m.nextProbs(ctx + [i])[cid] + 1e-12) }
            let base = score(tid)
            /// La mejor de `ids` si gana a lo escrito por más de `ratio`. Como P(siguiente) ≤ 1,
            /// la que ni con eso llegaría no se calcula (cada una es una pasada del modelo).
            func winner(_ ids: [Int], _ ratio: Float) -> Int? {
                let need = base + log(ratio)
                var b: (s: Float, i: Int)?
                for v in ids.filter({ log(a[$0] + 1e-12) > need }).sorted(by: { a[$0] > a[$1] }).prefix(3) {
                    let s = score(v)
                    if s > need, b == nil || s > b!.s { b = (s, v) }
                }
                return b?.i
            }
            var out: String?
            if let i = winner(vars, 5) { out = l.lexicon.display[i] }
            // otra palabra: hace falta mucha más seguridad que para una tilde. Con ×50, en
            // frases de chat arregla el 94 % de estas erratas y cambia el 0,07 % de las
            // palabras buenas que tienen una vecina que existe
            else if let i = winner(typos, 50) { out = l.lexicon.display[i] }
            guard let o = out else { return }
            DispatchQueue.main.async {
                guard let self = self else { return }
                let r = self.matchCase(o, like: prev)
                if r != prev { completion(r) }
            }
        }
    }

    /// Nombres propios: «garcia» → «García», «adrian» → «Adrián», «madrid» → «Madrid».
    ///  - Tilde: si la forma con tilde, también nombre, es al menos 1,5 veces más frecuente
    ///    (no se mira el contexto: el modelo apenas puede adivinar un nombre). «Oscar» o
    ///    «Angela», que se escriben mucho sin tilde, se quedan como están.
    ///  - Mayúscula: solo si el corrector de Apple da la palabra en minúscula por mal escrita.
    ///    Así «universidad», «internet» o «iglesia», que en las noticias suelen ir con
    ///    mayúscula, no se tocan.
    private func nameFix(_ typed: String, _ l: Language) -> String? {
        let low = typed.lowercased()
        guard !rejected.contains(low), let tid = l.lexicon.id(of: low), isName(l, tid) else { return nil }
        let raw = TextEngine.rawScalars(low)
        var target = tid
        var bestU: Float = 0
        for i in l.lexicon.byLoose[Fold.looseKey(low)] ?? [] where i != tid && isName(l, i) {
            if l.lexicon.unigram[i] > bestU, TextEngine.addsMarks(l.lexicon.words[i], to: raw) {
                bestU = l.lexicon.unigram[i]
                target = i
            }
        }
        if target != tid && bestU < 1.5 * l.lexicon.unigram[tid] { target = tid }
        if target == tid {
            // solo falta la mayúscula
            guard typed == low, !checkerKnows(low, l) else { return nil }
        }
        let out = matchCase(l.lexicon.display[target], like: typed)
        return out == typed ? nil : out
    }

    /// Su forma preferida empieza por mayúscula y no es una sigla (PP, ONU...).
    private func isName(_ l: Language, _ i: Int) -> Bool {
        let d = l.lexicon.display[i]
        return d.first?.isUppercase == true && d != d.uppercased()
    }

    private static func rawScalars(_ s: String) -> [UInt32] {
        s.precomposedStringWithCanonicalMapping.unicodeScalars.map { $0.value }
    }

    /// `variant` es lo escrito con alguna tilde, eñe o apóstrofo de más: sin apóstrofos, cada
    /// letra es igual o la escrita es la base sin marca de la de la variante. Nunca quita
    /// nada que hayas puesto.
    private static func addsMarks(_ variant: String, to raw: [UInt32]) -> Bool {
        let ap: UInt32 = 0x27
        let v = rawScalars(variant)
        guard v.filter({ $0 == ap }).count >= raw.filter({ $0 == ap }).count else { return false }
        let vs = v.filter { $0 != ap }, rs = raw.filter { $0 != ap }
        guard vs.count == rs.count else { return false }
        for j in 0..<vs.count where vs[j] != rs[j] {
            if Fold.looseScalar(Fold.scalar(vs[j])) != rs[j] { return false }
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

    /// Coste de una letra de más, de menos o de dos cambiadas de orden (en log de
    /// probabilidad). Sacado con modelo/probar_correccion.py: ver RESUMEN.
    static let editCost: Float = -6
    /// Letra de más repetida («caasa»): es el fallo más típico, cuesta menos.
    static let doubleBonus: Float = 1.5

    /// Claves (como `Fold.looseKey`) de lo que sale quitando una letra, poniendo una o
    /// cambiando dos seguidas de orden, con su coste.
    static func editKeys(_ w: [UInt32]) -> [(String, Float)] {
        func key(_ v: [UInt32]) -> String {
            var s = String.UnicodeScalarView()
            for x in v { if let u = Unicode.Scalar(x) { s.append(u) } }
            return String(s)
        }
        let n = w.count
        var out: [(String, Float)] = []
        for i in 0..<n {
            var v = w
            v.remove(at: i)
            let double = (i > 0 && w[i] == w[i - 1]) || (i + 1 < n && w[i] == w[i + 1])
            out.append((key(v), editCost + (double ? doubleBonus : 0)))
        }
        for i in 0...n {
            for c in UInt32(97)...UInt32(122) {
                var v = w
                v.insert(c, at: i)
                out.append((key(v), editCost))
            }
        }
        if n >= 2 {
            for i in 0..<(n - 1) where w[i] != w[i + 1] {
                var v = w
                v.swapAt(i, i + 1)
                out.append((key(v), editCost))
            }
        }
        return out
    }

    /// Teclas vecinas en el teclado (misma fila o la de al lado).
    private static let typoNeighbors: [Character: [Character]] = {
        let rows = ["qwertyuiop", "asdfghjklñ", "zxcvbnm"]
        let shift: [Double] = [0, 0.35, 0.85]
        var pos: [Character: (x: Double, r: Int)] = [:]
        for (r, row) in rows.enumerated() {
            for (i, c) in row.enumerated() { pos[c] = (Double(i) + shift[r], r) }
        }
        var out: [Character: [Character]] = [:]
        for (a, pa) in pos {
            out[a] = pos.compactMap { b, pb in
                guard b != a, abs(pa.r - pb.r) <= 1 else { return nil }
                return abs(pa.x - pb.x) <= (pa.r == pb.r ? 1.1 : 0.9) ? b : nil
            }
        }
        return out
    }()

    /// Palabras del vocabulario que salen cambiando una letra por la de una tecla vecina.
    private func typoVariants(_ w: String, _ l: Language) -> [Int] {
        let chars = Array(w)
        guard chars.count >= 2, chars.allSatisfy({ $0.isLetter }) else { return [] }
        var out = Set<Int>()
        for i in chars.indices {
            let base: Character = chars[i] == "ñ" ? "ñ" : (Fold.string(String(chars[i])).first ?? chars[i])
            for n in TextEngine.typoNeighbors[base] ?? [] {
                var v = chars
                v[i] = n
                if let id = l.lexicon.id(of: String(v)) { out.insert(id) }
            }
        }
        return Array(out)
    }

    /// «y» → «e» delante de i/hi («padres e hijos», «Juan e Isabel») y «o» → «u» delante de
    /// o/ho («siete u ocho», «uno u otro»). No delante de hie/hia («agua y hielo»), ni con
    /// la «y» que abre frase («¿Y Isabel?»).
    private static func conjunctionRule(_ prev: String, _ cur: String, _ h: [String]) -> String? {
        let f = Array(Fold.string(cur))
        guard f.count >= 2 else { return nil }
        let vowels: Set<Character> = ["a", "e", "o", "u"]
        if prev == "y", !isStart(h) {
            if f[0] == "i", !vowels.contains(f[1]) { return "e" }
            if f[0] == "h", f[1] == "i", f.count > 2, !vowels.contains(f[2]) { return "e" }
        }
        if prev == "o" {
            if f[0] == "o" || (f[0] == "h" && f[1] == "o") { return "u" }
        }
        return nil
    }

    // MARK: vocabulario tuyo (lo que escribes, tus contactos y tus sustituciones)

    /// Nombres y apellidos de tus contactos («garcia» → «García»), del léxico que iPadOS
    /// da a los teclados (`requestSupplementaryLexicon`).
    private var contactNames: [String: String] = [:]
    /// Sustituciones de Ajustes > General > Teclado («qtal» → «¿Qué tal?»).
    private var shortcuts: [String: String] = [:]

    func setSupplementary(_ entries: [(input: String, text: String)]) {
        var names: [String: String] = [:]
        var subs: [String: String] = [:]
        for e in entries {
            let input = e.input.trimmingCharacters(in: .whitespaces)
            let text = e.text
            guard !input.isEmpty, !text.isEmpty else { continue }
            if input == text {
                // contactos: vienen los nombres y apellidos sueltos
                for part in text.split(separator: " ") where part.count >= 2 && part.allSatisfy({ $0.isLetter }) {
                    let p = String(part)
                    names[p.lowercased()] = p
                }
            } else if input.count >= 2, input.allSatisfy({ $0.isLetter || $0 == "'" }) {
                subs[input.lowercased()] = text
            }
        }
        contactNames = names
        shortcuts = subs
        version += 1
    }

    /// Lo que sueles escribir detrás de la palabra anterior. `mix` es cuánto pesa frente
    /// al modelo: crece con las veces que has escrito algo detrás de esa palabra, hasta 0,4.
    private func personalNext() -> (mix: Float, follow: [String: Int], n: Int)? {
        guard let prev = recentTokens.last, prev.first?.isLetter == true else { return nil }
        let f = user.followers(prev)
        let n = f.values.reduce(0, +)
        guard n >= 2 else { return nil }
        return (0.4 * Float(n) / Float(n + 5), f, n)
    }

    /// Cómo se escribe una palabra guardada en minúscula: la del vocabulario o la tuya.
    private func displayFor(_ w: String) -> String {
        if let i = dominant.lexicon.id(of: w) { return dominant.lexicon.display[i] }
        for l in langs { if let i = l.lexicon.id(of: w) { return l.lexicon.display[i] } }
        return user.form(w)
    }

    /// Has escrito `word` justo detrás de `prev`.
    func learnPair(_ prev: String, _ word: String) {
        let ok: (String) -> Bool = { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0 == "'" } }
        guard ok(prev), ok(word) else { return }
        user.learnPair(prev, word)
        version += 1
    }

    private func inAnyLexicon(_ w: String) -> Bool {
        langs.contains { $0.lexicon.id(of: w) != nil }
    }

    private func foldedUser(_ w: String) -> [UInt32] {
        if let f = userFolded[w] { return f }
        let f = Fold.scalars(w)
        userFolded[w] = f
        return f
    }

    /// Escrito en minúscula y es un contacto que el vocabulario no tiene: su forma buena.
    private func contactForm(_ typed: String) -> String? {
        let low = typed.lowercased()
        guard typed == low, !rejected.contains(low), let f = contactNames[low], f != typed,
              !inAnyLexicon(low) else { return nil }
        return f
    }

    /// Palabras que no están en el vocabulario del modelo pero son tuyas: las que has
    /// escrito al menos dos veces («Wiloc», «jajaj») y los nombres de tus contactos. Sin
    /// esto dejaban de corregirse, pero la barra nunca las ofrecía al empezar a escribirlas.
    /// Pesan según las veces que las usas, por debajo de una palabra muy probable aquí.
    private func personalCandidates(_ pf: [UInt32]) -> [(Float, String)] {
        guard !pf.isEmpty else { return [] }
        var out: [(Float, String)] = []
        for (w, c) in user.counts where c >= 2 {
            let f = foldedUser(w)
            guard f.count > pf.count, f.starts(with: pf), !inAnyLexicon(w) else { continue }
            out.append((min(0.002 * Float(c), 0.05), user.form(w)))
        }
        for (w, d) in contactNames where user.count(w) < 2 {
            let f = foldedUser(w)
            guard f.count > pf.count, f.starts(with: pf), !inAnyLexicon(w) else { continue }
            out.append((0.001, d))
        }
        return out
    }

    // MARK: aprendizaje

    func learn(_ word: String) {
        guard word.count >= 2, word.allSatisfy({ $0.isLetter || $0 == "'" }) else { return }
        user.learn(word)
        version += 1
    }

    /// Te has quedado con `original` en vez de `corrected`. `deliberate`: lo elegiste en la
    /// barra de sugerencias (cuenta del todo, se aprende a la primera). Si no, deshiciste la
    /// corrección borrando, que puede ser sin querer: como en Android, esa vez se respeta y la
    /// corrección pierde el punto que ganó al ponerla, pero tu palabra no se aprende hasta
    /// que deshaces la misma otra vez dentro de 30 días.
    func learnRejected(_ original: String, corrected: String?, deliberate: Bool) {
        let low = original.lowercased()
        if let c = corrected, c.lowercased() != low { user.unlearn(c) }
        let now = Date().timeIntervalSince1970
        undone = undone.filter { now - $0.value < TextEngine.undoExpiry }
        if deliberate || undone[low] != nil {
            user.learn(original, weight: 3)
            UITextChecker.learnWord(original)
            rejected.insert(low)
            undone[low] = nil
        } else {
            undone[low] = now
        }
        Store.defaults.set(Array(rejected), forKey: "rechazadas")
        Store.defaults.set(undone, forKey: "deshechas2")
        version += 1
    }

    /// Una sola vez: hasta la 1.0.26 bastaba deshacer una corrección para que la palabra no
    /// se corrigiera nunca más, y probando el teclado es fácil que se colara alguna.
    private func forgetOldRejections() {
        let flag = "rechazadasLimpias1"
        guard !Store.defaults.bool(forKey: flag) else { return }
        for w in rejected {
            UITextChecker.unlearnWord(w)
            user.forget(w)
        }
        rejected = []
        Store.defaults.set([String](), forKey: "rechazadas")
        Store.defaults.removeObject(forKey: "deshechas")
        Store.defaults.set(true, forKey: flag)
    }

    func save() {
        user.save()
        // para la lista de la app: palabras tuyas que el vocabulario no tiene (las que te
        // sugiere por ti) y las que no corrige, con la forma en que las escribes
        let nuevas = user.counts.filter { w, c in c >= 2 && langs.allSatisfy { $0.lexicon.index[w] == nil } }
            .keys.map { user.form($0) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        Store.defaults.set(nuevas, forKey: Aprendidas.palabrasKey)
        let noCorregir = rejected.map { user.form($0) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        Store.defaults.set(noCorregir, forKey: Aprendidas.noCorregirKey)
    }

    /// Olvida lo que has borrado en la lista de la app. Dice si había algo.
    func applyPendingForgets() -> Bool {
        let p = Aprendidas.pendientes()
        for w in p { forget(w) }
        if !p.isEmpty { save() }
        return !p.isEmpty
    }

    /// Probabilidad mínima para enseñar emojis del modelo (el más probable tiene que pasarla;
    /// modelo/probar_emojis.py) y para que entren los otros dos (modelo/probar_orden_emojis.py).
    static let emojiThreshold: Float = 0.005
    static let emojiFloor: Float = 0.002

    /// Los emojis (hasta 3) que el modelo ve como siguiente «palabra» (tras un espacio), si el
    /// más probable pasa del umbral. El primero, el más probable; los otros dos, los que la
    /// frase hace más probables que de costumbre (log p − 0,5 · log p sin contexto, como en la
    /// búsqueda), que son más concretos: «qué asco de lluvia» → 😭 🥵 🌧️ en vez de 😭 😍.
    /// Medido en tuits (modelo/probar_orden_emojis.py): acierta igual (33,4 % frente a 33,2 %).
    ///
    /// Con los dos idiomas con emojis, cada uno pesa lo que pesa su idioma y un mismo emoji
    /// suma lo de los dos.
    func nextEmojis() -> [String] {
        var cands: [String: (p: Float, s: Float)] = [:]
        for l in langs {
            guard let nw = l.nextWord else { continue }
            let end = min(nw.count, l.lexicon.words.count)
            guard l.lexicon.firstEmojiId < end else { continue }
            for i in l.lexicon.firstEmojiId..<end {
                let p = nw[i] * l.weight
                guard p >= TextEngine.emojiFloor else { continue }
                let prior = l.emojiPrior.map { i < $0.count ? $0[i] : 1 } ?? 1
                let s = log(p) - 0.5 * log(prior + 1e-12)
                let e = l.lexicon.display[i]
                let old = cands[e]
                cands[e] = ((old?.p ?? 0) + p, max(old?.s ?? -.infinity, s))
            }
        }
        guard let first = cands.max(by: { $0.value.p < $1.value.p }), first.value.p >= TextEngine.emojiThreshold
        else { return [] }
        return [first.key] + cands.filter { $0.key != first.key }.sorted { $0.value.s > $1.value.s }.prefix(2).map { $0.key }
    }

    /// Busca emojis con el modelo, que no sabe sus nombres pero sí qué emoji va detrás de
    /// cada frase (lo aprendió de tuits): «finde» → 🤙 🍻, «resaca» → 😣 🥴, «cumple» → 🎂 🥳.
    /// Se divide por lo probable que es cada emoji sin contexto (elevado a 0,5) para que no
    /// salgan siempre 😂 ❤️ 😍 (modelo/probar_busqueda_emojis.py). Solo con palabras enteras
    /// que conoce; `completion` va en el hilo principal.
    func searchEmojis(_ query: String, completion: @escaping ([String]) -> Void) {
        let toks = Tok.tokenize(query)
        // el idioma con emojis que conoce todas las palabras buscadas, primero el que usas más
        let l = langs.sorted { $0.weight > $1.weight }.first { l in
            l.lm != nil && l.lexicon.firstEmojiId < l.lexicon.words.count
                && toks.allSatisfy { l.lexicon.index[$0] != nil }
        }
        guard let l = l, let m = l.lm, !toks.isEmpty else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        let lex = l.lexicon
        let end = min(lex.words.count, m.vocab)
        guard lex.firstEmojiId < end else { DispatchQueue.main.async { completion([]) }; return }
        let ids = TextEngine.ids(toks, l)
        let known = l.emojiPrior
        queue.async {
            let prior = known ?? m.nextProbs([])
            let p = m.nextProbs(ids)
            var s: [(Float, Int)] = []
            for i in lex.firstEmojiId..<end { s.append((log(p[i] + 1e-12) - 0.5 * log(prior[i] + 1e-12), i)) }
            let top = s.sorted { $0.0 > $1.0 }.prefix(8).map { lex.display[$0.1] }
            DispatchQueue.main.async { completion(top) }
        }
    }

    /// Si es una palabra que ha aprendido de ti (o que pediste no corregir).
    func canForget(_ word: String) -> Bool {
        let low = word.lowercased()
        return user.count(low) > 0 || rejected.contains(low) || undone[low] != nil
    }

    /// Olvida una palabra aprendida: deja de proponerla por ti y vuelve a corregirse.
    func forget(_ word: String) {
        let low = word.lowercased()
        user.forget(low)
        Emojis.olvidar(low)
        UITextChecker.unlearnWord(word)
        UITextChecker.unlearnWord(low)
        rejected.remove(low)
        undone[low] = nil
        Store.defaults.set(Array(rejected), forKey: "rechazadas")
        Store.defaults.set(undone, forKey: "deshechas2")
        userFolded = [:]
        version += 1
    }

    /// Marca de la última copia restaurada que se ha leído.
    private var loadedRestore = Store.defaults.double(forKey: Backup.restoredKey)

    /// Si la app ha restaurado una copia desde que se leyó lo aprendido, se vuelve a leer.
    func reloadIfRestored() -> Bool {
        guard Store.defaults.double(forKey: Backup.restoredKey) != loadedRestore else { return false }
        reloadLearned()
        return true
    }

    /// Vuelve a leer lo aprendido tras restaurar una copia de seguridad.
    func reloadLearned() {
        loadedRestore = Store.defaults.double(forKey: Backup.restoredKey)
        user.load()
        userFolded = [:]
        rejected = Set(Store.defaults.stringArray(forKey: "rechazadas") ?? [])
        undone = Store.defaults.dictionary(forKey: "deshechas2") as? [String: Double] ?? [:]
        version += 1
    }
}
