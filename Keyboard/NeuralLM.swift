import Accelerate
import Foundation

/// Modelo de idioma (transformer pequeño) entrenado en modelo/entrenar.py.
/// Lee modelo_es.bin (formato TKLM, pesos int8) y calcula la probabilidad de la
/// siguiente palabra. Réplica de modelo/probar.py.
final class NeuralLM {
    let vocab: Int, dim: Int, layers: Int, heads: Int, ctx: Int
    private let eps: Float
    private let data: Data

    private struct Q8 { let rows: Int; let cols: Int; let scaleOff: Int; let dataOff: Int }
    /// Matriz int8 que se queda en el fichero mapeado (no gasta memoria del teclado,
    /// que tiene un límite muy estricto) más su escala por fila.
    private struct QMat { let q: Q8; let scales: [Float] }
    private struct Layer {
        var ln1g: [Float], ln1b: [Float], qkvW: QMat, qkvB: [Float]
        var projW: QMat, projB: [Float], ln2g: [Float], ln2b: [Float]
        var fc1W: QMat, fc1B: [Float], fc2W: QMat, fc2B: [Float]
    }

    private let tok: Q8              // embedding (se queda en int8, mapeado del fichero)
    private let tokScale: [Float]
    private let pos: [Float]
    private var L: [Layer] = []
    private let lnfG: [Float], lnfB: [Float]

    // caché de claves/valores para no recalcular el contexto entero
    private var cachedIds: [Int] = []
    private var kCache: [[Float]] = []
    private var vCache: [[Float]] = []
    private var lastHidden: [Float] = []

    init?(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 12,
              d.prefix(4) == Data("TKLM".utf8) else { return nil }
        data = d
        let hlen = Int(NeuralLM.u32(d, 8))
        guard let header = try? JSONSerialization.jsonObject(with: d.subdata(in: 12..<(12 + hlen))) as? [String: Any],
              let cfg = header["config"] as? [String: Any],
              let tensors = header["tensors"] as? [[String: Any]] else { return nil }
        vocab = cfg["vocab"] as? Int ?? 0
        dim = cfg["dim"] as? Int ?? 0
        layers = cfg["layers"] as? Int ?? 0
        heads = cfg["heads"] as? Int ?? 1
        ctx = cfg["ctx"] as? Int ?? 64
        eps = Float(cfg["layernorm_eps"] as? Double ?? 1e-5)

        // recorre los tensores igual que read_model() en comun.py
        var off = 12 + hlen
        var q8: [String: Q8] = [:]
        var f32: [String: (Int, Int)] = [:]
        for t in tensors {
            guard let name = t["name"] as? String, let shape = t["shape"] as? [Int],
                  let kind = t["kind"] as? String else { return nil }
            off += (16 - off % 16) % 16
            if kind == "q8" {
                let rows = shape[0], cols = shape[1]
                let scaleOff = off
                off += 4 * rows
                off += (16 - off % 16) % 16
                q8[name] = Q8(rows: rows, cols: cols, scaleOff: scaleOff, dataOff: off)
                off += rows * cols
            } else {
                let n = shape.reduce(1, *)
                f32[name] = (off, n)
                off += 4 * n
            }
        }
        guard off <= d.count, let tokQ = q8["tok"], let posQ = q8["pos"] else { return nil }

        func floats(_ name: String) -> [Float] {
            guard let (o, n) = f32[name] else { return [] }
            return NeuralLM.readFloats(d, o, n)
        }
        func mat(_ name: String) -> QMat {
            let q = q8[name] ?? Q8(rows: 0, cols: 0, scaleOff: 0, dataOff: 0)
            return QMat(q: q, scales: NeuralLM.readFloats(d, q.scaleOff, q.rows))
        }

        tok = Q8(rows: tokQ.rows, cols: tokQ.cols, scaleOff: tokQ.scaleOff, dataOff: tokQ.dataOff)
        tokScale = NeuralLM.readFloats(d, tokQ.scaleOff, tokQ.rows)
        pos = NeuralLM.dequant(d, posQ.rows, posQ.cols, posQ.scaleOff, posQ.dataOff)
        var built: [Layer] = []
        for i in 0..<layers {
            let p = "blocks.\(i)."
            built.append(Layer(
                ln1g: floats(p + "ln1.weight"), ln1b: floats(p + "ln1.bias"),
                qkvW: mat(p + "qkv.weight"), qkvB: floats(p + "qkv.bias"),
                projW: mat(p + "proj.weight"), projB: floats(p + "proj.bias"),
                ln2g: floats(p + "ln2.weight"), ln2b: floats(p + "ln2.bias"),
                fc1W: mat(p + "fc1.weight"), fc1B: floats(p + "fc1.bias"),
                fc2W: mat(p + "fc2.weight"), fc2B: floats(p + "fc2.bias")))
        }
        L = built
        lnfG = floats("ln_f.weight")
        lnfB = floats("ln_f.bias")
        guard vocab > 0, dim > 0, L.count == layers, lnfG.count == dim,
              L.allSatisfy({ $0.qkvW.q.rows == 3 * dim && $0.qkvW.q.cols == dim && $0.fc2W.q.cols == 4 * dim }),
              pos.count >= ctx * dim, tokQ.rows == vocab, tokQ.cols == dim else { return nil }
        kCache = Array(repeating: [], count: layers)
        vCache = Array(repeating: [], count: layers)
    }

