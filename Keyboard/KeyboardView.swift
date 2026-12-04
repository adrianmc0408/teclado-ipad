import UIKit

enum ShiftState { case off, on, locked }

protocol KeyboardViewDelegate: AnyObject {
    func kbInsert(_ text: String, at point: CGPoint?, key: PlacedKey?)
    func kbDelete(repeatCount: Int)
    func kbSpace()
    func kbEnter()
    func kbDismiss()
    func kbMoveCursor(_ offset: Int)
    func kbTrackpad(active: Bool)
    func kbModeChanged(split: Bool)
    func kbMorphHeight(_ progress: CGFloat)
    func kbLayerChanged()
    func kbLetterProbabilities() -> [String: Float]
    func kbFeedback(_ kind: Int)    // 0 letra, 1 borrar, 2 modificador
    func kbDiagnosticReport() -> [String]
}

/// El teclado: coloca las teclas, las dibuja y decide qué tecla ha pulsado cada dedo.
final class KeyboardView: UIView {
    weak var delegate: KeyboardViewDelegate?
    let touchModel: TouchModel
    let globeButton = UIButton(type: .custom)

    var layer_: Layer = .letters { didSet { if oldValue != layer_ { rebuild() } } }
    var shift: ShiftState = .off { didSet { if oldValue != shift { refreshLabels() } } }
    var split = false { didSet { if oldValue != split { rebuild() } } }
    var flicksEnabled = true
    var theme = Theme(dark: false) { didSet { refreshLabels() } }
    var enterLabel = "" { didSet { if oldValue != enterLabel { refreshLabels() } } }
    var enterBlue = false { didSet { if oldValue != enterBlue { refreshLabels() } } }
    var showsGlobe = true { didSet { refreshLabels() } }

    private(set) var keys: [PlacedKey] = []
    private var caps: [Int: KeyCapView] = [:]
    private var unit: CGFloat = 60
    private var rowH: CGFloat = 60
    private var compact = false

    // MARK: estado de los dedos

    private enum Mode { case tap, flick, accents, trackpad, deleting, consumed, pinch }
    private final class Finger {
        let touch: UITouch
        let start: CGPoint
        let startTime: TimeInterval
        var last: CGPoint
        var key: PlacedKey?
        var mode: Mode = .tap
        var timer: Timer?
        var accum: CGFloat = 0
        var repeats = 0
        var dot: UIView?          // diagnóstico: punto donde tocó
        var outcome: UIColor?     // diagnóstico: qué pasó con el toque
        init(_ t: UITouch, _ p: CGPoint) {
            touch = t; start = p; last = p; startTime = t.timestamp
        }
    }
    private var fingers: [Finger] = []
    private var lastShiftTap: TimeInterval = 0
    private var shiftHeld = false
    private var typedWhileShiftHeld = false
    private var popup: AccentPopup?
    private var trackpadOn = false

    /// Fondo «transparente» que sí recibe toques (ver init).
    static let touchableClear = UIColor(white: 1, alpha: 0.01)

    init(touchModel: TouchModel) {
        self.touchModel = touchModel
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        // NO usar .clear: en un teclado de terceros iOS no entrega los toques que caen en
        // zonas totalmente transparentes. Los huecos entre teclas eran transparentes y los
        // toques en el borde de las teclas (sobre todo el de arriba, porque iPadOS sitúa el
        // toque algo por encima de la yema) se perdían sin llegar al teclado. Un 1 % de
        // opacidad no se ve, pero hace que toda la superficie reciba toques.
        backgroundColor = KeyboardView.touchableClear
        addSubview(globeButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshLabels()   // por si algún color no se refresca solo
        }
    }

    // MARK: colocación de teclas

    override func layoutSubviews() {
        super.layoutSubviews()
        if let mo = morph {
            // el teclado ha cambiado de alto a mitad del gesto: recolocar desde abajo
            setMorph(progress: mo.progress, resize: false)
            return
        }
        rebuild()
    }

