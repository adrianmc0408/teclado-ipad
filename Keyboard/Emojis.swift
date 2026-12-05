import CoreText
import Foundation

/// Emojis: los del panel (la lista completa de Unicode en `Resources/emojis.tsv`, generada con
/// `modelo/generar_emojis.py`), sus tonos de piel, los recientes y los que se sugieren tras
/// una palabra.
enum Emojis {
    /// Un emoji del panel con sus tonos de piel (ninguno si no tiene).
    struct Item {
        let base: String
        let tonos: [String]
    }

    /// Categorías del panel (símbolo de la pestaña y sus emojis), solo con lo que este iPad
    /// sabe dibujar. Se lee la primera vez que se abre el panel.
    static let categorias: [(icono: String, items: [Item])] = cargar()

    /// Cualquier forma (la base o con tono) → su emoji con todos los tonos.
    private static let porForma: [String: Item] = {
        var d: [String: Item] = [:]
        for c in categorias {
            for it in c.items {
                d[it.base] = it
                for t in it.tonos { d[t] = it }
            }
        }
        return d
    }()

    /// La forma que usa el modelo (sin tono ni FE0F, `Tok.emojiKey`) → su emoji.
    private static let porClave: [String: Item] = {
        var d: [String: Item] = [:]
        for c in categorias { for it in c.items { d[Tok.emojiKey(it.base)] = d[Tok.emojiKey(it.base)] ?? it } }
        return d
    }()

    static func item(_ e: String) -> Item? { porForma[e] ?? porClave[Tok.emojiKey(e)] }

    private static func cargar() -> [(icono: String, items: [Item])] {
        guard let url = Bundle(for: TextEngine.self).url(forResource: "emojis", withExtension: "tsv"),
              let txt = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [(icono: String, items: [Item])] = []
        for l in txt.components(separatedBy: .newlines) where !l.isEmpty {
            if l.hasPrefix("@") {
                out.append((icono: String(l.dropFirst()), items: []))
                continue
            }
            let f = l.components(separatedBy: "\t")
            guard f.count >= 2, !out.isEmpty, let v = Double(f[1]), soportado(f[0], v) else { continue }
            var tonos: [String] = []
            if f.count >= 3 {
                for t in f[2].split(separator: " ") {
                    let par = t.split(separator: ":")
                    guard par.count == 2, let tv = Double(par[1]) else { continue }
                    let e = String(par[0])
                    if soportado(e, tv) { tonos.append(e) }
                }
            }
            out[out.count - 1].items.append(Item(base: f[0], tonos: tonos))
        }
        return out.filter { !$0.items.isEmpty }
    }

    // MARK: qué sabe dibujar el iPad

    /// Versión de emoji que trae seguro cada iPadOS (17.0: 15.0; 17.4: 15.1; 18.4: 16.0).
    private static let versionSegura: Double = {
        if #available(iOS 18.4, *) { return 16.0 }
        if #available(iOS 17.4, *) { return 15.1 }
        return 15.0
    }()

    /// Los más nuevos se prueban uno a uno: valen si la fuente de emojis del sistema los
    /// dibuja como un solo dibujo (si no, saldrían un cuadrado o varios emojis sueltos).
    private static func soportado(_ e: String, _ v: Double) -> Bool {
        v <= versionSegura || dibujable(e)
    }

