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

    static func item(_ e: String) -> Item? { porForma[e] }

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

    /// El emoji que va con una palabra («gracias» → 🙏), si hay uno claro.
    static func para(_ palabra: String) -> String? {
        let w = palabra.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        guard w.count >= 2 else { return nil }
        for r in ["jaja", "jeje", "jiji", "haha", "jsjs", "jajs", "xdd"] where w.hasPrefix(r) { return "😂" }
        if w == "xd" { return "😂" }
        return porPalabra[w]
    }

    /// Palabras plegadas (minúscula, sin tildes; ñ → n).
    private static let porPalabra: [String: String] = [
        // saludos y cortesía
        "hola": "👋", "holi": "👋", "holaa": "👋", "adios": "👋", "chao": "👋", "chau": "👋",
        "gracias": "🙏", "graciass": "🙏", "porfa": "🙏", "porfi": "🙏", "please": "🙏", "thanks": "🙏",
        "bravo": "👏", "aplausos": "👏", "ole": "👏",
        "vale": "👍", "genial": "👍", "okey": "👌", "ok": "👌", "perfecto": "👌", "perfecta": "👌",
        "guay": "😎", "cool": "😎", "crack": "😎", "top": "🔝",
        // cariño
        "amor": "❤️", "love": "❤️", "corazon": "❤️", "quiero": "❤️", "cari": "❤️", "carino": "❤️",
        "beso": "😘", "besos": "😘", "besito": "😘", "besitos": "😘", "besazo": "😘", "muak": "😘", "mua": "😘",
        "abrazo": "🤗", "abrazos": "🤗", "abrazote": "🤗",
        "guapo": "😍", "guapa": "😍", "precioso": "😍", "preciosa": "😍", "bonito": "😍", "bonita": "😍",
        "enamorado": "😍", "enamorada": "😍", "monada": "🥰", "mono": "🥰", "mona": "🥰",
        // estados de ánimo
        "feliz": "😊", "contento": "😊", "contenta": "😊", "happy": "😊", "alegria": "😊",
        "triste": "😢", "sad": "😢", "pena": "😢", "lloro": "😭", "llorar": "😭", "llorando": "😭",
        "enfadado": "😠", "enfadada": "😠", "cabreado": "😠", "cabreada": "😠", "rabia": "😠",
        "cansado": "😴", "cansada": "😴", "sueno": "😴", "dormir": "😴", "dormido": "😴", "dormida": "😴", "siesta": "😴",
        "miedo": "😱", "susto": "😱", "flipando": "🤯", "flipo": "🤯", "alucino": "🤯",
        "wow": "😮", "guau": "😮", "anda": "😮", "sorpresa": "😮",
        "uff": "😅", "ups": "😅", "uy": "😅", "vaya": "😅",
        "pienso": "🤔", "pensar": "🤔", "duda": "🤔", "hmm": "🤔", "mmm": "🤔",
        "lol": "😂", "risa": "😂", "risas": "😂", "gracioso": "😂", "graciosa": "😂",
        "ojo": "👀", "cotilleo": "👀", "salseo": "👀", "muerto": "💀", "muerta": "💀",
        "fuerza": "💪", "animo": "💪", "venga": "💪", "vamos": "💪", "suerte": "🍀",
        "enfermo": "🤒", "enferma": "🤒", "fiebre": "🤒", "asco": "🤢",
        // celebraciones
        "fiesta": "🎉", "party": "🎉", "felicidades": "🎉", "enhorabuena": "🎉", "celebrar": "🥳",
        "cumple": "🎂", "cumpleanos": "🎂", "tarta": "🎂", "regalo": "🎁", "regalos": "🎁",
        "navidad": "🎄", "reyes": "👑", "boda": "💍",
        // tiempo y lugares
        "fuego": "🔥", "fire": "🔥", "calor": "🥵", "frio": "🥶", "sol": "☀️", "lluvia": "🌧️", "llueve": "🌧️",
        "nieve": "❄️", "noche": "🌙", "playa": "🏖️", "piscina": "🏊", "vacaciones": "🌴", "viaje": "✈️",
        "avion": "✈️", "aeropuerto": "✈️", "coche": "🚗", "tren": "🚆", "casa": "🏠", "trabajo": "💼", "curro": "💼",
        "oficina": "💼", "reunion": "📅", "gimnasio": "🏋️", "gym": "🏋️", "correr": "🏃", "futbol": "⚽", "gol": "⚽",
        "musica": "🎵", "cancion": "🎶", "peli": "🎬", "cine": "🍿", "libro": "📖", "estudiar": "📚", "examen": "📝",
        "movil": "📱", "telefono": "📱", "llamo": "📞", "llamar": "📞", "llamada": "📞", "dinero": "💰", "pasta": "💰",
        "perro": "🐶", "gato": "🐱", "bebe": "👶", "flor": "🌸", "flores": "💐", "estrella": "⭐",
        // comida
        "comida": "🍽️", "comer": "🍽️", "cena": "🍽️", "cenar": "🍽️", "hambre": "🤤", "rico": "😋", "rica": "😋",
        "buenisimo": "😋", "buenisima": "😋", "delicioso": "😋", "pizza": "🍕", "hamburguesa": "🍔",
        "cerveza": "🍺", "cervecita": "🍺", "cervezas": "🍻", "birra": "🍺", "birras": "🍻", "vino": "🍷",
        "cafe": "☕", "cafelito": "☕", "coffee": "☕", "beer": "🍺", "paella": "🥘", "helado": "🍦",
    ]
}