    /// Calcula dónde va cada tecla en el modo completo o en el dividido.
    private func computeLayout(split sp: Bool) -> (keys: [PlacedKey], unit: CGFloat, rowH: CGFloat) {
        let b = bounds
        let m = KeyboardView.metrics(width: b.width, split: sp)
        let gap = m.gap
        let vgap = m.vgap
        // alto de fila fijo de cada modo y filas pegadas abajo: así, mientras el teclado
        // crece o encoge al cambiar de modo, las teclas no se estiran ni saltan
        let rh = m.rowH
        func rowY(_ r: Int) -> CGFloat { b.height - m.bottom - CGFloat(4 - r) * rh - CGFloat(3 - r) * vgap }
        let unit = m.unit
        var placed: [PlacedKey] = []

        func placeRow(_ row: [KeyDef], x0: CGFloat, width: CGFloat, y: CGFloat) -> [PlacedKey] {
            let fixed = row.reduce(CGFloat(0)) { $0 + ($1.flex > 0 ? 0 : $1.units * unit) }
            let flexSum = row.reduce(CGFloat(0)) { $0 + $1.flex }
            let gaps = CGFloat(row.filter { !$0.spacer }.count - 1) * gap
            let free = max(0, width - fixed - gaps)
            var x = x0
            var out: [PlacedKey] = []
            for def in row {
                let w = def.flex > 0 ? free * def.flex / max(flexSum, 0.001) : def.units * unit
                if def.spacer { x += w; continue }
                out.append(PlacedKey(def: def, frame: CGRect(x: x, y: y, width: w, height: rh)))
                x += w + gap
            }
            return out
        }

        if !sp {
            let rowsDef = Layouts.full(layer_)
            let width = b.width - 2 * m.margin
            for (r, row) in rowsDef.enumerated() {
                let y = rowY(r)
                placed += placeRow(row, x0: m.margin, width: width, y: y)
            }
        } else {
            let s = Layouts.split(layer_)
            let leftW = 5.35 * unit + 4 * gap
            let rightW = 6.4 * unit + 5 * gap
            for r in 0..<4 {
                let y = rowY(r)
                let lrow = placeRow(s.left[r], x0: m.margin, width: leftW, y: y)
                let rrow = placeRow(s.right[r], x0: b.width - m.margin - rightW, width: rightW, y: y)
                placed += lrow + rrow
                if r < 3 {
                    // fantasmas a cada lado del hueco central
                    if let g = s.ghostsLeft[r], let last = lrow.last {
                        var k = PlacedKey(def: .c(g), frame: CGRect(x: last.frame.maxX + gap, y: y, width: unit, height: rh))
                        k.ghost = true
                        placed.append(k)
                    }
                    if let g = s.ghostsRight[r], let first = rrow.first {
                        var k = PlacedKey(def: .c(g), frame: CGRect(x: first.frame.minX - gap - unit, y: y, width: unit, height: rh))
                        k.ghost = true
                        placed.append(k)
                    }
                }
            }
        }
        for i in placed.indices { placed[i].index = i }
        return (placed, unit, rh)
    }

    func rebuild() {
        guard bounds.width > 10, bounds.height > 10, morph == nil else { return }
        compact = bounds.width < 1000
        let l = computeLayout(split: split)
        keys = l.keys
        unit = l.unit
        rowH = l.rowH
        for (_, c) in caps { c.removeFromSuperview() }
        caps = [:]
        for k in keys where !k.ghost {
            let cap = KeyCapView(frame: k.frame)
            insertSubview(cap, belowSubview: globeButton)
            caps[k.index] = cap
        }
        refreshLabels()
    }

    func refreshLabels() {
        for k in keys where !k.ghost {
            guard let cap = caps[k.index] else { continue }
            configure(cap, for: k, splitMode: split)
            cap.setLabelsHidden(trackpadOn)
            if case .globe = k.def.kind {
                globeButton.frame = k.frame
                cap.isHidden = !showsGlobe
                globeButton.isHidden = !showsGlobe
            }
        }
    }

    private func configure(_ cap: KeyCapView, for k: PlacedKey, splitMode: Bool) {
        let upper = shift != .off
        var text = k.def.label
        var symbol: String?
        var blue = false
        var letterLike = false
        switch k.def.kind {
        case .char(let s):
            letterLike = true
            text = upper && k.def.isLetter ? s.uppercased() : s
        case .shift:
            symbol = shift == .off ? "shift" : "shift.fill"
        case .capsLock:
            symbol = shift == .locked ? "capslock.fill" : "capslock"
        case .delete: symbol = "delete.left"
        case .tab: symbol = "arrow.right.to.line"
        case .globe: symbol = "globe"
        case .dismiss: symbol = "keyboard.chevron.compact.down"
        case .splitToggle: symbol = splitMode ? "rectangle" : "rectangle.split.2x1"
        case .enter:
            if enterLabel.isEmpty { symbol = "return.left" } else { text = enterLabel }
            blue = enterBlue
        case .space:
            text = ""
        case .layer: break
        }
        let align: LabelAlign
        if letterLike || k.def.kind == .space {
            align = .center
        } else {
            align = k.frame.midX < bounds.midX ? .bottomLeft : .bottomRight
        }
        let flick = flicksEnabled ? k.def.flick : nil
        cap.configure(text: text, flick: flick, symbol: symbol, align: align,
                      isLetterLike: letterLike, blue: blue, theme: theme)
    }

