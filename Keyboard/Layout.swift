import UIKit

enum Layer { case letters, numbers, symbols }

/// Tipo de campo que pide la app. Como en el teclado de Apple, cambia las teclas de
/// junto a la barra espaciadora: «/» y «.com» en direcciones, «@» y «.» en correos,
/// «@» y «#» en redes sociales.
enum FieldKind { case normal, url, email, social }

enum KeyKind: Equatable {
    case char(String)       // letra o signo
    case shift
    case delete
    case enter
    case space
    case globe
    case dismiss
    case layer(Layer)
    case tab
    case capsLock
    case splitToggle
}

/// Definición de una tecla. `units` es el ancho en teclas normales; `flex` reparte el
/// espacio sobrante de la fila (barra espaciadora, mayúsculas, borrar, intro).
struct KeyDef {
    var kind: KeyKind
    var label: String
    var flick: String?        // carácter que sale al deslizar hacia abajo
    var units: CGFloat = 1
    var flex: CGFloat = 0
    var spacer = false        // hueco invisible (sangría)
    var bottom = false        // tecla del tipo de campo en la fila de abajo: solo contacto directo

    static func c(_ ch: String, _ flick: String? = nil) -> KeyDef {
        KeyDef(kind: .char(ch), label: ch, flick: flick)
    }
    static func extra(_ ch: String, _ flick: String? = nil, units: CGFloat = 1) -> KeyDef {
        KeyDef(kind: .char(ch), label: ch, flick: flick, units: units, bottom: true)
    }
    static func gap(_ u: CGFloat) -> KeyDef {
        KeyDef(kind: .char(""), label: "", units: u, spacer: true)
    }
    static func k(_ kind: KeyKind, _ label: String, units: CGFloat = 1, flex: CGFloat = 0) -> KeyDef {
        KeyDef(kind: kind, label: label, units: units, flex: flex)
    }
    var isLetter: Bool {
        if case .char(let s) = kind, let ch = s.first { return ch.isLetter }
        return false
    }
    var text: String? { if case .char(let s) = kind { return s } else { return nil } }
}

/// Tecla ya colocada en pantalla.
struct PlacedKey {
    var def: KeyDef
    var frame: CGRect
    var ghost = false         // tecla invisible del borde del teclado dividido
    var index = 0
}

enum Layouts {
    static let numLabel = ".?123"
    static let abcLabel = "ABC"

    // MARK: teclado completo (iPad 11", con deslizamientos)

    /// Teclas que añade el tipo de campo (solo en la capa de letras).
    static func fieldKeys(_ f: FieldKind) -> [KeyDef] {
        switch f {
        case .normal: return []
        case .url: return [.extra("/", ":"), .extra(".com", ".es", units: 1.3)]
        case .email: return [.extra("@", "_"), .extra(".", "-")]
        case .social: return [.extra("@"), .extra("#")]
        }
    }

    static func full(_ layer: Layer, field: FieldKind = .normal) -> [[KeyDef]] {
        // proporciones medidas en el teclado de iPadOS 26 (iPad Pro 11"):
        // fila 1 = tab 1 + 10 letras + borrar 1,3 → 12,3 teclas de ancho
        switch layer {
        case .letters:
            return [
                [.k(.tab, "", units: 1),
                 .c("q", "1"), .c("w", "2"), .c("e", "3"), .c("r", "4"), .c("t", "5"),
                 .c("y", "6"), .c("u", "7"), .c("i", "8"), .c("o", "9"), .c("p", "0"),
                 .k(.delete, "", flex: 1)],
                [.k(.capsLock, "", flex: 1),
                 .c("a", "@"), .c("s", "#"), .c("d", "€"), .c("f", "&"), .c("g", "*"),
                 .c("h", "("), .c("j", ")"), .c("k", "'"), .c("l", "\""), .c("ñ", "+"),
                 .k(.enter, "", units: 1)],
                [.k(.shift, "", flex: 1.88), .c("z", "%"), .c("x", "_"), .c("c", "-"), .c("v", "="),
                 .c("b", "/"), .c("n", ";"), .c("m", ":"), .c(",", "!"), .c(".", "?"),
                 .k(.shift, "", flex: 1.58)],
                bottomRow(numLabel, .numbers, extras: fieldKeys(field)),
            ]
        case .numbers:
            return [
                [.k(.tab, "", units: 1),
                 .c("1", "["), .c("2", "]"), .c("3", "{"), .c("4", "}"), .c("5", "#"),
                 .c("6", "%"), .c("7", "^"), .c("8", "*"), .c("9", "+"), .c("0", "="),
                 .k(.delete, "", flex: 1)],
                [.gap(0.35), .c("@", "_"), .c("#", "\\"), .c("€", "|"), .c("&", "~"), .c("*", "<"),
                 .c("(", ">"), .c(")", "£"), .c("'", "¥"), .c("\"", "•"), .c("¿", "¡"),
                 .k(.enter, "", flex: 1)],
                [.k(.layer(.symbols), "#+=", flex: 1.88), .c("%"), .c("-"), .c("+"), .c("="),
                 .c("/"), .c(";"), .c(":"), .c(",", "!"), .c(".", "?"),
                 .k(.layer(.symbols), "#+=", flex: 1.58)],
                bottomRow(abcLabel, .letters),
            ]
        case .symbols:
            return [
                [.k(.tab, "", units: 1),
                 .c("["), .c("]"), .c("{"), .c("}"), .c("#"), .c("%"), .c("^"), .c("*"), .c("+"), .c("="),
                 .k(.delete, "", flex: 1)],
                [.gap(0.35), .c("_"), .c("\\"), .c("|"), .c("~"), .c("<"), .c(">"), .c("$"), .c("£"), .c("¥"), .c("•"),
                 .k(.enter, "", flex: 1)],
                [.k(.layer(.numbers), "123", flex: 1.88), .c("°"), .c("…"), .c("§"), .c("¡"), .c("¿"),
                 .c("«"), .c("»"), .c(",", "!"), .c(".", "?"),
                 .k(.layer(.numbers), "123", flex: 1.58)],
                bottomRow(abcLabel, .letters),
            ]
        }
    }

