import UIKit

enum ShiftState { case off, on, locked }

protocol KeyboardViewDelegate: AnyObject {
    func kbInsert(_ text: String, at point: CGPoint?, key: PlacedKey?)
    func kbDelete(repeatCount: Int)
    func kbSpace()
    func kbEnter()
    func kbDismiss()
    func kbMoveCursor(_ offset: Int)
    func kbEmojiKey()                        // la tecla del globo hecha tecla de emojis (ver showsGlobe)
    func kbTrackpad(active: Bool)
    func kbModeChanged(split: Bool)
    func kbMorphHeight(_ progress: CGFloat)
    func kbLayerChanged()
    func kbLetterProbabilities() -> [String: Float]
    func kbFeedback(_ kind: Int)    // 0 letra, 1 borrar, 2 modificador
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
    /// Sin otros teclados instalados iOS no pide el globo (`needsInputModeSwitchKey`): en su
    /// sitio va una tecla de emojis, y el botón de emojis de la barra se quita.
    var showsGlobe = true { didSet { refreshLabels() } }
    /// Alto de la barra de sugerencias encima (0 si está oculta): hasta ahí puede subir la
    /// ventanita de acentos.
    var spaceAbove: CGFloat = KeyboardViewController.barHeight
    /// Tipo de campo: añade «/ .com», «@ .» o «@ #» junto a la barra espaciadora.
    var field: FieldKind = .normal { didSet { if oldValue != field { rebuild() } } }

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
        var lastTime: TimeInterval = 0
        var lastX: CGFloat = 0          // x precisa (subpunto) de la última muestra, para el trackpad
        var speed: CGFloat = 0          // velocidad horizontal suavizada (pt/s), para el trackpad
        var vel: CGFloat = 0            // la misma con signo, para la inercia al soltar
        var repeats = 0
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