    // MARK: qué tecla se ha pulsado

    /// Busca la tecla. Las letras usan zonas dinámicas: el área de cada letra crece o
    /// encoge según lo probable que sea, sin cambiar lo que se ve.
    private func resolve(_ p0: CGPoint) -> PlacedKey? {
        // por encima de la fila superior (su margen y la franja de la barra de sugerencias
        // que se reserva el teclado): cuenta como el borde de arriba de esa fila
        var p = p0
        if let top = keys.lazy.filter({ !$0.ghost }).map({ $0.frame.minY }).min(), p.y < top {
            p.y = top + 1
        }
        // teclas especiales: contacto directo
        for k in keys where !k.ghost && !k.def.isLetter {
            if k.frame.insetBy(dx: -4, dy: -5).contains(p) {
                if case .char = k.def.kind {
                    // signos (coma, punto...) se tratan como letras más abajo
                } else {
                    return k
                }
            }
        }
        let cands = keys.filter {
            guard $0.def.text != nil, !$0.def.spacer else { return false }
            return $0.frame.insetBy(dx: -$0.frame.width * 0.7, dy: -$0.frame.height * 0.6).contains(p)
        }
        if cands.isEmpty { return nil }
        // núcleo: si el dedo cae claramente dentro de una tecla visible, es esa
        for k in cands where !k.ghost {
            if k.frame.insetBy(dx: k.frame.width * 0.22, dy: k.frame.height * 0.2).contains(p) { return k }
        }
        let probs = delegate?.kbLetterProbabilities() ?? [:]
        let uniform: Float = 1.0 / 27.0
        var best: PlacedKey?
        var bestScore = -CGFloat.infinity
        for k in cands {
            let ch = k.def.text ?? ""
            let off = touchModel.offset(for: ch)
            let cx = k.frame.midX + off.dx * k.frame.width
            let cy = k.frame.midY + off.dy * k.frame.height
            let nx = (p.x - cx) / (k.frame.width * 0.5)
            let ny = (p.y - cy) / (k.frame.height * 0.55)
            var score = -1.1 * (nx * nx + ny * ny)
            if k.def.isLetter, !probs.isEmpty {
                let pr = max(probs[ch] ?? 0, 0.002)
                score += 0.5 * CGFloat(log(pr / uniform))
            }
            if k.ghost { score -= 0.8 }
            if score > bestScore { bestScore = score; best = k }
        }
        return best
    }

    // MARK: toques