    private static let fuente = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)

    private static func dibujable(_ e: String) -> Bool {
        let s = NSAttributedString(string: e, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): fuente])
        let line = CTLineCreateWithAttributedString(s)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], runs.count == 1,
              CTRunGetGlyphCount(runs[0]) == 1 else { return false }
        let attrs = CTRunGetAttributes(runs[0]) as NSDictionary
        guard let f = attrs[kCTFontAttributeName as String] else { return false }
        let font = f as! CTFont
        return (CTFontCopyPostScriptName(font) as String) == "AppleColorEmoji"
    }

    // MARK: tonos de piel

    private static let tonosKey = "tonosEmoji"

    private static var tonosElegidos: [String: String] {
        Store.defaults.dictionary(forKey: tonosKey) as? [String: String] ?? [:]
    }

    /// Cómo se ve un emoji: con el último tono que elegiste para él.
    static func conTono(_ it: Item) -> String {
        guard !it.tonos.isEmpty, let t = tonosElegidos[it.base], it.tonos.contains(t) else { return it.base }
        return t
    }

    /// Para las sugerencias de la barra: 👍 con tu tono si ya lo elegiste.
    static func conTono(_ e: String) -> String { item(e).map { conTono($0) } ?? e }

    static func elegirTono(_ it: Item, _ e: String) {
        var d = tonosElegidos
        d[it.base] = e == it.base ? nil : e
        Store.defaults.set(d, forKey: tonosKey)
    }

    // MARK: recientes

    private static let recientesKey = "emojisRecientes"

    static var recientes: [String] { Store.defaults.stringArray(forKey: recientesKey) ?? [] }

    static func usado(_ e: String) {
        var r = recientes.filter { $0 != e }
        r.insert(e, at: 0)
        Store.defaults.set(Array(r.prefix(32)), forKey: recientesKey)
    }

    // MARK: sugerencia tras una palabra

    /// Los emojis (hasta 3) que van con una palabra. Por orden: los que sueles poner tú detrás
    /// de ella, las risas («jajaja» → 😂 🤣 😆) y las palabras clave oficiales de Unicode en
    /// español («cerveza» → 🍺 🍻; `Resources/emojis_palabras.tsv`, generado con
    /// `modelo/generar_palabras_emoji.py`). Con el tono de piel que elegiste.
    ///
    /// También la bandera de un país («Italia», «Japan» → 🇮🇹 🇯🇵) y, si escribes en inglés
    /// (`ingles`), los emojis cuyo nombre de Unicode lleva la palabra («beer» → 🍺 🍻).
    static func para(_ palabra: String, ingles: Bool = false) -> [String] {
        let w = plegar(palabra)
        guard w.count >= 2 else { return [] }
        var out = tuyosDe(w)
        if ["jaja", "jeje", "jiji", "haha", "jsjs", "jajs", "xdd"].contains(where: { w.hasPrefix($0) }) || w == "xd" {
            out += ["😂", "🤣", "😆"]
        }
        let variantes = [w, w.hasSuffix("s") ? String(w.dropLast()) : "", w.hasSuffix("es") ? String(w.dropLast(2)) : ""]
            .filter { $0.count >= 3 }
        for v in variantes {
            if let es = porPalabra[v] { out += es; break }
        }
        if let f = porPais[w] { out.append(f) }
        if ingles {
            for v in variantes {
                if let en = porNombreEN[v] { out += en; break }
            }
        }
        return juntar([out])
    }

    /// Solo los que sueles poner tú detrás de la palabra (van antes que lo que diga el modelo).
    static func tuyosPara(_ palabra: String) -> [String] {
        juntar([tuyosDe(plegar(palabra))])
    }

    /// Une listas por orden, sin repetir (👍 y 👍🏽 son el mismo), con tu tono y hasta 3.
    static func juntar(_ listas: [[String]]) -> [String] {
        var out: [String] = []
        var vistos = Set<String>()
        for l in listas {
            for e in l {
                let base = item(e)?.base ?? e
                guard vistos.insert(base).inserted else { continue }
                out.append(conTono(base))
                if out.count == 3 { return out }
            }
        }
        return out
    }

    private static func plegar(_ w: String) -> String {
        w.lowercased().folding(options: .diacriticInsensitive, locale: nil)
    }

    private static let porPalabra: [String: [String]] = {
        guard let url = Bundle(for: TextEngine.self).url(forResource: "emojis_palabras", withExtension: "tsv"),
              let txt = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var d: [String: [String]] = [:]
        for l in txt.components(separatedBy: .newlines) {
            let f = l.components(separatedBy: "\t")
            if f.count == 2 { d[f[0]] = f[1].split(separator: " ").map(String.init) }
        }
        return d
    }()

    // MARK: los emojis que pones tú

    private static let tuyosKey = "parejasEmoji"
    private static var tuyos: [String: [String: Int]] {
        Store.defaults.dictionary(forKey: tuyosKey) as? [String: [String: Int]] ?? [:]
    }

    /// Los que más pones detrás de la palabra (2 veces o más), del más usado al menos.
    private static func tuyosDe(_ w: String) -> [String] {
        guard let m = tuyos[w] else { return [] }
        return m.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.map { $0.key }
    }

    /// Has puesto `e` justo detrás de `palabra` (desde la barra o el panel).
    static func aprender(_ e: String, tras palabra: String) {
        let w = plegar(palabra)
        guard (2...30).contains(w.count) else { return }
        let base = item(e)?.base ?? e
        var d = tuyos
        d[w, default: [:]][base, default: 0] += 1
        if d.count > 3000 {   // conserva las palabras con más emojis puestos
            let keep = d.sorted { $0.value.values.reduce(0, +) > $1.value.values.reduce(0, +) }.prefix(2000)
            d = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        Store.defaults.set(d, forKey: tuyosKey)
    }

    /// Al olvidar una palabra aprendida, también sus emojis.
    static func olvidar(_ palabra: String) {
        var d = tuyos
        guard d.removeValue(forKey: plegar(palabra)) != nil else { return }
        Store.defaults.set(d, forKey: tuyosKey)
    }

    // MARK: buscar

    /// Las palabras de cada emoji para buscarlo, de `emojis_buscar.tsv` (`modelo/generar_busqueda_emoji.py`):
    /// nombre y palabras clave oficiales de Unicode en español y en inglés (CLDR) más las de su
    /// grupo («animal», «comida», «bebida»...), y su puesto entre los más usados. Los que no
    /// están (banderas y algunos con ZWJ) usan el país (`Locale`) y el nombre que da el iPad.
    private struct Entrada {
        let base: String
        let esN: [String], esK: [String], enN: [String], enK: [String]
        let usado: Int      // puesto entre los más usados (1 = 😂), 0 si no está
    }

    private static let indice: [Entrada] = {
        var tabla: [String: [String]] = [:]
        if let url = Bundle(for: TextEngine.self).url(forResource: "emojis_buscar", withExtension: "tsv"),
           let txt = try? String(contentsOf: url, encoding: .utf8) {
            for l in txt.split(whereSeparator: \.isNewline) {
                let c = l.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                if c.count >= 6 { tabla[c[0]] = c }
            }
        }
        func ws(_ s: String) -> [String] { s.split(separator: " ").map(String.init) }
        let paisES = Locale(identifier: "es_ES"), paisEN = Locale(identifier: "en_US")
        var out: [Entrada] = []
        for c in categorias {
            for it in c.items {
                let k = Tok.emojiKey(it.base)
                if let f = tabla[k], !(f[1].isEmpty && f[3].isEmpty) {
                    out.append(Entrada(base: it.base, esN: ws(f[1]), esK: ws(f[2]), enN: ws(f[3]), enK: ws(f[4]),
                                       usado: Int(f[5]) ?? 0))
                } else if let code = region(it.base) {
                    out.append(Entrada(base: it.base, esN: palabras(paisES.localizedString(forRegionCode: code) ?? ""),
                                       esK: ["bandera", "pais"],
                                       enN: palabras(paisEN.localizedString(forRegionCode: code) ?? ""),
                                       enK: ["flag", "country"], usado: 0))
                } else {
                    let f = tabla[k]
                    out.append(Entrada(base: it.base, esN: [], esK: f.map { ws($0[2]) } ?? [], enN: nombreEN(it.base),
                                       enK: f.map { ws($0[4]) } ?? [], usado: 0))
                }
            }
        }
        return out
    }()

    /// El nombre de Unicode en inglés, en palabras («face with tears of joy» → face, tears, joy).
    private static func nombreEN(_ e: String) -> [String] {
        palabras(e.applyingTransform(.toUnicodeName, reverse: false) ?? "").filter { !ruidoNombre.contains($0) }
    }

    /// Las dos letras de una bandera («🇪🇸» → «ES»), si lo es.
    private static func region(_ e: String) -> String? {
        let r = e.unicodeScalars.compactMap { s -> Character? in
            (0x1F1E6...0x1F1FF).contains(s.value) ? Character(UnicodeScalar(s.value - 0x1F1E6 + 65)!) : nil
        }
        return r.count == 2 ? String(r) : nil
    }

    /// País de una palabra (en español o en inglés, plegado: «espana», «spain») → su bandera.
    private static let porPais: [String: String] = {
        var d: [String: String] = [:]
        for it in categorias.flatMap({ $0.items }) {
            guard let r = region(it.base) else { continue }
            for loc in [Locale(identifier: "es_ES"), Locale(identifier: "en_US")] {
                if let n = loc.localizedString(forRegionCode: r) {
                    let ps = palabras(n)
                    if ps.count == 1, ps[0].count >= 3 { d[ps[0]] = d[ps[0]] ?? it.base }
                }
            }
        }
        return d
    }()

    /// Palabra del nombre de Unicode en inglés → sus emojis (hasta 3, primero los de nombre más
    /// corto: «dog» → 🐕 🐶 🦮), solo si es bastante concreta (12 emojis o menos la llevan:
    /// «pizza», «beer», «cat»; no «face», «hand» ni «heart»).
    private static let porNombreEN: [String: [String]] = {
        var d: [String: [(largo: Int, n: Int, e: String)]] = [:]
        for (n, it) in categorias.flatMap({ $0.items }).enumerated() where region(it.base) == nil {
            let ws = nombreEN(it.base)
            for w in Set(ws) where w.count >= 3 { d[w, default: []].append((ws.count, n, it.base)) }
        }
        return d.filter { $0.value.count <= 12 }.mapValues { v in
            v.sorted { $0.largo != $1.largo ? $0.largo < $1.largo : $0.n < $1.n }.prefix(3).map { $0.e }
        }
    }()

    /// Palabras de los nombres de Unicode que no dicen nada («\N{...}», selectores, uniones).
    private static let ruidoNombre: Set<String> = ["n", "variation", "selector", "sixteen", "zero", "width",
                                                   "joiner", "regional", "indicator", "symbol", "letter", "with",
                                                   "and", "of", "the", "emoji", "modifier", "fitzpatrick", "type"]

    private static func palabras(_ s: String) -> [String] {
        plegar(s).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Lee el índice de búsqueda (fuera del hilo principal, al arrancar).
    static func prepararBusqueda() { _ = indice.count; _ = porPais.count; _ = porNombreEN.count }

    /// Palabras que no cuentan al buscar («cara de perro»): no están en el índice.
    private static let vacias: Set<String> = ["de", "del", "la", "las", "el", "los", "y", "e", "o", "con", "en",
                                              "a", "al", "un", "una", "para", "por", "sin", "que", "of", "the",
                                              "an", "and", "with", "in", "on", "for", "to"]

    /// Cuánto encaja una palabra buscada con un emoji: su nombre antes que sus palabras clave,
    /// la palabra entera antes que el principio, el español antes que el inglés. 0 si no encaja.
    private static func puntos(_ t: String, _ e: Entrada) -> Double {
        if e.esN.contains(t) { return 10 }
        if e.esK.contains(t) { return 8 }
        if e.esN.contains(where: { $0.hasPrefix(t) }) { return 6 }
        if e.esK.contains(where: { $0.hasPrefix(t) }) { return 5 }
        if e.enN.contains(t) { return 5 }
        if e.enK.contains(t) { return 4 }
        if e.enN.contains(where: { $0.hasPrefix(t) }) { return 3 }
        if e.enK.contains(where: { $0.hasPrefix(t) }) { return 2 }
        return 0
    }

    /// Busca emojis por palabras («perro», «animal», «bandera esp», «beer»), como el teclado de
    /// Apple: salen los que encajan con todas las palabras buscadas (la última puede ir a
    /// medias), ordenados por lo bien que encajan, con un empujón a los más usados por todos y
    /// a tus recientes. Los plurales valen («animales», «perros»). Con tu tono de piel.
    static func buscar(_ q: String) -> [String] {
        var qs = palabras(q)
        guard !qs.isEmpty, qs.joined().count >= 2 else { return [] }
        if qs.count > 1 { qs = qs.filter { !vacias.contains($0) } }
        guard !qs.isEmpty else { return [] }
        var recientes: [String: Int] = [:]
        for (i, r) in Emojis.recientes.prefix(30).enumerated() {
            let b = item(r)?.base ?? r
            if recientes[b] == nil { recientes[b] = i }
        }
        var res: [(p: Double, n: Int, base: String)] = []
        for (n, e) in indice.enumerated() {
            var total = 0.0
            for t in qs {
                var p = puntos(t, e)
                if p == 0, t.count > 3 {     // plural: «animales» → animal, «perros» → perro
                    var singulares: [String] = []
                    if t.hasSuffix("es") { singulares.append(String(t.dropLast(2))) }
                    if t.hasSuffix("s") { singulares.append(String(t.dropLast())) }
                    for s in singulares where p == 0 { p = max(0, puntos(s, e) - 1) }
                }
                if p == 0 { total = 0; break }
                total += p
            }
            guard total > 0 else { continue }
            if e.esN == qs || e.enN == qs { total += 6 }                       // se llama justo así
            if e.usado > 0 { total += 3 * (1 - Double(e.usado - 1) / 100) }    // de los más usados
            if let r = recientes[e.base] { total += 2 * (1 - Double(r) / 30) }  // de tus recientes
            res.append((total, n, e.base))
        }
        res.sort { a, b in a.p != b.p ? a.p > b.p : a.n < b.n }
        return res.prefix(80).map { conTono($0.base) }
    }

    /// Une listas por orden, sin repetir (👍 y 👍🏽 son el mismo) y con tu tono.
    static func unir(_ listas: [[String]]) -> [String] {
        var out: [String] = []
        var vistos = Set<String>()
        for l in listas {
            for e in l {
                let base = item(e)?.base ?? e
                if vistos.insert(base).inserted { out.append(conTono(base)) }
            }
        }
        return out
    }

    // MARK: dónde pones emojis

    /// Como Apple, que sugiere emojis en las apps donde los usas (en WhatsApp sí, en Mail no).
    /// Un teclado de terceros no sabe en qué app está, pero sí cómo es el campo (tipo de
    /// teclado, tecla de intro, corrección, comillas...): esa «huella» distingue Mail, Mensajes y
    /// WhatsApp. Se cuenta cuántos emojis pones en cada huella.
    private static var campos: [String: Int] {
        Store.defaults.dictionary(forKey: Ajustes.camposEmoji) as? [String: Int] ?? [:]
    }

    /// Emojis puestos en campos con esta huella.
    static func usosEn(_ huella: String) -> Int { campos[huella] ?? 0 }

    /// Con un par de emojis puestos en campos así, se sugieren emojis en ellos.
    static func usasEn(_ huella: String) -> Bool { usosEn(huella) >= 2 }

    /// Has puesto un emoji en un campo con esta huella.
    static func puesto(en huella: String) {
        var d = campos
        d[huella] = min((d[huella] ?? 0) + 1, 999)
        if d.count > 200 {   // conserva los campos con más emojis
            d = Dictionary(uniqueKeysWithValues: d.sorted { $0.value > $1.value }.prefix(150).map { ($0.key, $0.value) })
        }
        Store.defaults.set(d, forKey: Ajustes.camposEmoji)
    }
}