    // MARK: lectura del fichero

    private static func u32(_ d: Data, _ off: Int) -> UInt32 {
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: off, as: UInt32.self))
        }
    }

    private static func readFloats(_ d: Data, _ off: Int, _ n: Int) -> [Float] {
        var out = [Float](repeating: 0, count: n)
        out.withUnsafeMutableBufferPointer { dst in _ = d.copyBytes(to: dst, from: off..<(off + 4 * n)) }
        return out
    }

    private static func dequant(_ d: Data, _ rows: Int, _ cols: Int, _ scaleOff: Int, _ dataOff: Int) -> [Float] {
        let scales = readFloats(d, scaleOff, rows)
        var out = [Float](repeating: 0, count: rows * cols)
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let src = raw.baseAddress!.advanced(by: dataOff).assumingMemoryBound(to: Int8.self)
            out.withUnsafeMutableBufferPointer { dst in
                vDSP_vflt8(src, 1, dst.baseAddress!, 1, vDSP_Length(rows * cols))
                for r in 0..<rows {
                    var s = scales[r]
                    let p = dst.baseAddress! + r * cols
                    vDSP_vsmul(p, 1, &s, p, 1, vDSP_Length(cols))
                }
            }
        }
        return out
    }

    // MARK: operaciones

    /// y = W·x + b con W en int8: se convierte a float por bloques de filas al vuelo.
    private var qbuf = [Float](repeating: 0, count: 256 * 1024)
    private func linear(_ W: QMat, _ b: [Float], _ x: [Float], out: Int, inp: Int) -> [Float] {
        var y = [Float](repeating: 0, count: out)
        let rowsPerChunk = max(1, qbuf.count / inp)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let base = raw.baseAddress!.advanced(by: W.q.dataOff).assumingMemoryBound(to: Int8.self)
            var r0 = 0
            while r0 < out {
                let n = min(rowsPerChunk, out - r0)
                qbuf.withUnsafeMutableBufferPointer { bp in
                    vDSP_vflt8(base + r0 * inp, 1, bp.baseAddress!, 1, vDSP_Length(n * inp))
                    x.withUnsafeBufferPointer { xp in
                        y.withUnsafeMutableBufferPointer { yp in
                            vDSP_mmul(bp.baseAddress!, 1, xp.baseAddress!, 1, yp.baseAddress! + r0, 1,
                                      vDSP_Length(n), 1, vDSP_Length(inp))
                        }
                    }
                }
                r0 += n
            }
        }
        y = vDSP.multiply(y, W.scales)
        return vDSP.add(y, b)
    }

    /// y = W·x + b, con W de forma [out × inp] en filas.
    private func linearF(_ W: [Float], _ b: [Float], _ x: [Float], out: Int, inp: Int) -> [Float] {
        var y = [Float](repeating: 0, count: out)
        W.withUnsafeBufferPointer { w in
            x.withUnsafeBufferPointer { xp in
                y.withUnsafeMutableBufferPointer { yp in
                    vDSP_mmul(w.baseAddress!, 1, xp.baseAddress!, 1, yp.baseAddress!, 1,
                              vDSP_Length(out), 1, vDSP_Length(inp))
                }
            }
        }
        return vDSP.add(y, b)
    }

    private func layerNorm(_ x: [Float], _ g: [Float], _ b: [Float]) -> [Float] {
        let n = Float(x.count)
        let mean = vDSP.mean(x)
        var varSum: Float = 0
        for v in x { varSum += (v - mean) * (v - mean) }
        let inv = 1 / sqrt(varSum / n + eps)
        var out = [Float](repeating: 0, count: x.count)
        for i in 0..<x.count { out[i] = (x[i] - mean) * inv * g[i] + b[i] }
        return out
    }

    private func tokRow(_ id: Int) -> [Float] {
        var out = [Float](repeating: 0, count: dim)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let src = raw.baseAddress!.advanced(by: tok.dataOff + id * dim).assumingMemoryBound(to: Int8.self)
            out.withUnsafeMutableBufferPointer { dst in
                vDSP_vflt8(src, 1, dst.baseAddress!, 1, vDSP_Length(dim))
            }
        }
        return vDSP.multiply(tokScale[id], out)
    }

    /// Procesa un token en la posición t usando la caché.
    private func step(_ id: Int, _ t: Int) -> [Float] {
        var x = tokRow(id)
        let pRow = Array(pos[(t * dim)..<((t + 1) * dim)])
        x = vDSP.add(x, pRow)
        let hd = dim / heads
        let scale = 1 / sqrt(Float(hd))
        for li in 0..<layers {
            let l = L[li]
            let h = layerNorm(x, l.ln1g, l.ln1b)
            let qkv = linear(l.qkvW, l.qkvB, h, out: 3 * dim, inp: dim)
            let q = Array(qkv[0..<dim])
            kCache[li].append(contentsOf: qkv[dim..<(2 * dim)])
            vCache[li].append(contentsOf: qkv[(2 * dim)..<(3 * dim)])
            let T = t + 1
            var y = [Float](repeating: 0, count: dim)
            let K = kCache[li], V = vCache[li]
            for hh in 0..<heads {
                let o = hh * hd
                var scores = [Float](repeating: 0, count: T)
                var mx = -Float.infinity
                for j in 0..<T {
                    var s: Float = 0
                    let kb = j * dim + o
                    for e in 0..<hd { s += q[o + e] * K[kb + e] }
                    s *= scale
                    scores[j] = s
                    if s > mx { mx = s }
                }
                var sum: Float = 0
                for j in 0..<T { scores[j] = exp(scores[j] - mx); sum += scores[j] }
                for j in 0..<T {
                    let w = scores[j] / sum
                    let vb = j * dim + o
                    for e in 0..<hd { y[o + e] += w * V[vb + e] }
                }
            }
            let proj = linear(l.projW, l.projB, y, out: dim, inp: dim)
            x = vDSP.add(x, proj)
            let h2 = layerNorm(x, l.ln2g, l.ln2b)
            var f = linear(l.fc1W, l.fc1B, h2, out: 4 * dim, inp: dim)
            for i in 0..<f.count {
                let v = f[i]
                f[i] = 0.5 * v * (1 + tanh(0.7978845608 * (v + 0.044715 * v * v * v)))
            }
            let f2 = linear(l.fc2W, l.fc2B, f, out: dim, inp: 4 * dim)
            x = vDSP.add(x, f2)
        }
        return x
    }

    /// Probabilidades de la siguiente palabra (vector de tamaño `vocab`).
    /// `ids` es el texto anterior ya tokenizado, sin el EOS inicial.
    func nextProbs(_ context: [Int]) -> [Float] {
        let full = [Tok.EOS] + context
        // ventana estable: se desplaza de 16 en 16 para poder reutilizar la caché
        var start = 0
        if full.count > ctx { start = ((full.count - ctx) / 16 + 1) * 16 }
        let ids = Array(full[start...])

        var common = 0
        while common < min(ids.count, cachedIds.count), ids[common] == cachedIds[common] { common += 1 }
        if common == ids.count && common > 0 && !lastHidden.isEmpty {
            // mismo contexto: no hay que recalcular
        } else {
            if common == ids.count { common -= 1 }   // hace falta el estado del último token
            for li in 0..<layers {
                kCache[li].removeSubrange((common * dim)..<kCache[li].count)
                vCache[li].removeSubrange((common * dim)..<vCache[li].count)
            }
            cachedIds = Array(ids[0..<common])
            for t in common..<ids.count {
                lastHidden = step(ids[t], t)
                cachedIds.append(ids[t])
            }
        }

        let x = layerNorm(lastHidden, lnfG, lnfB)
        var logits = [Float](repeating: 0, count: vocab)
        let chunk = 512
        var buf = [Float](repeating: 0, count: chunk * dim)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let base = raw.baseAddress!.advanced(by: tok.dataOff).assumingMemoryBound(to: Int8.self)
            var r0 = 0
            while r0 < vocab {
                let n = min(chunk, vocab - r0)
                buf.withUnsafeMutableBufferPointer { b in
                    vDSP_vflt8(base + r0 * dim, 1, b.baseAddress!, 1, vDSP_Length(n * dim))
                    x.withUnsafeBufferPointer { xp in
                        logits.withUnsafeMutableBufferPointer { lp in
                            vDSP_mmul(b.baseAddress!, 1, xp.baseAddress!, 1, lp.baseAddress! + r0, 1,
                                      vDSP_Length(n), 1, vDSP_Length(dim))
                        }
                    }
                }
                r0 += n
            }
        }
        logits = vDSP.multiply(logits, tokScale)
        let mx = vDSP.maximum(logits)
        var sum: Float = 0
        for i in 0..<vocab { logits[i] = exp(logits[i] - mx); sum += logits[i] }
        return vDSP.multiply(1 / sum, logits)
    }
}