    /// Cuánto sube la zona táctil del teclado sobre la barra de sugerencias. Al escribir
    /// rápido el dedo cae a menudo por encima de las teclas de arriba; sin esto el toque
    /// se lo quedaba la barra (que no hacía nada o elegía una sugerencia) y la letra se perdía.
    static let extraTop: CGFloat = 16

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        point.x >= bounds.minX && point.x < bounds.maxX
            && point.y >= bounds.minY - KeyboardView.extraTop && point.y < bounds.maxY
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            let f = Finger(t, p)
            f.key = resolve(p)
            fingers.append(f)
            f.dot = diagDot(at: p)
            if trackpadOn { f.mode = .consumed; f.outcome = Diag.gesture; continue }
            guard let k = f.key else { f.mode = .consumed; continue }
            press(k, true)
            switch k.def.kind {
            case .delete:
                delegate?.kbFeedback(1)
                f.outcome = Diag.special
                f.mode = .deleting
                delegate?.kbDelete(repeatCount: 0)
                f.timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self, weak f] _ in
                    guard let self = self, let f = f else { return }
                    f.timer = Timer.scheduledTimer(withTimeInterval: 0.085, repeats: true) { [weak self, weak f] _ in
                        guard let self = self, let f = f else { return }
                        f.repeats += 1
                        self.delegate?.kbDelete(repeatCount: f.repeats)
                    }
                }
            case .shift:
                delegate?.kbFeedback(2)
                f.outcome = Diag.special
                shiftHeld = true
                typedWhileShiftHeld = false
                let now = t.timestamp
                if shift == .locked { shift = .off }
                else if shift == .on && now - lastShiftTap < 0.35 { shift = .locked }
                else if shift == .on { shift = .off }
                else { shift = .on }
                lastShiftTap = now
            case .layer(let l):
                delegate?.kbFeedback(2)
                f.outcome = Diag.special
                layer_ = l
                shift = .off
                delegate?.kbLayerChanged()
            case .space:
                delegate?.kbFeedback(0)
                f.timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self, weak f] _ in
                    guard let self = self, let f = f, f.mode == .tap else { return }
                    self.startTrackpad(f)
                }
            case .char(let s):
                delegate?.kbFeedback(0)
                if let opts = Layouts.accents[s.lowercased()] {
                    f.timer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self, weak f] _ in
                        guard let self = self, let f = f, f.mode == .tap else { return }
                        self.showAccents(f, base: s, options: opts)
                    }
                }
            case .capsLock:
                delegate?.kbFeedback(2)
                f.outcome = Diag.special
                shift = shift == .locked ? .off : .locked
            case .tab, .dismiss:
                delegate?.kbFeedback(2)
                // mantener 1,5 s el tabulador o la tecla de ocultar (esta está también en el
                // dividido) activa o quita el diagnóstico de toques
                f.timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self, weak f] _ in
                    guard let self = self, let f = f, f.mode == .tap else { return }
                    f.mode = .consumed
                    f.outcome = Diag.special
                    self.diagnostico.toggle()
                    self.delegate?.kbFeedback(2)
                    if self.diagnostico {
                        self.showReport(["Diagnóstico de toques activado", "Reconocedores de gestos sobre el teclado:"]
                                        + (self.delegate?.kbDiagnosticReport() ?? []))
                    } else {
                        self.toast("Diagnóstico desactivado")
                    }
                }
            case .enter, .globe, .splitToggle:
                delegate?.kbFeedback(2)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let f = finger(t) else { continue }
            let p = t.location(in: self)
            defer { f.last = p }
            switch f.mode {
            case .trackpad:
                f.accum += p.x - f.last.x
                let step: CGFloat = compact ? 8 : 9
                let n = Int(f.accum / step)
                if n != 0 {
                    delegate?.kbMoveCursor(n)
                    f.accum -= CGFloat(n) * step
                }
            case .accents:
                if let pop = popup { pop.select(pop.index(forX: p.x)) }
            case .tap, .flick:
                guard let k = f.key else { break }
                let dx = p.x - f.start.x, dy = p.y - f.start.y
                if case .space = k.def.kind, abs(dx) > 22 {
                    f.timer?.invalidate()
                    startTrackpad(f)
                    break
                }
                if flicksEnabled, k.def.flick != nil, !k.ghost {
                    let flicked = dy > rowH * 0.32 && dy > abs(dx)
                    if flicked != (f.mode == .flick) {
                        f.mode = flicked ? .flick : .tap
                        if flicked { f.timer?.invalidate() }
                        caps[k.index]?.setFlickPreview(flicked)
                    }
                }
            default: break
            }
        }
        checkTwoFingerGesture()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let ended = fingers.filter { touches.contains($0.touch) }.sorted { $0.startTime < $1.startTime }
        if ended.contains(where: { $0.mode == .pinch }) {
            for f in fingers where f.mode == .pinch { f.mode = .consumed }
            finishMorph()
        }
        for f in ended {
            // los dedos que empezaron antes se escriben primero (orden real de pulsación)
            for other in fingers where other !== f && other.startTime < f.startTime && isPendingChar(other) {
                commit(other)
                other.mode = .consumed
            }
            finish(f, commit: true)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if fingers.contains(where: { touches.contains($0.touch) && $0.mode == .pinch }) {
            for f in fingers where f.mode == .pinch { f.mode = .consumed }
            finishMorph()
        }
        for f in fingers where touches.contains(f.touch) {
            if f.outcome == nil { f.outcome = Diag.cancelled }
            finish(f, commit: false)
        }
    }

    private func finger(_ t: UITouch) -> Finger? { fingers.first { $0.touch === t } }

    private func isPendingChar(_ f: Finger) -> Bool {
        guard f.mode == .tap || f.mode == .flick, let k = f.key, case .char = k.def.kind else { return false }
        return true
    }

    private func finish(_ f: Finger, commit doCommit: Bool) {
        f.timer?.invalidate()
        f.timer = nil
        if let k = f.key { press(k, false); if f.mode == .flick { caps[k.index]?.setFlickPreview(false) } }
        if doCommit { commit(f) }
        if case .shift? = f.key?.def.kind {
            shiftHeld = false
            if typedWhileShiftHeld && shift == .on { shift = .off }
        }
        if f.mode == .trackpad { endTrackpad(); if f.outcome == nil { f.outcome = Diag.gesture } }
        if f.mode == .accents { popup?.removeFromSuperview(); popup = nil }
        f.dot?.backgroundColor = f.outcome ?? Diag.lost
        f.mode = .consumed
        fingers.removeAll { $0 === f }
    }

    private func commit(_ f: Finger) {
        guard let k = f.key else { return }
        switch f.mode {
        case .tap, .flick:
            switch k.def.kind {
            case .char(let s):
                var text = s
                if f.mode == .flick, let fl = k.def.flick { text = fl }
                else if shift != .off && k.def.isLetter { text = s.uppercased() }
                delegate?.kbInsert(text, at: f.start, key: k)
                f.outcome = f.mode == .flick ? Diag.flick : Diag.typed
                afterChar()
            case .space: delegate?.kbSpace(); f.outcome = Diag.special
            case .enter: delegate?.kbEnter(); f.outcome = Diag.special
            case .dismiss: delegate?.kbDismiss(); f.outcome = Diag.special
            case .tab: delegate?.kbInsert("\t", at: nil, key: nil); f.outcome = Diag.special
            case .splitToggle:
                f.outcome = Diag.special
                // misma animación que con los dedos, pero sola
                guard morph == nil else { break }
                let target: CGFloat = split ? 0 : 1
                startMorph(d0: 0)
                finishMorph(to: target)
            default: break
            }
        case .accents:
            if let pop = popup {
                let i = pop.index(forX: f.last.x)
                var text = pop.options[i]
                if shift != .off { text = text.uppercased() }
                delegate?.kbInsert(text, at: nil, key: nil)
                f.outcome = Diag.gesture
                afterChar()
            }
        default: break
        }
    }

    private func afterChar() {
        if shiftHeld { typedWhileShiftHeld = true; return }
        if shift == .on { shift = .off }
    }

    private func press(_ k: PlacedKey, _ down: Bool) {
        if k.ghost { return }
        caps[k.index]?.setPressed(down)
    }

    // MARK: acentos

    private func showAccents(_ f: Finger, base: String, options: [String]) {
        guard let k = f.key else { return }
        f.mode = .accents
        let opts = shift != .off ? options.map { $0.uppercased() } : options
        let pop = AccentPopup(options: opts, theme: theme, cell: min(k.frame.width, 56))
        var x = k.frame.minX - 6
        x = max(4, min(x, bounds.width - pop.frame.width - 4))
        // encima de la tecla, pero sin pasar del borde de arriba de la barra de sugerencias
        // (más arriba ya no es nuestro y se veía cortada); en la fila de arriba tapa un poco la tecla
        let minY = -KeyboardViewController.barHeight + 4
        pop.frame.origin = CGPoint(x: x, y: max(minY, k.frame.minY - pop.frame.height - 4))
        pop.anchorX = f.last.x
        addSubview(pop)
        popup = pop
        delegate?.kbFeedback(2)
    }

    // MARK: barra espaciadora como trackpad

    private func startTrackpad(_ f: Finger) {
        f.mode = .trackpad
        trackpadOn = true
        f.accum = 0
        for (_, c) in caps { c.setLabelsHidden(true) }
        delegate?.kbTrackpad(active: true)
        delegate?.kbFeedback(2)
    }

    private func endTrackpad() {
        trackpadOn = false
        for (_, c) in caps { c.setLabelsHidden(false) }
        delegate?.kbTrackpad(active: false)
    }

    // MARK: gestos de dos dedos (dividir / juntar / trackpad)

    private func checkTwoFingerGesture() {
        // pellizco en curso: el teclado sigue a los dedos
        let pinching = fingers.filter { $0.mode == .pinch }
        if pinching.count == 2, let mo = morph {
            let d = abs(pinching[0].last.x - pinching[1].last.x)
            let range = max(bounds.width * 0.32, 160)
            let p = (mo.startSplit ? 1 : 0) + (d - mo.d0) / range
            setMorph(progress: max(0, min(1, p)))
            return
        }
        let active = fingers.filter { $0.mode == .tap || $0.mode == .flick }
        guard active.count == 2, !trackpadOn, morph == nil else { return }
        let a = active[0], b = active[1]
        guard abs(a.startTime - b.startTime) < 0.25 else { return }
        let d0 = abs(a.start.x - b.start.x)
        let d1 = abs(a.last.x - b.last.x)
        // Al escribir rápido es normal tener dos dedos a la vez (el siguiente baja antes de
        // que suba el anterior) y que se desplacen un poco al levantarlos. Por eso los
        // umbrales son amplios: un gesto de verdad recorre mucho más, y si se confunde con
        // un gesto se pierden las dos letras.
        // los dedos se mueven en sentidos opuestos en horizontal: es un pellizco
        let dxa = a.last.x - a.start.x, dxb = b.last.x - b.start.x
        if abs(d1 - d0) > 30, dxa * dxb < 0, abs(dxa) > 10, abs(dxb) > 10 {
            for f in active {
                if let k = f.key { press(k, false); if f.mode == .flick { caps[k.index]?.setFlickPreview(false) } }
                f.timer?.invalidate()
                f.mode = .pinch
                f.outcome = Diag.gesture
            }
            // el teclado arranca casi donde está (como antes con 14 pt) en vez de saltar
            startMorph(d0: d1 - (d1 > d0 ? 14 : -14))
            checkTwoFingerGesture()
            return
        }
        let ma = CGPoint(x: a.last.x - a.start.x, y: a.last.y - a.start.y)
        let mb = CGPoint(x: b.last.x - b.start.x, y: b.last.y - b.start.y)
        if hypot(ma.x, ma.y) > 26, hypot(mb.x, mb.y) > 26, ma.x * mb.x + ma.y * mb.y > 0 {
            if let k = b.key { press(k, false) }
            b.timer?.invalidate()
            b.mode = .consumed
            b.outcome = Diag.gesture
            if let k = a.key { press(k, false); caps[k.index]?.setFlickPreview(false) }
            a.timer?.invalidate()
            startTrackpad(a)
        }
    }

    // MARK: animación de dividir / juntar

    private final class Morph {
        var items: [(view: KeyCapView, from: CGRect, to: CGRect, a0: CGFloat, a1: CGFloat)] = []
        var startSplit = false
        var d0: CGFloat = 0
        var progress: CGFloat = 0
    }
    private var morph: Morph?
    var isMorphing: Bool { morph != nil }

    /// Identidad de una tecla para emparejarla entre el teclado completo y el dividido.
    private func morphIds(_ k: PlacedKey, splitMode: Bool) -> [String] {
        let side = k.frame.midX < bounds.midX ? "L" : "R"
        switch k.def.kind {
        case .char(let s): return ["c:" + s]
        case .space: return splitMode ? ["space" + side] : ["spaceL", "spaceR"]
        case .shift: return ["shift" + side]
        case .layer: return ["layer" + side + k.def.label]
        case .globe: return ["globe"]
        case .dismiss: return ["dismiss"]
        case .delete: return ["delete"]
        case .enter: return ["enter"]
        case .tab: return ["tab"]
        case .capsLock: return ["caps"]
        case .splitToggle: return ["splitToggle"]
        }
    }

    private func startMorph(d0: CGFloat) {
        let mo = Morph()
        mo.startSplit = split
        mo.d0 = d0
        mo.progress = split ? 1 : 0
        let full = computeLayout(split: false).keys.filter { !$0.ghost }
        let spl = computeLayout(split: true).keys.filter { !$0.ghost }
        var fromMap: [String: PlacedKey] = [:]
        var toMap: [String: PlacedKey] = [:]
        var order: [String] = []
        for k in full { for id in morphIds(k, splitMode: false) { fromMap[id] = k; if !order.contains(id) { order.append(id) } } }
        for k in spl { for id in morphIds(k, splitMode: true) { toMap[id] = k; if !order.contains(id) { order.append(id) } } }
        for id in order {
            let f = fromMap[id], t = toMap[id]
            guard let ref = t ?? f else { continue }
            let v = KeyCapView(frame: (split ? (t ?? f)! : (f ?? t)!).frame)
            configure(v, for: ref, splitMode: t != nil)
            insertSubview(v, belowSubview: globeButton)
            // posiciones guardadas respecto al borde de abajo, que es lo que no se mueve
            let h = bounds.height
            mo.items.append((v, (f ?? t)!.frame.offsetBy(dx: 0, dy: -h), (t ?? f)!.frame.offsetBy(dx: 0, dy: -h),
                             f == nil ? 0 : 1, t == nil ? 0 : 1))
        }
        for (_, c) in caps { c.isHidden = true }
        globeButton.isHidden = true
        morph = mo
        setMorph(progress: mo.progress)
    }

    private func setMorph(progress p: CGFloat, resize: Bool = true) {
        guard let mo = morph else { return }
        mo.progress = p
        // durante el gesto el teclado tiene el alto del mayor de los dos modos (solo cambia
        // la primera vez); las teclas se colocan desde abajo
        if resize { delegate?.kbMorphHeight(p) }
        let h = bounds.height
        for it in mo.items {
            let r = CGRect(x: it.from.minX + (it.to.minX - it.from.minX) * p,
                           y: h + it.from.minY + (it.to.minY - it.from.minY) * p,
                           width: it.from.width + (it.to.width - it.from.width) * p,
                           height: it.from.height + (it.to.height - it.from.height) * p)
            it.view.frame = r
            // las teclas que solo existen en un modo aparecen o desaparecen a mitad de camino
            let a = it.a0 + (it.a1 - it.a0) * min(1, max(0, (p - 0.2) / 0.6))
            it.view.alpha = a
        }
    }

    /// Al soltar, el teclado termina solo el camino hasta el modo más cercano. Se hace
    /// fotograma a fotograma (como cuando lo mueven los dedos) y no con UIView.animate:
    /// así el alto del teclado cambia a la vez que las teclas. Con UIView.animate el alto
    /// final se pedía de golpe, iPadOS lo aplicaba con retraso y, al juntar (el teclado
    /// completo es más alto), la fila de arriba se veía cortada hasta que crecía.
    private var finishLink: CADisplayLink?
    private var finishAnim: (from: CGFloat, to: CGFloat, start: CFTimeInterval, done: () -> Void)?
    private static let finishDuration: CFTimeInterval = 0.3

    private func finishMorph(to forced: CGFloat? = nil) {
        guard let mo = morph, finishLink == nil else { return }
        let target: CGFloat = forced ?? (mo.progress > 0.5 ? 1 : 0)
        let wantSplit = target == 1
        finishAnim = (mo.progress, target, CACurrentMediaTime(), { [weak self] in
            guard let self = self else { return }
            for it in mo.items { it.view.removeFromSuperview() }
            self.morph = nil
            let changed = wantSplit != self.split
            if changed {
                self.split = wantSplit      // didSet reconstruye
                self.delegate?.kbModeChanged(split: wantSplit)
            } else {
                self.rebuild()
                self.delegate?.kbModeChanged(split: self.split)   // vuelve al alto de su modo
            }
            self.delegate?.kbFeedback(2)
        })
        let link = CADisplayLink(target: self, selector: #selector(stepFinish))
        link.add(to: .main, forMode: .common)
        finishLink = link
    }

    @objc private func stepFinish() {
        guard let a = finishAnim else { finishLink?.invalidate(); finishLink = nil; return }
        let t = min(1, (CACurrentMediaTime() - a.start) / KeyboardView.finishDuration)
        // muelle amortiguado: rápido al principio, un pequeño rebote y se asienta
        let e = 1 - exp(-6 * t) * cos(4.2 * t) * (1 - t)
        setMorph(progress: a.from + (a.to - a.from) * CGFloat(e))
        guard t >= 1 else { return }
        finishLink?.invalidate()
        finishLink = nil
        finishAnim = nil
        setMorph(progress: a.to)
        a.done()
    }

    // MARK: diagnóstico de toques
    //
    // Se activa o desactiva manteniendo pulsado 1,5 s el tabulador o la tecla de ocultar el
    // teclado (la única de las dos que hay en el dividido). Cada toque deja un punto
    // durante unos segundos, con un color según lo que pasó con él:
    //   verde: escribió su carácter      amarillo: escribió el carácter de deslizar (número...)
    //   azul: tecla especial             morado: gesto (dos dedos, trackpad, acentos)
    //   rojo: llegó al teclado pero no escribió nada
    //   negro: iPadOS canceló el toque   gris: se lo quedó la barra de sugerencias
    //   sin punto: el toque no llegó al teclado

    enum Diag {
        static let typed = UIColor.systemGreen
        static let flick = UIColor.systemYellow
        static let special = UIColor.systemBlue
        static let gesture = UIColor.systemPurple
        static let lost = UIColor.systemRed
        static let cancelled = UIColor.black
        static let bar = UIColor.systemGray
    }

    var diagnostico = UserDefaults.standard.bool(forKey: "diagnostico") {
        didSet { UserDefaults.standard.set(diagnostico, forKey: "diagnostico") }
    }

    private func diagDot(at p: CGPoint, color: UIColor = .white) -> UIView? {
        guard diagnostico else { return nil }
        let v = UIView(frame: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
        v.backgroundColor = color
        v.layer.cornerRadius = 7
        v.layer.borderWidth = 1.5
        v.layer.borderColor = UIColor.white.cgColor
        v.isUserInteractionEnabled = false
        addSubview(v)
        UIView.animate(withDuration: 0.8, delay: 3, options: [.allowUserInteraction]) {
            v.alpha = 0
        } completion: { _ in
            v.removeFromSuperview()
        }
        return v
    }

    /// Toque que ha recibido la barra de sugerencias (punto en coordenadas del teclado).
    func diagBarTouch(at p: CGPoint) { _ = diagDot(at: p, color: Diag.bar) }

    /// Cuadro de texto de varias líneas que se queda 10 s (para hacerle una captura).
    private func showReport(_ lines: [String]) {
        let l = UILabel()
        l.numberOfLines = 0
        l.text = lines.joined(separator: "\n")
        l.font = .systemFont(ofSize: 12, weight: .medium)
        l.textColor = .white
        l.backgroundColor = UIColor.black.withAlphaComponent(0.85)
        l.layer.cornerRadius = 10
        l.clipsToBounds = true
        l.isUserInteractionEnabled = false
        let w = min(bounds.width - 24, 760)
        let size = l.sizeThatFits(CGSize(width: w - 20, height: .greatestFiniteMagnitude))
        l.frame = CGRect(x: (bounds.width - w) / 2, y: 6, width: w, height: min(size.height + 16, bounds.height - 12))
        l.textAlignment = .left
        // margen interior: el texto va en una etiqueta dentro de un fondo
        let bg = UIView(frame: l.frame)
        bg.backgroundColor = l.backgroundColor
        bg.layer.cornerRadius = 10
        bg.isUserInteractionEnabled = false
        l.backgroundColor = .clear
        l.frame = bg.bounds.insetBy(dx: 10, dy: 8)
        bg.addSubview(l)
        addSubview(bg)
        UIView.animate(withDuration: 0.5, delay: 10, options: []) {
            bg.alpha = 0
        } completion: { _ in
            bg.removeFromSuperview()
        }
    }

    private func toast(_ text: String) {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize: 15, weight: .semibold)
        l.textColor = .white
        l.textAlignment = .center
        l.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        l.layer.cornerRadius = 10
        l.clipsToBounds = true
        l.isUserInteractionEnabled = false
        l.sizeToFit()
        let w = l.frame.width + 28
        l.frame = CGRect(x: (bounds.width - w) / 2, y: 6, width: w, height: 32)
        addSubview(l)
        UIView.animate(withDuration: 0.4, delay: 1.6, options: []) {
            l.alpha = 0
        } completion: { _ in
            l.removeFromSuperview()
        }
    }

    // MARK: ayuda para la autocorrección

    /// Centros de las teclas de una letra (visible y fantasma) para medir distancias.
    func centers(for letter: String) -> [CGPoint] {
        keys.filter { $0.def.text == letter }.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
    }

    var keySize: CGSize { CGSize(width: unit, height: rowH) }

    // MARK: medidas

    struct Metrics { var unit: CGFloat; var gap: CGFloat; var vgap: CGFloat; var margin: CGFloat
                     var top: CGFloat; var bottom: CGFloat; var rowH: CGFloat }

    /// Medidas tomadas de capturas de iPadOS 26 en un iPad Pro de 11":
    /// vertical: tecla 57,5 × 55,5, huecos 10 y 9, márgenes 9, radio 10;
    /// horizontal: tecla 83,5 × 74, huecos 14 y 12, márgenes 15, radio 12.
    static func metrics(width: CGFloat, split: Bool) -> Metrics {
        let portrait = width < 1000
        if split {
            // el dividido mantiene el tamaño en vertical y horizontal, como el de Apple
            let unit: CGFloat = portrait ? 55 : 57
            return Metrics(unit: unit, gap: 9, vgap: 10, margin: 8, top: 10, bottom: 4, rowH: unit * 1.06)
        }
        let gap: CGFloat = portrait ? 10 : 14
        let margin: CGFloat = portrait ? 9 : 15
        let vgap: CGFloat = portrait ? 9 : 12
        let unit = (width - 2 * margin - 11 * gap) / 12.3
        let rowH = unit * (portrait ? 0.965 : 0.886)
        return Metrics(unit: unit, gap: gap, vgap: vgap, margin: margin, top: vgap, bottom: 4, rowH: rowH)
    }

    /// Alto de la zona de teclas (sin la barra de sugerencias).
    static func keysHeight(width: CGFloat, split: Bool) -> CGFloat {
        let m = metrics(width: width, split: split)
        return m.top + m.bottom + 4 * m.rowH + 3 * m.vgap
    }
}
