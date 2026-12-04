import UIKit

/// Aprende hacia dónde tiende a desviarse tu dedo en cada tecla (en fracción del
/// tamaño de la tecla) y lo usa para corregir las pulsaciones dudosas. También mide cuánto
/// se dispersan tus toques, para ajustar la fuerza de las zonas dinámicas a tu precisión.
final class TouchModel {
    private var offsets: [String: CGVector] = [:]
    private var samples: [String: Int] = [:]
    private let key = "desviosTeclas"
    private var dirty = 0

    /// Varianza de tus toques respecto a su sitio habitual en cada tecla (por eje, en
    /// fracción de tecla) y cuántos toques la han medido.
    private var spreadVar: CGFloat = 0
    private var spreadN = 0
    private let spreadKey = "dispersionToques"

    init() { load() }

    /// Lee lo guardado (también tras restaurar una copia de seguridad).
    func load() {
        offsets = [:]
        samples = [:]
        spreadVar = 0
        spreadN = 0
        dirty = 0
        if let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] {
            for (k, v) in raw where v.count == 3 {
                offsets[k] = CGVector(dx: v[0], dy: v[1])
                samples[k] = Int(v[2])
            }
        }
        if let s = UserDefaults.standard.array(forKey: spreadKey) as? [Double], s.count == 2 {
            spreadVar = CGFloat(s[0])
            spreadN = Int(s[1])
        }
    }

    func offset(for letter: String) -> CGVector {
        offsets[letter.lowercased()] ?? .zero
    }

    /// Llamado cuando una palabra se da por buena: la pulsación `point` era la tecla `frame`.
    func learn(letter: String, point: CGPoint, frame: CGRect) {
        let l = letter.lowercased()
        let dx = (point.x - frame.midX) / frame.width
        let dy = (point.y - frame.midY) / frame.height
        guard abs(dx) < 0.8, abs(dy) < 0.8 else { return }
        let n = samples[l] ?? 0
        let alpha: CGFloat = n < 20 ? 1 / CGFloat(n + 2) : 0.05
        var o = offsets[l] ?? .zero
        // dispersión: lo que se aparta este toque de tu sitio habitual en esa tecla
        if n >= 5 {
            let rx = dx - o.dx, ry = dy - o.dy
            let v = (rx * rx + ry * ry) / 2
            let a: CGFloat = spreadN < 200 ? 1 / CGFloat(spreadN + 1) : 0.01
            spreadVar += a * (v - spreadVar)
            spreadN += 1
        }
        o.dx = max(-0.35, min(0.35, o.dx + alpha * (dx - o.dx)))
        o.dy = max(-0.35, min(0.35, o.dy + alpha * (dy - o.dy)))
        offsets[l] = o
        samples[l] = n + 1
        dirty += 1
        if dirty >= 25 { save() }
    }

    /// Desvío típico de tus toques (fracción de tecla). Hasta tener suficientes toques
    /// medidos se supone un dedo normal.
    var spread: CGFloat {
        guard spreadN >= 60 else { return TouchModel.defaultSpread }
        // los toques que acaban mal no se miden (se borran o se corrigen), así que la
        // medida se queda algo corta: se compensa un poco
        return sqrt(spreadVar) * 1.1
    }

    /// Mientras no hay medida, las zonas de siempre.
    static let defaultSpread: CGFloat = 0.22

    /// Fuerza de las zonas y tamaño del núcleo (la parte central de la tecla que siempre
    /// gana) según lo preciso que es tu dedo. Sacado con el simulador de toques
    /// (modelo/ajustar_zonas.py), puntuando 96 % palabras conocidas y 4 % desconocidas:
    /// con dedo preciso, zonas suaves (no estropean nombres ni palabras raras); con dedo
    /// descuidado, zonas fuertes y núcleo pequeño (arreglan mucho más de lo que estropean).
    /// Palabras con algún fallo (conocidas) con la fila de la tabla frente a la fuerza fija
    /// de antes (0,5): 0,26 → 2,9 % frente a 3,5 %; 0,30 → 6,9 frente a 9,0; 0,34 → 12,8
    /// frente a 17,9; 0,38 → 17,6 frente a 25,4. Hasta 0,22 la de antes ya era la mejor.
    static let zoneTable: [(spread: CGFloat, strength: CGFloat, coreX: CGFloat, coreY: CGFloat)] = [
        (0.22, 0.5, 0.22, 0.20),
        (0.26, 0.75, 0.26, 0.24),
        (0.30, 0.75, 0.30, 0.28),
        (0.34, 1.0, 0.30, 0.28),
        (0.38, 1.25, 0.30, 0.28),
    ]

    var zoneParams: (strength: CGFloat, coreX: CGFloat, coreY: CGFloat) {
        let s = spread
        let t = TouchModel.zoneTable
        guard let first = t.first, let last = t.last else { return (0.5, 0.22, 0.2) }
        if s <= first.spread { return (first.strength, first.coreX, first.coreY) }
        if s >= last.spread { return (last.strength, last.coreX, last.coreY) }
        for k in 1..<t.count where s <= t[k].spread {
            let a = t[k - 1], b = t[k]
            let f = (s - a.spread) / (b.spread - a.spread)
            return (a.strength + f * (b.strength - a.strength),
                    a.coreX + f * (b.coreX - a.coreX),
                    a.coreY + f * (b.coreY - a.coreY))
        }
        return (last.strength, last.coreX, last.coreY)
    }

    func save() {
        var raw: [String: [Double]] = [:]
        for (k, o) in offsets { raw[k] = [Double(o.dx), Double(o.dy), Double(samples[k] ?? 0)] }
        UserDefaults.standard.set(raw, forKey: key)
        UserDefaults.standard.set([Double(spreadVar), Double(spreadN)], forKey: spreadKey)
        dirty = 0
    }
}