    private static func bottomRow(_ layerLabel: String, _ target: Layer, extras: [KeyDef] = []) -> [KeyDef] {
        [.k(.globe, "", units: 1), .k(.layer(target), layerLabel, units: 1), .k(.splitToggle, "", units: 1),
         .k(.space, "", flex: 1)] + extras +
        [.k(.layer(target), layerLabel, units: 1.5), .k(.dismiss, "", units: 1.5)]
    }

    // MARK: teclado dividido

    struct Split { var left: [[KeyDef]]; var right: [[KeyDef]]
                   var ghostsLeft: [String?]; var ghostsRight: [String?] }

    static func split(_ layer: Layer, field: FieldKind = .normal) -> Split {
        let f = full(layer)
        // teclas del tipo de campo: una en cada mitad, por fuera de la barra espaciadora
        // (los espacios siguen junto al hueco, donde caen los pulgares)
        let ex = layer == .letters ? fieldKeys(field) : []
        let exL = ex.count > 0 ? [ex[0]] : [], exR = ex.count > 1 ? [ex[1]] : []
        func chars(_ row: [KeyDef]) -> [KeyDef] { row.filter { $0.text != nil && !$0.spacer } }
        let r1 = chars(f[0]), r2 = chars(f[1]), r3 = chars(f[2])
        let otherLayer: Layer = layer == .letters ? .numbers : .letters
        let layerLabel = layer == .letters ? numLabel : abcLabel
        let r3left: KeyDef = layer == .letters ? .k(.shift, "", units: 1.35)
            : .k(.layer(layer == .numbers ? .symbols : .numbers), layer == .numbers ? "#+=" : "123", units: 1.35)
        let left: [[KeyDef]] = [
            Array(r1[0..<5]),
            [.gap(0.35)] + Array(r2[0..<5]),
            [r3left] + Array(r3[0..<4]),
            [.k(.layer(otherLayer), layerLabel, units: 1.35), .k(.globe, "", units: 1)] + exL + [.k(.space, "", flex: 1)],
        ]
        let right: [[KeyDef]] = [
            Array(r1[5...]) + [.k(.delete, "", units: 1.4)],
            Array(r2[5...]) + [.k(.enter, "", units: 1.4)],
            Array(r3[4...]) + [layer == .letters ? .k(.shift, "", units: 1.4) : r3left],
            [.k(.space, "", flex: 1)] + exR + [.k(.layer(otherLayer), layerLabel, units: 1.35), .k(.dismiss, "", units: 1)],
        ]
        // teclas fantasma: la primera letra de la otra mitad, justo al otro lado del hueco
        let gl: [String?] = [r1.count > 5 ? r1[5].text : nil, r2.count > 5 ? r2[5].text : nil, r3.count > 4 ? r3[4].text : nil]
        let gr: [String?] = [r1[4].text, r2[4].text, r3[3].text]
        return Split(left: left, right: right, ghostsLeft: gl, ghostsRight: gr)
    }

    // MARK: acentos (pulsación larga)

    static let accents: [String: [String]] = [
        "a": ["á", "à", "ä", "â", "ã", "å", "ª"],
        "e": ["é", "è", "ë", "ê", "€"],
        "i": ["í", "ì", "ï", "î"],
        "o": ["ó", "ò", "ö", "ô", "õ", "º"],
        "u": ["ú", "ü", "ù", "û"],
        "n": ["ñ"],
        "c": ["ç"],
        "s": ["ß"],
        "y": ["ÿ"],
        ".": ["…"],
        ".com": [".es", ".net", ".org", ".eu", ".dev"],
        "-": ["–", "—", "•"],
        "?": ["¿"],
        "!": ["¡"],
        "€": ["$", "£", "¥", "¢"],
        "\"": ["«", "»", "“", "”"],
        "'": ["‘", "’", "´", "`"],
    ]
}