    /// Fondo «transparente» que sí recibe toques (ver init). 0,5 % de opacidad: es 1/255 una
    /// vez redondeado a 8 bits, lo mínimo que no se queda en cero (con cero se vuelven a
    /// perder los toques). Negro en oscuro y blanco en claro, para que no se note el velo
    /// (con blanco al 1 % se notaba un poco en modo oscuro).
    static let touchableClear = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 0, alpha: 0.005) : UIColor(white: 1, alpha: 0.005)
    }

    init(touchModel: TouchModel) {
        self.touchModel = touchModel
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        // NO usar .clear: en un teclado de terceros iOS no entrega los toques que caen en
        // zonas totalmente transparentes. Los huecos entre teclas eran transparentes y los
        // toques en el borde de las teclas (sobre todo el de arriba, porque iPadOS sitúa el
        // toque algo por encima de la yema) se perdían sin llegar al teclado. Un fondo casi
        // invisible hace que toda la superficie reciba toques.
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
            // el teclado ha cambiado de alto a mitad del gesto: las dos disposiciones se
            // vuelven a calcular con el alto nuevo (ya sin aplastar) y se recoloca desde abajo
            if abs(bounds.height - mo.height) > 0.5 { refreshMorphTargets(mo) }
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
        // alto de fila fijo de cada modo y filas pegadas abajo: así, mientras el teclado
        // crece o encoge al cambiar de modo, las teclas no se estiran ni saltan
        var rh = m.rowH
        var vgap = m.vgap
        // iPadOS tarda en dar el alto pedido (al juntar, el completo es más alto): mientras
        // tanto las filas se aplastan un poco para caber, en vez de quedar cortadas arriba
        // y esperar a que crezca (con un gesto rápido parecía que el teclado «se pensaba»)
        let room = b.height - m.top - m.bottom, need = 4 * rh + 3 * vgap
        if room > 0, room < need - 0.5 {
            let s = max(0.6, room / need)
            rh *= s; vgap *= s
        }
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
            let rowsDef = Layouts.full(layer_, field: field)
            let width = b.width - 2 * m.margin
            for (r, row) in rowsDef.enumerated() {
                let y = rowY(r)
                placed += placeRow(row, x0: m.margin, width: width, y: y)
            }
        } else {
            let s = Layouts.split(layer_, field: field)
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
            // bloqueada: la flecha rellena con la raya debajo, como en el iPhone
            switch shift {
            case .off: symbol = "shift"
            case .on: symbol = "shift.fill"
            case .locked: symbol = "capslock.fill"
            }
        case .capsLock:
            symbol = shift == .locked ? "capslock.fill" : "capslock"
        case .delete: symbol = "delete.left"
        case .tab: symbol = "arrow.right.to.line"
        case .globe: symbol = showsGlobe ? "globe" : "face.smiling"
        case .dismiss: symbol = "keyboard.chevron.compact.down"
        case .splitToggle: symbol = splitMode ? "rectangle" : "rectangle.split.2x1"
        case .enter:
            if enterLabel.isEmpty { symbol = "return.left" } else if enterLabel == "✓" { symbol = "checkmark" } else { text = enterLabel }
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
                      isLetterLike: letterLike, blue: blue, theme: theme, split: splitMode)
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
                if k.def.bottom { return k }
                if case .char = k.def.kind {
                    // signos (coma, punto...) se tratan como letras más abajo
                } else {
                    return k
                }
            }
        }
        let cands = keys.filter {
            // las teclas del tipo de campo no entran: no deben robar toques a las letras
            guard $0.def.text != nil, !$0.def.spacer, !$0.def.bottom else { return false }
            return $0.frame.insetBy(dx: -$0.frame.width * 0.7, dy: -$0.frame.height * 0.6).contains(p)
        }
        if cands.isEmpty { return nil }
        // fuerza de las zonas y núcleo según lo preciso que es tu dedo (TouchModel.zoneParams)
        let zp = touchModel.zoneParams
        // núcleo: si el dedo cae claramente dentro de una tecla visible, es esa
        for k in cands where !k.ghost {
            if k.frame.insetBy(dx: k.frame.width * zp.coreX, dy: k.frame.height * zp.coreY).contains(p) { return k }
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
                score += zp.strength * CGFloat(log(pr / uniform))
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
            if trackpadOn {
                // un dedo que toca mientras el cursor sigue por inercia lo para (como al
                // tocar una lista que se desliza) y sigue moviéndolo desde ahí
                stopMomentum()
                // Trackpad multitáctil: con el trackpad puesto, cualquier otro dedo también
                // mueve el cursor. Se puede dejar un dedo quieto en la barra y deslizar con
                // otro, o levantar uno y seguir con el otro, sin que el trackpad se acabe.
                f.mode = .trackpad
                f.lastTime = t.timestamp
                f.lastX = t.preciseLocation(in: self).x
                continue
            }
            guard let k = f.key else { f.mode = .consumed; continue }
            press(k, true)
            switch k.def.kind {
            case .delete:
                delegate?.kbFeedback(1)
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
                shiftHeld = true
                typedWhileShiftHeld = false
                let now = t.timestamp
                // dos toques seguidos bloquean siempre, como en el iPhone: aunque la
                // mayúscula ya estuviera puesta sola al empezar la frase (el primer toque
                // la quitaba y el segundo la volvía a poner, sin bloquear nunca)
                if shift != .locked && now - lastShiftTap < 0.35 {
                    shift = .locked
                    lastShiftTap = 0
                } else {
                    shift = shift == .off ? .on : .off
                    lastShiftTap = now
                }
            case .layer(let l):
                delegate?.kbFeedback(2)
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
                shift = shift == .locked ? .off : .locked
            case .enter, .dismiss, .globe, .tab, .splitToggle:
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
                // Solo en horizontal (en vertical un teclado de terceros no puede saber dónde
                // corta las líneas el campo: ver RESUMEN). Aceleración como la de un ratón, suave:
                // - todas las muestras del dedo (las intermedias que iOS junta en un evento, hasta
                //   240 por segundo) y su posición precisa, no redondeada al punto;
                // - la velocidad se suaviza en el tiempo (constante de 80 ms), no por evento: no
                //   salta entre eventos y, si el dedo se para, baja sola;
                // - la ganancia es una curva continua (`trackpadGain`), sin escalones.
                for s in event?.coalescedTouches(for: t) ?? [t] {
                    let x = s.preciseLocation(in: self).x
                    let dx = x - f.lastX
                    let dt = max(s.timestamp - f.lastTime, 0.001)
                    f.lastX = x
                    f.lastTime = s.timestamp
                    let a = 1 - exp(-CGFloat(dt) / 0.08)
                    f.speed += (abs(dx) / CGFloat(dt) - f.speed) * a
                    f.vel += (dx / CGFloat(dt) - f.vel) * a
                    f.accum += dx * KeyboardView.trackpadGain(speed: f.speed)
                }
                let n = Int(f.accum)
                if n != 0 {
                    delegate?.kbMoveCursor(n)
                    f.accum -= CGFloat(n)
                }
            case .accents:
                if let pop = popup { pop.select(pop.index(forX: p.x)) }
            case .tap, .flick:
                guard let k = f.key else { break }
                let dx = p.x - f.start.x, dy = p.y - f.start.y
                // Al juntar el dividido es fácil que un pulgar empiece en una de las barras
                // espaciadoras: si hay otro dedo que bajó a la vez, puede ser un gesto de dos
                // dedos (pellizco), así que la barra no se convierte en trackpad tan pronto
                // (antes ganaba el trackpad y el teclado se quedaba en blanco, «atascado»).
                let partner = fingers.contains { $0 !== f && ($0.mode == .tap || $0.mode == .flick)
                                                 && abs($0.startTime - f.startTime) < 0.25 }
                if case .space = k.def.kind, abs(dx) > (partner ? 70 : 22) {
                    f.timer?.invalidate()
                    startTrackpad(f)
                    break
                }
                if flicksEnabled, k.def.flick != nil, !k.ghost {
                    // Al escribir rápido el dedo resbala hacia abajo al levantarse y salían
                    // números sin querer: hace falta medio alto de fila hacia abajo y que sea
                    // claramente vertical; una vez activado, se mantiene hasta 0,35
                    let need = rowH * (f.mode == .flick ? 0.35 : 0.5)
                    let flicked = dy > need && dy > abs(dx) * 1.5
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
        for f in fingers where touches.contains(f.touch) { finish(f, commit: false) }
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
        // el trackpad sigue mientras quede algún dedo en él; al levantar el último con el dedo
        // en marcha, el cursor sigue por inercia
        if f.mode == .trackpad, !fingers.contains(where: { $0 !== f && $0.mode == .trackpad }) {
            // si el dedo se había parado antes de levantarse, la velocidad ya no vale
            let gap = max(0, f.touch.timestamp - f.lastTime)
            let v = f.vel * exp(-CGFloat(gap) / 0.08)
            if doCommit && abs(v) > KeyboardView.momentumMinStart { startMomentum(v) } else { endTrackpad() }
        }
        if f.mode == .accents { popup?.removeFromSuperview(); popup = nil }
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
                afterChar()
            case .space: delegate?.kbSpace()
            case .enter: delegate?.kbEnter()
            case .dismiss: delegate?.kbDismiss()
            case .globe: if !showsGlobe { delegate?.kbEmojiKey() }
            case .tab: delegate?.kbInsert("\t", at: nil, key: nil)
            case .splitToggle:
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
                if shift != .off, text.first?.isLetter == true { text = text.uppercased() }
                delegate?.kbInsert(text, at: nil, key: nil)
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
        let opts = shift != .off ? options.map { $0.first?.isLetter == true ? $0.uppercased() : $0 } : options
        let cell = min(k.frame.width, 56)
        let w = AccentPopup.width(count: opts.count, cell: cell)
        // la primera opción, justo encima de la tecla; si hacia la derecha no cabe, la ventana
        // se abre hacia la izquierda con las opciones al revés (como el teclado de Apple), en
        // vez de desplazarla: así lo que queda bajo el dedo es siempre lo que se elige
        let reversed = k.frame.minX - 6 + w > bounds.width - 4
        var x = reversed ? k.frame.maxX + 6 - w : k.frame.minX - 6
        x = max(4, min(x, bounds.width - w - 4))
        let pop = AccentPopup(options: opts, theme: theme, cell: cell, reversed: reversed)
        // encima de la tecla, pero sin pasar del borde de arriba de la barra de sugerencias
        // (más arriba ya no es nuestro y se veía cortada); en la fila de arriba tapa un poco la tecla
        let minY = -spaceAbove + 4
        pop.frame.origin = CGPoint(x: x, y: max(minY, k.frame.minY - pop.frame.height - 4))
        addSubview(pop)
        pop.select(pop.index(forX: f.last.x))
        popup = pop
        delegate?.kbFeedback(2)
    }

    // MARK: barra espaciadora como trackpad

    private func startTrackpad(_ f: Finger) {
        f.mode = .trackpad
        trackpadOn = true
        f.accum = 0
        f.speed = 0
        f.vel = 0
        f.lastTime = f.touch.timestamp
        f.lastX = f.touch.preciseLocation(in: self).x
        if let k = f.key { press(k, false) }      // la barra no se queda marcada, como en el de Apple
        for (_, c) in caps { c.setLabelsHidden(true) }
        delegate?.kbTrackpad(active: true)
        delegate?.kbFeedback(2)
    }

    /// Letras por punto de dedo según la velocidad (pt/s), curva continua:
    /// parado 1/14 (una letra cada 14 pt, para afinar), 200 pt/s → 9 pt, 500 → 5,4 pt,
    /// 1000 → 3 pt, y desde ~1500 pt/s una letra cada 2 pt.
    static func trackpadGain(speed: CGFloat) -> CGFloat {
        min(0.5, 1 / 14 + 0.43 * pow(speed / 1500, 1.2))
    }

    // MARK: inercia del trackpad, como el scroll de iOS

    /// Al soltar con el dedo en marcha, el cursor sigue un «dedo virtual» que frena como una
    /// lista de iOS: la velocidad se multiplica por `momentumDecay` cada milisegundo (iOS usa
    /// 0,998 en listas; aquí 0,996, más corto, porque el cursor tiene que poder pararse donde
    /// se quiere) y pasa por la misma curva de aceleración, así que al frenar va cada vez más
    /// fino. Solo con un gesto rápido (más de 450 pt/s): moviendo despacio para afinar no hay
    /// inercia. Tocar con un dedo la para y sigue el trackpad desde ahí.
    static let momentumMinStart: CGFloat = 450
    static let momentumDecay: CGFloat = 0.996
    private var momentumLink: CADisplayLink?
    /// Lo que se anima fotograma a fotograma (inercia del trackpad, final del pellizco) pide los
    /// 120 Hz de las pantallas ProMotion; sin pedirlo, el sistema puede dejarlo en 60.
    static let fullRate = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    private var momentumV: CGFloat = 0
    private var momentumAccum: CGFloat = 0
    private var momentumLast: CFTimeInterval = 0

    private func startMomentum(_ v: CGFloat) {
        stopMomentum()
        momentumV = v
        momentumAccum = 0
        momentumLast = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(stepMomentum))
        link.preferredFrameRateRange = KeyboardView.fullRate
        link.add(to: .main, forMode: .common)
        momentumLink = link
    }

    private func stopMomentum() {
        momentumLink?.invalidate()
        momentumLink = nil
    }

    @objc private func stepMomentum() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(now - momentumLast, 0.05))
        momentumLast = now
        momentumV *= pow(KeyboardView.momentumDecay, dt * 1000)
        momentumAccum += momentumV * dt * KeyboardView.trackpadGain(speed: abs(momentumV))
        let n = Int(momentumAccum)
        if n != 0 {
            delegate?.kbMoveCursor(n)
            momentumAccum -= CGFloat(n)
        }
        if abs(momentumV) < 40 {
            stopMomentum()
            if !fingers.contains(where: { $0.mode == .trackpad }) { endTrackpad() }
        }
    }

    private func endTrackpad() {
        stopMomentum()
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
            let p = max(0, min(1, (mo.startSplit ? 1 : 0) + (d - mo.d0) / range))
            let now = CACurrentMediaTime()
            if mo.lastTime > 0, now - mo.lastTime > 0.001 {
                let v = (p - mo.progress) / CGFloat(now - mo.lastTime)
                mo.velocity = mo.velocity * 0.5 + v * 0.5
            }
            mo.lastTime = now
            setMorph(progress: p)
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
            if let k = a.key { press(k, false); caps[k.index]?.setFlickPreview(false) }
            a.timer?.invalidate()
            startTrackpad(a)
        }
    }

    // MARK: animación de dividir / juntar

    private final class Morph {
        var items: [(id: String, view: KeyCapView, bg: UIView?, from: CGRect, to: CGRect, a0: CGFloat, a1: CGFloat)] = []
        /// Capa con los fondos de todas las teclas, opacos, y la transparencia de la tecla puesta
        /// una sola vez a la capa entera: donde dos teclas se cruzan se ve una sola forma, no
        /// una zona más clara (las teclas del modo oscuro son translúcidas).
        var bgHost: UIView?
        /// Alto con el que se calcularon `from` y `to`.
        var height: CGFloat = 0
        var startSplit = false
        var d0: CGFloat = 0
        var progress: CGFloat = 0
        /// Velocidad del gesto (progreso por segundo) para decidir al soltar.
        var velocity: CGFloat = 0
        var lastTime: CFTimeInterval = 0
    }
    private var morph: Morph?
    var isMorphing: Bool { morph != nil }

    /// Identidad de una tecla para emparejarla entre el teclado completo y el dividido.
    private func morphIds(_ k: PlacedKey, splitMode: Bool) -> [String] {
        let side = k.frame.midX < bounds.midX ? "L" : "R"
        switch k.def.kind {
        case .char(let s): return [(k.def.bottom ? "b:" : "c:") + s]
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

    /// Las teclas del completo (`from`) y del dividido (`to`) con el alto actual, por identidad.
    private func morphMaps() -> (from: [String: PlacedKey], to: [String: PlacedKey], order: [String]) {
        let full = computeLayout(split: false).keys.filter { !$0.ghost }
        let spl = computeLayout(split: true).keys.filter { !$0.ghost }
        var fromMap: [String: PlacedKey] = [:]
        var toMap: [String: PlacedKey] = [:]
        var order: [String] = []
        for k in full { for id in morphIds(k, splitMode: false) { fromMap[id] = k; if !order.contains(id) { order.append(id) } } }
        for k in spl { for id in morphIds(k, splitMode: true) { toMap[id] = k; if !order.contains(id) { order.append(id) } } }
        return (fromMap, toMap, order)
    }

    private func refreshMorphTargets(_ mo: Morph) {
        let (fromMap, toMap, _) = morphMaps()
        let h = bounds.height
        for i in mo.items.indices {
            let id = mo.items[i].id
            guard let ref = toMap[id] ?? fromMap[id] else { continue }
            mo.items[i].from = (fromMap[id] ?? ref).frame.offsetBy(dx: 0, dy: -h)
            mo.items[i].to = ref.frame.offsetBy(dx: 0, dy: -h)
        }
        mo.height = h
    }

    private func startMorph(d0: CGFloat) {
        let mo = Morph()
        mo.startSplit = split
        mo.d0 = d0
        mo.progress = split ? 1 : 0
        mo.height = bounds.height
        let (fromMap, toMap, order) = morphMaps()
        // el color de tecla sin transparencia; la transparencia, a la capa entera
        var white: CGFloat = 1, keyAlpha: CGFloat = 1
        theme.keyBg.resolvedColor(with: traitCollection).getWhite(&white, alpha: &keyAlpha)
        let host = UIView(frame: bounds)
        host.isUserInteractionEnabled = false
        host.alpha = keyAlpha
        insertSubview(host, belowSubview: globeButton)
        mo.bgHost = host
        for id in order {
            let f = fromMap[id], t = toMap[id]
            guard let ref = t ?? f else { continue }
            let v = KeyCapView(frame: (split ? (t ?? f)! : (f ?? t)!).frame)
            configure(v, for: ref, splitMode: t != nil)
            insertSubview(v, belowSubview: globeButton)
            var bg: UIView?
            if !v.isBlueKey {
                v.ownBackground = false
                let b = UIView()
                b.backgroundColor = UIColor(white: white, alpha: 1)
                b.layer.cornerCurve = .continuous
                host.addSubview(b)
                bg = b
            }
            // posiciones guardadas respecto al borde de abajo, que es lo que no se mueve
            let h = bounds.height
            mo.items.append((id, v, bg, (f ?? t)!.frame.offsetBy(dx: 0, dy: -h), (t ?? f)!.frame.offsetBy(dx: 0, dy: -h),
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
        mo.bgHost?.frame = bounds
        var frames: [CGRect] = []
        var alphas: [CGFloat] = []
        for it in mo.items {
            frames.append(CGRect(x: it.from.minX + (it.to.minX - it.from.minX) * p,
                                 y: h + it.from.minY + (it.to.minY - it.from.minY) * p,
                                 width: it.from.width + (it.to.width - it.from.width) * p,
                                 height: it.from.height + (it.to.height - it.from.height) * p))
            // las teclas que solo existen en un modo aparecen o desaparecen a mitad de camino
            alphas.append(it.a0 + (it.a1 - it.a0) * min(1, max(0, (p - 0.2) / 0.6)))
        }
        for (i, it) in mo.items.enumerated() {
            let r = frames[i]
            it.view.frame = r
            it.view.alpha = alphas[i]
            if let b = it.bg {
                b.frame = r
                b.layer.cornerRadius = min(r.height * 0.18, 13)
                b.alpha = alphas[i]
            }
            // las etiquetas de una tecla que pasa por encima de otra se desvanecen mientras se
            // cruzan, en vez de verse las dos a la vez («.?12🙂»)
            var over: CGFloat = 0
            let area = max(1, r.width * r.height)
            for (j, s) in frames.enumerated() where j != i {
                let x = r.intersection(s)
                if !x.isNull { over = max(over, x.width * x.height / area * alphas[j]) }
            }
            it.view.setLabelAlpha(1 - min(1, max(0, (over - 0.05) / 0.35)))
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
        // Al soltar cuenta también hacia dónde iban los dedos y cuánto se ha recorrido: con un
        // gesto corto pero decidido (40 % del camino, o rápido) se cambia de modo. Antes había
        // que pasar de la mitad y un gesto poco amplio volvía atrás como si se atascara.
        let fresh = CACurrentMediaTime() - mo.lastTime < 0.1
        let projected = mo.progress + (fresh ? mo.velocity * 0.15 : 0)
        let auto: CGFloat = mo.startSplit ? (projected < 0.6 ? 0 : 1) : (projected > 0.4 ? 1 : 0)
        let target: CGFloat = forced ?? auto
        let wantSplit = target == 1
        finishAnim = (mo.progress, target, CACurrentMediaTime(), { [weak self] in
            guard let self = self else { return }
            for it in mo.items { it.view.removeFromSuperview() }
            mo.bgHost?.removeFromSuperview()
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
        link.preferredFrameRateRange = KeyboardView.fullRate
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
