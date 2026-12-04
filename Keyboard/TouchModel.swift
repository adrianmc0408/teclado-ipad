import UIKit

/// Aprende hacia dónde tiende a desviarse tu dedo en cada tecla (en fracción del
/// tamaño de la tecla) y lo usa para corregir las pulsaciones dudosas.
final class TouchModel {
    private var offsets: [String: CGVector] = [:]
    private var samples: [String: Int] = [:]
    private let key = "desviosTeclas"
    private var dirty = 0

    init() {
        if let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] {
            for (k, v) in raw where v.count == 3 {
                offsets[k] = CGVector(dx: v[0], dy: v[1])
                samples[k] = Int(v[2])
            }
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
        o.dx = max(-0.35, min(0.35, o.dx + alpha * (dx - o.dx)))
        o.dy = max(-0.35, min(0.35, o.dy + alpha * (dy - o.dy)))
        offsets[l] = o
        samples[l] = n + 1
        dirty += 1
        if dirty >= 25 { save() }
    }

    func save() {
        var raw: [String: [Double]] = [:]
        for (k, o) in offsets { raw[k] = [Double(o.dx), Double(o.dy), Double(samples[k] ?? 0)] }
        UserDefaults.standard.set(raw, forKey: key)
        dirty = 0
    }
}
