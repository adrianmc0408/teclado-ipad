import UIKit

/// El cursor del trackpad (barra espaciadora o dos dedos), en horizontal y en vertical.
///
/// El de Apple mueve el cursor como un ratón porque el teclado del sistema puede pedirle al
/// campo «pon el cursor en este punto». Un teclado de terceros no: solo ve el texto de
/// alrededor del cursor y puede moverlo «N letras». Para subir y bajar de línea, como hacen
/// otros teclados de terceros (vietmoi, Hex), aquí se maqueta el párrafo con TextKit, con la
/// letra del sistema y un ancho de campo estimado: así se sabe dónde corta cada línea (también
/// en guiones y barras, como en las URL) y qué letra queda debajo del cursor. Se recuerda la
/// posición en puntos, no en letras, como un editor.
///
/// - Lo que se sabe del campo es una copia local (`text`), tomada al empezar el gesto: el
///   campo tarda en dar el texto nuevo tras mover el cursor, y leerlo a cada paso daba saltos.
/// - Muchos campos solo dan el párrafo del cursor. Para pasar a otro párrafo que no está en la
///   copia se lleva el cursor a su borde, se espera a que el campo dé el texto nuevo y se coloca
///   en la línea que toca (`settle`).
/// - El ancho es una estimación (no se puede leer): en un campo más estrecho, dentro de un
///   párrafo largo, la letra de destino puede no ser exactamente la de debajo.
final class TrackpadCursor {
    private let proxy: () -> UITextDocumentProxy
    private let fieldWidth: () -> CGFloat

    init(proxy: @escaping () -> UITextDocumentProxy, fieldWidth: @escaping () -> CGFloat) {
        self.proxy = proxy
        self.fieldWidth = fieldWidth
    }

    private var text: NSString = ""
    private var caret = 0                 // en `text`, en unidades UTF-16
    private var stale = false             // el cursor ha salido de la copia: hay que volver a leer
    private var goalX: CGFloat?           // posición en puntos a la que se vuelve al subir/bajar
    private var waiting = false           // esperando a que el campo dé el texto nuevo
    private var waitFrom = ""             // texto de antes del cursor cuando se empezó a esperar
    private var settle = 0                // al llegar: -1 última línea del párrafo, +1 primera
    private var edgeBack = 0              // lo que se ha cruzado hacia el borde, por si no había párrafo
    private var pendingLines = 0
    private var pendingChars = 0
    private var generation = 0

    private var font: UIFont { UIFont.preferredFont(forTextStyle: .body) }

    func begin() {
        generation += 1
        waiting = false
        settle = 0
        pendingLines = 0
        pendingChars = 0
        goalX = nil
        reload()
    }

    func end() {
        generation += 1
        waiting = false
    }

    private func reload() {
        let b = proxy().documentContextBeforeInput ?? "", a = proxy().documentContextAfterInput ?? ""
        text = (b + a) as NSString
        caret = (b as NSString).length
        stale = false
    }

    // MARK: horizontal

    func moveChars(_ n: Int) {
        goalX = nil
        if waiting { pendingChars += n; return }
        if stale { proxy().adjustTextPosition(byCharacterOffset: n); return }
        var c = caret
        for _ in 0..<abs(n) {
            if n > 0 {
                guard c < text.length else { stale = true; break }
                c = NSMaxRange(text.rangeOfComposedCharacterSequence(at: c))
            } else {
                guard c > 0 else { stale = true; break }
                c = text.rangeOfComposedCharacterSequence(at: c - 1).location
            }
        }
        if stale {
            // fuera de lo que se sabe del campo: se mueve sin copia hasta el próximo paso vertical
            proxy().adjustTextPosition(byCharacterOffset: n)
        } else {
            move(to: c)
        }
    }

    // MARK: vertical

    func moveLines(_ n: Int) {
        guard n != 0 else { return }
        if waiting { pendingLines += n; return }
        if stale { pendingLines += n; wait(settle: 0); return }
        var left = n
        while left != 0 {
            let dir = left < 0 ? -1 : 1
            left -= dir
            if !stepLine(dir) {
                pendingLines += left
                return
            }
        }
    }

    /// El campo ha avisado de un cambio (texto o selección).
    func hostUpdated() {
        guard waiting else { return }
        // el aviso puede ser de un movimiento anterior: solo vale si el texto ya es otro
        if (proxy().documentContextBeforeInput ?? "") == waitFrom { return }
        arrived()
    }

    private func wait(settle s: Int) {
        waiting = true
        settle = s
        waitFrom = proxy().documentContextBeforeInput ?? ""
        generation += 1
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, self.generation == g, self.waiting else { return }
            self.arrived()
        }
    }

    private func arrived() {
        waiting = false
        reload()
        if settle != 0 {
            // ¿se ha llegado de verdad a otro párrafo? Si no (era el principio o el final del
            // texto), el cursor vuelve a donde estaba: como en el de Apple, se queda en la línea
            let crossed = settle < 0
                ? caret < text.length && TrackpadCursor.isNewline(text.character(at: caret))
                : caret > 0 && TrackpadCursor.isNewline(text.character(at: caret - 1))
            if crossed {
                let lines = layout(paragraph(at: caret))
                let line = settle < 0 ? lines[lines.count - 1] : lines[0]
                move(to: index(in: line, lines: lines, x: goalX ?? 0))
            } else {
                let back = settle < 0 ? caret + edgeBack : caret - edgeBack
                if back >= 0 && back <= text.length { move(to: back) }
                pendingLines = 0      // no hay más líneas en esa dirección
            }
            settle = 0
        }
        let c = pendingChars, l = pendingLines
        pendingChars = 0
        pendingLines = 0
        if c != 0 { moveChars(c) }
        if l != 0 { moveLines(l) }
    }

    /// Una línea arriba (-1) o abajo (+1). Devuelve false si hay que esperar al campo.
    private func stepLine(_ dir: Int) -> Bool {
        let para = paragraph(at: caret)
        let lines = layout(para)
        let li = lines.lastIndex { $0.range.location <= caret } ?? 0
        let x = goalX ?? xOffset(of: caret, in: lines[li])
        goalX = x
        let t = li + dir
        if t >= 0 && t < lines.count {
            move(to: index(in: lines[t], lines: lines, x: x))
            return true
        }
        if dir < 0 {
            if para.location > 0 {
                let prev = layout(paragraph(at: para.location - 1))
                move(to: index(in: prev[prev.count - 1], lines: prev, x: x))
                return true
            }
            // el párrafo de arriba no está en la copia (o no hay: es el principio del texto)
            guard caret > 0 else { return true }
            edgeBack = caret
            move(to: -1)
            wait(settle: -1)
            return false
        } else {
            let end = NSMaxRange(para)
            if end < text.length {
                let next = layout(paragraph(at: end + 1))
                move(to: index(in: next[0], lines: next, x: x))
                return true
            }
            edgeBack = text.length - caret
            move(to: text.length + 1)
            wait(settle: 1)
            return false
        }
    }

    // MARK: maquetación

    /// `storage` se guarda aquí a propósito: NSLayoutManager no retiene su texto, y si se
    /// libera, `characterIndex(for:)` devuelve siempre 0 (el cursor iba al principio de la línea).
    private struct Line { var range: NSRange; var last: Bool; var storage: NSTextStorage; var lm: NSLayoutManager
                          var tc: NSTextContainer; var rect: CGRect; var base: Int }

    private static func isNewline(_ c: unichar) -> Bool { c == 10 || c == 13 || c == 0x2028 || c == 0x2029 }

    /// El párrafo (sin el salto de línea) que contiene la posición `i` de la copia.
    private func paragraph(at i: Int) -> NSRange {
        var s = min(i, text.length)
        while s > 0 && !TrackpadCursor.isNewline(text.character(at: s - 1)) { s -= 1 }
        var e = min(i, text.length)
        while e < text.length && !TrackpadCursor.isNewline(text.character(at: e)) { e += 1 }
        return NSRange(location: s, length: e - s)
    }

    /// Las líneas en que el campo partiría el párrafo, con el ancho estimado.
    private func layout(_ para: NSRange) -> [Line] {
        let storage = NSTextStorage(string: text.substring(with: para), attributes: [.font: font])
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: CGSize(width: max(120, fieldWidth()), height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        var out: [Line] = []
        lm.enumerateLineFragments(forGlyphRange: lm.glyphRange(for: tc)) { rect, _, _, glyphs, _ in
            var r = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            r.location += para.location
            out.append(Line(range: r, last: false, storage: storage, lm: lm, tc: tc, rect: rect, base: para.location))
        }
        if out.isEmpty {
            out.append(Line(range: NSRange(location: para.location, length: 0), last: true, storage: storage, lm: lm,
                            tc: tc, rect: .zero, base: para.location))
        }
        out[out.count - 1].last = true
        return out
    }

    /// Distancia en puntos desde el principio de la línea hasta la posición `i`.
    private func xOffset(of i: Int, in line: Line) -> CGFloat {
        let n = max(0, min(i, NSMaxRange(line.range)) - line.range.location)
        guard n > 0 else { return 0 }
        return (text.substring(with: NSRange(location: line.range.location, length: n)) as NSString)
            .size(withAttributes: [.font: font]).width
    }

    /// La posición de la línea más cercana a `x` puntos de su principio.
    private func index(in line: Line, lines: [Line], x: CGFloat) -> Int {
        guard line.range.length > 0 else { return line.range.location }
        var frac: CGFloat = 0
        let local = line.lm.characterIndex(for: CGPoint(x: x, y: line.rect.midY), in: line.tc,
                                           fractionOfDistanceBetweenInsertionPoints: &frac)
        var i = line.base + local
        if frac > 0.5 { i = NSMaxRange(text.rangeOfComposedCharacterSequence(at: min(i, text.length - 1))) }
        // en una línea partida, el final es el principio de la siguiente: el cursor se queda antes
        let maxI = line.last ? NSMaxRange(line.range)
            : text.rangeOfComposedCharacterSequence(at: NSMaxRange(line.range) - 1).location
        return max(line.range.location, min(i, maxI))
    }

    private func move(to i: Int) {
        let off = i - caret
        if off != 0 { proxy().adjustTextPosition(byCharacterOffset: off) }
        caret = i
    }
}
